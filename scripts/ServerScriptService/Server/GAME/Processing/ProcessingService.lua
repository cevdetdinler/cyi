-- ProcessingService.luau
-- Server-authoritative resource processing. Standing on a station converts an input material into
-- its output on a fixed tick, and records first-time material discoveries.
--
-- WORLD CONTRACT (see Shared.CONFIG.World.ProcessingConfig):
--   A station is a part named VisualProcess inside a plot tile, with a Hitbox child that is the part
--   actually tested. Stations are resolved per player under workspace.GAME.Plots.<Player>, so a
--   player can only ever process against their OWN island and their OWN inventory.
--
-- REMOTES (pre-created under Communication.GAME.Processing):
--   Processed        (RemoteEvent) server->client: (InputName, OutputName, Amount) for sound/feedback
--   MaterialUnlocked (RemoteEvent) server->client: (ItemName, DisplayName) first time it is obtained
--   ProcessState       (RemoteEvent) server->OWNER:     (Coords, { Held, Remaining, Processed })
--   PublicProcessState (RemoteEvent) server->EVERYONE:  (OwnerUserId, Coords, { Remaining, Processed })
--   RequestInstant     (RemoteEvent) client->server:   (Coords) latches which machine the INSTANT
--                                                      prompt is for. Grants nothing - see GrantInstant.
--
-- THE TWO STATE REMOTES CARRY DIFFERENT THINGS ON PURPOSE. Held is the owner's own inventory count
-- and goes only to them; the queue is what the machine is visibly doing and goes to the room.
--
-- API:
--   ProcessingService.Start()
--   ProcessingService.MarkUnlocked(Player, ItemName) -> boolean (true when newly unlocked)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerRoot:WaitForChild("RIVET")
local GameFolder = script:FindFirstAncestor("GAME") or ServerRoot:WaitForChild("GAME")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local InventoryService = require(GameFolder:WaitForChild("Inventory"):WaitForChild("InventoryService"))
local ProcessingConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("ProcessingConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local InstantProcessorsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("InstantProcessorsConfig"))
local FriendBoostConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("FriendBoostConfig"))

-- Achievements go through a SHIM rather than the manager directly.
--
-- Requiring the manager at the top of a service puts it in that service's critical path, and
-- it runs code at module scope - so anything wrong in it takes this service down and the
-- bootstrap with it. The shim resolves lazily and swallows failures.
local Achievements = require(script:FindFirstAncestor("GAME"):WaitForChild("Progression"):WaitForChild("Achievements"))

-- UpgradesService, resolved LAZILY to avoid a load-time cycle through InventoryService, which this
-- module already requires at the top.
local CachedUpgradesService = nil

local function GetUpgradesService()
	if CachedUpgradesService == nil then
		local Progression = GameFolder and GameFolder:FindFirstChild("Progression")
		local Module = Progression and Progression:FindFirstChild("UpgradesService")
		CachedUpgradesService = Module and require(Module) or false
	end

	return CachedUpgradesService or nil
end

local ProcessingService = {}

local IsStarted = false
local LastTick = {} -- Player -> os.clock() of last conversion
local ProcessedRemote = nil
local RequestRemote = nil
local StateRemote = nil
local PublicStateRemote = nil
local UnlockedRemote = nil

local function GetDisplayName(ItemName)
	local Entry = ItemCatalog.Items and ItemCatalog.Items[ItemName]
	return (Entry and Entry.DisplayName) or ItemName
end

-- Records a first-time discovery. Returns true only on the transition, so callers can fire feedback
-- exactly once. Safe to call on every grant.
function ProcessingService.MarkUnlocked(Player, ItemName)
	if typeof(ItemName) ~= "string" or ItemName == "" then
		return false
	end

	local Unlocked = GameStore.Get(Player, "MaterialsUnlocked", 10)
	if typeof(Unlocked) ~= "table" then
		Unlocked = {}
	end

	if table.find(Unlocked, ItemName) then
		return false
	end

	table.insert(Unlocked, ItemName)
	GameStore.Set(Player, "MaterialsUnlocked", Unlocked)

	-- Recorded either way; only the ANNOUNCEMENT is optional. Some materials are gathered directly
	-- rather than discovered, so by the time anything marks them the player has been handling them for
	-- a long time and a "NEW MATERIAL" banner reads as a bug.
	local Excluded = ProcessingConfig.UnlockBannerExclude
	local Announce = not (Excluded and Excluded[ItemName])

	if Announce and UnlockedRemote then
		UnlockedRemote:FireClient(Player, ItemName, GetDisplayName(ItemName))
	end

	return true
end

-- Resolves the station hitbox the player is standing on, restricted to their own plot folder.
local function GetOwnedStationHitboxes(Player)
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(Player.Name)
	if not Plot then
		return nil
	end

	local Hitboxes = {}
	for _, Descendant in ipairs(Plot:GetDescendants()) do
		if Descendant.Name == ProcessingConfig.StationPartName then
			local Hitbox = Descendant:FindFirstChild(ProcessingConfig.StationHitboxName)
			if Hitbox and Hitbox:IsA("BasePart") then
				table.insert(Hitboxes, Hitbox)
			end
		end
	end

	return Hitboxes
end

local function IsInsideHitbox(Hitbox, Position)
	local Local = Hitbox.CFrame:PointToObjectSpace(Position)
	local Half = Hitbox.Size / 2
	return math.abs(Local.X) <= Half.X and math.abs(Local.Y) <= Half.Y and math.abs(Local.Z) <= Half.Z
end

-- One conversion pass. Spends the input first and only grants on success, so a failed spend can
-- never mint output.
local function RunConversion(Player)
	local Character = Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local Hitboxes = GetOwnedStationHitboxes(Player)
	if not Hitboxes or #Hitboxes == 0 then
		return
	end

	local Standing = false
	for _, Hitbox in ipairs(Hitboxes) do
		if IsInsideHitbox(Hitbox, Root.Position) then
			Standing = true
			break
		end
	end

	if not Standing then
		return
	end

	for InputName, Recipe in pairs(ProcessingConfig.Recipes) do
		local InputPer = math.max(1, math.floor(Recipe.InputPerCraft or 1))
		local Held = InventoryService.GetAmount(Player, InputName) or 0
		-- MaxPerTick 0/nil converts the whole stack in one tick. Anything above 0 caps it.
		local Crafts = math.floor(Held / InputPer)
		local Limit = math.floor(tonumber(ProcessingConfig.MaxPerTick) or 0)
		if Limit > 0 then
			Crafts = math.min(Crafts, Limit)
		end

		if Crafts > 0 then
			local Spent = InventoryService.SpendItem(Player, InputName, Crafts * InputPer, { Source = "Processing" })
			if Spent ~= false then
				local OutputAmount = Crafts * math.max(1, math.floor(Recipe.OutputPerCraft or 1))
				InventoryService.GrantItem(Player, Recipe.Output, OutputAmount, { Source = "Processing" })
				ProcessingService.MarkUnlocked(Player, Recipe.Output)

				if ProcessedRemote then
					ProcessedRemote:FireClient(Player, InputName, Recipe.Output, OutputAmount)
				end
			end
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Click processing
--
-- A press takes HALF of what the player is holding and queues it. The queue converts one item every
-- SecondsPerItem, so a big batch is a real wait rather than instant - which is what leaves room for a
-- paid instant-finish later.
--
-- The input is SPENT at press time, not as each item converts. Otherwise a player could queue a
-- thousand logs, sell them all while the queue ran, and still receive the planks.
-- ---------------------------------------------------------------------------------------------

local Queues = {} -- Player -> { [Coords] = { Remaining, Total, Output, Ratio } }
-- Bumped whenever a player's queues are cleared, so a RunQueue already sitting in its task.wait can
-- tell that the work it is about to do has been called off. Without it the loop only notices on its
-- NEXT tick, which is ten seconds at the mine.
local QueueGeneration = {} -- Player -> number

-- THE QUEUE IS A DEBT, AND A DEBT HAS TO SURVIVE A RESTART.
--
-- Pressing PROCESS spends the input IMMEDIATELY - deliberately, so a player cannot queue a thousand
-- logs, sell them all while the queue runs and still be paid the planks. The output is then owed over
-- time. Until v3.8.54 that debt lived ONLY in the Queues table above, which is session memory: a server
-- restart, a crash, or simply leaving mid-batch destroyed it, and the materials went with it. Marc hit
-- exactly this - "you lose the materials inside of your processors when I restarted the servers".
--
-- SAVED INTO THE PROFILE rather than refunded at shutdown. Refunding on the way out sounds simpler but
-- it has to win a race against the profile being saved and released, and it would need to be right in
-- three separate exits (leaving, shutdown, a data reset). The profile is the thing that survives, so
-- the debt is written there as it changes and the exits need no special handling at all.
--
-- RESUMED, NOT PAID OUT, on the next join: the batch carries on from where it stopped. Granting the
-- outstanding output at load would hand out a free instant-finish, which is the thing the queue exists
-- to leave room for selling later.
local QUEUE_KEY = "ProcessingQueues"

local function SaveQueues(Player)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") or not Player.Parent then
		return
	end

	local Saved = {}
	for Coords, Queue in pairs(Queues[Player] or {}) do
		local Remaining = math.floor(tonumber(Queue.Remaining) or 0)
		if Remaining > 0 then
			Saved[Coords] = Remaining
		end
	end

	pcall(GameStore.Set, Player, QUEUE_KEY, Saved)
end

local function GetQueue(Player, Coords)
	local ForPlayer = Queues[Player]
	return ForPlayer and ForPlayer[Coords]
end

local function PushState(Player, Coords)
	if not StateRemote then
		return
	end

	local Queue = GetQueue(Player, Coords)
	local Entry = ProcessingConfig.Panels[Coords]
	if not Entry then
		return
	end

	local Held = InventoryService.GetAmount(Player, Entry.Input) or 0
	local Remaining = Queue and Queue.Remaining or 0
	local Processed = Queue and Queue.Processed or 0

	-- nil until RunQueue has worked out this batch's real rate; the client falls back to config.
	local Seconds = Queue and tonumber(Queue.Interval) or nil

	StateRemote:FireClient(Player, Coords, {
		Held = Held,
		Remaining = Remaining,
		Processed = Processed,
		Seconds = Seconds,
	})

	-- AND THE SAME QUEUE TO EVERYONE ELSE, so a visitor sees the machine working (Marc, v3.9.24).
	--
	-- The panel on somebody else's island used to show a frozen progress bar and the authored
	-- template's numbers, so it was hidden - not because the bar was unwanted but because this client
	-- was never told anything true to put in it. This is the missing half of that.
	--
	-- HELD IS NOT IN HERE. It is the owner's backpack, nobody else's business, and nothing on a
	-- visitor's view of the panel reads it.
	--
	-- Fired on the same beat as the owner's push - once per item converted - so a visitor's bar sweeps
	-- in step with the machine rather than free-running against a guessed rate.
	if PublicStateRemote then
		PublicStateRemote:FireAllClients(Player.UserId, Coords, {
			Remaining = Remaining,
			Processed = Processed,
			Seconds = Seconds,
		})
	end
end

-- PAYS OUT EVERYTHING A MACHINE STILL OWES, IN ONE PASS. Returns the number of outputs settled.
--
-- Shared by the Instant Processors PASS (which arrives here by having a rate at or under the instant
-- threshold) and the INSTANT dev product, so the two cannot come to pay out differently.
--
-- IT TAKES NOTHING, AND THAT IS THE POINT. Pressing PROCESS spends the input immediately and queues
-- the outputs it bought, so Remaining is not work still to be paid for - it is a DEBT OF OUTPUT ITEMS
-- the player has already handed materials over for. This settles that debt early. It can never grant
-- more than the machine already owed.
--
-- ONE save and ONE push, not one per item: at the pass's 0.05s rate a per-item loop is twenty
-- datastore writes a second and twenty pushes arriving faster than the bar can animate.
-- The Overclocked Processors enchantment's tuning while equipped, else nil. Resolved lazily so this
-- module never depends on the shop services loading first.
local function GetOverclock(Player)
	local Ok, Effect = pcall(function()
		local Module = game:GetService("ServerScriptService").Server.GAME.Shop:FindFirstChild("EnchantmentService")
		return Module and require(Module).GetEffect(Player, "OverclockedProcessors")
	end)
	return Ok and Effect or nil
end

local function DrainQueue(Player, Coords)
	local Entry = ProcessingConfig.Panels[Coords]
	if not Entry then
		return 0
	end

	local Queue = GetQueue(Player, Coords)
	local Count = Queue and math.max(math.floor(tonumber(Queue.Remaining) or 0), 0) or 0

	if Count > 0 then
		Queue.Remaining -= Count
		Queue.Processed += Count

		local Produced = Count * (Entry.Ratio or 1)

		-- OVERCLOCKED PROCESSORS: the same per-item bonus roll the timed loop makes, rolled for each item
		-- here since the whole queue converts at once.
		local Overclock = GetOverclock(Player)
		local BonusChance = Overclock and (tonumber(Overclock.BonusChance) or 0) or 0
		if BonusChance > 0 then
			for _ = 1, Count do
				if math.random() < BonusChance then
					Produced += (Entry.Ratio or 1)
				end
			end
		end

		if Entry.OutputCurrency then
			-- Cash lives in the wallet, not the item inventory, and is never a discovered material.
			InventoryService.GrantCurrency(Player, Entry.Output, Produced)
		else
			-- Granted as ONE stack rather than Count separate grants: the inventory does the same
			-- arithmetic either way, and each call is a replication of its own.
			InventoryService.GrantItem(Player, Entry.Output, Produced, { Source = "Processing" })
			ProcessingService.MarkUnlocked(Player, Entry.Output)
		end

		-- One advance carrying the total, not one call per item.
		Achievements.Advance(Player, "ItemsProcessed", Produced)
	end

	if Queues[Player] then
		Queues[Player][Coords] = nil
		SaveQueues(Player)
	end
	PushState(Player, Coords)

	return Count
end

-- CATCH-UP FOR SOMEBODY WHO HAS JUST WALKED IN.
--
-- Every other public push happens when an item converts, so without this a visitor who joins mid-batch
-- watches a machine that looks idle until the next conversion lands - up to ten seconds on the mine,
-- which is long enough to read as "the bar does not work for me".
--
-- Only queues with work in them are sent: an idle machine already reads as idle, and this way a busy
-- server does not open with a burst of eleven empty pushes per player.
local function PushExistingQueuesTo(Viewer)
	if not PublicStateRemote or not Viewer.Parent then
		return
	end

	for Owner, ForOwner in pairs(Queues) do
		if Owner ~= Viewer and Owner.Parent then
			for Coords, Queue in pairs(ForOwner) do
				if (tonumber(Queue.Remaining) or 0) > 0 then
					PublicStateRemote:FireClient(Viewer, Owner.UserId, Coords, {
						Remaining = Queue.Remaining,
						Processed = Queue.Processed or 0,
						Seconds = tonumber(Queue.Interval) or nil,
					})
				end
			end
		end
	end
end

-- Runs one player's queue for one machine to completion.
-- Does this player own the Instant Processors pass?
--
-- Asked of PurchaseManager rather than cached: it waits for the ownership load, so an early call is
-- not answered "no", and a pass bought mid-session takes effect on the next queue with no bookkeeping.
--
-- Resolved lazily to keep RIVET's commerce layer off this module's load path.
local function OwnsInstantProcessors(Player)
	if InstantProcessorsConfig.Enabled == false then
		return false
	end

	local Ok, Owned = pcall(function()
		local Server = game:GetService("ServerScriptService"):FindFirstChild("Server")
		local Rivet = Server and Server:FindFirstChild("RIVET")
		local Commerce = Rivet and Rivet:FindFirstChild("Commerce")
		local Module = Commerce and Commerce:FindFirstChild("PurchaseManager")
		if not Module then
			return false
		end
		return require(Module).PlayerOwnsPass(Player, InstantProcessorsConfig.PassName) == true
	end)

	return Ok and Owned == true
end

local function RunQueue(Player, Coords)
	local Entry = ProcessingConfig.Panels[Coords]
	-- The panel's own rate where it has one, so a 10s mine and a 0.5s sawmill can coexist.
	local Interval = tonumber(Entry.SecondsPerItem) or tonumber(ProcessingConfig.SecondsPerItem) or 0.5

	-- The Processing Speed upgrade divides that, so it applies to EVERY station rather than needing a
	-- separate number per panel.
	--
	-- Read once per queue rather than per item: buying an upgrade mid-batch takes effect on the next
	-- batch, which is far less surprising than a queue that silently speeds up halfway through.
	local Upgrades = GetUpgradesService()
	if Upgrades then
		local Multiplier = tonumber(Upgrades.GetValue(Player, "ProcessingSpeed")) or 1
		if Multiplier > 1 then
			Interval = Interval / Multiplier
		end
	end

	-- RECORDED ON THE QUEUE SO THE BAR CAN BE DRAWN AT THE RIGHT SPEED (v3.9.24).
	--
	-- Every client drawing this bar - the owner's and now every watcher's - was sweeping it over the
	-- CONFIG rate, which is this number BEFORE the Processing Speed upgrade divides it. So an upgraded
	-- player's bar has always crawled while their machine ran fast, snapping to the next item before it
	-- ever filled. The upgrade is a server-side multiplier the client cannot see, so it has to be told.
	--
	-- MOVED BELOW ALL THE MULTIPLIERS. It used to sit directly under the upgrade, which meant the
	-- friend boost and the Instant Processors pass were both applied AFTER the bar had already been
	-- told the rate - so the exact crawling-bar bug this line was added to fix still happened to anyone
	-- with a friend in the server or the gamepass. Recorded last, it is right for every multiplier.

	-- THE FRIEND BOOST, for having other people in the server.
	--
	-- Divides the interval like the upgrade above, so the two stack rather than one replacing the
	-- other. Read once per queue for the same reason: a player joining mid-batch should not silently
	-- speed up a queue that is already running.
	--
	-- Resolved lazily to keep this module's load path clear.
	if FriendBoostConfig.AffectsProcessing ~= false then
		local Ok, Boost = pcall(function()
			local Server = game:GetService("ServerScriptService"):FindFirstChild("Server")
			local Game = Server and Server:FindFirstChild("GAME")
			local World = Game and Game:FindFirstChild("World")
			local Module = World and World:FindFirstChild("FriendBoostService")
			return Module and require(Module).GetMultiplier(Player) or 1
		end)

		if Ok and type(Boost) == "number" and Boost > 1 then
			Interval = Interval / Boost
		end
	end

	-- THE MAGIC PROCESSING POTION is NOT folded in here, unlike the upgrade and the friend boost.
	--
	-- Those two are read once per queue on purpose: they are permanent, so a batch that silently
	-- changed speed halfway through would be more surprising than useful. A potion is the opposite. It
	-- runs for five minutes, and a player drinking it while their sawmill is chewing through a hundred
	-- logs got nothing at all - the queue had already captured its interval and kept it. On a long
	-- enough queue the potion could expire without ever having done anything.
	--
	-- So it is applied INSIDE the loop instead, per item. See below.

	-- INSTANT PROCESSORS, the gamepass. Read here alongside the upgrade for the same reason: once per
	-- queue, so buying it mid-batch takes effect on the next batch rather than the current one
	-- silently changing speed halfway through.
	--
	-- A CEILING rather than a replacement, so a station already faster than the pass's rate keeps its
	-- own speed. Being slowed down by the thing you paid to speed things up would be absurd.
	if InstantProcessorsConfig.Enabled ~= false and OwnsInstantProcessors(Player) then
		local Instant = tonumber(InstantProcessorsConfig.SecondsPerItem) or 0.05
		if InstantProcessorsConfig.AsCeiling == false then
			Interval = Instant
		else
			Interval = math.min(Interval, Instant)
		end
	end

	-- Now that every multiplier has been applied, tell the queue the real rate so the progress bar
	-- sweeps at the speed the machine actually runs. See the note above the friend boost.
	local Timed = GetQueue(Player, Coords)
	if Timed then
		Timed.Interval = Interval
		-- HEARTBEAT. Stamped here and again after every item, so a press can tell a queue that is
		-- RUNNING from one whose runner is gone. See the note in OnRequestProcess.
		--
		-- NAMED RunnerHeartbeat, NOT LastTick, because this file already has a module-level LastTick
		-- table (Player -> clock of last conversion) and two different things under one name in one
		-- file is how the next reader gets it wrong.
		Timed.RunnerHeartbeat = os.clock()
	end

	-- Captured once. Any clear of this player's queues moves it on and retires this loop.
	local Generation = QueueGeneration[Player] or 0

	-- INSTANT MEANS ONE PASS, NOT A FAST LOOP.
	--
	-- The loop below saves the profile and pushes state to the client after EVERY item. At half a second
	-- an item that is two writes a second; at the pass's 0.05 it is twenty, and a sawmill full of logs
	-- becomes hundreds of datastore writes and hundreds of remote pushes in a few seconds. The writes
	-- get throttled, the pushes arrive faster than the bar can animate, and the result is a machine that
	-- crawls and a progress bar that jumps about - which is exactly what you saw.
	--
	-- So an instant queue is drained in a single pass instead: every item converted, ONE save, ONE push.
	local InstantThreshold = tonumber(InstantProcessorsConfig.SecondsPerItem) or 0.05
	if Interval <= InstantThreshold then
		DrainQueue(Player, Coords)
		return
	end

	while true do
		local Queue = GetQueue(Player, Coords)
		if not Queue or Queue.Remaining <= 0 then
			break
		end

		-- THE POTION, RE-READ EVERY ITEM.
		--
		-- This is what makes it work on machines that were ALREADY running when it was drunk, and what
		-- makes it stop the moment it expires rather than at the end of the batch. Divides the interval
		-- like the upgrade and the friend boost, so all three stack and a potion can never make an
		-- upgraded player's stations slower.
		local Effective = Interval
		local PotionMultiplier = tonumber(Player:GetAttribute("ProcessingSpeedMultiplier")) or 1
		if PotionMultiplier > 1 then
			Effective = Interval / PotionMultiplier
		end

		-- OVERCLOCKED PROCESSORS (enchantment), re-read every item like the potion so equipping or
		-- unequipping it mid-batch takes effect on the next item. Stacks with everything above.
		local Overclock = GetOverclock(Player)
		local OverclockSpeed = Overclock and (tonumber(Overclock.SpeedMultiplier) or 1) or 1
		if OverclockSpeed > 1 then
			Effective = Effective / OverclockSpeed
		end

		-- The bar is swept over whatever the queue says, so it has to follow the potion too - otherwise
		-- a doubled machine draws a half-speed bar that snaps at the end of each item.
		if Timed and Timed.Interval ~= Effective then
			Timed.Interval = Effective
			PushState(Player, Coords)
		end

		task.wait(Effective)

		-- Re-read: the player may have left, or the queue been cleared, during the wait. Checked HERE,
		-- after the wait and before anything is spent or granted, because that is exactly where a clear
		-- lands - and a conversion that slipped through would pay into a profile that no longer owns it.
		Queue = GetQueue(Player, Coords)
		if not Queue or not Player.Parent or (QueueGeneration[Player] or 0) ~= Generation then
			break
		end

		Queue.Remaining -= 1
		Queue.Processed += 1
		-- The heartbeat, refreshed once per converted item. A live loop can never be more than one
		-- Interval behind this; a dead one stops touching it entirely.
		Queue.RunnerHeartbeat = os.clock()

		local Yield = Entry.Ratio or 1
		-- OVERCLOCKED PROCESSORS: a chance for this item to come out twice.
		local BonusChance = Overclock and (tonumber(Overclock.BonusChance) or 0) or 0
		if BonusChance > 0 and math.random() < BonusChance then
			Yield += (Entry.Ratio or 1)
		end

		if Entry.OutputCurrency then
			-- Cash lives in the wallet, not the item inventory, so it cannot go through GrantItem -
			-- and there is nothing to "unlock", since currency is never a discovered material.
			InventoryService.GrantCurrency(Player, Entry.Output, Yield)
		else
			InventoryService.GrantItem(Player, Entry.Output, Yield, { Source = "Processing" })
			ProcessingService.MarkUnlocked(Player, Entry.Output)
		end

		-- One per OUTPUT produced, whichever machine made it.
		Achievements.Advance(Player, "ItemsProcessed", 1)

		-- Written on every conversion, so the profile is never more than one item ahead of reality. An
		-- item already granted must not still be owed on the next join.
		SaveQueues(Player)
		PushState(Player, Coords)
	end

	if Queues[Player] then
		Queues[Player][Coords] = nil
		-- Only when the player is still here and the table still exists. UnloadPlayer clears Queues on
		-- the way out, and saving from that path would write an EMPTY map over a debt that is still
		-- owed - erasing exactly what this key exists to protect.
		SaveQueues(Player)
	end
	PushState(Player, Coords)
end

local function OnRequestProcess(Player, Coords)
	local Entry = ProcessingConfig.Panels[Coords]
	if not Entry then
		return
	end

	-- THE MACHINE HAS TO BE ONE THIS PLAYER OWNS. The file header has always claimed "a player can only
	-- ever process against their OWN island", and that was true of the pad loop it was written for - but
	-- the press path that replaced it took a Coords STRING off the remote and looked it up in config,
	-- never in the world. Any coord, from anywhere, whether or not the tile had been bought.
	--
	-- OWNING THE TILE IS THE WHOLE TEST. PlotService only ever builds tiles a player owns, so the tile
	-- existing under their own Land folder IS the machine existing for them - the same reasoning the
	-- Mystery Shop's HasShop uses, and it needs no second source of truth to keep in step.
	--
	-- No distance check on purpose: a queue keeps running while the player walks away, which is the
	-- point of queuing, so requiring them to be at the machine would only refuse presses the panel's own
	-- ClickDetector has already ranged.
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(Player.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	if not Land or not Land:FindFirstChild(Coords) then
		return
	end

	local Held = InventoryService.GetAmount(Player, Entry.Input) or 0
	if Held <= 0 then
		return
	end

	local Fraction = tonumber(ProcessingConfig.ClickFraction) or 0.5
	local Minimum = math.max(1, math.floor(tonumber(ProcessingConfig.MinimumPerClick) or 1))
	-- Minimum matters at the tail: half of 1 floors to 0, and the player could never clear the last item.
	local Take = math.max(Minimum, math.floor(Held * Fraction))
	Take = math.min(Take, Held)

	-- Machines that consume several inputs per output (ten stone per brick) round DOWN to a whole
	-- output, so nothing is ever taken that cannot produce something.
	local PerOutput = math.max(1, math.floor(tonumber(Entry.InputsPerOutput) or 1))
	local Outputs = math.floor(Take / PerOutput)

	-- But never let the HALF-share be what blocks it. With ten stone per brick, half of fifteen is
	-- seven, so a player holding fifteen could press forever and nothing would happen - the machine
	-- looked broken rather than short. If they hold enough for at least one output, take exactly one.
	if Outputs < 1 and Held >= PerOutput then
		Outputs = 1
	end

	if Outputs < 1 then
		return
	end

	-- Optional per-panel ceiling on one press, on top of the half-share. The Mine uses it: at 10s a
	-- coal, half of a large stack is an hour of cart trips the player cannot cancel.
	--
	-- Written in INPUTS in config because that is how it reads to a player, applied to whole OUTPUTS
	-- here. Floored at one output so a machine whose recipe needs more input than its own cap still
	-- moves instead of refusing every press.
	local MaxInput = tonumber(Entry.MaxInputPerClick)
	if MaxInput and MaxInput >= 1 then
		Outputs = math.min(Outputs, math.max(1, math.floor(MaxInput / PerOutput)))
	end

	Take = Outputs * PerOutput

	-- Fuel caps the batch as hard as the input does: five coal cannot smelt six bars however
	-- much ore is held.
	local FuelName = Entry.FuelInput
	local FuelPer = math.max(0, math.floor(tonumber(Entry.FuelPerOutput) or 0))

	if FuelName and FuelPer > 0 then
		local FuelHeld = InventoryService.GetAmount(Player, FuelName) or 0
		local Affordable = math.floor(FuelHeld / FuelPer)
		if Affordable < 1 then
			return
		end
		if Affordable < Outputs then
			Outputs = Affordable
			Take = Outputs * PerOutput
		end
	end

	-- A SECOND FUEL (v3.9.253) for three-ingredient recipes - the Apple Cider Keg takes Apples, Acorns and
	-- Glass. Same terms as the first: caps the batch, spent after everything before it, refunds them all
	-- if it fails.
	local Fuel2Name = Entry.Fuel2Input
	local Fuel2Per = math.max(0, math.floor(tonumber(Entry.Fuel2PerOutput) or 0))

	if Fuel2Name and Fuel2Per > 0 then
		local Fuel2Held = InventoryService.GetAmount(Player, Fuel2Name) or 0
		local Affordable2 = math.floor(Fuel2Held / Fuel2Per)
		if Affordable2 < 1 then
			return
		end
		if Affordable2 < Outputs then
			Outputs = Affordable2
			Take = Outputs * PerOutput
		end
	end

	-- A THIRD FUEL (v3.9.538) for the Gold Furnace's four-ingredient recipe (Gold Ore + Acacia Planks + Coal +
	-- Copper Ore). The same terms as the other two: caps the batch, spent last, refunds everything if it fails.
	local Fuel3Name = Entry.Fuel3Input
	local Fuel3Per = math.max(0, math.floor(tonumber(Entry.Fuel3PerOutput) or 0))

	if Fuel3Name and Fuel3Per > 0 then
		local Fuel3Held = InventoryService.GetAmount(Player, Fuel3Name) or 0
		local Affordable3 = math.floor(Fuel3Held / Fuel3Per)
		if Affordable3 < 1 then
			return
		end
		if Affordable3 < Outputs then
			Outputs = Affordable3
			Take = Outputs * PerOutput
		end
	end

	if not InventoryService.SpendItem(Player, Entry.Input, Take) then
		return
	end

	-- Spent AFTER the input succeeds, and the input is refunded if this fails - otherwise a race
	-- could take the ore and leave the fuel, or vice versa.
	if FuelName and FuelPer > 0 then
		if not InventoryService.SpendItem(Player, FuelName, Outputs * FuelPer) then
			InventoryService.GrantItem(Player, Entry.Input, Take)
			return
		end
	end

	if Fuel2Name and Fuel2Per > 0 then
		if not InventoryService.SpendItem(Player, Fuel2Name, Outputs * Fuel2Per) then
			InventoryService.GrantItem(Player, Entry.Input, Take)
			if FuelName and FuelPer > 0 then
				InventoryService.GrantItem(Player, FuelName, Outputs * FuelPer)
			end
			return
		end
	end

	if Fuel3Name and Fuel3Per > 0 then
		if not InventoryService.SpendItem(Player, Fuel3Name, Outputs * Fuel3Per) then
			InventoryService.GrantItem(Player, Entry.Input, Take)
			if FuelName and FuelPer > 0 then
				InventoryService.GrantItem(Player, FuelName, Outputs * FuelPer)
			end
			if Fuel2Name and Fuel2Per > 0 then
				InventoryService.GrantItem(Player, Fuel2Name, Outputs * Fuel2Per)
			end
			return
		end
	end

	Queues[Player] = Queues[Player] or {}
	local Existing = Queues[Player][Coords]

	if Existing then
		-- Pressing again STACKS. The queue is a running total, so the displayed number climbs with
		-- each press and falls as items convert.
		Existing.Remaining += Outputs
		SaveQueues(Player)
		PushState(Player, Coords)

		-- AND IF NOTHING IS ACTUALLY DRAINING IT, START A RUNNER [players, v3.9.171: "the stonecutter
		-- randomly not working when you press processing, it totally stops working until you rejoin"].
		--
		-- THIS BRANCH USED TO ASSUME A LOOP WAS RUNNING. Finding an entry meant a press only bumped the
		-- counter and returned. That holds right up until the runner is gone while the entry is not:
		-- RunQueue is task.spawn'd with no guard around its body, so ANY error inside it - a grant, an
		-- achievement advance, anything reached per item - kills the thread and skips the teardown at
		-- the bottom that would have cleared the entry. From then on every press adds to a number
		-- nobody is reading. The machine takes the input and does nothing, for the rest of the session.
		--
		-- AND A REJOIN FIXES IT, which is exactly how it was reported: LoadPlayer restores the saved
		-- Remaining AND task.spawns a fresh RunQueue for it.
		--
		-- DETECTED BY SILENCE RATHER THAN BY A FLAG, deliberately. A boolean only clears on the paths
		-- somebody remembered to clear it on, which is the same class of assumption that caused this.
		-- A heartbeat is true by construction: a live loop stamps it every item, so it can never
		-- be more than one Interval behind, and anything that stops the thread stops the stamp - error,
		-- yield that never returns, or a cause nobody has thought of yet.
		--
		-- The threshold is generous (three intervals, and never under five seconds) because the cost of
		-- being wrong is asymmetric: too eager and a second loop shares the same Remaining - each
		-- decrement still pays exactly one output, so the batch finishes sooner and nothing is
		-- duplicated - while too slow leaves the machine dead until a rejoin.
		local Interval = tonumber(Existing.Interval)
			or tonumber((ProcessingConfig.Panels[Coords] or {}).SecondsPerItem)
			or tonumber(ProcessingConfig.SecondsPerItem)
			or 1
		local Silence = os.clock() - (tonumber(Existing.RunnerHeartbeat) or 0)

		if Silence > math.max(Interval * 3, 5) then
			warn(string.format("[ProcessingService] queue at %s had no runner for %.1fs - restarting it",
				tostring(Coords), Silence))
			task.spawn(RunQueue, Player, Coords)
		end

		return
	end

	-- Processed is kept alongside Remaining so the bar can measure progress through the batch even
	-- as the queue grows underneath it.
	-- Remaining counts OUTPUTS, so the bar and the readout mean bricks rather than stone.
	-- RunnerHeartbeat seeded so the freshly spawned runner below is never mistaken for a dead one by a
	-- press that lands before its first item converts.
	Queues[Player][Coords] = { Remaining = Outputs, Processed = 0, RunnerHeartbeat = os.clock() }

	-- Saved BEFORE the queue starts running, so the debt exists in the profile from the moment the
	-- input leaves the inventory. A restart in the gap between the two is the case this is for.
	SaveQueues(Player)
	PushState(Player, Coords)
	task.spawn(RunQueue, Player, Coords)
end

-- Restores whatever was still owed when the player was last here.
--
-- Coords that are no longer in ProcessingConfig.Panels are DROPPED rather than restored: a machine that
-- has been removed from config has no rate, no output and no panel, so a queue for it could never
-- finish and would sit in the profile forever.
function ProcessingService.LoadPlayer(Player)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return
	end

	local Saved = GameStore.Get(Player, QUEUE_KEY, 10)
	if typeof(Saved) ~= "table" then
		return
	end

	for Coords, Remaining in pairs(Saved) do
		local Amount = math.floor(tonumber(Remaining) or 0)
		if Amount > 0 and ProcessingConfig.Panels[Coords] then
			Queues[Player] = Queues[Player] or {}
			Queues[Player][Coords] = { Remaining = Amount, Processed = 0, RunnerHeartbeat = os.clock() }
			task.spawn(RunQueue, Player, Coords)
		end
	end
end

-- Clears everything this service holds for one player: their queues, their tick clocks, and the panels
-- showing them.
--
-- NOT only for leaving. A DATA RESET has to call this too. The queue is module state with a live
-- RunQueue loop behind it, and it belongs to the SESSION rather than to the saved profile - so wiping
-- the profile does not touch it, and the machine carried on converting and paid the OLD queue's output
-- into the BRAND NEW one. Measured: a reset fired with 22 logs queued ran for another 10.3 seconds and
-- left the player holding 21 Planks with every other material at zero.
function ProcessingService.UnloadPlayer(Player)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return
	end

	LastTick[Player] = nil
	Queues[Player] = nil

	-- Retires any RunQueue already mid-wait, rather than leaving it to notice on its own next tick.
	QueueGeneration[Player] = (QueueGeneration[Player] or 0) + 1

	-- Every panel is told at once, so a machine does not sit showing the count it had before the wipe
	-- until something else happens to push a state.
	for Coords in pairs(ProcessingConfig.Panels or {}) do
		PushState(Player, Coords)
	end
end

-- THE INSTANT PRODUCT, WHICH IS TWO HALVES, AND THE CLIENT IS TRUSTED WITH NEITHER. v3.9.25.
--
-- LATCHING is all a client can do. It names a machine; this checks the machine is real, that the
-- player owns the tile, and that it actually owes them something. Nothing is granted and nothing is
-- charged here, so a forged call can at most point the caller's own next receipt at their own machine.
-- GIFTING (v3.9.191, Marc: "if someone else does it on your island, it prompts it for them saying do
-- you wanna buy this x player x amount of resource"). A visitor can buy the INSTANT on somebody else's
-- machine, and the stack goes to that island's OWNER. OwnerUserId is optional: absent, or the caller's
-- own id, is the original buy-for-yourself path, unchanged.
--
-- Latched as "coords@ownerUserId" on the BUYER's profile, because the receipt belongs to the buyer and
-- that is the only profile GrantInstant can read. A bare "coords" still means "my own machine", so a
-- latch written before this change reads back exactly as it always did.
local function OnRequestInstant(Player, Coords, OwnerUserId)
	if type(Coords) ~= "string" or not ProcessingConfig.Panels[Coords] then
		return
	end

	local Owner = Player
	if OwnerUserId ~= nil and OwnerUserId ~= Player.UserId then
		if type(OwnerUserId) ~= "number" then
			return
		end
		Owner = Players:GetPlayerByUserId(OwnerUserId)
		if not Owner then
			return
		end
	end

	-- The same ownership test the press path uses, and for the reason documented there: PlotService only
	-- ever builds tiles a player owns, so the tile existing under their own Land folder IS the machine
	-- existing for them.
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	-- The OWNER's island, which for an ordinary purchase is the caller's own. For a gift this is what
	-- proves the machine is real and really theirs, rather than trusting the client's say-so.
	local Plot = Plots and Plots:FindFirstChild(Owner.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	if not Land or not Land:FindFirstChild(Coords) then
		return
	end

	-- A machine with no configured amount does not sell this at all - the Mine, today. Checked here as
	-- well as on the client, because the client's copy of that decision is only a drawing of it.
	--
	-- NOTHING ABOUT THE QUEUE IS ASKED ANY MORE. The payout is a fixed amount of the output and has
	-- nothing to do with what the machine is or is not doing.
	local Amount = InstantProcessorsConfig.GetAmount(Coords)
	if not Amount or Amount <= 0 then
		return
	end

	local Latch = (Owner == Player) and Coords or (Coords .. "@" .. tostring(Owner.UserId))
	GameStore.Set(Player, InstantProcessorsConfig.IntentStoreKey or "InstantProcessIntent", Latch)
end

-- Toasts for the gift path, resolved lazily so RIVET's UX module stays off this file's load path.
local CachedToasts = nil
local function Toast(Player, Message, Colour)
	if CachedToasts == nil then
		local Ok, Module = pcall(function()
			return require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
		end)
		CachedToasts = Ok and Module or false
	end
	if CachedToasts and Player and Player.Parent then
		pcall(function()
			CachedToasts:SpawnNotification(Message, 5, Colour or Color3.fromRGB(255, 196, 64), Player)
		end)
	end
end

-- THE GIFT TOAST'S SOUND (Marc, v3.9.195): "play the ShortNotification sound with it" - the same sound
-- Notify.Info plays for every positive toast on the client. A server-sent toast gets none, so it is
-- played here: a Sound in the player's own PlayerGui replicates to that player only, so nobody else
-- in the server hears it.
local function PlayNotificationSound(Player)
	local Gui = Player and Player.Parent and Player:FindFirstChildOfClass("PlayerGui")
	local Sfx = game:GetService("SoundService"):FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild("ShortNotification", true)
	if not (Gui and Template and Template:IsA("Sound")) then
		return
	end
	local Sound = Template:Clone()
	Sound.Parent = Gui
	Sound:Play()
	game:GetService("Debris"):AddItem(Sound, math.max(Sound.TimeLength, 2) + 1)
end

-- GRANTING is reached ONLY from ProductRewardHandler, after PurchaseManager has validated the receipt.
-- There is no remote path to it.
function ProcessingService.GrantInstant(Player)
	local Key = InstantProcessorsConfig.IntentStoreKey or "InstantProcessIntent"
	local Raw = GameStore.Get(Player, Key, 10)

	-- "coords" for the buyer's own machine, "coords@ownerUserId" for a gift - see OnRequestInstant.
	local Coords, GiftUserId = nil, nil
	if type(Raw) == "string" and Raw ~= "" then
		local C, U = string.match(Raw, "^([^@]+)@(%d+)$")
		if C then
			Coords, GiftUserId = C, tonumber(U)
		else
			Coords = Raw
		end
	end

	local Entry = type(Coords) == "string" and ProcessingConfig.Panels[Coords] or nil
	if not Entry then
		warn("[ProcessingService] INSTANT receipt with no usable intent for " .. Player.Name)
		return false
	end

	-- Re-read from config at PAYOUT time rather than trusting anything latched with the coords. The
	-- amount is the thing being sold, so it comes from the one place that defines it, and a number
	-- changed between the prompt opening and the receipt landing pays out the current one.
	local Amount = InstantProcessorsConfig.GetAmount(Coords)
	if Amount <= 0 then
		warn(string.format("[ProcessingService] INSTANT receipt for %s at %s, which sells no amount",
			Player.Name, Coords))
		return false
	end

	-- CLEARED BEFORE THE PAYOUT, NOT AFTER. A latch that outlived its own receipt would be spent again
	-- by the next purchase of anything at all, on a machine the player never chose that time.
	GameStore.Set(Player, Key, "")

	-- WHO GETS IT. The owner, for a gift - provided they are still here. If they left between the prompt
	-- and the receipt, the BUYER receives the stack instead: they paid, and a gift that lands on nobody
	-- would be Robux for nothing. An owner's profile is only writable while they are in the server.
	local Recipient = Player
	local Owner = (GiftUserId and GiftUserId ~= Player.UserId) and Players:GetPlayerByUserId(GiftUserId) or nil
	local OwnerLeft = GiftUserId ~= nil and GiftUserId ~= Player.UserId and Owner == nil
	if Owner then
		Recipient = Owner
	end

	-- A FLAT GRANT. No input is spent, no queue is touched, and nothing about what the machine is doing
	-- is consulted - see InstantProcessorsConfig.Amounts. Whatever is queued carries on converting
	-- underneath this, untouched, which is right: the player paid for a stack, not for the wait to end.
	if Entry.OutputCurrency then
		-- No machine that sells this outputs currency today (the Mine is deliberately not listed), but
		-- the branch matches the rest of the file so adding one later cannot silently pay nothing.
		InventoryService.GrantCurrency(Recipient, Entry.Output, Amount)
	else
		InventoryService.GrantItem(Recipient, Entry.Output, Amount, { Source = Owner and "InstantProcessGift" or "InstantProcess" })
		-- Bought counts as discovered: the player does now hold it, and the unlock banner is about
		-- having the material rather than about how it was obtained.
		ProcessingService.MarkUnlocked(Recipient, Entry.Output)
	end

	-- DELIBERATELY NOT ADVANCED: "ItemsProcessed". Buying a stack is not processing one, and counting
	-- it would let the achievement be bought outright rather than earned.

	-- So the panel's held figure updates without waiting for the next tick.
	PushState(Recipient, Coords)

	local What = string.format("%d %s", Amount, GetDisplayName(Entry.Output))
	if Owner then
		Toast(Owner, string.format("%s gifted you %s!", Player.DisplayName, What), Color3.fromRGB(120, 220, 120))
		PlayNotificationSound(Owner)
		Toast(Player, string.format("You gifted %s %s!", Owner.DisplayName, What), Color3.fromRGB(120, 220, 120))
		PlayNotificationSound(Player)
	elseif OwnerLeft then
		Toast(Player, string.format("They left before it went through, so the %s went to you instead", What))
	end

	return true
end

function ProcessingService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Processing")
	ProcessedRemote = Folder:WaitForChild("Processed")
	UnlockedRemote = Folder:WaitForChild("MaterialUnlocked")
	RequestRemote = Folder:WaitForChild("RequestProcess")
	StateRemote = Folder:WaitForChild("ProcessState")
	-- Optional rather than waited on: an older place file without this remote loses the visitor view
	-- and keeps everything else, instead of the whole service hanging on WaitForChild.
	PublicStateRemote = Folder:FindFirstChild("PublicProcessState")

	RequestRemote.OnServerEvent:Connect(function(Player, Coords)
		pcall(OnRequestProcess, Player, Coords)
	end)

	-- Optional, like the public state remote: an older place file loses the INSTANT frame and keeps
	-- everything else, rather than hanging the whole service on a WaitForChild.
	local InstantRemote = Folder:FindFirstChild("RequestInstant")
	if InstantRemote then
		InstantRemote.OnServerEvent:Connect(function(Player, Coords, OwnerUserId)
			pcall(OnRequestInstant, Player, Coords, OwnerUserId)
		end)
	end

	-- Same shape BeeHiveService uses: bind for future joins, then catch anyone already here, which is
	-- what makes this correct after a live script reload as well as on a fresh server.
	Players.PlayerAdded:Connect(function(Player)
		task.spawn(ProcessingService.LoadPlayer, Player)

		-- DELAYED, because a FireClient to a client whose listener has not connected yet is simply lost -
		-- there is no queue - and this fires once with no second chance. The same hole the permission
		-- pushes and PurchaseManager's ownership push both had.
		task.delay(4, PushExistingQueuesTo, Player)
	end)

	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(ProcessingService.LoadPlayer, Player)
	end

	Players.PlayerRemoving:Connect(function(Player)
		-- A queue must not outlive the player it belongs to.
		ProcessingService.UnloadPlayer(Player)
		QueueGeneration[Player] = nil
	end)

	-- The pad conversion loop is gone. Processing is driven by the panel's PROCESS button now, so
	-- standing near a sawmill no longer converts anything on its own. RunConversion is left in place
	-- rather than deleted, in case a passive processor is ever wanted alongside the clicked one.
end

return ProcessingService
