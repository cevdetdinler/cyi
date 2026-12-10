-- OfflineEarningsService.luau
-- Works out what a player earned while they were away, grants it, and tells their client to show the
-- welcome-back panel.
--
-- THE SERVER OWNS ALL OF IT. The client is handed two lists to draw and nothing else - a client that
-- decided its own offline payout would pay itself whatever it liked.
--
-- TWO DIFFERENT THINGS, and the difference matters:
--
--   WORKERS are simulated. Their real cycle is modelled - walk to a node, land four hits, wait for it
--   to regrow - so the payout accounts for walking and for a crew outgrowing its plot, rather than
--   taking a fraction of a theoretical chop rate that no worker ever achieves.
--
--   PROCESSORS are advanced. Their queue was already loaded and paid for before the player left;
--   nothing can go IN while they are away, so this only moves work that was already waiting.
--
-- API:
--   OfflineEarningsService.Start()
--   OfflineEarningsService.LoadPlayer(Player)     called after the profile and plot are ready
--   OfflineEarningsService.SaveStamp(Player)      writes LastSeenAt

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local OfflineEarningsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("OfflineEarningsConfig"))
local WorkerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("WorkerConfig"))
local WorkerUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Workers"):WaitForChild("WorkerUtils"))
local ResourceNodeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))
local ProcessingConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("ProcessingConfig"))

local OfflineEarningsService = {}

local IsStarted = false
local ShowRemote = nil
local ReadyRemote = nil

-- WHAT IS WAITING TO BE SHOWN, per player.
--
-- The payout is granted the moment they join, but the PANEL cannot be sent then: the client has not
-- connected its listener yet - PlayerGui, GameUI, the menu and every controller above it in the
-- bootstrap all have to resolve first - and a FireClient with nobody listening is discarded silently.
-- That is exactly why the money arrived and the screen never did.
--
-- So the result is parked here and sent when the CLIENT says it is ready. A fixed delay would work
-- most of the time and fail on a slow join, which is the worst kind of bug to chase.
local Waiting = {}

-- Which clients have said their listener is connected.
local Ready = {}

-- WHAT WAS JUST PAID, per player, so the 2X can pay it a second time.
--
-- Held in memory rather than on the profile deliberately: the offer belongs to THIS join. Someone who
-- closes the panel, plays for an hour and then buys should not be able to double a payout from a
-- session ago, and a server restart clearing it is the correct behaviour rather than lost data.
local Pending = {}

-- WHAT THE 2X HAS ALREADY DOUBLED THIS JOIN, per player (v3.9.476). See GrantDouble: a second purchase of
-- the 2X used to find Pending empty and pay nothing - the live error report shows players charged for it.
local Doubled = {}

local STAMP_KEY = "LastSeenAt"

-- Resolved lazily. This module is reached from the bootstrap alongside everything else, and requiring
-- GAME services at the top of the file pulls half the game into that chain.
local Cached = {}

local function GetService(FolderName, ModuleName)
	local Key = FolderName .. "." .. ModuleName
	if Cached[Key] == nil then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild(FolderName)
		local Module = Folder and Folder:FindFirstChild(ModuleName)
		Cached[Key] = Module and require(Module) or false
	end
	return Cached[Key] or nil
end

local function GetStore()
	if Cached.Store == nil then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Rivet = Server and Server:FindFirstChild("RIVET")
		local Folder = Rivet and Rivet:FindFirstChild("Data")
		local Module = Folder and Folder:FindFirstChild("GameStore")
		Cached.Store = Module and require(Module) or false
	end
	return Cached.Store or nil
end

-- HOW MANY NODES OF EACH MATERIAL THIS PLAYER OWNS.
--
-- Read from the plot in the world rather than from the authored template, so it counts what they have
-- actually unlocked. A node they have not bought the plot for is not theirs to earn from.
local function CountOwnedNodes(Land)
	local Counts = {}
	if not Land then
		return Counts
	end

	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("Model") then
			local Name = ResourceNodeUtils.GetNodeNameFromInstance(Descendant)
			local Entry = Name and ResourceNodeUtils.GetEntry(Name)
			if Entry and Entry.Material then
				Counts[Entry.Material] = (Counts[Entry.Material] or 0) + 1
			end
		end
	end

	return Counts
end

-- THE PLOT IS NOT THERE ON PlayerAdded.
--
-- It is built moments later, and the worker payout is bounded by how many nodes the player owns - so
-- counting too early found nothing and reported every worker as assigned to a material it could not
-- reach. That is exactly the bug where the earnings came out empty with one idle worker.
--
-- Waited for with a ceiling rather than forever: if the plot never arrives the payout is simply
-- skipped, which is better than a thread parked for the life of the server.
local function WaitForLand(Player)
	local Deadline = os.clock() + 30

	while os.clock() < Deadline do
		local GameWorld = workspace:FindFirstChild("GAME")
		local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
		local Plot = Plots and Plots:FindFirstChild(Player.Name)
		local Land = Plot and Plot:FindFirstChild("Land")

		-- An EMPTY Land folder means the plot exists but its tiles have not been filled in yet, which
		-- would count zero nodes just as wrongly as no folder at all.
		if Land and #Land:GetChildren() > 0 then
			-- A beat for the rest of the tiles to land.
			task.wait(1)
			return Land
		end

		if not Player.Parent then
			return nil
		end

		task.wait(0.5)
	end

	warn(string.format("[OfflineEarningsService] %s's plot never appeared - no worker payout", Player.Name))
	return nil
end

-- THE WORKER SIMULATION.
--
-- Grouped by TARGET, because a worker only ever collects the one material it is set to - a lumberjack
-- on Logs earns Logs and nothing else, exactly as it behaves with the player watching. Workers sharing
-- a target share that material's nodes, so five miners on two rocks queue rather than multiplying.
local function SimulateWorkers(Player, Seconds, Land)
	local Store = GetStore()
	if not Store then
		return {}, 0
	end

	local Raw = Store.Get(Player, "WorkerData", 10)
	local Data = WorkerUtils.NormalizeWorkerData(Raw)
	local Nodes = CountOwnedNodes(Land)

	-- Demand per material, and how many workers had nothing to collect.
	local Demand, Cycle, Assigned = {}, {}, {}
	local Idle = 0

	for _, Worker in ipairs(Data.Workers or {}) do
		-- TEMPORARY WORKERS EARN NOTHING. They are a bought consumable on a wall-clock timer, and
		-- paying them offline would burn time the player was not there to spend.
		if Worker.ExpiresAt == nil then
			local Target = Worker.Target
			local Level = math.min(
				math.max(1, math.floor(tonumber(Worker.Level) or 1)),
				math.max(1, math.floor(tonumber(OfflineEarningsConfig.WorkerLevelCap) or 1))
			)

			local Stats = WorkerUtils.GetLevelStats(Level) or WorkerConfig.Levels[1]
			local Each = OfflineEarningsConfig.GetCycleSeconds(Stats)

			if Target and (Nodes[Target] or 0) > 0 then
				Demand[Target] = (Demand[Target] or 0) + (1 / Each)
				Cycle[Target] = Each
				Assigned[Target] = (Assigned[Target] or 0) + 1
			else
				-- Set to something their island does not have. Counted so the panel can say so rather
				-- than the player silently losing a share of their payout to a forgotten setting.
				Idle += 1
			end
		end
	end

	local Earned = {}
	for Material, Rate in pairs(Demand) do
		local Supply = OfflineEarningsConfig.GetSupplyRate(Nodes[Material] or 0, Cycle[Material])
		local Effective = math.min(Rate, Supply)

		local Harvests = Effective * Seconds * (tonumber(OfflineEarningsConfig.WorkerRate) or 0.35)
		-- Four hits to fell a node, and MaterialPerHit averages two across the catalog.
		local Amount = math.floor(Harvests * (tonumber(OfflineEarningsConfig.HitsPerNode) or 4) * 2)

		if Amount > 0 then
			table.insert(Earned, { Name = Material, Amount = Amount })
		end
	end

	table.sort(Earned, function(A, B)
		return A.Amount > B.Amount
	end)

	return Earned, Idle
end

-- THE PROCESSORS.
--
-- Advances each saved queue by however much it could have converted while the player was away, at half
-- speed. Bounded by what was in the machine: nothing goes in while they are gone, so this can only
-- deliver work they had already paid the inputs for.
local function AdvanceProcessors(Player, Seconds)
	local Store = GetStore()
	if not Store then
		return {}, nil
	end

	local Saved = Store.Get(Player, "ProcessingQueues", 10)
	if typeof(Saved) ~= "table" then
		return {}, nil
	end

	local Rate = tonumber(OfflineEarningsConfig.ProcessorRate) or 0.5
	local Produced, Remaining = {}, {}

	for Coords, Left in pairs(Saved) do
		local Panel = ProcessingConfig.Panels[Coords]
		local Amount = math.floor(tonumber(Left) or 0)

		if Panel and Amount > 0 then
			local PerItem = math.max(0.05, tonumber(Panel.SecondsPerItem) or 1)
			local Could = math.floor((Seconds * Rate) / PerItem)
			local Done = math.min(Could, Amount)

			if Done > 0 then
				-- InputsPerOutput is how many go in per one that comes out; a machine without it is 1:1.
				local Per = math.max(1, math.floor(tonumber(Panel.InputsPerOutput) or 1))
				local Output = math.floor(Done / Per)

				if Output > 0 and Panel.Output then
					Produced[Panel.Output] = (Produced[Panel.Output] or 0) + Output
				end

				-- Only whole outputs are taken from the queue, so a part-finished batch is left in the
				-- machine rather than swallowed.
				local Spent = Output * Per
				if Amount - Spent > 0 then
					Remaining[Coords] = Amount - Spent
				end
			else
				Remaining[Coords] = Amount
			end
		elseif Amount > 0 then
			Remaining[Coords] = Amount
		end
	end

	local List = {}
	for Name, Amount in pairs(Produced) do
		table.insert(List, { Name = Name, Amount = Amount })
	end
	table.sort(List, function(A, B)
		return A.Amount > B.Amount
	end)

	return List, Remaining
end

-- Grants what was earned, parks the panel for the client, and keeps a copy for the 2X.
local function FinishLoad(Player, Workers, Processors, Idle, Seconds, LastSeen)
	-- THE GROUP PERK, applied to the finished totals rather than to the accrual.
	--
	-- That distinction matters: doubling the RESULT doubles a four hour payout, where raising the cap
	-- would let members bank longer - and the cap is the thing that stops offline earnings rewarding
	-- people for staying away. Asked live, so leaving the group ends the perk.
	local Group = GetService("Progression", "GroupRewardService")
	local Multiplier = Group and Group.GetOfflineMultiplier(Player) or 1

	if Multiplier > 1 then
		for _, List in ipairs({ Workers, Processors }) do
			for _, Entry in ipairs(List) do
				Entry.Amount = math.floor(Entry.Amount * Multiplier)
			end
		end
	end

	if #Workers == 0 and #Processors == 0 then
		return
	end

	local Inventory = GetService("Inventory", "InventoryService")
	if not Inventory then
		warn("[OfflineEarningsService] no InventoryService - nothing granted")
		return
	end

	for _, List in ipairs({ Workers, Processors }) do
		for _, Entry in ipairs(List) do
			Inventory.GrantReward(Player, {
				Type = "Item",
				Name = Entry.Name,
				Amount = Entry.Amount,
			}, "OfflineEarnings")
		end
	end

	if ShowRemote then
		local Payload = {
			Workers = Workers,
			Processors = Processors,
			Info = {
				Seconds = Seconds,
				IdleWorkers = Idle,
				Capped = OfflineEarningsConfig.WasCapped(LastSeen),
			},
		}

		-- Parked for the client to ask for. If it already has - the plot wait above easily outlasts the
		-- client's startup - it goes straight out instead.
		if Ready[Player] then
			ShowRemote:FireClient(Player, Payload.Workers, Payload.Processors, Payload.Info)
		else
			Waiting[Player] = Payload
		end
	end

	-- Kept for the 2X, which pays exactly this again.
	Pending[Player] = { Workers = Workers, Processors = Processors }
end

function OfflineEarningsService.SaveStamp(Player)
	local Store = GetStore()
	if Store then
		pcall(Store.Set, Player, STAMP_KEY, os.time())
	end
end

-- HOW MANY SEPARATE CALENDAR DAYS THEY HAVE PLAYED (v3.9.170).
--
-- Counted here because this file already owns the last-seen stamp, so the day boundary and the stamp
-- cannot drift apart into two different ideas of when a session was.
--
-- A DAY, NOT A SESSION. Two visits in one evening is one day, which is the whole point: "Day 2" on the
-- funnel has to mean they came back on another day, or it measures nothing retention cares about.
--
-- THE SAME UTC BOUNDARY THE DAILY REWARD USED TO USE, and deliberately not SyncedTime's shifted one.
-- This is a measurement rather than a reward, so it wants a stable line every server agrees on rather
-- than one tuned to when players are awake.
local DAY_KEY = "DistinctDaysPlayed"
local LAST_DAY_KEY = "LastPlayedDay"

function OfflineEarningsService.CountDay(Player)
	local Store = GetStore()
	if not Store then
		return
	end

	local Today = math.floor(os.time() / 86400)
	local Last = tonumber(Store.Get(Player, LAST_DAY_KEY, 10)) or 0

	if Last == Today then
		return
	end

	-- Stamped BEFORE the increment, so two joins landing together cannot both pass the test above.
	Store.Set(Player, LAST_DAY_KEY, Today)
	Store.Increment(Player, DAY_KEY, 1)
end

function OfflineEarningsService.LoadPlayer(Player)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return
	end

	if OfflineEarningsConfig.Enabled == false then
		OfflineEarningsService.SaveStamp(Player)
		return
	end

	local Store = GetStore()
	if not Store then
		return
	end

	local LastSeen = tonumber(Store.Get(Player, STAMP_KEY, 10)) or 0
	local Seconds = OfflineEarningsConfig.GetElapsed(LastSeen)

	-- THE STAMP IS REWRITTEN WHATEVER HAPPENS, including when nothing is owed. Leaving an old one in
	-- place would pay the same window again on the next join.
	OfflineEarningsService.SaveStamp(Player)

	if not Seconds then
		return
	end

	-- THE PROCESSORS ARE DONE FIRST AND SYNCHRONOUSLY.
	--
	-- Their queues come from the SAVE, and ProcessingService loads those same queues from its own
	-- PlayerAdded handler moments later. Draining them and writing back has to happen before that, or
	-- the player is paid for the queue and keeps it as well. Nothing here touches the world, so it does
	-- not have to wait for anything.
	local Processors, Remaining = AdvanceProcessors(Player, Seconds)

	if Remaining then
		pcall(Store.Set, Player, "ProcessingQueues", Remaining)
	end

	-- STAMPED ONLY WHEN A PAYOUT ACTUALLY HAPPENED, which is what makes it a funnel signal rather than
	-- a join counter: this is the first thing on the ladder that proves someone left and came back.
	-- Written before the worker half, because the processors alone are enough to have earned something.
	pcall(Store.Set, Player, "OfflineEarningsClaimedAt", os.time())

	-- THE WORKERS NEED THE PLOT, which does not exist yet on PlayerAdded.
	--
	-- Their output is bounded by how many nodes of each material the player owns, counted from the plot
	-- in the world. Counting before it is built found nothing, so every worker looked like it was
	-- assigned to a material with no nodes and the payout came out empty with an idle count instead.
	task.spawn(function()
		local Land = WaitForLand(Player)
		local Workers, Idle = SimulateWorkers(Player, Seconds, Land)
		FinishLoad(Player, Workers, Processors, Idle, Seconds, LastSeen)
	end)
end

-- THE 2X, called from a receipt.
--
-- Pays a SECOND copy of what the welcome-back panel already granted, rather than recomputing anything.
-- Recomputing would be wrong twice over: the elapsed time has moved on, and the stamp has already been
-- rewritten, so a second pass would find nothing owed.
--
-- CLEARED FIRST, so a double receipt - a retry, a duplicated event - cannot pay twice.
function OfflineEarningsService.GrantDouble(Player)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false
	end

	-- A SECOND 2X PAYS AGAIN, not nothing (v3.9.476) [live error report: "bought the 2X with nothing
	-- pending" x4]. The panel stayed open after a purchase with the 2X button still on it and the old
	-- numbers, so it looked as if nothing had happened - and pressing it again charged the player and paid
	-- nothing, because Pending was already spent. The panel now confirms and drops the button (below and in
	-- OfflineEarningsController), and anything that still gets through is honoured: they paid again, so the
	-- same doubling is paid again.
	local Entry = Pending[Player] or Doubled[Player]
	if not Entry then
		-- Nothing owed at all: no payout this join. Loud, because this is a paid product and a silent no-op
		-- is a player charged for nothing.
		warn(string.format("[OfflineEarningsService] %s bought the 2X with nothing pending", Player.Name))
		return false
	end

	Pending[Player] = nil
	Doubled[Player] = Entry

	local Inventory = GetService("Inventory", "InventoryService")
	if not Inventory then
		warn("[OfflineEarningsService] no InventoryService to pay the 2X")
		return false
	end

	local Multiplier = math.max(1, (tonumber(OfflineEarningsConfig.DoubleMultiplier) or 2) - 1)

	for _, List in ipairs({ Entry.Workers, Entry.Processors }) do
		for _, Item in ipairs(List or {}) do
			Inventory.GrantReward(Player, {
				Type = "Item",
				Name = Item.Name,
				Amount = math.floor(Item.Amount * Multiplier),
			}, "OfflineEarningsDouble")
		end
	end

	-- THE PANEL IS TOLD (v3.9.476), through the same Show remote that opened it: it redraws with the doubled
	-- totals and drops the 2X button, so the purchase visibly landed.
	if ShowRemote then
		local Total = math.max(1, tonumber(OfflineEarningsConfig.DoubleMultiplier) or 2)
		local function Scaled(List)
			local Out = {}
			for _, Item in ipairs(List or {}) do
				table.insert(Out, { Name = Item.Name, Amount = math.floor(Item.Amount * Total) })
			end
			return Out
		end
		pcall(function()
			ShowRemote:FireClient(Player, Scaled(Entry.Workers), Scaled(Entry.Processors), { Doubled = true })
		end)
	end

	return true
end

function OfflineEarningsService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("OfflineEarnings")
	ShowRemote = Folder:WaitForChild("Show")
	ReadyRemote = Folder:WaitForChild("Ready")

	-- THE CLIENT ASKS. Sent once its listener is connected, which is the only moment the panel can
	-- actually be delivered. Anything already worked out for them goes straight back.
	ReadyRemote.OnServerEvent:Connect(function(Player)
		Ready[Player] = true

		local Payload = Waiting[Player]
		if Payload and ShowRemote then
			Waiting[Player] = nil
			ShowRemote:FireClient(Player, Payload.Workers, Payload.Processors, Payload.Info)
		end
	end)

	Players.PlayerRemoving:Connect(function(Player)
		OfflineEarningsService.SaveStamp(Player)
		Pending[Player] = nil
		Doubled[Player] = nil
		Waiting[Player] = nil
		Ready[Player] = nil
	end)

	-- BOUND HERE, AND THIS SERVICE MUST START BEFORE ProcessingService.
	--
	-- ProcessingService also binds PlayerAdded, and its handler LOADS the saved queues and starts them
	-- running. Handlers fire in the order they were connected, so connecting first is what lets the
	-- offline pass drain those queues and write back what is left before the machines pick them up.
	-- Started the other way round, a player would be paid for the queue AND keep it.
	--
	-- Deliberately not task.spawn: the write-back has to land before the next handler runs.
	Players.PlayerAdded:Connect(function(Player)
		-- Counted before the payout runs, so a first-ever join registers day one even though it earns
		-- nothing.
		pcall(OfflineEarningsService.CountDay, Player)

		local Ok, Err = pcall(OfflineEarningsService.LoadPlayer, Player)
		if not Ok then
			warn("[OfflineEarningsService] " .. tostring(Err))
		end
	end)

	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(OfflineEarningsService.LoadPlayer, Player)
	end

	-- STAMPED WHILE PLAYING TOO. PlayerRemoving does not fire on a crash or a hard shutdown, and a
	-- profile whose stamp is hours stale would pay a full window for time the player spent right here.
	task.spawn(function()
		while true do
			task.wait(60)
			for _, Player in ipairs(Players:GetPlayers()) do
				OfflineEarningsService.SaveStamp(Player)
			end
		end
	end)
end

return OfflineEarningsService
