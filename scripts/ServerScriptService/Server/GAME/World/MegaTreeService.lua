-- MegaTreeService.luau
-- The per-biome boss tree. The server owns the hit count and the kill.
--
-- FIXED LENGTH, ON PURPOSE. This does not go through ResourceNodeService: that path applies tool-tier
-- gates, lucky doubles and Frenzy's one-hit rule, any of which would let a levelled player skip most
-- of the fight. A Mega Tree is the same forty swings for everyone.
--
-- ONE TREE PER PLAYER. Every island is a private clone, so progress is tracked per player against
-- their own tree instance rather than globally.
--
-- Progress is SESSION state and is not saved: a tree half-chopped when you leave is whole when you
-- return. Only the KILL persists, through PlotService.MarkMegaTreeDefeated.
--
-- API:
--   MegaTreeService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MegaTreeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MegaTreeConfig"))
local BiomeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BiomeConfig"))
local MegaTreeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("World"):WaitForChild("MegaTreeUtils"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local GameFolder = script:FindFirstAncestor("GAME")
local PlotService = require(GameFolder:WaitForChild("World"):WaitForChild("PlotService"))
local ServerRoot = script:FindFirstAncestor("Server")
local GameStore = require(ServerRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))

local MegaTreeService = {}

local IsStarted = false
local StateRemote = nil
local DestroyedRemote = nil
local RespawnRemote = nil

-- Player -> { [Biome] = { Hits, LastHitClock, Dead } }
local Progress = {}

local function GetEntry(Player, Biome)
	Progress[Player] = Progress[Player] or {}
	local ForPlayer = Progress[Player]
	ForPlayer[Biome] = ForPlayer[Biome] or { Hits = 0, LastHitClock = 0, Dead = false }
	return ForPlayer[Biome]
end

-- Resolves the tree model a player is claiming to hit, from the biome name alone.
--
-- The client sends a BIOME rather than an Instance so a modified client cannot point this at some
-- other model: the path is rebuilt here from the player's own plot folder.
local function FindTree(Player, Biome)
	if type(Biome) ~= "string" or Biome == "" then
		return nil
	end

	local Plot = PlotService.GetPlotFolder(Player)
	local Land = Plot and Plot:FindFirstChild("Land")
	if not Land then
		return nil
	end

	return MegaTreeUtils.FindTree(Land, Biome)
end

-- InventoryService, resolved LAZILY.
--
-- It reaches across the GAME folder on its payout path, and this module is required by GameBootstrap
-- early - so a load-time require risks the cycle PlotService already documents.
local CachedInventoryService = nil

local function GetInventoryService()
	if CachedInventoryService == nil then
		local Module = GameFolder and GameFolder:FindFirstChild("Inventory")
		Module = Module and Module:FindFirstChild("InventoryService")
		CachedInventoryService = Module and require(Module) or false
	end

	return CachedInventoryService or nil
end

-- When each biome's tree is due back, as wall-clock stamps.
--
-- Persisted rather than held in memory, so the countdown keeps running while the player is offline
-- instead of a rejoin handing them a fresh tree for free.
local function GetRespawnTimes(Player)
	local Times = GameStore.Get(Player, MegaTreeConfig.RespawnStoreKey, 30)
	if type(Times) ~= "table" then
		Times = {}
	end
	return Times
end

function MegaTreeService.GetRespawnAt(Player, Biome)
	return tonumber(GetRespawnTimes(Player)[Biome])
end

-- Whether the tree should be standing right now.
function MegaTreeService.IsDown(Player, Biome)
	local At = MegaTreeService.GetRespawnAt(Player, Biome)
	return At ~= nil and os.time() < At
end

-- PUBLISHES THE FELLED STATE ONTO THE MODEL, because the client's copy of it does not survive
-- streaming.
--
-- Hiding a felled tree is a CLIENT job and has to stay one: it must happen on the exact frame the
-- kill flash is at full white, which is the only moment the swap cannot be seen, and only the client
-- knows when that is. But a client-side transparency change is never replicated - and this game runs
-- with StreamingEnabled.
--
-- MEASURED: hide the tree, move 6000 studs away, come back six seconds later, and it is whole again
-- with every client-side attribute gone, because the model streamed out and was re-sent fresh from
-- the server. The cutscene moves the player exactly that far, so the FIRST kill - the only one that
-- plays it - always came back to a full tree the server still refused every hit on. The same thing
-- happens to anyone who simply walks far enough away during the thirty minute stump.
--
-- An attribute written HERE is part of the instance's replicated state, so it rides back in with the
-- model and the client can re-apply the stump from it.
--
-- Idempotent, and cheap enough to re-assert on a poll: SetAttribute to a value it already holds does
-- not fire the changed signal, and the guard below means it is usually not even called.
local function StampTree(Player, Biome)
	local Tree = FindTree(Player, Biome)
	if not Tree then
		return
	end

	local Attribute = MegaTreeConfig.DownAttribute or "MegaTreeDownUntil"
	local At = MegaTreeService.GetRespawnAt(Player, Biome)
	local DownUntil = (At ~= nil and os.time() < At) and At or nil

	if Tree:GetAttribute(Attribute) ~= DownUntil then
		Tree:SetAttribute(Attribute, DownUntil)
	end
end

-- Clears a due timer and tells the client to grow the tree back.
--
-- Driven by a poll rather than a scheduled task: a thirty minute timer that only exists in memory
-- would be lost on a server restart, and the stamp has to be re-checked on join anyway.
local function CheckRespawn(Player)
	local Times = GetRespawnTimes(Player)
	local Changed = false

	for Biome, At in pairs(Times) do
		if type(At) == "number" and os.time() >= At then
			Times[Biome] = nil
			Changed = true

			-- Hits reset with the tree: a fresh trunk takes the full count again.
			local Entry = GetEntry(Player, Biome)
			Entry.Hits = 0
			Entry.Dead = false

			-- Cleared BEFORE the client is told to grow it back, or the client's own stream-in guard
			-- would read a stale "still down" and hide the tree it is in the middle of regrowing.
			StampTree(Player, Biome)

			if RespawnRemote then
				RespawnRemote:FireClient(Player, Biome)
			end
		end
	end

	if Changed then
		GameStore.Set(Player, MegaTreeConfig.RespawnStoreKey, Times)
	end
end

local function Push(Player, Biome, Hits, Total)
	if StateRemote then
		StateRemote:FireClient(Player, Biome, Hits, Total)
	end
end

function MegaTreeService.GetHits(Player, Biome)
	local ForPlayer = Progress[Player]
	local Entry = ForPlayer and ForPlayer[Biome]
	return Entry and Entry.Hits or 0
end

local function OnRequestHit(Player, Biome)
	if MegaTreeConfig.Enabled == false then
		return
	end

	local Tree = FindTree(Player, Biome)
	if not Tree then
		return
	end

	local Entry = GetEntry(Player, Biome)
	if Entry.Dead then
		return
	end

	-- Refused while the stump is still counting down. The client hides the tree, so reaching here
	-- means a stale session or a modified client.
	if MegaTreeService.IsDown(Player, Biome) then
		return
	end

	-- Rate limited server-side. Without this a client could send a hit every frame and fell the boss
	-- instantly - the same guard the lucky block needs, and for the same reason.
	local Now = os.clock()
	if Now - Entry.LastHitClock < (tonumber(MegaTreeConfig.HitDebounceSeconds) or 0.4) then
		return
	end

	-- Proximity re-checked here rather than trusted. FLAT, against the trunk, and the SAME measurement
	-- the client aims with - measuring to the model pivot would put a player touching the trunk 24
	-- studs away and reject every hit they could actually land.
	local Character = Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local Distance = MegaTreeUtils.GetFlatDistance(Tree, Root.Position)
	if not Distance or Distance > (tonumber(MegaTreeConfig.ChopRange) or 20) + 6 then
		return
	end

	Entry.LastHitClock = Now

	local Total = math.max(1, math.floor(tonumber(MegaTreeConfig.TotalHits) or 40))
	Entry.Hits = math.min(Entry.Hits + 1, Total)

	Push(Player, Biome, Entry.Hits, Total)

	if Entry.Hits < Total then
		return
	end

	-- FELLED.
	Entry.Dead = true

	-- The regrow stamp, written before the client is told, so a player who leaves during the flash
	-- still comes back to a stump with the right time left on it.
	local Times = GetRespawnTimes(Player)
	-- Per biome first (BiomeConfig.MegaTreeRespawnSeconds - the Mega Mushroom is an hour), then the
	-- global default.
	local Override = (BiomeConfig.MegaTreeRespawnSeconds or {})[Biome]
	local Seconds = math.max(1, tonumber(Override) or tonumber(MegaTreeConfig.RespawnSeconds) or 1800)
	Times[Biome] = os.time() + Seconds
	GameStore.Set(Player, MegaTreeConfig.RespawnStoreKey, Times)

	-- Recorded BEFORE the client is told, so the biome is already open by the time the player walks
	-- over to the new pads. MarkMegaTreeDefeated is idempotent and only ever adds - a regrown tree
	-- beaten a second time changes nothing.
	-- Published to the model straight away rather than waiting for the poll, so a client that streams
	-- the tree back in during the kill flash already has the truth to read.
	StampTree(Player, Biome)

	local FirstKill = PlotService.MarkMegaTreeDefeated(Player, Biome)

	-- WHETHER THIS KILL PLAYS THE CUTSCENE (v3.9.319). For the Grasslands void it is still the first kill.
	-- For a boss on the reveal scene (BiomeConfig.MegaTreeCutscenes - the Mega Mushroom) it is "has this
	-- player been SHOWN it yet", kept in BossCutscenesSeen: the scene was broken on live for every first
	-- kill until v3.9.318, and those players are already marked beaten, so first-kill alone would never
	-- show it to them. Marked here, when the kill that shows it is sent - so it plays exactly once.
	local ShowCutscene = FirstKill
	if (BiomeConfig.MegaTreeCutscenes or {})[Biome] then
		local Seen = GameStore.Get(Player, "BossCutscenesSeen", 30)
		if type(Seen) ~= "table" then
			Seen = {}
		end
		ShowCutscene = Seen[Biome] ~= true
		if ShowCutscene then
			Seen[Biome] = true
			GameStore.Set(Player, "BossCutscenesSeen", Seen)
		end
	end

	-- The seed. Paid on EVERY kill including regrown ones, which is what makes the respawn worth
	-- waiting for - unlike the biome unlock, which only lands once.
	local SeedName = (BiomeConfig.MegaTreeSeeds or {})[Biome]
	if SeedName then
		local Count = math.max(1, math.floor(tonumber(BiomeConfig.MegaTreeSeedCount) or 1))
		local Inventory = GetInventoryService()
		if Inventory then
			Inventory.GrantItem(Player, SeedName, Count, { Source = "MegaTree" })

			-- Toasted so the drop is not missed. Delayed past the flash and the seed's flight, or the
			-- text would appear behind a white screen and be gone before the seed lands.
			--
			-- NOT for a biome whose seed the client shows on the LOOT BANNER (v3.9.291,
			-- BiomeConfig.MegaTreeSeedLootBanner) - Marc: "drop the added to inventory yes". Two notices
			-- for one drop; the banner is the one that shows the item.
			--
			-- Named from the CATALOG rather than a string here, so a new biome's seed names itself.
			local ShownOnBanner = (BiomeConfig.MegaTreeSeedLootBanner or {})[Biome] ~= nil
			local Entry = ItemCatalog.Items[SeedName]
			local Display = (Entry and Entry.DisplayName) or SeedName
			local Message = string.format(BiomeConfig.SeedToastMessage or "%s added to inventory!", Display)
			if Count > 1 then
				Message = string.format("%dx %s", Count, Message)
			end

			task.delay(tonumber(MegaTreeConfig.SeedToastDelay) or 6, function()
				if Player.Parent and not ShownOnBanner then
					ToastsService:SpawnNotification(
						Message,
						tonumber(BiomeConfig.SeedToastSeconds) or 4,
						BiomeConfig.SeedToastColor,
						Player,
						BiomeConfig.SeedToastEffect
					)
				end
			end)
		end
	end

	if DestroyedRemote then
		DestroyedRemote:FireClient(Player, Biome, ShowCutscene, Times[Biome])
	end
end

function MegaTreeService.UnloadPlayer(Player)
	Progress[Player] = nil
end

-- The /reset-data path. A LEAVE and a RESET need the same forget, but only a reset has anyone left to
-- tell about it.
--
-- BOTH SIDES HOLD THE HIT COUNT, and clearing one without the other is worse than clearing neither.
-- The server refuses a hit once Entry.Dead is set; the client's MegaTreeController keeps its own Known
-- table and skips any tree already at full hits, so it will not even send one. A reset that wiped only
-- the profile left both copies saying FELLED while the rebuilt island put a whole tree back - the
-- player could walk up to it, swing forever, and nothing would happen.
--
-- Reuses Respawned rather than adding a remote: "this biome's tree is whole again" is precisely what a
-- reset means to the client, and OnRespawned already knows how to apply it.
function MegaTreeService.ResetPlayer(Player)
	MegaTreeService.UnloadPlayer(Player)

	if not RespawnRemote then
		return
	end

	-- SILENT: no regrow animation. This is bookkeeping, not a tree the player is watching come back.
	for Biome in pairs(BiomeConfig.MegaTreePlots or {}) do
		-- The island is about to be rebuilt from scratch, so this mostly matters for the window before
		-- that lands. The poll re-asserts it against whatever tree ends up there.
		StampTree(Player, Biome)
		RespawnRemote:FireClient(Player, Biome, true)
	end
end

function MegaTreeService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("MegaTree")

	StateRemote = Folder:WaitForChild("State")
	DestroyedRemote = Folder:WaitForChild("Destroyed")
	RespawnRemote = Folder:WaitForChild("Respawned")
	Folder:WaitForChild("RequestHit").OnServerEvent:Connect(OnRequestHit)

	-- Told on JOIN which trees are down and when they are due, so the client can put the stump and its
	-- countdown up without waiting for a kill it did not see.
	local function Sync(Player)
		task.spawn(function()
			local Times = GetRespawnTimes(Player)
			for Biome, At in pairs(Times) do
				if type(At) == "number" and os.time() < At and DestroyedRemote then
					-- Silent: no flash, no fireworks, no first-kill banner. It fell before they arrived.
					DestroyedRemote:FireClient(Player, Biome, false, At, true)
				end
			end
		end)
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		Sync(Player)
	end
	Players.PlayerAdded:Connect(Sync)

	-- Polled rather than scheduled: a thirty minute task held only in memory would be lost on a server
	-- restart, and the stamp has to be re-checked on join regardless.
	task.spawn(function()
		while true do
			task.wait(2)
			for _, Player in ipairs(Players:GetPlayers()) do
				pcall(CheckRespawn, Player)

				-- RE-ASSERTED, not just written once. The tree model a stamp belongs on may not exist
				-- yet when the state changes - a player joins before their island is built, or reaches
				-- the Mega Tree plot later through /expand-island - and a stamp written to a tree that
				-- was not there is simply lost. Re-asserting makes the attribute self-healing against
				-- every ordering rather than against the ones anyone thought to handle.
				for Biome in pairs(BiomeConfig.MegaTreePlots or {}) do
					pcall(StampTree, Player, Biome)
				end
			end
		end
	end)

	Players.PlayerRemoving:Connect(MegaTreeService.UnloadPlayer)
end

return MegaTreeService
