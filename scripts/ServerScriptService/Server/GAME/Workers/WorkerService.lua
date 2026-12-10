-- WorkerService.luau
-- Server-authoritative Worker Hut: hired NPC workers that walk the owner's island, harvest the
-- resource they are pointed at, CARRY the haul back to the hut, and stack it in hut storage for the
-- player to collect.
--
-- WORLD CONTRACT (see Shared.CONFIG.World.WorkerConfig)
--   Owning the WorkerConfig.HutCoords tile is the gate for hiring, and buying it also GRANTS the
--   player their first worker free (WorkerConfig.HutFreeType, once, tracked by WorkerData.HutGranted).
--   Rigs are cloned from ReplicatedStorage.Assets.GAME.Workers.<type's RigAsset> into a runtime folder
--   workspace.GAME.Plots.<Player>.Workers - NEVER into a Land tile, which is treated as static
--   authored geometry and would anchor/serialize the rig with it.
--   Each rig carries WorkerOwner / WorkerIndex / WorkerLevel / WorkerType / WorkerTarget / WorkerState
--   attributes as the client-readable channel, the same attributes-not-remotes pattern the resource
--   node system uses.
--
-- TYPES AND TARGETS (v1.7.0)
--   Every worker has a saved TYPE (which rig, which tool, which resources it may be pointed at) and a
--   saved TARGET (the one it is on right now). A worker only ever walks to nodes that yield its target
--   item - WorkerUtils.GetTargetNodes derives which those are from ResourceNodeCatalog, so "Logs"
--   means Tree and Palm without either list being written down twice.
--
-- CHOPPING AND PAYOUT (v1.8.0)
--   Workers do NOT implement chopping. They call ResourceNodeService.ChopNode, the same code path a
--   player's swing takes, so material rolls, the lucky double, the fruit-on-fell roll, the first-time
--   unlock banner, state advance and regrow all behave identically - AND SO DOES THE PAYOUT. The yield
--   lands in the player's inventory on the swing that earned it.
--
--   Workers used to pass a Sink, which redirected that yield into the worker's arms to be carried home
--   to hut storage. Deleting the hut was therefore deleting the Sink: no granting code was written to
--   replace it, because ChopNode's own default was always the player's inventory.
--
-- THE LOOP (v1.8.0)
--   walk to a node -> chop it -> walk to the next one. That is all of it. There is no carrying, no trip
--   home, no storage, no cap, and nothing for the player to come and collect.
--
-- DATA
--   Profile key "WorkerData" = { Workers = { { Type, Target, Level } }, Count, Level, HutGranted }.
--   Workers is the roster, in order, and Count is kept written as #Workers so older readers still work.
--   LEVEL IS PER WORKER; the top-level Level is derived (the highest any worker has reached).
--   Online-only: rigs exist while the player is in the server and are rebuilt from Workers on rejoin,
--   and nothing accrues offline. A pre-v1.8.0 profile can still hold a Stored table; DrainLegacyStorage
--   pays it out once on load rather than dropping materials the player had already earned.
--
-- REMOTES (pre-created under Communication.GAME.Workers):
--   HireWorker      (RemoteFunction) (TypeId?) -> { Ok = bool, Error?, Count?, Level?, Workers? }
--   UpgradeWorker   (RemoteFunction) (Index) -> { Ok = bool, Error?, Count?, Level?, Workers? }
--   SetWorkerTarget (RemoteFunction) (Index, ItemName) -> { Ok = bool, Error?, ... }
--
-- API:
--   WorkerService.Start()
--   WorkerService.Hire(Player, TypeId)             -> boolean, resultOrError
--   WorkerService.Upgrade(Player, Index)           -> boolean, resultOrError (ONE worker)
--   WorkerService.SetTarget(Player, Index, Item)   -> boolean, resultOrError
--   WorkerService.GetState(Player) -> { Workers, Count, Level, HutGranted }

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local RunService = game:GetService("RunService")
local PhysicsService = game:GetService("PhysicsService")
local CollectionService = game:GetService("CollectionService")

local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerRoot:WaitForChild("RIVET")
local GameFolder = script:FindFirstAncestor("GAME") or ServerRoot:WaitForChild("GAME")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local InventoryService = require(GameFolder:WaitForChild("Inventory"):WaitForChild("InventoryService"))
local ResourceNodeService = require(GameFolder:WaitForChild("Resources"):WaitForChild("ResourceNodeService"))
local WorkerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("WorkerConfig"))
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))
local SuperWorkersConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("SuperWorkersConfig"))
local PlotExpansionConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlotExpansionConfig"))
local FriendBoostConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("FriendBoostConfig"))
local PathAgent = require(Shared:WaitForChild("GAME"):WaitForChild("Workers"):WaitForChild("PathAgent"))

local function ResolveSharedGameFolder()
	for _ = 1, 50 do
		for _, Child in ipairs(Shared:GetChildren()) do
			if Child.Name == "GAME" and Child:FindFirstChild("Resources") then
				return Child
			end
		end
		task.wait(0.1)
	end

	return Shared:WaitForChild("GAME")
end

local SharedGame = ResolveSharedGameFolder()
local ResourceNodeUtils = require(SharedGame:WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))
local ToolAttachUtils = require(SharedGame:WaitForChild("Resources"):WaitForChild("ToolAttachUtils"))
local WorkerUtils = require(SharedGame:WaitForChild("Workers"):WaitForChild("WorkerUtils"))

local WorkerService = {}

-- Applies one appearance set to a freshly built rig. Wraps in pcall per piece so a malformed entry
-- costs that one item rather than leaving a worker half-dressed and the spawn aborted.
--
-- TypeId picks a per-type folder - Appearances.Miner.<n> - and falls back to the flat numbered sets
-- when a type has none of its own. Lumberjacks therefore keep using Appearances.<n> untouched, and a
-- new worker type gets generic looks rather than spawning bare.
local function ApplyAppearance(Model, Humanoid, Index, TypeId)
	local WorkersAssets = ReplicatedStorage:FindFirstChild("Assets")
	WorkersAssets = WorkersAssets and WorkersAssets:FindFirstChild("GAME")
	WorkersAssets = WorkersAssets and WorkersAssets:FindFirstChild("Workers")

	local Appearances = WorkersAssets and WorkersAssets:FindFirstChild("Appearances")
	if not Appearances then
		return
	end

	-- A type folder only counts if it actually holds sets, so an empty one cannot leave a worker bare.
	local Source = Appearances
	if TypeId then
		local Specific = Appearances:FindFirstChild(TypeId)
		if Specific and #Specific:GetChildren() > 0 then
			Source = Specific
		end
	end

	-- Counts only NUMBERED children. The flat folder now has the Miner subfolder alongside its five
	-- sets, and counting children blindly would make worker #6 look for a set named "6" that is really
	-- a type folder.
	local Count = 0
	for _, Child in ipairs(Source:GetChildren()) do
		if tonumber(Child.Name) then
			Count += 1
		end
	end
	if Count == 0 then
		return
	end

	-- Wraps round, so a sixth worker reuses the first look rather than spawning bare.
	local Slot = ((math.floor(tonumber(Index) or 1) - 1) % Count) + 1
	local Set = Source:FindFirstChild(tostring(Slot))
	if not Set then
		return
	end

	-- ACCESSORIES ARE CLEARED FIRST when the set brings its own.
	--
	-- The Miner base rig ships wearing a helmet and a beard, and AddAccessory only ever ADDS - so
	-- without this every miner wore two helmets and a beard that belongs to nobody's outfit. Shirts and
	-- pants never had this problem because the branch below already replaces one of each class.
	--
	-- Only when the set actually has accessories, so a set that only changes clothing does not
	-- accidentally strip a rig bare.
	local SetHasAccessory = false
	for _, Piece in ipairs(Set:GetChildren()) do
		if Piece:IsA("Accessory") then
			SetHasAccessory = true
			break
		end
	end
	if SetHasAccessory then
		for _, Existing in ipairs(Model:GetChildren()) do
			if Existing:IsA("Accessory") then
				Existing:Destroy()
			end
		end
	end

	for _, Piece in ipairs(Set:GetChildren()) do
		pcall(function()
			if Piece:IsA("Accessory") then
				-- AddAccessory rather than parenting: it welds the handle to the right attachment
				-- point, which parenting alone does not do.
				Humanoid:AddAccessory(Piece:Clone())
			elseif Piece:IsA("Decal") and Piece.Name == "Face" then
				local Head = Model:FindFirstChild("Head")
				if Head then
					-- Replace rather than stack, or two faces render on the same head.
					for _, Existing in ipairs(Head:GetChildren()) do
						if Existing:IsA("Decal") then
							Existing:Destroy()
						end
					end
					local Face = Piece:Clone()
					Face.Name = "face"
					Face.Parent = Head
				end
			else
				-- Shirt, Pants, ShirtGraphic, BodyColors: one of each, so clear any existing first.
				for _, Existing in ipairs(Model:GetChildren()) do
					if Existing.ClassName == Piece.ClassName then
						Existing:Destroy()
					end
				end
				Piece:Clone().Parent = Model
			end
		end)
	end
end


local IsStarted = false

-- Per-player runtime. Every mutable value a worker owns lives on ITS OWN record - nothing that
-- changes per worker or per player is stored at module scope. Timber 2's worker module keeps its
-- update locks and debounces in module-level tables, so they are silently shared by every player on
-- the server; that is the one part of its design deliberately not carried over.
-- Player -> { Workers = { [Index] = Record }, NodeCache, NodeCacheDirty, Connections }.
-- NO Folder FIELD, whatever an earlier version of this comment claimed - EnsureRuntime has never set
-- one, and the orphan-rig sweep in Start was written against it and silently did nothing. Resolve the
-- workers folder from the plot instead.
local Runtimes = {} -- was: { Folder, Workers = { [Index] = Record }, NodeCache, NodeCacheDirty, Connections }
local ClaimedNodes = {} -- Node -> Record (stops two workers walking to the same tree)
local NodeCooldowns = {} -- Node -> os.clock() expiry after a worker gave up on it

-- UNREACHABLE IS ESCALATED, NOT ASSUMED (v3.9.209). Node -> consecutive NoPath verdicts.
--
-- Live, from the v3.9.207 idle report: OnlyKrit0's two miners stood at the hut with all 17 Stone rocks on
-- unreachable-cooldown, then worked on the SECOND try. The route existed; the first requests were made
-- before the navmesh over a freshly built island was ready, and a single NoPath cost every rock the full
-- UnreachableCooldownSeconds (120). Now the first failure costs 10s and the second 30s; only a node that
-- keeps failing gets the full cooldown. Cleared the moment a worker reaches it (Chopping), and with the
-- island's cooldowns when a tile is bought.
local NodeUnreachableFails = setmetatable({}, { __mode = "k" })
local UNREACHABLE_ESCALATION = { 5, 15 } -- v3.9.217 (was 10, 30); the stranded reset covers the long tail

local WORKER_STATE_ATTRIBUTE = "WorkerState"

-- How close to the hut point counts as "parked" for an idle worker. This is the last survivor of
-- WorkerConfig.DepositRange, which died with the deposit trip - it is no longer a payout rule, just how
-- close is close enough to stop walking, so it lives here rather than as a tunable.
local IdleReturnStuds = 6

-- ---------------------------------------------------------------------------------------------
-- Data
-- ---------------------------------------------------------------------------------------------

local function TryGetWorkerData(Player, Timeout)
	local Data = GameStore.Get(Player, "WorkerData", Timeout)

	-- A brand new profile (or one saved before this key existed) legitimately has no table yet, so a
	-- missing value is treated as "no workers", not as an error. Only a genuinely unloaded profile
	-- should fail, and that is what a nil with a zero timeout means during a join race.
	if Data == nil and (Timeout or 0) > 0 then
		return nil, "DataNotReady"
	end

	return WorkerUtils.NormalizeWorkerData(Data)
end

local function SetWorkerData(Player, Data)
	GameStore.Set(Player, "WorkerData", WorkerUtils.NormalizeWorkerData(Data))
end

-- ---------------------------------------------------------------------------------------------
-- Plot / node lookup
-- ---------------------------------------------------------------------------------------------

local function GetPlot(Player)
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild(PlotExpansionConfig.PlotsFolderName)
	return Plots and Plots:FindFirstChild(Player.Name)
end

local function GetWorkersFolder(Plot)
	local Folder = Plot:FindFirstChild(WorkerConfig.WorkersFolderName)
	if Folder then
		return Folder
	end

	Folder = Instance.new("Folder")
	Folder.Name = WorkerConfig.WorkersFolderName
	Folder.Parent = Plot
	return Folder
end

-- ONE-TIME MIGRATION (v1.8.0). Hut storage is gone, but a profile saved before it went can still be
-- holding materials a worker deposited and the player never walked over to bank. Dropping the key would
-- destroy materials they had already earned - the exact thing the old deposit code went out of its way
-- never to do - so it is paid out into the inventory once and then cleared for good.
--
-- Reads Data.Stored from the RAW profile rather than a normalized copy, because NormalizeWorkerData no
-- longer carries the key through at all.
local function DrainLegacyStorage(Player)
	local Raw = GameStore.Get(Player, "WorkerData", 0)
	local Stored = type(Raw) == "table" and Raw.Stored or nil
	if type(Stored) ~= "table" or next(Stored) == nil then
		return
	end

	for ItemName, Amount in pairs(Stored) do
		local Value = math.floor(tonumber(Amount) or 0)
		if type(ItemName) == "string" and ItemName ~= "" and Value > 0 then
			pcall(InventoryService.GrantItem, Player, ItemName, Value, { Source = "WorkerHutClosure" })
		end
	end

	-- Written back through the normalizer, which drops Stored on its way past, so the payout cannot
	-- repeat on the next join.
	SetWorkerData(Player, Raw)
end

-- The tile a node sits on, i.e. the ancestor that is a direct child of the Land folder. Nodes can be
-- nested a few Models deep inside a tile, so this walks up rather than assuming a fixed depth.
local function GetOwningTileName(Node, LandFolder)
	local Current = Node
	while Current and Current.Parent and Current.Parent ~= LandFolder do
		Current = Current.Parent
	end
	return Current and Current.Parent == LandFolder and Current.Name or nil
end

-- Coords the player begins with, held as a set so the lookup below is not a linear scan per node.
local StartingPlotSet = nil
local function GetStartingPlotSet()
	if StartingPlotSet then
		return StartingPlotSet
	end

	StartingPlotSet = {}
	for _, Coords in ipairs(PlotExpansionConfig.StartingPlots or {}) do
		StartingPlotSet[Coords] = true
	end
	return StartingPlotSet
end

-- Bucketed BY MATERIAL rather than returned as one flat list, because a worker only cares about the
-- nodes that yield the item it is pointed at. Bucketing here means the walk to find a target is over
-- the handful of matching nodes instead of every node on the island, and it is what makes targeting a
-- filter on the SERVER rather than a label in the menu.
local function BuildNodeList(Plot)
	local Buckets = {}
	local LandFolder = Plot and Plot:FindFirstChild("Land")
	if not LandFolder then
		return Buckets
	end

	local Excluded = WorkerConfig.ExcludeStartingPlots ~= false and GetStartingPlotSet() or nil

	for _, Descendant in ipairs(LandFolder:GetDescendants()) do
		if Descendant:IsA("Model") and ResourceNodeUtils.IsLiveNodeInstance(Descendant) then
			local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Descendant)
			local Entry = NodeName and ResourceNodeCatalog.Nodes[NodeName] or nil
			local Material = Entry and Entry.Material

			if Material and ResourceNodeUtils.IsInteractive(NodeName) then
				-- The starting plot is the player's own patch. Without this a couple of workers keep
				-- its handful of trees permanently felled and the player only ever sees stumps.
				local TileName = Excluded and GetOwningTileName(Descendant, LandFolder) or nil
				if not (TileName and Excluded[TileName]) then
					local Bucket = Buckets[Material]
					if not Bucket then
						Bucket = {}
						Buckets[Material] = Bucket
					end
					table.insert(Bucket, Descendant)
				end
			end
		end
	end

	return Buckets
end

-- Cached because a full island is thousands of descendants and this would otherwise run per worker
-- per tick. Invalidated by the Land folder changing (a bought tile, a node removed), not by a timer.
local function GetNodeList(Runtime, Plot)
	if Runtime.NodeCacheDirty or not Runtime.NodeCache then
		Runtime.NodeCache = BuildNodeList(Plot)
		Runtime.NodeCacheDirty = false
	end

	return Runtime.NodeCache
end

-- CAN THIS WORKER'S OWNER BREAK THE NODE AT ALL?
--
-- A worker's swing goes through ResourceNodeService.ChopNode with Player = the island's owner, so the
-- tool gate there (ResourceNodeUtils.CanPlayerBreak - the owner's <Tool>Level attribute against the
-- node's RequiredToolLevel) applies to the worker exactly as it does to the owner. When it refuses, it
-- refuses SILENTLY as far as the worker is concerned - the state never moves, and a worker only lets go
-- of a node once the state reaches max. So a miner pointed at Sandstone (Pickaxe Level 3) by an owner
-- with a level 2 pickaxe walked to the nearest pillar and swung at it FOREVER.
--
-- Reported by a player; reproduced by gating Tree above the test account's axe: the lumberjack sat in
-- Chopping for 60s, moved 0.0 studs and damaged 0 nodes.
--
-- Nothing in worker TARGETING asked this. SetTarget only checks MaterialsUnlocked, and a material is
-- marked unlocked on ANY grant of it, not only on breaking it - so the combination is reachable.
--
-- Read LIVE every time, so upgrading the tool puts the worker straight back to work.
local function OwnerCanBreak(Record, Node)
	local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Node)
	return NodeName == nil or ResourceNodeUtils.CanPlayerBreak(Record.Player, NodeName)
end

-- Tells the owner, ONCE in a while, why a worker has nothing it is allowed to do - in words that are
-- about the worker. Rides the existing ChopBlocked remote with a third argument rather than a new
-- remote; the client treats a call without it exactly as before.
--
-- Throttled per player per material, because the idle branch that calls this runs every tick.
local TOOL_GATE_NOTICE_SECONDS = 180
local ToolGateNotified = {} -- [Player] = { [Material] = os.clock() }
local CachedItemCatalog = nil

local function NotifyToolGate(Record, Node)
	local Player = Record.Player
	local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Node)
	local Entry = NodeName and ResourceNodeCatalog.Nodes[NodeName] or nil
	if not (Player and Player.Parent and Entry and Entry.RequiredToolLevel) then
		return
	end

	local Material = Entry.Material or NodeName
	local Seen = ToolGateNotified[Player]
	if not Seen then
		Seen = {}
		ToolGateNotified[Player] = Seen
	end
	if Seen[Material] and os.clock() - Seen[Material] < TOOL_GATE_NOTICE_SECONDS then
		return
	end
	Seen[Material] = os.clock()

	local Communication = ReplicatedStorage:FindFirstChild("Communication")
	local Game = Communication and Communication:FindFirstChild("GAME")
	local Resources = Game and Game:FindFirstChild("Resources")
	local Remote = Resources and Resources:FindFirstChild("ChopBlocked")
	if not (Remote and Remote:IsA("RemoteEvent")) then
		return
	end

	if not CachedItemCatalog then
		pcall(function()
			CachedItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
		end)
	end
	local Item = CachedItemCatalog and CachedItemCatalog.Items and CachedItemCatalog.Items[Material]
	local Definition = WorkerUtils.GetType(Record.TypeId)

	Remote:FireClient(Player, Entry.RequiredTool or "Axe", Entry.RequiredToolLevel, {
		Workers = (Definition and Definition.Title) or "Workers",
		Material = (Item and Item.DisplayName) or Material,
	})
end

local function IsNodeAvailable(Node, Record)
	if not Node.Parent or not ResourceNodeUtils.IsLiveNodeInstance(Node) then
		return false
	end

	local Claim = ClaimedNodes[Node]
	if Claim and Claim ~= Record and Claim.Alive then
		return false
	end

	local Cooldown = NodeCooldowns[Node]
	if Cooldown and os.clock() < Cooldown then
		return false
	end

	-- Same rule the player's swing follows: a node that has started growing back finishes first. Kept
	-- out of the CANDIDATE set rather than discovered on arrival, or a worker would walk to a protected
	-- tree and stand there swinging at nothing until it finished.
	if Node:GetAttribute("ResourceRegrowing") == true then
		return false
	end

	-- Last, since it is the only check here that reads the OWNER rather than the node. Also what makes a
	-- worker already standing at a node it cannot break let go of it - see StepWorker's release check.
	if Record and not OwnerCanBreak(Record, Node) then
		return false
	end

	local State = tonumber(Node:GetAttribute("ResourceState")) or 0
	return State < ResourceNodeUtils.GetMaxState()
end

-- ---------------------------------------------------------------------------------------------
-- Animation
-- ---------------------------------------------------------------------------------------------

local function LoadTrack(Animator, AnimationInstance, Priority)
	if not AnimationInstance then
		return nil
	end

	local Ok, Track = pcall(function()
		return Animator:LoadAnimation(AnimationInstance)
	end)

	if not Ok or not Track then
		return nil
	end

	if Priority then
		Track.Priority = Priority
	end

	return Track
end

local function BuildTracks(Record)
	local Animator = Record.Humanoid:FindFirstChildOfClass("Animator")
	if not Animator then
		Animator = Instance.new("Animator")
		Animator.Parent = Record.Humanoid
	end

	local Animations = Record.Model:FindFirstChild("Animations")
	local Tracks = {}

	if Animations then
		Tracks.Idle = LoadTrack(Animator, Animations:FindFirstChild("Idle"), Enum.AnimationPriority.Idle)
		Tracks.Walk = LoadTrack(Animator, Animations:FindFirstChild("Walk"), Enum.AnimationPriority.Movement)

		-- The rig ships plain Animation instances, so nothing guarantees the clip's own Looped flag
		-- survived the import. A walk cycle that plays once and stops is the same visual bug as no walk
		-- animation at all, so both locomotion tracks are forced to loop.
		if Tracks.Idle then
			Tracks.Idle.Looped = true
		end
		if Tracks.Walk then
			Tracks.Walk.Looped = true
		end
	end

	-- The swing is the same clip a player holding that tool uses, so a worker's chop reads as the same
	-- action. Keyed off the worker's own type, so a pickaxe type swings a pickaxe.
	--
	-- A tool declares EITHER a single Swing or a LIST of Swings played in turn - the pickaxe arcs right,
	-- then left, so consecutive hits mirror each other instead of replaying one motion. Reading only
	-- .Swing left a miner mining in silence, because the pickaxe has no such key. Same shape as
	-- Client.GAME.Resources.ToolAnimator.GetSwingAnimationId, but the rotation index lives on the RECORD:
	-- that module keeps it at module scope, which would have every worker on the server sharing one.
	local ToolAnimations = ResourceNodeCatalog.ToolAnimations[Record.ToolName or WorkerConfig.ToolName]
	local SwingIds = {}

	if ToolAnimations then
		if type(ToolAnimations.Swings) == "table" then
			for _, Id in ipairs(ToolAnimations.Swings) do
				if type(Id) == "string" and Id ~= "" then
					table.insert(SwingIds, Id)
				end
			end
		elseif type(ToolAnimations.Swing) == "string" and ToolAnimations.Swing ~= "" then
			table.insert(SwingIds, ToolAnimations.Swing)
		end
	end

	Tracks.Swings = {}
	for Index, Id in ipairs(SwingIds) do
		local SwingAnimation = Instance.new("Animation")
		SwingAnimation.Name = "WorkerSwing" .. Index
		SwingAnimation.AnimationId = Id
		SwingAnimation.Parent = Record.Model
		table.insert(Tracks.Swings, LoadTrack(Animator, SwingAnimation, Enum.AnimationPriority.Action))
	end

	Record.SwingIndex = 0
	Record.Tracks = Tracks
end

-- Movement is measured by the rig's own HORIZONTAL SPEED, not by Humanoid.MoveDirection.
-- MoveDirection is populated for a player's character but reads 0 for an NPC walked by
-- Humanoid:MoveTo, even while it is travelling at full WalkSpeed - measured live at 0.000 with the
-- root moving 12 studs/sec. Reading it meant IsMoving was never true and every worker slid around
-- the island in its idle pose. Velocity is what is actually observable, and it stays correct for
-- anything that moves the rig later (pathfinding, knockback, a lift).
--
-- The Y component is dropped so a worker falling off a ledge does not read as walking.
local function UpdateLocomotion(Record)
	local Tracks = Record.Tracks or {}

	local Velocity = Record.Root.AssemblyLinearVelocity
	local Speed = Vector3.new(Velocity.X, 0, Velocity.Z).Magnitude
	local IsMoving = Speed > (tonumber(WorkerConfig.MoveAnimationThreshold) or 0.5)
		or Record.Humanoid.MoveDirection.Magnitude > 0.1

	if IsMoving then
		if Tracks.Idle and Tracks.Idle.IsPlaying then
			Tracks.Idle:Stop(0.15)
		end
		if Tracks.Walk then
			-- Step rate follows real speed, so an upgraded worker does not moonwalk.
			local BaseSpeed = math.max(1, tonumber(WorkerConfig.WalkAnimationBaseSpeed) or 16)
			Tracks.Walk:AdjustSpeed(math.clamp(Speed / BaseSpeed, 0.5, 2))

			if not Tracks.Walk.IsPlaying then
				Tracks.Walk:Play(0.15)
			end
		end
	else
		if Tracks.Walk and Tracks.Walk.IsPlaying then
			Tracks.Walk:Stop(0.15)
		end
		if Tracks.Idle and not Tracks.Idle.IsPlaying then
			Tracks.Idle:Play(0.15)
		end
	end
end

-- Alternates through the tool's swings, so a pickaxe arcs right then left rather than replaying one
-- motion. A single-swing tool simply has a list of one and cycles back to it.
--
-- Tracks are shared per rig, so replaying one needs an explicit rewind: :Play() on an already-playing
-- track is a no-op (the same trap ToolAnimator hit in v0.3.15).
local function PlaySwing(Record)
	local Swings = Record.Tracks and Record.Tracks.Swings
	if not Swings or #Swings == 0 then
		return
	end

	Record.SwingIndex = ((Record.SwingIndex or 0) % #Swings) + 1
	local Track = Swings[Record.SwingIndex]
	if not Track then
		return
	end

	if Track.IsPlaying then
		Track:Stop(0)
	end

	Track:Play(0.1)
end

-- ---------------------------------------------------------------------------------------------
-- Worker lifecycle
-- ---------------------------------------------------------------------------------------------

local function SetWorkerState(Record, State)
	if Record.State == State then
		return
	end

	Record.State = State
	if Record.Model.Parent then
		Record.Model:SetAttribute(WORKER_STATE_ATTRIBUTE, State)
	end
end

-- Forgetting the current route. Held on the Record like every other piece of worker state, so two
-- workers can never share a path the way Timber 2's module-scope locks shared everything.
local function ClearPath(Record)
	if Record.PathAgent then
		Record.PathAgent:Stop()
	end
	Record.PathDestination = nil
	Record.PathClock = 0
end

-- Does NOT clear the path. Releasing a target happens on EVERY tick of the returning and full branches,
-- and clearing the route there meant recomputing it 5 times a second - which is what made walking home
-- stutter. The route's lifetime belongs to the DESTINATION, so it is cleared where intent changes
-- instead: acquiring a target, starting or finishing a trip home, or being recovered from a fall.
local function ReleaseTarget(Record, CooldownSeconds)
	local Target = Record.Target
	Record.Target = nil

	if not Target then
		return
	end

	if ClaimedNodes[Target] == Record then
		ClaimedNodes[Target] = nil
	end

	if CooldownSeconds and CooldownSeconds > 0 and Target.Parent then
		NodeCooldowns[Target] = os.clock() + CooldownSeconds
	end
end

-- The rig's OWN authored billboard - Head.CountBBG. It shipped as Timber 2's carry counter reading
-- "0 / 6", and with nothing left to carry it is the worker's ID badge instead: its LEVEL, and the
-- RESOURCE it is out collecting. Both halves were already in the asset, a TextLabel and an Icon that
-- happened to be the Logs image, so this only drives what was authored.
--
-- Written SERVER-side. The rig is server-owned, so the label and the icon replicate on their own and no
-- client code exists for any of it.
-- The badge only EXISTS on the lumberjack rig; the others came from elsewhere and carry their own
-- unrelated billboards. Cloned onto any rig missing one so every worker type wears the same badge, and
-- the rig's own billboards are disabled so there is exactly one thing over its head. Runtime clone
-- only - the asset in ReplicatedStorage is never touched.
local function EnsureBadge(Head, Config)
	local BadgeName = Config.BillboardName or "CountBBG"
	local Billboard = Head:FindFirstChild(BadgeName)

	if not Billboard then
		local Assets = ReplicatedStorage:FindFirstChild("Assets")
		local GameAssets = Assets and Assets:FindFirstChild("GAME")
		local WorkersAssets = GameAssets and GameAssets:FindFirstChild("Workers")
		local SourceRig = WorkersAssets and WorkersAssets:FindFirstChild(Config.SourceRigAsset or "Worker")
		local SourceHead = SourceRig and SourceRig:FindFirstChild("Head")
		local Template = SourceHead and SourceHead:FindFirstChild(BadgeName)

		if not Template then
			return nil
		end

		Billboard = Template:Clone()
		Billboard.Parent = Head
	end

	if Config.HideOtherBillboards ~= false then
		for _, Child in ipairs(Head:GetChildren()) do
			if Child:IsA("BillboardGui") and Child ~= Billboard then
				Child.Enabled = false
			end
		end
	end

	return Billboard
end

local function UpdateOverheadBadge(Record)
	local Config = WorkerConfig.Overhead
	if not Config or Config.Enabled == false then
		return
	end

	local Head = Record.Model:FindFirstChild("Head")
	local Billboard = Head and EnsureBadge(Head, Config)
	if not Billboard then
		return
	end

	-- Searched recursively: the authored badge nests both inside a Frame.
	local Label = Billboard:FindFirstChild(Config.LabelName or "TextLabel", true)
	if Label and Label:IsA("TextLabel") then
		-- MARKED WHEN THE PASS IS ON. Read from the model attribute ApplyLevel stamps rather than asking
		-- about ownership again here: this runs on every badge refresh, and a pass lookup per refresh
		-- would be a network question asked for a piece of text.
		local Super = Record.Model:GetAttribute("SuperWorker") == true

		Label.Text = string.format(Config.Format or "Lvl. %d", Record.Level or 1)
			.. (Super and (SuperWorkersConfig.BadgeSuffix or "") or "")

		-- The authored colours are captured on first use, so turning the pass off restores exactly what
		-- Marc set rather than a guess at it.
		if Label:GetAttribute("BaseTextColor") == nil then
			Label:SetAttribute("BaseTextColor", Label.TextColor3)
		end
		Label.TextColor3 = Super and (SuperWorkersConfig.BadgeTextColor or Label.TextColor3)
			or Label:GetAttribute("BaseTextColor")

		local Stroke = Label:FindFirstChildOfClass("UIStroke")
			or Billboard:FindFirstChildOfClass("UIStroke", true)
		if Stroke then
			if Stroke:GetAttribute("BaseColor") == nil then
				Stroke:SetAttribute("BaseColor", Stroke.Color)
			end
			Stroke.Color = Super and (SuperWorkersConfig.BadgeStrokeColor or Stroke.Color)
				or Stroke:GetAttribute("BaseColor")
		end
	end

	local Icon = Billboard:FindFirstChild(Config.IconName or "Icon", true)
	if Icon and Icon:IsA("ImageLabel") then
		Icon.Image = WorkerUtils.GetTargetIcon(Record.TypeId, Record.TargetItem)
	end
end

-- Does this player own the Super Workers pass?
--
-- Asked of PurchaseManager rather than cached: it waits for the ownership load, so a worker spawned
-- during the join is not answered "no".
--
-- Resolved lazily to keep RIVET's commerce layer off this module's load path.
local function OwnsSuperWorkers(Player)
	if SuperWorkersConfig.Enabled == false then
		return false
	end

	-- NOT ASKED BEFORE THE ANSWER EXISTS.
	--
	-- PurchaseManager.PlayerOwnsPass waits on the player's PassesLoaded attribute, and ApplyLevel
	-- calls this from the middle of SpawnWorker - FIVE LINES before the locomotion connection. A
	-- worker bought from the hut before that load finished was parented, made visible, and then
	-- stopped dead: no Heartbeat, no overhead badge, no appearance, and the Miner rig's authored
	-- "OnlyTwentyCharacter's" tag left on show, because hiding it is downstream of this same call.
	-- Reported twice; one recovered after six minutes, the other only on rejoin.
	--
	-- RIVET now bounds that wait at 30s instead of forever, but thirty seconds of a just-bought
	-- worker standing still is still the bug. So the spawn does not ask until the load is done, and
	-- levels the worker again once it is - see the PassesLoaded hook in SpawnWorker.
	if Player:GetAttribute("PassesLoaded") ~= true then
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
		return require(Module).PlayerOwnsPass(Player, SuperWorkersConfig.PassName) == true
	end)

	return Ok and Owned == true
end

local function ApplyLevel(Record, Level)
	local Stats = WorkerUtils.GetLevelStats(Level)

	Record.Level = Level

	local WalkSpeed = Stats.WalkSpeed
	local ChopInterval = Stats.ChopInterval

	-- SUPER WORKERS, the gamepass.
	--
	-- Applied on top of the LEVEL rather than replacing it, so upgrading still matters after buying and
	-- the pass is worth more the more the player has invested.
	--
	-- Re-read on every ApplyLevel rather than cached on the record: that runs on spawn and on every
	-- upgrade, so a pass bought mid-session takes hold the next time either happens.
	if SuperWorkersConfig.Enabled ~= false and Record.Player and OwnsSuperWorkers(Record.Player) then
		WalkSpeed = WalkSpeed * (tonumber(SuperWorkersConfig.WalkSpeedMultiplier) or 1)
		ChopInterval = ChopInterval / math.max(tonumber(SuperWorkersConfig.ChopSpeedMultiplier) or 1, 0.01)

		-- THE FLOOR, so a level 1 worker is visibly transformed rather than merely quicker. It only ever
		-- lifts: a worker already past it keeps its own better numbers.
		WalkSpeed = math.max(WalkSpeed, tonumber(SuperWorkersConfig.MinWalkSpeed) or 0)
		ChopInterval = math.min(ChopInterval, tonumber(SuperWorkersConfig.MaxChopInterval) or math.huge)

		Record.Model:SetAttribute("SuperWorker", true)
	else
		Record.Model:SetAttribute("SuperWorker", nil)
	end

	-- THE FRIEND BOOST, for having other people in the server.
	--
	-- Applied on top of the level and the pass, so all three stack. Both halves of the cycle again,
	-- for the same reason the pass does both: a worker spends much of its time walking.
	--
	-- Read from the OWNER's attribute, so a crew speeds up and slows down with the server's headcount
	-- the next time ApplyLevel runs.
	if FriendBoostConfig.AffectsWorkers ~= false and Record.Player then
		local Ok, Boost = pcall(function()
			local Server = game:GetService("ServerScriptService"):FindFirstChild("Server")
			local Game = Server and Server:FindFirstChild("GAME")
			local World = Game and Game:FindFirstChild("World")
			local Module = World and World:FindFirstChild("FriendBoostService")
			return Module and require(Module).GetMultiplier(Record.Player) or 1
		end)

		if Ok and type(Boost) == "number" and Boost > 1 then
			WalkSpeed = WalkSpeed * Boost
			ChopInterval = ChopInterval / Boost
		end
	end

	Record.WalkSpeed = WalkSpeed
	-- Swinging faster than the node system's own debounce would just throw hits away, so the floor is
	-- taken from the node catalog rather than trusted from the level table OR from the pass.
	Record.ChopInterval = math.max(ChopInterval, tonumber(ResourceNodeCatalog.Settings.HitDebounceSeconds) or 0.4)

	if Record.Humanoid then
		Record.Humanoid.WalkSpeed = WalkSpeed
	end
	if Record.Model.Parent then
		Record.Model:SetAttribute("WorkerLevel", Level)
	end

	UpdateOverheadBadge(Record)
end

-- Repointing a live worker. The claimed node is dropped as well as the item changed, because a worker
-- told to fetch stone has no business finishing the tree it happened to be mid-swing on.
local function ApplyTargetItem(Record, TargetItem)
	if Record.TargetItem == TargetItem then
		return
	end

	-- Remembered for the idle/reset diagnostics (v3.9.218): which resource it was on before, and when.
	Record.PreviousTargetItem = Record.TargetItem
	Record.TargetChangedAt = os.clock()

	Record.TargetItem = TargetItem
	ReleaseTarget(Record, 0)
	ClearPath(Record)
	Record.StandPoint = nil
	-- The spot it waits at belongs to the resource it was on. Pointed at something else, the old patch
	-- means nothing, so it falls back to the hut until it has worked the new one somewhere.
	Record.LastWorkPoint = nil

	if Record.Model.Parent then
		Record.Model:SetAttribute("WorkerTarget", TargetItem or "")
	end

	-- The badge names the resource, so it moves with it.
	UpdateOverheadBadge(Record)
end

local function DestroyWorker(Record)
	Record.Alive = false
	ReleaseTarget(Record, 0)

	-- Before the model goes: the agent holds a Heartbeat connection and a humanoid reference, and a
	-- follower still stepping against a destroyed rig is a warning per frame for the rest of the
	-- session.
	if Record.PathAgent then
		Record.PathAgent:Destroy()
		Record.PathAgent = nil
	end

	-- Nothing to bank on the way out any more: a worker's yield reached the player on the swing that
	-- earned it, so a despawn cannot cost anything.

	if Record.LocomotionConnection then
		Record.LocomotionConnection:Disconnect()
		Record.LocomotionConnection = nil
	end

	-- The one-shot re-level hook, if ownership never arrived before the worker did.
	if Record.PassesConnection then
		Record.PassesConnection:Disconnect()
		Record.PassesConnection = nil
	end

	if Record.Model then
		Record.Model:Destroy()
	end
end

-- ---------------------------------------------------------------------------------------------
-- Collision groups
-- ---------------------------------------------------------------------------------------------

-- Rigs walking the same route between the hut and the same trees barge each other - and the player -
-- off course. CanCollide = false is not the answer: they would drop straight through the island.
-- Separate groups keep a rig solid against the WORLD while passing through other rigs and through
-- player characters. Idempotent, so it is safe to call on every spawn.
local function EnsureCollisionGroups()
	local Config = WorkerConfig.CollisionGroups
	if not Config or Config.Enabled == false then
		return
	end

	local WorkerGroup = Config.Workers or "Workers"
	local CharacterGroup = Config.PlayerCharacters or "PlayerCharacters"
	local SceneryGroup = Config.PassableScenery or "WorkerPassableScenery"

	for _, Name in ipairs({ WorkerGroup, CharacterGroup, SceneryGroup }) do
		local Registered = false
		pcall(function()
			Registered = PhysicsService:IsCollisionGroupRegistered(Name)
		end)
		if not Registered then
			pcall(function()
				PhysicsService:RegisterCollisionGroup(Name)
			end)
		end
	end

	pcall(function()
		PhysicsService:CollisionGroupSetCollidable(WorkerGroup, WorkerGroup, false)
		PhysicsService:CollisionGroupSetCollidable(WorkerGroup, CharacterGroup, false)

		-- The scenery group is passable to WORKERS and to nothing else. The three trues are set
		-- explicitly rather than left to the default-on behaviour of a fresh group: this runs against
		-- whatever collision matrix the place file was saved with, and a group left half-configured by
		-- an earlier session would otherwise turn every rock and trunk into a ghost for the player too.
		PhysicsService:CollisionGroupSetCollidable(SceneryGroup, WorkerGroup, false)
		PhysicsService:CollisionGroupSetCollidable(SceneryGroup, CharacterGroup, true)
		PhysicsService:CollisionGroupSetCollidable(SceneryGroup, SceneryGroup, true)
		PhysicsService:CollisionGroupSetCollidable(SceneryGroup, "Default", true)
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Walk-through scenery
-- ---------------------------------------------------------------------------------------------

-- Resolved once. Building these per part would mean re-walking two config lists for every one of the
-- several hundred parts a bought tile replicates in.
local PassableModelNames = nil
local PassablePartPrefixes = nil

local function GetPassableConfig()
	local Config = WorkerConfig.PassableScenery
	if not Config or Config.Enabled == false then
		return nil
	end

	if not PassableModelNames then
		PassableModelNames = {}
		for _, Name in ipairs(Config.ModelNames or {}) do
			PassableModelNames[Name] = true
		end
		PassablePartPrefixes = Config.PartNamePrefixes or {}
	end

	return Config
end

-- True for scenery a worker should walk through - rocks and trees (node or decoration), street lamps,
-- stalactites. StopAt bounds the ancestor climb so this never walks the whole DataModel looking for a tag.
local function IsPassableScenery(Part, StopAt)
	local Config = GetPassableConfig()
	if not Config then
		return false
	end

	local Prefix = Config.NodeTagPrefix or "ResourceNode_"
	local PrefixLength = #Prefix

	local Ancestor = Part
	while Ancestor and Ancestor ~= StopAt do
		if PassableModelNames[Ancestor.Name] then
			return true
		end

		for _, Tag in ipairs(CollectionService:GetTags(Ancestor)) do
			if string.sub(Tag, 1, PrefixLength) == Prefix then
				return true
			end
		end

		Ancestor = Ancestor.Parent
	end

	for _, PartPrefix in ipairs(PassablePartPrefixes) do
		if string.sub(Part.Name, 1, #PartPrefix) == PartPrefix then
			return true
		end
	end

	return false
end

local function TagPassableScenery(Object, StopAt)
	local Config = WorkerConfig.CollisionGroups
	if not Config or Config.Enabled == false then
		return
	end

	if not Object:IsA("BasePart") or not IsPassableScenery(Object, StopAt) then
		return
	end

	local SceneryGroup = Config.PassableScenery or "WorkerPassableScenery"
	pcall(function()
		Object.CollisionGroup = SceneryGroup
	end)
end

-- One pass over what is already there, plus one connection for what arrives later. A bought tile is
-- cloned in whole but its parts REPLICATE PROGRESSIVELY, and a felled node's regrow swaps models in, so
-- a one-shot pass would miss most of the island's scenery in practice.
local function WatchPassableScenery(Runtime, LandFolder)
	if not GetPassableConfig() then
		return
	end

	for _, Descendant in ipairs(LandFolder:GetDescendants()) do
		TagPassableScenery(Descendant, LandFolder)
	end

	Runtime.Connections.SceneryTag = LandFolder.DescendantAdded:Connect(function(Descendant)
		TagPassableScenery(Descendant, LandFolder)
	end)
end

local function ApplyCollisionGroup(Model, GroupName)
	if not Model or not GroupName then
		return
	end

	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			pcall(function()
				Descendant.CollisionGroup = GroupName
			end)
		end
	end
end

-- Entry is the saved { Type, Target } record. The rig, the tool and the swing clip all come from its
-- type, so adding a worker type is a WorkerConfig edit rather than a branch in here.
local function SpawnWorker(Player, Runtime, Plot, Index, Level, Entry)
	local TypeId = Entry and Entry.Type
	local Definition = WorkerUtils.GetType(TypeId) or WorkerUtils.GetDefaultType()
	if not Definition then
		warn("WorkerService: no worker type defined in WorkerConfig.Types")
		return nil
	end

	local RigName = Definition.RigAsset or WorkerConfig.WorkerAssetName
	local ToolName = Definition.ToolName or WorkerConfig.ToolName
	local TargetItem = Entry and Entry.Target
	if not WorkerUtils.IsValidTarget(Definition.Id, TargetItem) then
		TargetItem = WorkerUtils.GetDefaultTarget(Definition.Id)
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local WorkersAssets = GameAssets and GameAssets:FindFirstChild("Workers")
	local Template = WorkersAssets and WorkersAssets:FindFirstChild(RigName)

	if not Template or not Template:IsA("Model") then
		warn("WorkerService: missing rig asset Assets.GAME.Workers." .. tostring(RigName))
		return nil
	end

	local HutTile = WorkerUtils.GetHutTile(Plot)
	local SpawnCFrame = HutTile and WorkerUtils.ResolveSpawnCFrame(HutTile, Index)
	if not SpawnCFrame then
		return nil
	end

	local Model = Template:Clone()
	Model.Name = "Worker" .. tostring(Index)

	local Humanoid = Model:FindFirstChildOfClass("Humanoid")
	local Root = Model.PrimaryPart or Model:FindFirstChild("HumanoidRootPart")
	if not Humanoid or not Root then
		Model:Destroy()
		return nil
	end

	-- POSITION FIRST, then release. The unanchor used to happen before the pivot, so for a moment
	-- physics owned a rig still sitting where the asset was and it visibly dropped into place. Moving
	-- it while anchored means the first thing physics ever sees is the rig already standing where it
	-- belongs.
	Model.PrimaryPart = Root
	Model:PivotTo(SpawnCFrame)

	-- Physics rig, not scenery: the tile-anchoring pass PlotService runs over authored geometry must
	-- never apply here, which is also why the folder sits beside Land rather than inside it.
	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.Anchored = false
		end
	end

-- Locked upright.
	--
	-- These states are what put a rig on its back, and a worker has no client to drive a recovery, so
	-- once down it stays down and its job queue stalls. Disabling them is far more reliable than
	-- detecting a fallen rig and righting it afterwards.
	if WorkerConfig.PreventFalling ~= false then
		local Humanoid = Model:FindFirstChildOfClass("Humanoid")
		if Humanoid then
			for _, State in ipairs({
				Enum.HumanoidStateType.FallingDown,
				Enum.HumanoidStateType.Ragdoll,
				Enum.HumanoidStateType.PlatformStanding,
			}) do
				pcall(function()
					Humanoid:SetStateEnabled(State, false)
				end)
			end

			-- Nothing should ever launch a worker; jumping only gives physics another way to land one
			-- awkwardly.
			Humanoid.JumpPower = 0
			Humanoid.JumpHeight = 0
			pcall(function()
				Humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
			end)
		end
	end

	Model:SetAttribute("WorkerOwner", Player.Name)
	Model:SetAttribute("WorkerIndex", Index)
	Model:SetAttribute("WorkerType", Definition.Id)
	Model:SetAttribute("WorkerTarget", TargetItem or "")
	Model:SetAttribute(WORKER_STATE_ATTRIBUTE, "Idle")

	Model.Parent = GetWorkersFolder(Plot)

	-- Server-simulated, always. Left to the default the rig would be handed to whichever client is
	-- standing nearest, and its walk would then depend on that player's connection.
	pcall(function()
		Root:SetNetworkOwner(nil)
	end)

	local Record = {
		Player = Player,
		Index = Index,
		Model = Model,
		Humanoid = Humanoid,
		Root = Root,
		Alive = true,
		State = "Idle",
		TypeId = Definition.Id,
		ToolName = ToolName,
		TargetItem = TargetItem, -- the RESOURCE this worker harvests; Target below is the node it is on
		Target = nil,
		LastWorkPoint = nil, -- where it last swung; where it waits when there is nothing to work
		SwingIndex = 0, -- rotates through the tool's swings; per record, never module scope
		SpawnCFrame = SpawnCFrame,
		-- The route itself lives inside PathAgent now; only the DESTINATION and when it was chosen stay
		-- here, because those are what decide whether a rebuild is owed.
		PathAgent = nil,
		PathDestination = nil,
		PathClock = 0,
		LastChopClock = 0,
		LastMoveClock = 0,
		TargetStartClock = 0,
		ProgressClock = 0,
		ProgressPoint = nil, -- last position the stuck check saw it at; MOVEMENT, not distance to the goal
	}

	-- ============================================================================================
	-- REGISTERED AND MOVING BEFORE ANYTHING THAT CAN YIELD. Do not move these two below the
	-- configuration calls again.
	-- ============================================================================================
	--
	-- The rig is already parented and on screen by this point. Everything that follows - BuildTracks
	-- (LoadAnimation), ApplyLevel (a require), ApplyAppearance, the tool attach, PathAgent.new - can
	-- yield, and a yield used to mean the worker was never registered and never connected: a rig
	-- standing in the world that could not move and that NO watchdog could see, because every one of
	-- them iterates Runtime.Workers.
	--
	-- That is what players hit through PurchaseManager.PlayerOwnsPass (v3.9.179). Bounding that one
	-- call fixed that one cause; this fixes the SHAPE, so the next yield added here cannot do it again.
	--
	-- SAFE TO REGISTER EARLY - checked field by field, the brain already tolerates a half-built record:
	--     Record.Tracks or {}                                   (UpdateLocomotion, line 482)
	--     Record.Tracks and Record.Tracks.Swings                (line 518)
	--     Record.Level or 1                                     (badge, line 644)
	--     tonumber(Record.WalkSpeed) or Humanoid.WalkSpeed      (line 1589)
	--     tonumber(Record.ChopInterval) or Floor                (line 1678)
	--     not Record.PathAgent -> falls back to Humanoid:MoveTo (MoveAlongPath, line 1357)
	-- So a worker registered a few frames early walks with MoveTo and its authored speed, then picks
	-- up pathfinding and its real stats the moment configuration lands. It works the whole time.
	Runtime.Workers[Index] = Record

	-- Locomotion runs per FRAME, not on the think tick. Driven from the 0.2s tick, every walk began
	-- with up to a fifth of a second of the rig sliding in its idle pose before the legs caught up.
	-- This only reads a velocity and flips two tracks, so it is cheap enough to do properly.
	Record.LocomotionConnection = RunService.Heartbeat:Connect(function()
		if not Record.Alive or not Record.Model.Parent then
			if Record.LocomotionConnection then
				Record.LocomotionConnection:Disconnect()
				Record.LocomotionConnection = nil
			end
			return
		end

		UpdateLocomotion(Record)
	end)

	BuildTracks(Record)
	ApplyLevel(Record, Level) -- also writes the overhead badge, which needs TypeId and TargetItem above

	-- THE PASS BONUS, WHEN THE ANSWER WAS NOT READY IN TIME. OwnsSuperWorkers answers false rather
	-- than waiting while PassesLoaded is unset, so a worker bought during the join spawns on its base
	-- stats and is levelled again the moment ownership is known.
	--
	-- The point of it is everything BELOW this line - locomotion, appearance, the tool - which now
	-- runs on time either way. A worker briefly missing its pass bonus is a worker that works; a
	-- worker that never reaches line 1093 is the one players reported.
	if Player:GetAttribute("PassesLoaded") ~= true then
		Record.PassesConnection = Player:GetAttributeChangedSignal("PassesLoaded"):Connect(function()
			if Player:GetAttribute("PassesLoaded") ~= true then
				return
			end

			if Record.PassesConnection then
				Record.PassesConnection:Disconnect()
				Record.PassesConnection = nil
			end

			-- The worker may have been sold, or the plot unloaded, while the load was still running.
			if Record.Alive and Record.Model and Record.Model.Parent then
				ApplyLevel(Record, Record.Level or Level)
			end
		end)
	end

	-- Dressed from Assets.GAME.Workers.Appearances - the type's own folder where it has one, so a miner
	-- gets a miner's outfit rather than a lumberjack's, and the flat numbered sets otherwise.
	--
	-- Only the APPEARANCE is stored there, not five more rigs. The source models were identical to the
	-- base rig apart from clothing, accessories and face, so keeping whole copies would have duplicated
	-- ~20 parts each and left five rigs to update whenever the base one changed.
	ApplyAppearance(Model, Humanoid, Index, Definition and Definition.Id)

	-- Only when the rig does not already carry one. Minor ships a Pickaxe and FarmWorker a Watering Can
	-- as authored children; the base Worker rig ships nothing and gets its Axe from Assets.GAME.Tools.
	-- Attaching regardless would put two tools in one pair of hands.
	if not Model:FindFirstChildOfClass("Tool") then
		local ToolTemplate = ToolAttachUtils.GetToolTemplate(ToolName)
		if ToolTemplate and ToolTemplate:IsA("Model") then
			ToolAttachUtils.AttachModelTool(ToolTemplate:Clone(), Model, ToolName)
		elseif ToolTemplate and ToolTemplate:IsA("Tool") then
			ToolTemplate:Clone().Parent = Model
		end
	end

	-- AFTER the axe is welded on, so the tool's parts are grouped with the rig rather than left in the
	-- default group where they would still clip the player.
	EnsureCollisionGroups()
	ApplyCollisionGroup(Model, (WorkerConfig.CollisionGroups or {}).Workers or "Workers")

	Model.Destroying:Connect(function()
		Record.Alive = false
	end)

	-- ONE agent per rig, for its whole life. Built AFTER the tool is welded on, because equipping a
	-- Tool re-forms the assembly - the same ordering the golden farmer needs for its network ownership.
	--
	-- Falls back to a straight MoveTo if this returns nil, which is what Pathfinding.Enabled = false
	-- already means. Worse, but a worker that walks badly beats one that does not walk.
	do
		local Config = WorkerConfig.Pathfinding or {}
		Record.PathAgent = PathAgent.new(Model, {
			AgentRadius = tonumber(Config.AgentRadius) or 2,
			AgentHeight = tonumber(Config.AgentHeight) or 5,
			-- Deliberately false, and paired with JumpWhenStuck below: a jumping agent is ALLOWED to
			-- path off a ledge, which is the exact behaviour pathfinding was added to stop.
			AgentCanJump = Config.AgentCanJump == true,
			-- CORNER-ONLY. Not a style choice: every waypoint is somewhere the rig has to steer through,
			-- and at the default 4-stud spacing a route becomes a queue of near-identical points.
			WaypointSpacing = tonumber(Config.WaypointSpacing) or math.huge,
			-- Prices the PathfindingModifier labels authored in the world - see WorkerConfig.Pathfinding
			-- .Costs. Passed straight through to CreatePath; nil is fine and means "no ground is special".
			Costs = Config.Costs,
		}, {
			AdvanceStuds = tonumber(Config.WaypointReachedStuds) or 4,
			ReissueSeconds = tonumber(Config.ReissueSeconds) or 2,
			JumpWhenStuck = false,
			-- The agent's own stuck check only STOPS the route; the brain's StuckProgressStuds check is
			-- still what gives up on a node. Set looser than the brain's so the two do not race.
			StuckStuds = tonumber(Config.AgentStuckStuds) or 2,
			StuckSeconds = tonumber(Config.AgentStuckSeconds) or 3,
			Shortcut = Config.Shortcut == true,
		})
	end

	-- THE SPAWN GOT ALL THE WAY HERE. Registration moved to the top of this function, so it is no
	-- longer proof that configuration finished - this flag is. The orphan watchdog in Start reads it,
	-- and without it a spawn that yields forever halfway would be silent all over again.
	Record.SpawnComplete = true
	return Record
end

-- ---------------------------------------------------------------------------------------------
-- Worker brain
-- ---------------------------------------------------------------------------------------------

-- Only ever considers nodes yielding the worker's OWN target item. An empty bucket is a normal answer
-- (a type pointed at a resource the island has none of) and reads as "nothing to do", which parks the
-- worker at the hut rather than sending it after someone else's trees.
-- Where the OTHER workers on this same resource already are, so a target can be picked away from them.
--
-- A worker holding a claim is counted at its StandPoint - the spot it will actually stand on, decided
-- once when it claimed - rather than at wherever it currently is, because a worker halfway through a
-- walk is not where it is going to end up. One without a claim is counted where it stands, since an
-- idle rig occupies ground too.
--
-- ONLY same-TargetItem workers. A Lumberjack on Logs and one on Bamboo already work disjoint sets of
-- nodes, so pushing them apart would buy nothing and make both walk further.
local function GetOccupiedPoints(Record, Runtime)
	local Points = {}

	for _, Other in pairs(Runtime.Workers) do
		if Other ~= Record and Other.Alive and Other.TargetItem == Record.TargetItem then
			local Point = Other.Target and Other.StandPoint or nil
			if not Point and Other.Root and Other.Root.Parent then
				Point = Other.Root.Position
			end

			if Point then
				table.insert(Points, Point)
			end
		end
	end

	return Points
end

local function IsClearOfOthers(NodePosition, Occupied, Spacing)
	if not Occupied or Spacing <= 0 then
		return true
	end

	for _, Point in ipairs(Occupied) do
		if (NodePosition - Point).Magnitude < Spacing then
			return false
		end
	end

	return true
end

-- THE NODE A POINT IS INSIDE, if any.
--
-- Workers are in the WorkerPassableScenery collision group, so they physically walk THROUGH resource
-- nodes - but PathfindingService does not know that, and treats every node as solid. A rig whose body is
-- inside a node's rock therefore has no navmesh under it at all: every path it asks for comes back
-- NoPath, in every direction.
--
-- That is how a miner got stuck working the same three sandstone nodes forever on tile 0,11, whose
-- three rocks sit 3-7 studs apart around the middle of the tile. The stand spot for one of them landed
-- INSIDE the next rock; from there every other sandstone on the island was judged unreachable and
-- parked for UnreachableCooldownSeconds, leaving only the three close enough to walk straight at.
-- MEASURED on a clone of the desert: from inside that rock, NoPath; two studs out of it, Success.
--
-- Prefiltered on pivot distance so the bounding-box work only happens for nodes that are close.
local STAND_CLEARANCE = 1

local function NodeContaining(Runtime, Plot, Point, Ignore, Margin)
	Margin = Margin or STAND_CLEARANCE
	for _, Bucket in pairs(GetNodeList(Runtime, Plot)) do
		for _, Node in ipairs(Bucket) do
			if Node ~= Ignore and Node.Parent then
				local Pivot = Node:GetPivot().Position
				if Vector3.new(Pivot.X - Point.X, 0, Pivot.Z - Point.Z).Magnitude < 12 then
					local BoxCFrame, Size = Node:GetBoundingBox()
					local Local = BoxCFrame:PointToObjectSpace(Point)
					if math.abs(Local.X) < Size.X / 2 + Margin
						and math.abs(Local.Z) < Size.Z / 2 + Margin
						and math.abs(Local.Y) < Size.Y / 2 + 3 then
						return Node, BoxCFrame, Size
					end
				end
			end
		end
	end
	return nil
end

-- WHY IS THIS WORKER IDLE? (v3.9.207, Marc's option 3).
--
-- A worker that finds nothing to do stands still and says nothing - which is exactly what made the
-- "miners never leave the hut" report so hard to pin down (v3.9.206). This names the reason.
--
-- Once a worker has been idle IDLE_REPORT_SECONDS while its material EXISTS on the island, one warn goes
-- to the server console (F9 > Server) with every node of that material sorted by the check in
-- IsNodeAvailable that turned it away, plus where the worker is standing. Repeats at most every
-- IDLE_REPORT_REPEAT_SECONDS per worker. Changes no behaviour.
--
-- A worker pointed at a material the island has NONE of is not reported: that one is self-explanatory.
local IDLE_REPORT_SECONDS = 60
local IDLE_REPORT_REPEAT_SECONDS = 300

-- The extra context both warnings carry (v3.9.218): last pathfinder refusal, parking spot, target history.
local function WorkerDiagnostics(Record)
	local Now = os.clock()
	local function V(P)
		return P and string.format("(%.0f, %.0f, %.0f)", P.X, P.Y, P.Z) or "none"
	end
	local Fail = Record.LastPathFail
	local FailText = Fail
		and string.format("%s %ds ago from %s to %s", Fail.Reason, math.floor(Now - Fail.At), V(Fail.From), V(Fail.To))
		or "none"
	local TargetText = tostring(Record.TargetItem)
	if Record.PreviousTargetItem ~= nil or Record.TargetChangedAt then
		TargetText ..= string.format(" (was %s, changed %ds ago)", tostring(Record.PreviousTargetItem),
			math.floor(Now - (Record.TargetChangedAt or Now)))
	end
	return string.format(" | last path fail: %s | last work spot: %s | target: %s",
		FailText, V(Record.LastWorkPoint), TargetText)
end

local function ReportIdle(Record, Runtime, Plot)
	local Now = os.clock()
	Record.IdleSince = Record.IdleSince or Now
	if Now - Record.IdleSince < IDLE_REPORT_SECONDS then
		return
	end
	if Record.IdleReportedAt and Now - Record.IdleReportedAt < IDLE_REPORT_REPEAT_SECONDS then
		return
	end

	local Nodes = GetNodeList(Runtime, Plot)[Record.TargetItem or ""] or {}
	if #Nodes == 0 then
		return
	end
	Record.IdleReportedAt = Now

	-- Same order as IsNodeAvailable, so each node lands in the bucket of the FIRST check that refused it.
	local Gone, Claimed, Cooling, Regrowing, Gated, Mined, Available = 0, 0, 0, 0, 0, 0, 0
	local LongestCooldown = 0
	local MaxState = ResourceNodeUtils.GetMaxState()
	for _, Node in ipairs(Nodes) do
		local Claim = ClaimedNodes[Node]
		local Cooldown = NodeCooldowns[Node]
		if not Node.Parent or not ResourceNodeUtils.IsLiveNodeInstance(Node) then
			Gone += 1
		elseif Claim and Claim ~= Record and Claim.Alive then
			Claimed += 1
		elseif Cooldown and Now < Cooldown then
			Cooling += 1
			LongestCooldown = math.max(LongestCooldown, Cooldown - Now)
		elseif Node:GetAttribute("ResourceRegrowing") == true then
			Regrowing += 1
		elseif not OwnerCanBreak(Record, Node) then
			Gated += 1
		elseif (tonumber(Node:GetAttribute("ResourceState")) or 0) >= MaxState then
			Mined += 1
		else
			Available += 1
		end
	end

	local Position = Record.Root and Record.Root.Position or Vector3.zero
	warn(string.format(
		"[WorkerService] IDLE %ds: %s's %s (%s) has %d %s node(s) - available %d, claimed by another worker %d, "
			.. "unreachable-cooldown %d (up to %ds left), regrowing %d, tool too low %d, fully mined %d, gone %d "
			.. "| standing at (%.0f, %.0f, %.0f)",
		math.floor(Now - Record.IdleSince),
		Record.Player and Record.Player.Name or "?",
		tostring(Record.TypeId),
		Record.Model and Record.Model.Name or "?",
		#Nodes,
		tostring(Record.TargetItem),
		Available, Claimed, Cooling, math.ceil(LongestCooldown), Regrowing, Gated, Mined, Gone,
		Position.X, Position.Y, Position.Z
	) .. WorkerDiagnostics(Record))
end

-- STRANDED-WORKER RESET (v3.9.216, Marc: "if they can't find the node we can just reset them").
--
-- Live: three Miners idled for 15+ minutes at (-1090, 12, -307) - the TOP terrace - with all 27 Stone
-- rocks unreachable, retry after retry. An idle worker waits at its LastWorkPoint; they were already
-- standing on it, so nothing ever moved them, and the per-rock cooldown can't help: every retry is
-- asked from the same spot. The same terrain paths fine from the hut and from other points on that
-- terrace (measured, all six slots) - the spot is the problem, not the island.
--
-- So once a worker has stood idle STRANDED_RESET_SECONDS with every rock of its material either
-- refused by the pathfinder or legitimately busy (claimed / regrowing / fully mined / tool-gated) and
-- at least one refused, it goes back to its own spawn slot at the hut: route dropped, LastWorkPoint
-- forgotten (or it walks straight back), and this island's refused marks cleared so it retries at
-- once. At most once per STRANDED_RESET_COOLDOWN per worker. A rock only parked by a mid-route stuck
-- check (plain 10s cooldown, no refusal) blocks the reset - that is a worker that WAS moving.
-- The idle clock also restarts whenever a route is found (MoveAlongPath), so a walking worker is never
-- reset.
local STRANDED_RESET_SECONDS = 15 -- v3.9.217 (was 20); still leaves room for the 5s first retry
local STRANDED_RESET_COOLDOWN = 60 -- v3.9.217 (was 180)

local function MaybeResetStranded(Record, Runtime, Plot)
	local Now = os.clock()
	if not Record.IdleSince or Now - Record.IdleSince < STRANDED_RESET_SECONDS then
		return
	end
	if Record.LastStrandedReset and Now - Record.LastStrandedReset < STRANDED_RESET_COOLDOWN then
		return
	end

	local Nodes = GetNodeList(Runtime, Plot)[Record.TargetItem or ""] or {}
	local MaxState = ResourceNodeUtils.GetMaxState()
	local Refused = 0
	for _, Node in ipairs(Nodes) do
		if Node.Parent and ResourceNodeUtils.IsLiveNodeInstance(Node) then
			local Claim = ClaimedNodes[Node]
			local Busy = (Claim and Claim ~= Record and Claim.Alive)
				or Node:GetAttribute("ResourceRegrowing") == true
				or not OwnerCanBreak(Record, Node)
				or (tonumber(Node:GetAttribute("ResourceState")) or 0) >= MaxState
			-- REFUSED = the pathfinder turned it down and nobody has reached it since (the count clears on
			-- Chopping). NOT "cooldown still running": with 5s/15s waits some cooldown has always just
			-- expired, so requiring every one to be live meant the reset almost never fired (v3.9.218).
			if (NodeUnreachableFails[Node] or 0) > 0 then
				Refused += 1
			elseif not Busy then
				-- Available, or parked for a reason other than the pathfinder refusing it: not stranded.
				return
			end
		end
	end
	if Refused == 0 then
		return
	end

	Record.LastStrandedReset = Now
	Record.IdleSince = Now
	local From = Record.Root and Record.Root.Position or Vector3.zero
	-- Captured before the reset clears LastWorkPoint, so the warning reports where it WAS parked.
	local Details = WorkerDiagnostics(Record)

	if Record.PathAgent then
		Record.PathAgent:Stop()
	end
	ClearPath(Record)
	ReleaseTarget(Record, 0)
	Record.LastWorkPoint = nil
	Record.EscapeAttempts = 0
	Record.Root.AssemblyLinearVelocity = Vector3.zero
	Record.Model:PivotTo(CFrame.new(Record.SpawnCFrame.Position + Vector3.new(0, 3, 0)))

	-- This island's refused marks go, so the retry from the hut happens now, not after the cooldowns.
	for Node in pairs(NodeUnreachableFails) do
		if not Node.Parent or Node:IsDescendantOf(Plot) then
			NodeUnreachableFails[Node] = nil
			NodeCooldowns[Node] = nil
		end
	end

	warn(string.format("[WorkerService] RESET %s's %s (%s) to the hut: idle %ds at (%.0f, %.0f, %.0f) with %d %s node(s) refused by the pathfinder",
		Record.Player and Record.Player.Name or "?", tostring(Record.TypeId), Record.Model and Record.Model.Name or "?",
		STRANDED_RESET_SECONDS, From.X, From.Y, From.Z, Refused, tostring(Record.TargetItem)) .. Details)
end

local function AcquireTarget(Record, Runtime, Plot)
	local Nodes = GetNodeList(Runtime, Plot)[Record.TargetItem or ""] or {}
	local Origin = Record.Root.Position
	local SpawnPosition = Record.SpawnCFrame.Position

	-- Full spacing, then half, then none. The same ladder ResolveSpawnCFrame walks at the hut, for the
	-- same reason: a crowded spot should give up SPACING before it gives up the goal. The final 0 tier
	-- is the pre-2.5.1 rule exactly, so separation can never be what leaves a worker with nothing to
	-- walk to - it only decides WHICH free node is taken when there is a choice.
	local Separation = (WorkerConfig.WorkerSeparationEnabled ~= false)
		and math.max(0, tonumber(WorkerConfig.WorkerSeparationStuds) or 0)
		or 0

	-- Skipped entirely for a lone worker, which is the common case and has nothing to separate from.
	local Occupied = (Separation > 0) and GetOccupiedPoints(Record, Runtime) or nil
	local Tiers = (Occupied and #Occupied > 0) and { Separation, Separation * 0.5, 0 } or { 0 }

	local Best, BestDistance = nil, math.huge

	for _, Spacing in ipairs(Tiers) do
		for _, Node in ipairs(Nodes) do
			if IsNodeAvailable(Node, Record) then
				local NodePosition = ResourceNodeUtils.GetNodePivot(Node).Position
				if WorkerUtils.IsWithinWorkRadius(SpawnPosition, NodePosition) then
					local Distance = (NodePosition - Origin).Magnitude
					if Distance < BestDistance and IsClearOfOthers(NodePosition, Occupied, Spacing) then
						Best, BestDistance = Node, Distance
					end
				end
			end
		end

		-- Nearest node that cleared THIS tier wins; the looser tiers are only reached when the tier
		-- above them matched nothing at all.
		if Best then
			break
		end
	end

	if not Best then
		-- NOTHING READY, OR NOTHING ALLOWED? Only the second is worth telling anyone about, and only when
		-- it is the WHOLE story: if a single node of this material is breakable, the worker is simply
		-- waiting on regrowth and there is nothing to say.
		local Gated = nil
		for _, Node in ipairs(Nodes) do
			if Node.Parent then
				if OwnerCanBreak(Record, Node) then
					return false
				end
				Gated = Gated or Node
			end
		end
		return false, Gated
	end

	ClaimedNodes[Best] = Record
	Record.Target = Best
	Record.TargetStartClock = os.clock()
	-- Sized from the first route walked toward this node - see ExtendTargetDeadline.
	Record.TargetDeadline = nil
	Record.ProgressClock = os.clock()
	Record.ProgressPoint = Origin
	Record.LastMoveClock = 0
	ClearPath(Record)

	-- The approach point is decided ONCE, here, and then held. Recomputing it per tick from the worker's
	-- live position made it orbit the trunk as the worker closed in, so the destination never stopped
	-- drifting and the path was rebuilt over and over on the way to every single tree.
	local NodePosition = ResourceNodeUtils.GetNodePivot(Best).Position
	local ChopRange = ResourceNodeUtils.GetChopRange(ResourceNodeUtils.GetNodeNameFromInstance(Best))
	local Approach = Vector3.new(Origin.X - NodePosition.X, 0, Origin.Z - NodePosition.Z)
	if Approach.Magnitude < 0.001 then
		Approach = Vector3.new(1, 0, 0)
	end

	-- Stop SHORT of the trunk instead of walking into it, or the humanoid grinds against the tree's
	-- collision for the whole chop.
	--
	-- AND NOT INSIDE A NEIGHBOURING NODE. The straight-line approach used to be taken as it came, so where
	-- nodes grow close together it could land in the next rock over - see NodeContaining. Swung round the
	-- node 30 degrees at a time, nearest angle first, until a clear spot turns up; if none does, the
	-- original stands and the escape in StepWorker is the safety net.
	local StandDistance = math.min(WorkerConfig.ChopStandOffset, ChopRange - 1)
	local BaseDirection = Approach.Unit
	local Chosen = NodePosition + BaseDirection * StandDistance
	local BodyLift = Vector3.new(0, 3, 0) -- the rig's root, not its feet
	if NodeContaining(Runtime, Plot, Chosen + BodyLift, Best) then
		for Step = 1, 11 do
			local Degrees = 30 * math.ceil(Step / 2) * ((Step % 2 == 1) and 1 or -1)
			local Direction = CFrame.fromAxisAngle(Vector3.yAxis, math.rad(Degrees)):VectorToWorldSpace(BaseDirection)
			local Candidate = NodePosition + Direction * StandDistance
			if not NodeContaining(Runtime, Plot, Candidate + BodyLift, Best) then
				Chosen = Candidate
				break
			end
		end
	end
	Record.StandPoint = Chosen

	return true
end

-- ---------------------------------------------------------------------------------------------
-- Movement
-- ---------------------------------------------------------------------------------------------

-- Builds a route. False means PathfindingService could find NO way there, which is the answer that
-- matters: the old code had no way to distinguish "far away" from "across a hole in the island", so it
-- walked at both the same way and fell into the second.
-- Walks toward Destination, building a route first if one is owed. Returns FALSE when the destination
-- is unreachable, which every caller treats as "this is not a place I can go" rather than setting off
-- toward it anyway.
--
-- THE ROUTE AND THE FOLLOWING BOTH BELONG TO PathAgent now; what stays here is the decision of WHEN a
-- new route is owed, which is not something the agent can know. A worker's destination drifts (a hut
-- point that moves when a tile is bought, a re-picked stand point) and ComputeAsync yields, so asking
-- for a fresh route every tick with a full crew would be dozens of computations a second. The drift
-- and RecomputeSeconds gates below are what stop that, and they are the reason this is not simply a
-- call to GoTo.
-- THE GIVE-UP TIMER FITS THE WALK (v3.9.275). A flat TargetTimeoutSeconds is a range limit in disguise
-- (timeout x walk speed), and at level 1's 6 studs/s it no longer reached Autumn Heights: the worker
-- abandoned a reachable rock at 30s, went Idle and started again. Each route started toward the claimed
-- node now sets the deadline to its own walking time with slack - only ever pushed LATER, never past
-- TargetTimeoutMaxSeconds from the claim, so a route that keeps being recomputed cannot run for ever.
-- Live WalkSpeed, so a Megaphone boost or a level-up is reflected on the next route.
-- Only for a node claim: WalkHome uses MoveAlongPath too and has no target to time out.
local function ExtendTargetDeadline(Record, Now)
	if not Record.Target or not Record.PathAgent then
		return
	end

	local Remaining = Record.PathAgent:GetRemainingStuds()
	local Speed = Record.Humanoid and Record.Humanoid.WalkSpeed or 0
	if not Remaining or Speed <= 0 then
		return
	end

	local Start = Record.TargetStartClock or Now
	local Minimum = Start + WorkerConfig.TargetTimeoutSeconds
	local Maximum = Start + (tonumber(WorkerConfig.TargetTimeoutMaxSeconds) or WorkerConfig.TargetTimeoutSeconds)
	local Wanted = Now + (Remaining / Speed) * (tonumber(WorkerConfig.TargetTravelSlack) or 1.5)
		+ (tonumber(WorkerConfig.TargetTravelGraceSeconds) or 5)

	Record.TargetDeadline = math.min(Maximum, math.max(Record.TargetDeadline or Minimum, Wanted))
end

local function MoveAlongPath(Record, Destination, Now)
	local Config = WorkerConfig.Pathfinding or {}

	if Config.Enabled == false or not Record.PathAgent then
		-- Straight-line fallback. Safe to touch the humanoid directly here precisely BECAUSE there is no
		-- agent to fight over it - anywhere else, a stray MoveTo would drive the follower's waypoint
		-- index behind its back.
		if Now - Record.LastMoveClock >= WorkerConfig.RepathSeconds then
			Record.LastMoveClock = Now
			Record.Humanoid:MoveTo(Destination)
		end
		return true
	end

	-- Not walking anything means the last route ran out, was stopped, or the rig got stuck - all of
	-- which want a fresh one.
	local NeedsPath = not Record.PathAgent:IsMoving()

	if not NeedsPath and Record.PathDestination then
		local Drift = (Record.PathDestination - Destination).Magnitude
		if
			Drift > (tonumber(Config.DestinationMoveStuds) or 6)
			and Now - (Record.PathClock or 0) >= (tonumber(Config.RecomputeSeconds) or 1.5)
		then
			NeedsPath = true
		end
	end

	if NeedsPath then
		local Started, Reason = Record.PathAgent:GoTo(Destination)

		if Started then
			-- A route was found: this worker is moving, so its idle/stranded clock starts over (v3.9.216).
			Record.IdleSince = nil
			Record.IdleReportedAt = nil
			Record.PathDestination = Destination
			Record.PathClock = Now
			Record.LastMoveClock = Now
			ExtendTargetDeadline(Record, Now)
		elseif PathAgent.IsUnreachable(Reason) then
			-- Kept for the idle/reset diagnostics (v3.9.218): the pathfinder's own verdict and the exact
			-- from/to it refused, so a report says WHY rather than only how many.
			Record.LastPathFail = {
				Reason = tostring(Reason) .. "/" .. tostring(Record.PathAgent and Record.PathAgent.LastPathStatus or "?"),
				At = Now,
				From = Record.Root and Record.Root.Position or nil,
				To = Destination,
			}
			-- The last few studs of a walked-out route, which is safe by definition: the path that just
			-- ended proved this ground is standable. Without this a worker that finished its route a
			-- stride short would ask for a path from where it stands, get too few waypoints back, and be
			-- told the tree it is next to is unreachable - which cools the node down for a minute.
			local Flat = Vector3.new(
				Destination.X - Record.Root.Position.X, 0, Destination.Z - Record.Root.Position.Z)
			if Flat.Magnitude <= (tonumber(Config.FinalApproachStuds) or 8) then
				Record.PathAgent:MoveDirect(Destination)
				return true
			end

			ClearPath(Record)
			return false
		end

		-- Anything else is LimitReached: asked again inside the agent's own rate limit. Emphatically not
		-- "unreachable" - reporting it as one would have workers abandoning trees they can plainly walk
		-- to whenever two ticks landed close together. Keep whatever route is running and try next tick.
	end

	return true
end

-- The hut is the one destination a worker must always be able to reach, so failing to path there is
-- answered by placing it back rather than by leaving it stranded out of reach of its own hut.
local function WalkHome(Record, HutPoint, Now)
	if MoveAlongPath(Record, HutPoint, Now) then
		return
	end

	ClearPath(Record)
	Record.Root.AssemblyLinearVelocity = Vector3.zero
	Record.Model:PivotTo(CFrame.new(HutPoint + Vector3.new(0, 3, 0)))
end

-- Safety net for what pathfinding cannot cover: a rig shoved off an edge by physics, or one standing on
-- a tile at the moment it is replaced. Catches the worker while it is still FALLING and puts it back at
-- the hut with its carry intact, instead of letting IsRigHealthy retire it and hand the player a fresh
-- empty-handed replacement.
local function RecoverIfFallen(Record, HutPoint)
	local Limit = tonumber(WorkerConfig.FallRecoveryStuds) or 12
	if Record.Root.Position.Y >= HutPoint.Y - Limit then
		return false
	end

	ReleaseTarget(Record, WorkerConfig.NodeCooldownSeconds)
	ClearPath(Record)
	Record.Root.AssemblyLinearVelocity = Vector3.zero
	Record.Model:PivotTo(CFrame.new(HutPoint + Vector3.new(0, 3, 0)))
	SetWorkerState(Record, "Idle")

	return true
end

local function FaceTarget(Record, NodePosition)
	local Origin = Record.Root.Position
	local Flat = Vector3.new(NodePosition.X - Origin.X, 0, NodePosition.Z - Origin.Z)
	if Flat.Magnitude < 0.001 then
		return
	end

	Record.Root.CFrame = CFrame.lookAt(Origin, Origin + Flat.Unit)
end

-- LAST line of defence, not the first. Since v1.4.2 workers path around holes in the island and a
-- falling one is caught by RecoverIfFallen, but a rig can still be destroyed outright - and when that
-- happens the Humanoid dies, its joints break and the parts fall past FallenPartsDestroyHeight, leaving
-- a Model that still exists (so Record.Model.Parent is truthy) with no Head and no root. Such a record
-- used to stay "Alive" forever, holding a worker slot and doing nothing, which is exactly how a player
-- ends up paying for four workers and watching one.
local function IsRigHealthy(Record)
	if not Record.Model.Parent then
		return false
	end

	if not Record.Root or not Record.Root:IsDescendantOf(workspace) then
		return false
	end

	if not Record.Humanoid or Record.Humanoid.Parent ~= Record.Model or Record.Humanoid.Health <= 0 then
		return false
	end

	-- Caught BEFORE the parts are destroyed, so a worker that steps off an edge is recycled while it
	-- is still falling rather than after it has already become a shell.
	return Record.Root.Position.Y > (workspace.FallenPartsDestroyHeight + 50)
end

-- Stands a rig back up if it somehow ends up on its side.
--
-- A backstop, not the main defence: the disabled humanoid states are what actually keep workers
-- upright. This exists because a rig lying down is invisible in the logs - it does not error, it
-- simply stops working while its queue backs up.
local function KeepUpright(Record)
	if WorkerConfig.PreventFalling == false then
		return
	end

	local Model = Record.Model
	local Root = Model and Model:FindFirstChild("HumanoidRootPart")
	if not Root or not Model.Parent then
		return
	end

	local Now = os.clock()

	if Now - (Record.LastUprightCheck or 0) < (tonumber(WorkerConfig.UprightCheckSeconds) or 1) then
		return
	end
	Record.LastUprightCheck = Now

	-- How far the rig's own up axis has strayed from world up. 1 is perfectly upright.
	if Root.CFrame.UpVector:Dot(Vector3.yAxis) >= (tonumber(WorkerConfig.UprightDotThreshold) or 0.4) then
		return
	end

	-- Stood back up WHERE IT LIES rather than teleported home, so a worker mid-route carries on from
	-- roughly where it was instead of restarting its trip.
	local Position = Root.Position
	local Look = Root.CFrame.LookVector
	local Flat = Vector3.new(Look.X, 0, Look.Z)
	if Flat.Magnitude < 0.001 then
		Flat = Vector3.new(0, 0, 1)
	end

	Root.AssemblyLinearVelocity = Vector3.zero
	Root.AssemblyAngularVelocity = Vector3.zero
	Model:PivotTo(CFrame.lookAt(Position, Position + Flat.Unit))
end

-- How much faster this player's crew is working right now, from the Megaphone.
--
-- Read off a Player ATTRIBUTE rather than requiring PowerService, which is the same approach
-- FrenzyUntil uses and for the same reason: a cross-module require here would be a cycle, and a
-- pcall'd one that fails silently costs hours to find.
--
-- Worker output is ONLINE-ONLY - a worker only swings while its rig is stepping - so unlike garden
-- growth this needs no persisted window. When the power ends the attribute goes and the next step
-- reads 1 again.
local function GetWorkerSpeedMultiplier(Player)
	local Multiplier = tonumber(Player:GetAttribute("WorkerSpeedMultiplier")) or 1
	return math.clamp(Multiplier, 1, 5)
end

-- Forward-declared: a felling hit lands on its own thread (see the chop branch) and asks for the next
-- step from there, through the same guard the think loop uses.
local StepWorkerGuarded

local function StepWorker(Record)
	if not Record.Alive or not Record.Model.Parent then
		Record.Alive = false
		return
	end

	local Player = Record.Player
	if not Player.Parent then
		Record.Alive = false
		return
	end

	-- Checked before anything else this tick: a rig on its side cannot do its job, and every step
	-- below assumes it is standing.
	KeepUpright(Record)

	-- Lost rig: retire it and let the reconcile pass put a fresh one at the hut. DestroyWorker banks
	-- whatever it was carrying first, so falling in the sea costs the player time, not materials.
	if not IsRigHealthy(Record) then
		DestroyWorker(Record)

		local Runtime = Runtimes[Player]
		if Runtime then
			Runtime.Workers[Record.Index] = nil
		end

		task.defer(function()
			if Player.Parent then
				WorkerService.SyncWorkers(Player)
			end
		end)
		return
	end

	local Plot = GetPlot(Player)
	local Runtime = Runtimes[Player]
	if not Plot or not Runtime then
		return
	end

	local Now = os.clock()

	-- Walk speed is refreshed here rather than only in ApplyLevel, because the Megaphone can change it
	-- mid-shift and ApplyLevel only runs on hire and upgrade.
	--
	-- A worker's cycle is walk-to-node plus swing, so boosting the swing alone would be well short of
	-- the 10 percent on the tin - WorkerConfig's own balance note makes the same point about the two
	-- halves paying for each other.
	--
	-- Written only when it differs, so this is a comparison per step rather than a property write, and
	-- it restores itself the moment the power lapses without needing a teardown hook.
	--
	-- Record.WalkSpeed is defaulted: a rig stepping before ApplyLevel has set it would otherwise be
	-- arithmetic on nil, and an error here kills the whole step for that worker.
	if Record.Humanoid then
		local BaseSpeed = tonumber(Record.WalkSpeed) or Record.Humanoid.WalkSpeed
		local WantedSpeed = BaseSpeed * GetWorkerSpeedMultiplier(Player)
		if math.abs(Record.Humanoid.WalkSpeed - WantedSpeed) > 0.01 then
			Record.Humanoid.WalkSpeed = WantedSpeed
		end
	end

	-- One shared hut point for depositing, idling and the collect pad fallback, so all three agree.
	-- Falls back to this worker's own spawn frame, which is the same anchor fanned out by index.
	local HutPoint = Runtime.HutPoint or Record.SpawnCFrame.Position

	-- Falling: put it back before it becomes a lost rig. Checked first, because every branch below
	-- assumes the worker is standing somewhere it can walk from.
	if RecoverIfFallen(Record, HutPoint) then
		return
	end

	-- A worker only ever does one of two things now: work a node, or wait for one. The trip home to
	-- deposit and the stop-because-the-hut-is-full branch both went with the storage.
	local Node = Record.Target

	-- Target gone, felled by the player, or claimed away: drop it and look again next tick.
	if Node and not IsNodeAvailable(Node, Record) then
		ReleaseTarget(Record, 0)
		Node = nil
		SetWorkerState(Record, "Idle")
	end

	if not Node then
		-- FINISHING THE FELLING STRIKE (v3.9.263). The hit that felled the last tree set LeaveAt, so the
		-- worker does not turn and walk while the axe is still coming down. The step that ends the hold
		-- is asked for exactly at LeaveAt, not left to the next tick.
		if Record.LeaveAt and Now < Record.LeaveAt then
			return
		end
		Record.LeaveAt = nil

		local Acquired, GatedNode = AcquireTarget(Record, Runtime, Plot)
		if not Acquired and GatedNode then
			NotifyToolGate(Record, GatedNode)
		end
		if Acquired then
			SetWorkerState(Record, "Walking")

			-- AND WALK THIS TICK (v3.9.262). This branch used to return here, so a worker that had just
			-- picked its next tree stood still for one more StepSeconds before the walk below was ever
			-- reached. Falling through starts the route now.
			Node = Record.Target
		else
			SetWorkerState(Record, "Idle")
			pcall(ReportIdle, Record, Runtime, Plot)
			local ResetOk, ResetErr = pcall(MaybeResetStranded, Record, Runtime, Plot)
			if not ResetOk then
				warn("[WorkerService] stranded reset failed: " .. tostring(ResetErr))
			end

			-- Nothing to work: WAIT WHERE IT LAST WORKED, not back at the hut. The node it just cleared is
			-- the one most likely to regrow first, so walking home and back would spend the whole round trip
			-- to end up exactly where it started. Standing there means it resumes the moment the resource
			-- comes back.
			--
			-- The hut is only the fallback, for a worker that has not chopped anything yet - a fresh hire, or
			-- one pointed at a resource this island has none of.
			--
			-- And the fallback is this worker's OWN spawn slot, not the shared hut point. HutPoint is
			-- index 1's frame, so every worker that has not chopped anything yet walked to the SAME spot
			-- and stood inside the others - a whole type pointed at a resource the island has none of (a
			-- Miner on Iron or Diamond) parks its entire crew on one square metre. SpawnCFrame is already
			-- fanned by index and already ground-checked; it is what ResolveSpawnCFrame exists to give.
			local WaitPoint = Record.LastWorkPoint or Record.SpawnCFrame.Position

			if (Record.Root.Position - WaitPoint).Magnitude > IdleReturnStuds then
				-- Unreachable means the ground it was working is not walkable any more - a tile replaced
				-- underneath it, say. Forget the spot and go home rather than let WalkHome's last-resort
				-- PivotTo teleport the rig onto stale ground.
				if not MoveAlongPath(Record, WaitPoint, Now) then
					Record.LastWorkPoint = nil
					WalkHome(Record, HutPoint, Now)
				end
			end

			return
		end

		if not Node then
			return
		end
	end

	local NodePosition = ResourceNodeUtils.GetNodePivot(Node).Position
	local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Node)
	local ChopRange = ResourceNodeUtils.GetChopRange(NodeName)
	local Distance = (NodePosition - Record.Root.Position).Magnitude

	if Distance <= ChopRange then
		SetWorkerState(Record, "Chopping")
		NodeUnreachableFails[Node] = nil
		-- The idle clock stops on REAL progress, not on picking a target: since v3.9.209 an unreachable
		-- rock is re-tried every 10-30s, and resetting on each pick meant a worker that never reached
		-- anything was never reported (v3.9.207's ReportIdle).
		Record.IdleSince = nil
		Record.IdleReportedAt = nil

		-- THE ROUTE IS DROPPED THE MOMENT IT STARTS CHOPPING, which the old follower got for free and
		-- this one does not. The agent walks on a Heartbeat connection of its own, so a route left
		-- running keeps issuing MoveTo at the stand point - and MoveTo steers the rig's FACING. That
		-- fights FaceTarget below, which turns it to face the tree, and the two would argue for as long
		-- as the node took to fell.
		--
		-- Costs one extra ComputeAsync when it next walks, against a node that takes many seconds to
		-- chop. Cheap for a rig that visibly faces its work.
		ClearPath(Record)

		local SpeedMultiplier = GetWorkerSpeedMultiplier(Player)

		-- Floored at the node system's own debounce. Swinging faster than that throws the extra hits
		-- away, so without this the boost would look like it was doing nothing at high worker levels -
		-- exactly the trap ApplyLevel already guards the base interval against.
		--
		-- ChopInterval is defaulted for the same reason WalkSpeed is above: a rig stepping before
		-- ApplyLevel has set it would be arithmetic on nil, and an error here kills the whole step.
		local Floor = tonumber(ResourceNodeCatalog.Settings.HitDebounceSeconds) or 0.4
		local BaseInterval = math.max(tonumber(Record.ChopInterval) or Floor, Floor)
		local Interval = math.max(BaseInterval / SpeedMultiplier, Floor)

		if Now - Record.LastChopClock >= Interval then
			-- ADVANCED BY THE INTERVAL, not reset to Now.
			--
			-- The step loop runs every StepSeconds (0.2s), so resetting to Now rounded every swing up to
			-- the next step boundary and threw the remainder away. That quantised the cadence: at levels
			-- 4 and 5 the boosted interval landed in the SAME 0.2s bucket as the unboosted one, so the
			-- Megaphone bought nothing at all, and the lower levels got 6-12% rather than a clean 10%.
			--
			-- Carrying the remainder keeps the average rate honest whatever the step size.
			Record.LastChopClock = Record.LastChopClock + Interval

			-- A worker that spent time walking, or was just retargeted, can be many intervals behind. Without
			-- this it would fire a burst of swings to catch up the moment it reached the next node.
			if Now - Record.LastChopClock >= Interval then
				Record.LastChopClock = Now
			end
			FaceTarget(Record, NodePosition)
			PlaySwing(Record)

			-- THE HIT LANDS AT CONTACT, NOT AT THE WIND-UP (v3.9.263) [Marc chose this after the swing was
			-- measured]. It used to be applied the instant the swing started, so every tree reacted about
			-- half a second before the axe reached it - and when v3.9.262 removed the stand-still after a
			-- fell, workers walked off while still winding up. See WorkerConfig.SwingContactSeconds.
			--
			-- Re-checked when it lands: the worker may have been sold or recovered, or the tree felled by
			-- someone else, inside that window. A hit whose tree is no longer this worker's target is
			-- simply not thrown. The cadence is unchanged - LastChopClock still advances at the swing - so
			-- at the fastest levels two hits can be in flight at once, and each checks for itself.
			local SwingNode = Node
			task.delay(math.max(0, tonumber(WorkerConfig.SwingContactSeconds) or 0), function()
				if not Record.Alive or Record.Target ~= SwingNode or not SwingNode.Parent or not Record.Root.Parent then
					return
				end

				-- The one and only chop implementation, and now taken with NO Sink - so the yield lands in the
				-- player's inventory on this swing, through the same Award the player's own hits go through.
				-- The roll, the lucky double, the fruit on the felling hit, the first-time unlock banner, the
				-- state advance and the regrow were always shared; the destination was the only difference,
				-- which is why deleting the hut deleted the Sink and nothing else.
				local HitOk, HitErr = pcall(ResourceNodeService.ChopNode, Player, SwingNode, Record.Root.Position, {
					DebounceKey = Record.Model,
					Source = "Worker",
					Agent = "Worker", -- stamped on the node so the client can tell a worker's hit from yours
				})
				if not HitOk then
					warn("WorkerService: worker hit errored: " .. tostring(HitErr))
					return
				end

				-- Where it is STANDING, not where the node is: this is the spot it goes back to and waits on
				-- when it runs out of work, and standing inside a trunk is not that spot.
				Record.LastWorkPoint = Record.Root.Position

				if Record.Target == SwingNode
					and (tonumber(SwingNode:GetAttribute("ResourceState")) or 0) >= ResourceNodeUtils.GetMaxState() then
					ReleaseTarget(Record, 0)
					SetWorkerState(Record, "Idle")

					-- NO DEAD STOP BETWEEN TREES (v3.9.262/263) [Marc: "i do feel that there are some delays
					-- with ... worker movement"]. Measured before: ~0.5s of standing still after every fell,
					-- all of it the think tick. Now: hold for the strike's follow-through, then step at once -
					-- the next tree is picked and the route started at that moment, not on the next tick.
					local Hold = math.max(0, tonumber(WorkerConfig.FollowThroughSeconds) or 0)
					Record.LeaveAt = os.clock() + Hold
					task.delay(Hold, StepWorkerGuarded, Record)
				end
			end)
		end

		return
	end

	SetWorkerState(Record, "Walking")

	-- Fixed when the target was claimed, deliberately NOT recomputed here. Deriving it from the worker's
	-- live position made it orbit the trunk as the worker closed in, so the destination drifted every
	-- tick and the route was rebuilt the whole way to every tree.
	local StandPoint = Record.StandPoint or NodePosition

	-- UNREACHABLE tree: no route exists at all, because the direct line crosses tiles the player does not
	-- own. Cool it down and take another instead of marching at it, which is precisely what used to send
	-- workers over the edge of the island.
	--
	-- COOLED FOR MUCH LONGER THAN A BUSY NODE. "No route" is a fact about the island, not a passing
	-- obstruction: the node is across a terrace with no owned ramp, and it will still be unreachable in
	-- ten seconds. Because AcquireTarget picks the nearest by straight-line distance, and a node one
	-- terrace up is often the nearest thing there is, the short cooldown had the worker re-picking the
	-- same handful of impossible nodes forever - standing still between each attempt. A miner with only a
	-- few rocks owned never got started.
	--
	-- AND IT TRIES AGAIN IMMEDIATELY rather than idling the tick out. With the bad node now parked, the
	-- next-nearest is usually reachable, so the worker sets off this tick instead of after another
	-- StepSeconds of standing there. Bounded to one retry: if that one is unreachable too it cools as
	-- well, and the tick after picks up where this left off.
	-- Stepping out of a node - see below. Given time to finish before a route is asked for again, or the
	-- very next tick would ask from still inside the rock, fail, and count that as another attempt.
	if Record.EscapeUntil and Now < Record.EscapeUntil then
		return
	end

	if not MoveAlongPath(Record, StandPoint, Now) then
		-- IS IT THE WORKER THAT IS STUCK, RATHER THAN THE NODE?
		--
		-- A rig standing inside a node's rock gets NoPath to everything, so parking the node it was heading
		-- for would be the wrong verdict - and, repeated for every far node, exactly what left a miner
		-- working the same three sandstone for ever. It steps out first and tries again.
		--
		-- Capped, so a worker wedged between several rocks cannot bounce between them indefinitely: after
		-- three escapes with no route found, the old behaviour takes over.
		-- WIDER THAN THE STAND-SPOT CHECK, on purpose. It does not take being literally inside a rock:
		-- a rock's mesh slopes out low over the ground beside it (on 0,11 the surface sits 1.9 studs up,
		-- under a 5-stud rig), so a worker visibly standing BETWEEN the rocks can still be on ground the
		-- navmesh counts as covered. The agent is 2 studs in radius, so anything within its radius plus a
		-- stud of a node's box is treated as possibly stuck.
		local EscapeMargin = (tonumber((WorkerConfig.Pathfinding or {}).AgentRadius) or 2) + 1
		local Inside, BoxCFrame, Size = NodeContaining(Runtime, Plot, Record.Root.Position, nil, EscapeMargin)

		-- NOT IN A ROCK, BUT NO ROUTE FROM HERE EITHER (v3.9.361) [Marc: "when a worker is bought there is a
		-- big pathfinding issue, like it doesn't move, so we reset it" / "for a new player who has to wait
		-- 15 seconds for workers kinda shows the game like a bad game"].
		--
		-- Live error report, one day: 340 "[WorkerService] RESET ... idle 15s ... refused by the pathfinder",
		-- every one ComputationError/NoPath, and 336 of them were workers that HAD worked, stuck at their own
		-- last work spot. That spot sat just outside the in-a-rock margin above, so this escape never ran,
		-- every rock was marked refused from that one spot, and the worker stood frozen until the 15s
		-- teleport home. Now it WALKS a few studs toward its own hut slot and asks again - the same 3-try
		-- budget, so the teleport is still the last resort, not the first thing a player sees.
		local Here = Record.Root.Position
		local Out = nil
		if Inside then
			local Away = Vector3.new(Here.X - BoxCFrame.Position.X, 0, Here.Z - BoxCFrame.Position.Z)
			if Away.Magnitude < 0.001 then
				Away = Vector3.new(1, 0, 0)
			end
			Out = Here + Away.Unit * (math.max(Size.X, Size.Z) / 2 + 3)
		elseif Record.SpawnCFrame then
			local Home = Record.SpawnCFrame.Position
			local Toward = Vector3.new(Home.X - Here.X, 0, Home.Z - Here.Z)
			-- Already at the hut: stepping toward it is no step at all.
			if Toward.Magnitude > 6 then
				Out = Here + Toward.Unit * 5
			end
		end
		if Out and (Record.EscapeAttempts or 0) < 3 then
			Record.EscapeAttempts = (Record.EscapeAttempts or 0) + 1
			if Record.PathAgent then
				Record.PathAgent:Stop()
			end
			ClearPath(Record)
			Record.Humanoid:MoveTo(Out)
			Record.EscapeUntil = Now + 1.5
			SetWorkerState(Record, "Walking")
			return
		end

		local Failed = Record.Target
		local Fails = Failed and ((NodeUnreachableFails[Failed] or 0) + 1) or 1
		if Failed then
			NodeUnreachableFails[Failed] = Fails
		end
		ReleaseTarget(Record, UNREACHABLE_ESCALATION[Fails]
			or WorkerConfig.UnreachableCooldownSeconds or WorkerConfig.NodeCooldownSeconds)

		local Retried, RetryGated = AcquireTarget(Record, Runtime, Plot)
		if not Retried and RetryGated then
			NotifyToolGate(Record, RetryGated)
		end
		if Retried then
			SetWorkerState(Record, "Walking")
		else
			SetWorkerState(Record, "Idle")
		end
		return
	end

	-- A route was found, so any earlier escape worked; the budget is for one continuous stuck spell.
	Record.EscapeAttempts = 0

	-- Progress check. A worker can still be blocked by something solid ON the route - another rig, or a
	-- structure the navmesh believes is passable - so giving up and cooling the node down is what keeps
	-- the rest of the island being worked instead.
	--
	-- Measured as DISTANCE MOVED, not distance closed to the node. It used to ask whether the worker had
	-- got StuckProgressStuds nearer the target since it was claimed, which quietly assumed routes run
	-- roughly straight at the goal. They do not: a route over a ramp starts by walking AWAY, down to the
	-- foot of it, and with only one ramp unlocked that backtrack is most of the island. A worker striding
	-- along a perfectly good detour read exactly like one jammed against a wall, so it kept abandoning
	-- reachable nodes and cooling them for NodeCooldownSeconds - measured at 12 abandons and a full 60s
	-- before the first swing, from a hut one ramp away from the rocks.
	--
	-- Displacement answers the question actually being asked: is this rig moving at all? A worker walking
	-- the long way round passes; one wedged against geometry does not, whichever way the goal lies.
	-- Something moving but never arriving - a circling route - is TargetTimeoutSeconds' job, below.
	local ProgressPoint = Record.ProgressPoint or Record.Root.Position
	if (Record.Root.Position - ProgressPoint).Magnitude >= WorkerConfig.StuckProgressStuds then
		Record.ProgressPoint = Record.Root.Position
		Record.ProgressClock = Now
	elseif Now - Record.ProgressClock >= WorkerConfig.StuckCheckSeconds then
		ReleaseTarget(Record, WorkerConfig.NodeCooldownSeconds)
		SetWorkerState(Record, "Idle")
		return
	end

	local Deadline = Record.TargetDeadline or (Record.TargetStartClock + WorkerConfig.TargetTimeoutSeconds)
	if Now >= Deadline then
		ReleaseTarget(Record, WorkerConfig.NodeCooldownSeconds)
		SetWorkerState(Record, "Idle")
	end
end

-- ONE STEP AT A TIME PER WORKER (v3.9.263). The think loop is no longer the only caller - a felling hit
-- asks for a step the moment its follow-through ends - and a step can yield inside route computation.
-- Two overlapping steps on one rig would race for the same target and the same humanoid, so a step
-- that finds one already running simply defers to it; the loop's next tick is never far behind.
StepWorkerGuarded = function(Record)
	if Record.Stepping or not Record.Alive then
		return
	end

	Record.Stepping = true
	local Ok, Err = pcall(StepWorker, Record)
	Record.Stepping = false

	if not Ok then
		warn("WorkerService: worker step errored: " .. tostring(Err))
	end
end

local function RunWorker(Record)
	task.spawn(function()
		while Record.Alive do
			StepWorkerGuarded(Record)
			task.wait(WorkerConfig.StepSeconds)
		end

		ReleaseTarget(Record, 0)
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Reconciliation
-- ---------------------------------------------------------------------------------------------

local function EnsureRuntime(Player)
	local Runtime = Runtimes[Player]
	if Runtime then
		return Runtime
	end

	Runtime = {
		Workers = {},
		NodeCache = nil,
		NodeCacheDirty = true,
		Connections = {},
	}
	Runtimes[Player] = Runtime

	return Runtime
end

local function DespawnAll(Player)
	local Runtime = Runtimes[Player]
	if not Runtime then
		return
	end

	for Index, Record in pairs(Runtime.Workers) do
		DestroyWorker(Record)
		Runtime.Workers[Index] = nil
	end
end

function WorkerService.SyncWorkers(Player)
	if WorkerConfig.Enabled == false then
		return
	end

	local Plot = GetPlot(Player)
	if not Plot then
		return
	end

	local Runtime = EnsureRuntime(Player)
	local Data = TryGetWorkerData(Player, 0)
	if not Data then
		return
	end

	-- No hut, no workers. The tile can also disappear (a plot reset), so this is checked every sync
	-- rather than only at hire time.
	local HutTile = WorkerUtils.GetHutTile(Plot)
	if not HutTile then
		DespawnAll(Player)
		return
	end

	-- Index 1's spawn frame is the hut anchor: where workers spawn, where an idle one parks, and the
	-- height a fall is measured against. It outlived the storage that used to hang off it too.
	local HutFrame = WorkerUtils.ResolveSpawnCFrame(HutTile, 1)
	Runtime.HutPoint = HutFrame and HutFrame.Position or Runtime.HutPoint

	-- Buying the hut IS unlocking your first worker. Granted once and remembered, so it cannot re-trigger
	-- on rejoin - and because it is granted here rather than at the buy pad, it also lands correctly for a
	-- player who already owned the tile before this shipped.
	local FreeTypeId = WorkerConfig.HutFreeType
	if not Data.HutGranted and type(FreeTypeId) == "string" and FreeTypeId ~= "" then
		local Definition = WorkerUtils.GetType(FreeTypeId)
		if Definition and #Data.Workers < WorkerUtils.GetTypeMax(FreeTypeId) then
			table.insert(Data.Workers, {
				Type = FreeTypeId,
				Target = WorkerUtils.GetDefaultTarget(FreeTypeId),
			})
		end

		Data.HutGranted = true
		Data.Count = #Data.Workers
		SetWorkerData(Player, Data)
	end

	-- Land changes invalidate the node cache: a bought tile brings new trees with it.
	if not Runtime.Connections.LandAdded then
		local LandFolder = Plot:FindFirstChild("Land")
		if LandFolder then
			Runtime.Connections.LandAdded = LandFolder.DescendantAdded:Connect(function()
				Runtime.NodeCacheDirty = true
			end)
			Runtime.Connections.LandRemoving = LandFolder.DescendantRemoving:Connect(function()
				Runtime.NodeCacheDirty = true
			end)
		end
	end

	-- Reconciled against the SAVED ROSTER, not a count, so index 2 changing type replaces that one rig
	-- and leaves its neighbours walking.
	for Index, Entry in ipairs(Data.Workers) do
		local Record = Runtime.Workers[Index]

		if Record and not Record.Alive then
			Runtime.Workers[Index] = nil
			Record = nil
		end

		-- A different type is a different rig and a different tool, so it cannot be applied in place.
		if Record and Record.TypeId ~= Entry.Type then
			DestroyWorker(Record)
			Runtime.Workers[Index] = nil
			Record = nil
		end

		-- Each worker carries its OWN level, so upgrading one raises exactly one rig.
		local Level = math.max(1, math.floor(tonumber(Entry.Level) or 1))

		if not Record then
			Record = SpawnWorker(Player, Runtime, Plot, Index, Level, Entry)
			if Record then
				RunWorker(Record)
			end
		else
			ApplyLevel(Record, Level)

			-- VALIDATED THE SAME WAY SpawnWorker VALIDATES IT, and the asymmetry was a real bug.
			--
			-- SpawnWorker (line ~972) reads Entry.Target, checks IsValidTarget, and falls back to the
			-- type's default when it is nil or nonsense. THIS path - the one taken when the worker is
			-- already spawned and sync is only reconciling it - passed Entry.Target straight through.
			--
			-- A nil lands in Record.TargetItem, and AcquireTarget then reads
			-- GetNodeList(...)[Record.TargetItem or ""], which is an empty bucket. It returns false every
			-- tick forever: the worker is ALIVE and stepping, its brain is running, and it has nothing to
			-- walk to. It stands at the hut doing nothing.
			--
			-- AND REJOINING FIXES IT, which is exactly what Alex reported - a rejoin has no Record, so it
			-- goes through SpawnWorker and picks up the fallback. That is the signature of this bug rather
			-- than a pathing one: a worker that cannot REACH a node recovers on its own via the 3s
			-- displacement check, but one with no target to reach never even tries.
			local SyncTarget = Entry.Target
			if not WorkerUtils.IsValidTarget(Entry.Type, SyncTarget) then
				SyncTarget = WorkerUtils.GetDefaultTarget(Entry.Type)
			end
			ApplyTargetItem(Record, SyncTarget)
		end
	end

	-- Anything past the end of the roster: a worker that was removed, or a stale rig left by a save that
	-- shrank. Iterated over the runtime rather than up to MaxWorkers so per-type caps cannot leave one
	-- behind.
	for Index, Record in pairs(Runtime.Workers) do
		if Index > #Data.Workers then
			DestroyWorker(Record)
			Runtime.Workers[Index] = nil
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------------------------

-- The roster as the MENU should see it: permanent hires only.
--
-- Temporary workers share Data.Workers because that is what SyncWorkers builds rigs from - they have
-- to be in there to exist in the world at all. But the menu is a list of who you HIRED: showing a
-- two-minute guest as an occupied slot makes it look like the item spent a hire, and its Upgrade and
-- Set Target buttons would be pointed at someone about to vanish.
local function PermanentOnly(Data)
	if type(Data) ~= "table" or type(Data.Workers) ~= "table" then
		return Data
	end

	local Filtered = {
		Level = Data.Level,
		HutGranted = Data.HutGranted,
		Workers = {},
	}
	for _, Entry in ipairs(Data.Workers) do
		if Entry.ExpiresAt == nil then
			table.insert(Filtered.Workers, Entry)
		end
	end
	Filtered.Count = #Filtered.Workers
	return Filtered
end

function WorkerService.GetState(Player)
	local Data = TryGetWorkerData(Player, 0)
	return PermanentOnly(Data) or { Count = 0, Level = 1, Workers = {}, HutGranted = false }
end

-- NO Collect. A worker's yield reaches the player on the swing that earned it, so there is nothing
-- banked anywhere to go and fetch. First-time material unlocks are not lost with it: ChopNode's Award
-- marks them for every yield it grants, worker or player, which is where this used to duplicate the
-- work anyway.

-- TypeId is what the client asked for and is never trusted: an unknown id, or one whose type is not
-- Available, is refused here. The menu greys those sections out, but that is only the readable half of
-- the rule - this is the half that holds.
function WorkerService.Hire(Player, TypeId)
	if WorkerConfig.Enabled == false then
		return false, "WorkersDisabled"
	end

	local Plot = GetPlot(Player)
	if not Plot or not WorkerUtils.GetHutTile(Plot) then
		return false, "HutNotOwned"
	end

	local Definition = WorkerUtils.GetType(TypeId) or (TypeId == nil and WorkerUtils.GetDefaultType() or nil)
	if not Definition then
		return false, "UnknownWorkerType"
	end

	if Definition.Available == false then
		return false, "WorkerTypeLocked"
	end

	-- A TYPE MAY BE GATED ON A MATERIAL (v3.8.47), the same rule TargetRequiresUnlock applies to a
	-- single target, raised to the whole section: Miners need Stone before they can be hired at all.
	--
	-- Available is a static "this type is not finished yet"; this is per player and opens on its own as
	-- they play. Without it the roster offered a miner from the first minute, at a point where every
	-- rock on the island is four plots west of anything the player owns - so the hire was a paid worker
	-- with nowhere to go, which reads as broken rather than as early.
	if type(Definition.RequiresMaterial) == "string" and Definition.RequiresMaterial ~= "" then
		local Unlocked = GameStore.Get(Player, "MaterialsUnlocked")
		if typeof(Unlocked) ~= "table" or not table.find(Unlocked, Definition.RequiresMaterial) then
			return false, "WorkerTypeLocked"
		end
	end

	local Data, DataError = TryGetWorkerData(Player, 10)
	if not Data then
		return false, DataError
	end

	-- Counted per type, so a full set of lumberjacks does not block hiring a miner.
	local Cost = WorkerUtils.GetHireCost(WorkerUtils.CountOfType(Data, Definition.Id), Definition.Id, Player)
	if not Cost then
		return false, "WorkerLimitReached"
	end

	if WorkerConfig.FreeHiring ~= true and Cost > 0 then
		local Paid, PayError = InventoryService.SpendCurrency(Player, WorkerConfig.HireCurrency, Cost)
		if not Paid then
			return false, PayError
		end
	end

	table.insert(Data.Workers, {
		Type = Definition.Id,
		Target = WorkerUtils.GetDefaultTarget(Definition.Id),
		Level = 1, -- a new hire starts at the bottom regardless of how good the rest of the crew is
	})
	Data.Count = #Data.Workers
	SetWorkerData(Player, Data)
	WorkerService.SyncWorkers(Player)

	return true, { Count = Data.Count, Level = Data.Level, Workers = Data.Workers }
end

-- Points one worker at a different resource. The index is a position in the player's OWN roster, and
-- the item must be one its type actually lists - so a crafted call cannot aim a lumberjack at diamonds.
-- Hires a TEMPORARY worker at max level, for the Phone-A-Worker item.
--
-- Bypasses the cost and the per-type cap on purpose: this is bought with an item, and a boost that
-- refused because the crew was full would be useless to the player most likely to own one.
--
-- The expiry is stored ON THE WORKER as a wall-clock stamp rather than run on a timer, so a
-- disconnect, a crash or a rejoin cannot strand it. NormalizeWorkerData drops it once the time passes,
-- and every read of the roster goes through there.
-- Puts a boost-bar timer on every temporary worker the player has, one cell each.
--
-- Fired down PowerService's own PowerState remote rather than a new one: the bar already knows how to
-- draw and expire a named timer, and a second pipe doing the same thing would be a second thing to
-- keep in step.
--
-- Called after any change to the roster AND on join, because a guest survives a rejoin - the expiry
-- lives on the worker, so the bar has to be rebuilt from it rather than assumed empty.
local function PushTemporaryTimers(Player)
	local Data = TryGetWorkerData(Player, 0)
	if not Data then
		return
	end

	local Powers = ReplicatedStorage:FindFirstChild("Communication")
	Powers = Powers and Powers:FindFirstChild("GAME")
	Powers = Powers and Powers:FindFirstChild("Powers")
	local StateRemote = Powers and Powers:FindFirstChild("PowerState")
	if not StateRemote then
		return
	end

	local Now = os.time()
	local Index = 0
	for _, Entry in ipairs(Data.Workers) do
		if Entry.ExpiresAt ~= nil then
			Index += 1
			local Left = Entry.ExpiresAt - Now
			if Left > 0 then
				StateRemote:FireClient(Player, "TempWorker" .. Index, Left)
			end
		end
	end
end

function WorkerService.HireTemporary(Player, TypeId, Seconds)
	if WorkerConfig.Enabled == false then
		return false, "WorkersDisabled"
	end

	local Plot = GetPlot(Player)
	if not Plot or not WorkerUtils.GetHutTile(Plot) then
		return false, "HutNotOwned"
	end

	local Definition = WorkerUtils.GetType(TypeId) or WorkerUtils.GetDefaultType()
	if not Definition then
		return false, "UnknownWorkerType"
	end

	local Data, DataError = TryGetWorkerData(Player, 10)
	if not Data then
		return false, DataError
	end

	-- CAPPED, so the phone cannot be spammed into a crowd.
	--
	-- Counted off the roster rather than tracked separately, because the roster is the thing that
	-- survives a rejoin - a counter held in memory would reset and let the cap be walked straight past.
	--
	-- THIS CAP WAS IN THE WRONG FUNCTION. It sat in Hire, the PERMANENT path, where it did the exact
	-- opposite of its comment: the phone could be used without limit, while a player with five guests on
	-- call was refused a real hire and told "You already have five workers on call" - a message
	-- InventoryController only ever renders for the item. Moved to the path it describes.
	local Active = 0
	for _, Entry in ipairs(Data.Workers) do
		if Entry.ExpiresAt ~= nil then
			Active += 1
		end
	end
	if Active >= (tonumber(WorkerConfig.MaxTemporaryWorkers) or 5) then
		return false, "TooManyTemporary"
	end

	table.insert(Data.Workers, {
		Type = Definition.Id,
		Target = WorkerUtils.GetDefaultTarget(Definition.Id),
		-- Max level, so two minutes are actually worth having.
		Level = math.max(1, WorkerConfig.MaxLevel),
		ExpiresAt = os.time() + math.max(1, math.floor(tonumber(Seconds) or 120)),
	})
	Data.Count = #Data.Workers
	SetWorkerData(Player, Data)
	WorkerService.SyncWorkers(Player)
	PushTemporaryTimers(Player)

	-- RE-SYNCED WHEN IT EXPIRES.
	--
	-- Normalize drops the entry the moment the clock passes, but nothing re-reads the roster on its
	-- own - so without this the rig keeps working until the next hire, target change or rejoin. The
	-- worker would be gone from the data and still standing in the world.
	--
	-- Best-effort by design: if the server dies before this fires, the expiry still holds because it is
	-- written on the worker rather than living in this thread.
	task.delay(math.max(1, math.floor(tonumber(Seconds) or 120)) + 1, function()
		if Player.Parent then
			pcall(WorkerService.SyncWorkers, Player)
		end
	end)

	return true, { Count = Data.Count, Workers = Data.Workers }
end

function WorkerService.SetTarget(Player, Index, ItemName)
	if WorkerConfig.Enabled == false then
		return false, "WorkersDisabled"
	end

	local Data, DataError = TryGetWorkerData(Player, 10)
	if not Data then
		return false, DataError
	end

	local Slot = math.floor(tonumber(Index) or 0)
	local Entry = Data.Workers[Slot]
	if not Entry then
		return false, "NoSuchWorker"
	end
	-- Not a guest. Temporary workers are absent from the menu, so any request naming one came from
	-- somewhere other than the panel - and upgrading someone who vanishes in ninety seconds would take
	-- the cash and give nothing back.
	if Entry.ExpiresAt ~= nil then
		return false, "NoSuchWorker"
	end

	if not WorkerUtils.IsValidTarget(Entry.Type, ItemName) then
		return false, "InvalidTarget"
	end

	-- Gated targets need the material unlocked first. The panel hides these, but the panel is
	-- cosmetic - this is what actually holds, since a client could ask for any target it likes.
	if WorkerUtils.TargetRequiresUnlock(Entry.Type, ItemName) then
		local Unlocked = GameStore.Get(Player, "MaterialsUnlocked")
		if typeof(Unlocked) ~= "table" or not table.find(Unlocked, ItemName) then
			return false, "TargetLocked"
		end
	end

	if Entry.Target == ItemName then
		return true, { Count = Data.Count, Level = Data.Level, Workers = Data.Workers }
	end

	-- AND THE OWNER'S TOOL (v3.9.476). Unlocked is not the same as workable: a material can be unlocked by
	-- a dig or a gift while the owner's axe or pickaxe cannot break one node of it, and a worker sent there
	-- only ever stands idle. The panel greys these out with the level they need; this is what holds.
	-- After the no-op check above, so re-confirming a target a worker is already on is never refused.
	if WorkerUtils.GetTargetToolGate(Player, ItemName) then
		return false, "ToolTooLow"
	end

	Entry.Target = ItemName
	SetWorkerData(Player, Data)

	-- Applied to the live rig directly rather than through a full resync, so repointing a worker does not
	-- churn every other rig on the plot.
	local Runtime = Runtimes[Player]
	local Record = Runtime and Runtime.Workers[Slot]
	if Record and Record.Alive then
		ApplyTargetItem(Record, ItemName)
	end

	return true, { Count = Data.Count, Level = Data.Level, Workers = Data.Workers }
end

-- Raises ONE worker. Index is a position in the player's own roster; every other rig is untouched, and
-- the price comes from THAT worker's current level rather than the crew's best.
function WorkerService.Upgrade(Player, Index)
	if WorkerConfig.Enabled == false then
		return false, "WorkersDisabled"
	end

	local Plot = GetPlot(Player)
	if not Plot or not WorkerUtils.GetHutTile(Plot) then
		return false, "HutNotOwned"
	end

	local Data, DataError = TryGetWorkerData(Player, 10)
	if not Data then
		return false, DataError
	end

	local Slot = math.floor(tonumber(Index) or 0)
	local Entry = Data.Workers[Slot]
	if not Entry then
		return false, "NoSuchWorker"
	end
	-- Not a guest. Temporary workers are absent from the menu, so any request naming one came from
	-- somewhere other than the panel - and upgrading someone who vanishes in ninety seconds would take
	-- the cash and give nothing back.
	if Entry.ExpiresAt ~= nil then
		return false, "NoSuchWorker"
	end

	local Cost = WorkerUtils.GetUpgradeCost(Entry.Level, Player)
	if not Cost then
		return false, "MaxLevelReached"
	end

	if WorkerConfig.FreeHiring ~= true and Cost > 0 then
		local Paid, PayError = InventoryService.SpendCurrency(Player, WorkerConfig.HireCurrency, Cost)
		if not Paid then
			return false, PayError
		end
	end

	Entry.Level += 1
	SetWorkerData(Player, Data)
	WorkerService.SyncWorkers(Player)

	-- Re-read so the response carries the DERIVED top-level Level (the crew's best, which is what the
	-- hut's capacity follows) rather than the pre-upgrade one.
	local Updated = TryGetWorkerData(Player, 0) or Data
	return true, { Count = Updated.Count, Level = Updated.Level, Workers = Updated.Workers }
end

-- ---------------------------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------------------------

local function BuildResponse(Ok, ResultOrError)
	if Ok then
		return {
			Ok = true,
			Count = ResultOrError and ResultOrError.Count,
			Level = ResultOrError and ResultOrError.Level,
			Workers = ResultOrError and ResultOrError.Workers,
		}
	end

	return {
		Ok = false,
		Error = tostring(ResultOrError or "Failed"),
	}
end

local function WatchPlayer(Player)
	task.spawn(function()
		-- Collision grouping is wired FIRST, before the plot wait: a worker must never be able to shove the
		-- player around, and that is true from the moment either of them exists.
		EnsureCollisionGroups()

		local CharacterGroup = (WorkerConfig.CollisionGroups or {}).PlayerCharacters or "PlayerCharacters"
		local function TagCharacter(Character)
			ApplyCollisionGroup(Character, CharacterGroup)

			-- Parts that arrive LATER - the equipped axe, accessories - would otherwise stay in the default
			-- group. Today's axe is non-colliding so it changes nothing, but a future colliding attachment
			-- would silently start shoving workers again.
			Character.DescendantAdded:Connect(function(Descendant)
				if Descendant:IsA("BasePart") then
					pcall(function()
						Descendant.CollisionGroup = CharacterGroup
					end)
				end
			end)
		end

		if Player.Character then
			TagCharacter(Player.Character)
		end
		EnsureRuntime(Player).Connections.CharacterTag = Player.CharacterAdded:Connect(TagCharacter)

		-- PlotService sets PlotLoaded once the island folder and its owned tiles exist. Everything
		-- here needs that folder, so nothing is attempted before it.
		while Player.Parent and not Player:GetAttribute("PlotLoaded") do
			Player:GetAttributeChangedSignal("PlotLoaded"):Wait()
		end

		if not Player.Parent then
			return
		end

		-- Before the first sync, so a profile still holding hut stock is paid out and cleared once rather
		-- than sitting on a key nothing reads any more.
		pcall(DrainLegacyStorage, Player)

		WorkerService.SyncWorkers(Player)

		local Plot = GetPlot(Player)
		local LandFolder = Plot and Plot:FindFirstChild("Land")
		if not LandFolder then
			return
		end

		local Runtime = EnsureRuntime(Player)

		-- Scenery becomes walk-through for workers only, which is what stops a rig wedging in the gap
		-- between two rocks the navmesh thinks it can fit through.
		WatchPassableScenery(Runtime, LandFolder)

		-- A NEW TILE WIPES THIS ISLAND'S "UNREACHABLE" COOLDOWNS (v3.9.206).
		--
		-- REPRODUCED: miners hired while their Stone had no walkable route (level 1 with the ramp's top
		-- tile -1,3 not yet owned) mark every rock unreachable for UnreachableCooldownSeconds (120). Buying
		-- the connecting tile made every rock reachable - and the miners still stood at the hut, 0 studs
		-- moved for 60s+, because nothing cleared those cooldowns. /expand-island "fixed" them only by
		-- adding fresh rocks that had none. Marc: "they spawned next to hut and they just didn't even move".
		--
		-- Bought land is the one event that can turn unreachable into reachable, so it is the one that
		-- resets the verdict. Waited a moment first so the tile has settled and the navmesh over it has
		-- been rebuilt; a retry that lands before that would just re-park every rock for two minutes.
		-- Only THIS island's rocks - NodeCooldowns is shared across every player on the server.
		Runtime.Connections.TileCooldownReset = LandFolder.ChildAdded:Connect(function()
			task.wait(3)
			for Node in pairs(NodeCooldowns) do
				if not Node.Parent or Node:IsDescendantOf(LandFolder) then
					NodeCooldowns[Node] = nil
					NodeUnreachableFails[Node] = nil
				end
			end
		end)

		Runtime.Connections.HutWatch = LandFolder.ChildAdded:Connect(function(Child)
			if Child.Name ~= WorkerConfig.HutCoords then
				return
			end

			-- A freshly bought tile is at its final pivot immediately (the rise is a client-side clone),
			-- but give replication a moment before dropping a physics rig onto it.
			task.wait(1)
			WorkerService.SyncWorkers(Player)
		end)
	end)
end

-- Despawns every rig and drops the player's runtime entirely.
--
-- PUBLIC because /reset-data needs the same teardown a leave does. Every connection this service owns
-- for the player lives in Runtime.Connections - the character collision tag, the land watchers, the
-- scenery tagger - so dropping the runtime after disconnecting them leaves nothing behind and makes
-- LoadPlayer below safe to call again.
function WorkerService.UnloadPlayer(Player)
	DespawnAll(Player)

	local Runtime = Runtimes[Player]
	if Runtime then
		for _, Connection in pairs(Runtime.Connections) do
			if typeof(Connection) == "RBXScriptConnection" then
				Connection:Disconnect()
			end
		end
	end

	Runtimes[Player] = nil
end

-- Re-arms the whole worker pipeline for a player who already has one torn down.
--
-- WatchPlayer waits on PlotLoaded before it touches anything, so this can be called before the island
-- has finished rebuilding and it will simply wait.
function WorkerService.LoadPlayer(Player)
	WatchPlayer(Player)

	-- A guest survives a rejoin, because the expiry lives on the worker rather than in a thread - so the
	-- boost bar has to be rebuilt from the roster rather than assumed empty. Deferred so the profile has
	-- loaded and the client has bound its own remote before anything is fired at it.
	task.spawn(function()
		task.wait(3)
		if Player.Parent then
			pcall(PushTemporaryTimers, Player)
		end
	end)
end

local function OnPlayerRemoving(Player)
	ToolGateNotified[Player] = nil
	WorkerService.UnloadPlayer(Player)
end

function WorkerService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if WorkerConfig.Enabled == false then
		return
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local WorkersCommunication = Communication:WaitForChild("GAME"):WaitForChild("Workers")
	local HireRemote = WorkersCommunication:WaitForChild("HireWorker", 10)
	local UpgradeRemote = WorkersCommunication:WaitForChild("UpgradeWorker", 10)
	local TargetRemote = WorkersCommunication:WaitForChild("SetWorkerTarget", 10)

	if HireRemote and HireRemote:IsA("RemoteFunction") then
		HireRemote.OnServerInvoke = function(Player, TypeId)
			-- Only a genuine nil means "the default type". A number or a table is a MALFORMED request and is
			-- refused rather than quietly rounded down to whatever type happens to be first - which would
			-- hand out the wrong worker the moment a second type goes live.
			if TypeId ~= nil and type(TypeId) ~= "string" then
				return BuildResponse(false, "UnknownWorkerType")
			end

			return BuildResponse(WorkerService.Hire(Player, TypeId))
		end
	end

	if UpgradeRemote and UpgradeRemote:IsA("RemoteFunction") then
		UpgradeRemote.OnServerInvoke = function(Player, Index)
			return BuildResponse(WorkerService.Upgrade(Player, Index))
		end
	end

	if TargetRemote and TargetRemote:IsA("RemoteFunction") then
		TargetRemote.OnServerInvoke = function(Player, Index, ItemName)
			-- A non-string item can never be a valid target, so it is refused here rather than reaching the
			-- catalog lookup.
			if type(ItemName) ~= "string" then
				return BuildResponse(false, "InvalidTarget")
			end

			return BuildResponse(WorkerService.SetTarget(Player, Index, ItemName))
		end
	end

	Players.PlayerAdded:Connect(WatchPlayer)
	Players.PlayerRemoving:Connect(OnPlayerRemoving)

	for _, Player in ipairs(Players:GetPlayers()) do
		WatchPlayer(Player)
	end

	-- Nodes felled by anyone regrow on their own, so a cooled-down node is only ever skipped for as
	-- long as the cooldown says. This just keeps the table from growing with dead instances.
	task.spawn(function()
		while true do
			task.wait(30)
			local Now = os.clock()
			for Node, Expiry in pairs(NodeCooldowns) do
				if not Node.Parent or Now >= Expiry then
					NodeCooldowns[Node] = nil
				end
			end
			for Node, Record in pairs(ClaimedNodes) do
				if not Node.Parent or not Record.Alive then
					ClaimedNodes[Node] = nil
				end
			end
		end
	end)

	-- ORPHAN RIG WATCHDOG - WATCHES THE WORLD, NOT THE TABLE.
	--
	-- SpawnWorker parents the rig near the top and registers its Record on the LAST line. Anything that
	-- yields in between leaves a model standing on the island with nothing behind it: no locomotion, no
	-- badge, no appearance, and no entry in Runtime.Workers.
	--
	-- THAT IS WHY NOTHING WARNED. Every other watchdog in this file - the worker's own
	-- StuckProgressStuds check included - iterates Runtime.Workers, so an unregistered rig is invisible
	-- to all of them. When PurchaseManager.PlayerOwnsPass span forever mid-spawn (GAME v3.9.179, RIVET
	-- v1.13.42) players watched frozen workers for six minutes and the logs said nothing at all.
	-- Marc, on the instrumentation added for the earlier freeze: "no warn was there".
	--
	-- So this one reads the PARENTED MODEL, which is the thing that cannot fail to exist, instead of
	-- the registration, which is the thing that fails. It stays correct whatever the next cause is.
	--
	-- Weak-keyed, so a rig that is destroyed drops out of both tables on its own. Reported ONCE per
	-- rig: this is a fault worth a line, not a line per sweep.
	task.spawn(function()
		-- STRONG TABLES, PRUNED BY HAND, exactly as the NodeCooldowns sweep above does it.
		--
		-- These were weak-keyed first and the watchdog never fired. An Instance key in a __mode="k"
		-- table is not kept alive by the instance still being PARENTED - the DataModel's reference is
		-- the engine's, not Lua's - so a collection between two 30s sweeps dropped the timestamp, Since
		-- came back nil every pass, and the grace could never elapse. A watchdog that quietly never
		-- fires is worse than none, which is the whole reason this one is tested by planting a rig.
		local FirstSeen = {}
		local Reported = {}

		local Grace = math.max(tonumber(WorkerConfig.OrphanRigGraceSeconds) or 20, 5)
		local Sweep = math.max(tonumber(WorkerConfig.OrphanRigSweepSeconds) or 30, 5)

		while true do
			task.wait(Sweep)

			for Player, Runtime in pairs(Runtimes) do
				-- RESOLVED FROM THE PLOT, NOT FROM Runtime.Folder. The comment on the Runtimes table
				-- advertises a Folder field that EnsureRuntime has never actually set, so reading it made
				-- this sweep silently do nothing - which is precisely the fault it exists to catch. Caught
				-- by planting an orphan rig and watching no warning arrive.
				--
				-- FindFirstChild rather than GetWorkersFolder: that one CREATES the folder when it is
				-- missing, and a watchdog must not change the world it is inspecting.
				local Plot = GetPlot(Player)
				local Folder = Plot and Plot:FindFirstChild(WorkerConfig.WorkersFolderName)
				if Folder then
					for _, Model in ipairs(Folder:GetChildren()) do
						local Index = Model:GetAttribute("WorkerIndex")
						local Record = Index ~= nil and Runtime.Workers[Index] or nil

						-- TWO WAYS A SPAWN CAN DIE, and both have to be caught:
						--   no Record at all      - it never reached the registration
						--   Record, no SpawnComplete - it registered (which now happens first) and then
						--                             stalled partway through configuration
						-- Checking only the first would have gone blind the moment registration moved to the
						-- top of SpawnWorker, which is exactly the sort of silent regression this watchdog
						-- exists to prevent.
						local Broken = Index ~= nil and (Record == nil or Record.SpawnComplete ~= true)

						if Broken then
							local Since = FirstSeen[Model]
							if not Since then
								-- A rig mid-spawn is normal for a moment; only a lasting one is a fault.
								FirstSeen[Model] = os.clock()
							elseif not Reported[Model] and os.clock() - Since >= Grace then
								Reported[Model] = true
								warn(string.format(
									"[WorkerService] BROKEN SPAWN: %s (owner %s, index %s, type %s) parented %.0fs ago and still %s. Something in SpawnWorker yielded and never came back.",
									Model.Name,
									tostring(Player and Player.Name),
									tostring(Index),
									tostring(Model:GetAttribute("WorkerType")),
									os.clock() - Since,
									Record == nil and "has no Record at all" or "has not finished configuring"))
							end
						else
							-- Registered after all, so the spawn simply finished late.
							FirstSeen[Model] = nil
						end
					end
				end
			end

			-- Pruned here rather than by a weak key - see above. A rig that has been destroyed is gone
			-- from the world, so there is nothing left to warn about.
			for Model in pairs(FirstSeen) do
				if not Model.Parent then
					FirstSeen[Model] = nil
					Reported[Model] = nil
				end
			end
		end
	end)
end

return WorkerService
