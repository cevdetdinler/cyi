-- DecorationService.luau
-- Decorations on the server: buying them for Gems, placing them on your island, picking them back up.
-- Design notes and tuning: Shared.CONFIG.World.DecorationConfig. Placement rules (shared with the client's
-- ghost): Shared.GAME.World.DecorationUtils.
--
-- SERVER AUTHORITATIVE. The client sends an island-frame spot and a rotation; this snaps it again and
-- re-runs every rule. The decoration leaves the inventory only after the placement has passed.
--
-- WHAT IT BUILDS OVER IS HIDDEN, NOT DELETED. A resource node or a piece of loose scenery under the
-- footprint is PARENTED TO NIL and remembered, and goes back where it was when the last decoration
-- covering it is picked up. Out of the DataModel is what makes every other system let go of it without
-- being told: ResourceNodeService, BerryBushService and the client's node controller all track by
-- CollectionService tag, whose removed signal fires when a tagged instance leaves the DataModel, and
-- re-adding it fires the added signal, which re-registers it. Workers and the drills scan the
-- workspace, which it is no longer in.
--
-- A node is put back to WHOLE before it is hidden. Its regrow task is abandoned when the node is
-- released, so a stump hidden mid-regrow would otherwise come back as a stump that never regrows.
--
-- NOTHING ABOUT WHAT IS HIDDEN IS SAVED. Tiles are rebuilt from their templates on every join, so each
-- placed decoration simply hides whatever is under it again once the island has loaded.
--
-- FENCES (v3.9.462) are Timber 2's: a fence item is a POST, and two posts of the same fence a fence length
-- apart are joined by a SEGMENT (SyncFence). Segments are not saved - they are re-derived from the posts
-- whenever a post is placed or the island loads, and parented under the lower-uid post so clicking one
-- in pick-up mode picks up that post. A segment hides what it crosses, under its own cover key, and is
-- simply not built where it would cross a machine.
--
-- STACKING (v3.9.462): an entry with S = uid stands on that decoration. Picking the bottom one up picks
-- up everything on it, back into the inventory.
--
-- SAVED on the profile as Decorations = { Owned = { [Id] = Count }, Placed = { { U, I, X, Y, Z, R, S? } },
-- NextUid }. Positions are in the island Origin's frame, so a decoration stays put on the island when the
-- island lands on a different slot next session. Owned is MIRRORED onto DecorationConfig.OwnedAttribute.
--
-- FRIENDS' ISLANDS (v3.9.486) [Marc: "Build on friends' islands" -> "make a new permission for decorations"].
-- An owner who grants the DECORATE permission (IslandPermissionService, Kind "Decorate" - separate from the
-- chop-and-mine one) lets that player place and pick up decorations on their island, Timber 2's way: what
-- goes down is the ISLAND OWNER'S, from the owner's inventory, and what comes up goes back into it. Nothing
-- moves between inventories. Buying and bulldozing stay the owner's own. A helper picks up no faster than
-- once every HelperPickUpCooldown seconds (Timber 2's 1.5 s), so a grant cannot be turned into a strip-mine.
--
-- MASTER BUILDER (v3.9.486): Flags.Clip (the overlap test may fail) and Flags.Fine (snap to the fine grid) are
-- honoured only for a player who owns DecorationConfig.MasterBuilderPass - checked here, never trusted.
--
-- SURFACES (v3.9.486): OnUid names any decoration with a surface (a table, a bench, a box...), not only a
-- stackable one, and picking it up picks up everything standing on it. See DecorationUtils.ResolveStack.
--
-- BUYING IS OFF (v3.9.486) [Marc: "you should not be able to buy decorations yet with the current UI ...
-- completely remove that feature"]. Buy refuses while DecorationConfig.BuyEnabled is not true, so the remote
-- cannot be used around the catalog either - which also closes the NaN-amount hole the exploit audit found.
--
-- ABUSE: every request is rate limited per player (RequestsPerSecond) and one at a time (Busy); every
-- number is checked for NaN and range before use; whose island it is comes from the server's own
-- permission list, never from the client's say-so.
--
-- REMOTES (Communication.GAME.Decorations, all RemoteFunctions, all -> { Ok, Error?, Uid? }):
--   Buy    (Id, Count)          spend Gems, add to the inventory (off - see above)
--   Place  (Id, LX, LZ, Rot, HintY, OnUid, Flags?)   from the island owner's inventory onto their island.
--                               HintY: the height of the ground under the cursor. OnUid: a surface to stand
--                               on. Flags: { Owner = UserId (whose island; yours when absent), Clip, Fine }
--   PickUp (Uid, Flags?)        back into the island owner's inventory. Flags.Owner as above
--   PickUpAll ()                BULLDOZE (v3.9.467): every decoration on YOUR island back into your
--                               inventory -> { Ok, Count }
--
-- API:
--   DecorationService.Start()
--   DecorationService.ResetPlayer(Player)   /reset-data, after the profile wipe
--   DecorationService.GetData(Player) -> copy | nil   (creative mode backup)
--   DecorationService.SetData(Player, Raw)            (creative mode restore: rebuilds the island's set)
--   DecorationService.GrantEach(Player, Amount) -> ok (creative mode: at least Amount of every decoration)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local PhysicsService = game:GetService("PhysicsService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DecorationConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DecorationConfig"))
local WorkerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("WorkerConfig"))
local DecorationUtils = require(Shared:WaitForChild("GAME"):WaitForChild("World"):WaitForChild("DecorationUtils"))

local DecorationService = {}

local KEY = DecorationConfig.SaveKey
local IsStarted = false

-- Player -> { Owned = {}, Placed = {}, NextUid = n }. The live copy; saved whole on every change.
local Cache = {}
-- Player -> { [Uid] = Model }
local Models = {}
-- Player -> { [Uid] = { Unit, ... } } what each placed decoration is hiding
local Covers = {}
-- Player -> { [Unit] = { Parent = Instance, By = { [Uid or "S:a_b"] = true } } }
local Hidden = {}
-- Player -> { ["a_b"] = { Model, A = uid, B = uid } } the fence segments, a < b
local Segments = {}
-- Player -> true once the saved set has been put on the island this session.
local Spawned = {}
-- Player -> true while a request is in flight, so a double click cannot spend twice.
local Busy = {}
-- Owner -> true while their bulldoze is working through the island over several frames; a helper's request
-- for that island waits it out rather than racing it.
local Bulldozing = {}
-- Player -> { Since, Count }: requests in the current second (DecorationConfig.RequestsPerSecond).
local Rates = {}
-- Helper -> os.clock() of the last decoration they picked up from somebody else's island.
local HelperPickUpAt = {}
-- Player -> { Since, Count }: placements refused by the rules lately (v3.9.499). See Place.
local Refusals = {}
local REFUSAL_WINDOW = 2
local MAX_REFUSALS = 4

local function Lazy(Path)
	local Cached = nil
	return function()
		if Cached == nil then
			local Node = ServerScriptService
			for _, Name in ipairs(Path) do
				Node = Node and Node:FindFirstChild(Name)
			end
			Cached = Node and require(Node) or false
		end
		return Cached or nil
	end
end

local GetStore = Lazy({ "Server", "RIVET", "Data", "GameStore" })
local GetInventory = Lazy({ "Server", "GAME", "Inventory", "InventoryService" })
local GetPlotService = Lazy({ "Server", "GAME", "World", "PlotService" })
local GetPermissions = Lazy({ "Server", "GAME", "World", "IslandPermissionService" })
-- Defined below Place; Load needs it first.
local IslandCap
local GetPurchases = Lazy({ "Server", "RIVET", "Commerce", "PurchaseManager" })
-- The "Making The Island Home" achievement (v3.9.539), through the safe shim every service uses.
local GetAchievements = Lazy({ "Server", "GAME", "Progression", "Achievements" })

local function Count(Table)
	local N = 0
	for _ in pairs(Table) do
		N += 1
	end
	return N
end

local function Round(Value)
	return math.floor(Value * 1000 + 0.5) / 1000
end

-- A saved value of any shape (nil on old profiles) cleaned into the current one. Ids no longer in the
-- config are dropped, from the inventory and from the island alike.
local function Normalize(Raw)
	-- Best (v3.9.539): the most decorations ever standing on this island at once - the record the
	-- DecorationsPlaced achievement climbs. Only ever goes up, so re-placing a piece earns nothing.
	local Data = { Owned = {}, Placed = {}, NextUid = 1, Best = 0 }
	if type(Raw) ~= "table" then
		return Data
	end
	Data.Best = math.max(0, math.floor(tonumber(Raw.Best) or 0))

	if type(Raw.Owned) == "table" then
		for Id, Owned in pairs(Raw.Owned) do
			local N = math.floor(tonumber(Owned) or 0)
			if N > 0 and DecorationConfig.Items[Id] then
				Data.Owned[Id] = N
			end
		end
	end

	local MaxUid = 0
	if type(Raw.Placed) == "table" then
		for _, Entry in ipairs(Raw.Placed) do
			local U = type(Entry) == "table" and tonumber(Entry.U)
			if U and DecorationConfig.Items[Entry.I] and tonumber(Entry.X) and tonumber(Entry.Y) and tonumber(Entry.Z) then
				table.insert(Data.Placed, {
					U = U,
					I = Entry.I,
					X = tonumber(Entry.X),
					Y = tonumber(Entry.Y),
					Z = tonumber(Entry.Z),
					R = math.floor(tonumber(Entry.R) or 0) % 8,
					S = tonumber(Entry.S),
				})
				MaxUid = math.max(MaxUid, U)
			end
		end
	end

	-- A stacked piece whose base is gone (its decoration removed from the config, say) would float.
	-- Back into the inventory instead - repeated, since a stack can lose more than one level.
	local Removed = true
	while Removed do
		Removed = false
		local Present = {}
		for _, Entry in ipairs(Data.Placed) do
			Present[Entry.U] = true
		end
		for Index = #Data.Placed, 1, -1 do
			local Entry = Data.Placed[Index]
			if Entry.S and not Present[Entry.S] then
				table.remove(Data.Placed, Index)
				Data.Owned[Entry.I] = (Data.Owned[Entry.I] or 0) + 1
				Removed = true
			end
		end
	end

	Data.NextUid = math.max(math.floor(tonumber(Raw.NextUid) or 1), MaxUid + 1)
	return Data
end

local function Publish(Player, Data)
	local Owned = {}
	for Id, N in pairs(Data.Owned) do
		table.insert(Owned, Id .. ":" .. tostring(N))
	end
	table.sort(Owned)
	Player:SetAttribute(DecorationConfig.OwnedAttribute, table.concat(Owned, ","))
	Player:SetAttribute(DecorationConfig.PlacedCountAttribute, #Data.Placed)
end

local function Save(Player)
	local Data = Cache[Player]
	local Store = GetStore()
	if not Data or not Store then
		return
	end
	local Placed = {}
	for Index, Entry in ipairs(Data.Placed) do
		Placed[Index] = table.clone(Entry)
	end
	Store.Set(Player, KEY, { Owned = table.clone(Data.Owned), Placed = Placed, NextUid = Data.NextUid, Best = Data.Best })
	Publish(Player, Data)
end

local function GetPlot(Player)
	local PlotService = GetPlotService()
	return PlotService and PlotService.GetPlotFolder(Player) or nil
end

local function GetFolder(Plot)
	local Folder = Plot:FindFirstChild(DecorationConfig.PlotFolderName)
	if not Folder then
		Folder = Instance.new("Folder")
		Folder.Name = DecorationConfig.PlotFolderName
		Folder.Parent = Plot
	end
	return Folder
end

local function Hide(Player, Unit, Uid)
	local PlayerHidden = Hidden[Player]
	local Entry = PlayerHidden[Unit]
	if Entry then
		Entry.By[Uid] = true
		return
	end
	if not Unit.Parent then
		return
	end

	PlayerHidden[Unit] = { Parent = Unit.Parent, By = { [Uid] = true } }
	Unit.Parent = nil

	-- Whole again on its way back - see the header. Written while it is out of the world, so no client
	-- ever sees the tree spring back before it vanishes.
	if Unit:GetAttribute("ResourceState") ~= nil then
		Unit:SetAttribute("ResourceState", 0)
	end
end

local function Restore(Player, Uid)
	local PlayerCovers = Covers[Player]
	local PlayerHidden = Hidden[Player]
	local Units = PlayerCovers and PlayerCovers[Uid]
	if not Units then
		return
	end
	PlayerCovers[Uid] = nil

	for _, Unit in ipairs(Units) do
		local Entry = PlayerHidden[Unit]
		if Entry then
			Entry.By[Uid] = nil
			if next(Entry.By) == nil then
				PlayerHidden[Unit] = nil
				-- A tile rebuilt meanwhile has its own fresh copy; this one has nowhere to go.
				if Entry.Parent and Entry.Parent:IsDescendantOf(workspace) then
					Unit.Parent = Entry.Parent
				end
			end
		end
	end
end

-- WORKERS IGNORE DECORATIONS ENTIRELY. Physically through the passable-scenery collision group (players
-- still bump into them), and for ROUTING through a PassThrough PathfindingModifier on every part (v3.9.465).
-- Without the modifier the navmesh treated a decoration as a wall, so a player who fenced in a grove left
-- every worker with no route to those trees. The group is registered by WorkerService, so it is only used
-- once it exists; the modifier needs nothing.
local function ApplySceneryGroup(Model)
	local Group = (WorkerConfig.CollisionGroups or {}).PassableScenery or "WorkerPassableScenery"
	local Ok, Registered = pcall(function()
		return PhysicsService:IsCollisionGroupRegistered(Group)
	end)
	for _, Part in ipairs(Model:GetDescendants()) do
		if Part:IsA("BasePart") then
			if Ok and Registered then
				Part.CollisionGroup = Group
			end
			if not Part:FindFirstChildOfClass("PathfindingModifier") then
				local Modifier = Instance.new("PathfindingModifier")
				Modifier.PassThrough = true
				Modifier.Parent = Part
			end
		end
	end
end

-- Puts one saved entry into the world. Units: what to hide - measured by the caller at placement time,
-- or measured here (leniently) when the island is being rebuilt on join.
local function Spawn(Player, Plot, Entry, WorldCFrame, Units)
	local Template = DecorationUtils.GetTemplate(Entry.I)
	if not Template then
		return nil
	end
	WorldCFrame = WorldCFrame or DecorationUtils.ToWorld(Plot, Entry.X, Entry.Y, Entry.Z, Entry.R)
	if not WorldCFrame then
		return nil
	end

	-- A stacked piece stands on a decoration, not on the island; it hides nothing.
	if Entry.S then
		Units = Units or {}
	end
	if not Units then
		local _, _, Found = DecorationUtils.Overlap(Plot, Entry.I, WorldCFrame, nil, true)
		Units = Found or {}
	end

	local Model = Template:Clone()
	Model.Name = Entry.I
	Model:SetAttribute("DecorUid", Entry.U)
	Model:SetAttribute("DecorId", Entry.I)
	Model:SetAttribute("DecorGround", DecorationConfig.Items[Entry.I].IsGround == true)
	Model:SetAttribute("DecorOwner", Player.UserId)
	Model:PivotTo(WorldCFrame)
	ApplySceneryGroup(Model)
	Model.Parent = GetFolder(Plot)

	Models[Player][Entry.U] = Model
	Covers[Player][Entry.U] = Units
	for _, Unit in ipairs(Units) do
		Hide(Player, Unit, Entry.U)
	end
	return Model
end

-- How far apart two posts of any fence can be and still join - the radius a change can affect.
local CachedReach = nil
local function FenceReach()
	if not CachedReach then
		local Longest = 0
		for _, Entry in pairs(DecorationConfig.Items) do
			if Entry.Fence then
				Longest = math.max(Longest, Entry.Fence.Length)
			end
		end
		CachedReach = Longest + DecorationConfig.FenceTolerance + 0.5
	end
	return CachedReach
end

local function SegmentKey(A, B)
	return math.min(A, B) .. "_" .. math.max(A, B)
end

-- Timber 2's SyncFence: join this post to every post of the same fence a fence length away.
local function SyncFence(Player, Plot, Post)
	local Id = Post:GetAttribute("DecorId")
	local Uid = Post:GetAttribute("DecorUid")
	local Template = DecorationUtils.GetSegmentTemplate(Id)
	local Folder = Plot:FindFirstChild(DecorationConfig.PlotFolderName)
	local LandFolder = Plot:FindFirstChild("Land")
	if not Template or not Folder or not LandFolder then
		return
	end

	for _, Link in ipairs(DecorationUtils.FenceLinks(Folder, Id, Post:GetPivot().Position, Post)) do
		local OtherUid = Link.Model:GetAttribute("DecorUid")
		local Key = SegmentKey(Uid, OtherUid)
		if Link.Good and not Segments[Player][Key] then
			local Low = Uid < OtherUid and Post or Link.Model
			local High = Low == Post and Link.Model or Post
			local Segment = Template:Clone()
			Segment.Name = "Segment_" .. Key
			-- Fitted to the real gap first (still at the origin), so the rail ends at the posts (v3.9.468).
			local LowAt, HighAt = Low:GetPivot().Position, High:GetPivot().Position
			DecorationUtils.FitSegment(Segment, Id, Vector3.new(HighAt.X - LowAt.X, 0, HighAt.Z - LowAt.Z).Magnitude)
			Segment:PivotTo(DecorationUtils.SegmentCFrame(LowAt, HighAt))

			-- What it crosses: hidden like under any decoration; a machine or another standing decoration
			-- in the way means no segment. The same test the ghost's preview runs (DecorationUtils.SegmentCheck).
			local Clear, Units = DecorationUtils.SegmentCheck(Plot, Id, Segment:GetPivot(), Low, High)
			local Blocked = not Clear

			if Blocked then
				Segment:Destroy()
			else
				for _, Part in ipairs(Segment:GetDescendants()) do
					if Part:IsA("BasePart") then
						Part.Anchored = true
					end
				end
				ApplySceneryGroup(Segment)

				-- A post TURNS TO FACE ITS FIRST RUN, so a flat picket or a square pillar lines up with the
				-- panel instead of keeping whatever rotation it was dropped with. Only a post with no segment
				-- of its own yet: turning one would swing the segments parented under it.
				local SegmentRotation = Segment:GetPivot().Rotation
				for _, End in ipairs({ Low, High }) do
					if not End:GetAttribute("FenceAligned") then
						End:PivotTo(CFrame.new(End:GetPivot().Position) * SegmentRotation)
						End:SetAttribute("FenceAligned", true)
					end
				end
				Segment.Parent = Low
				Segments[Player][Key] = { Model = Segment, A = math.min(Uid, OtherUid), B = math.max(Uid, OtherUid) }
				Covers[Player]["S:" .. Key] = Units
				for _, Unit in ipairs(Units) do
					Hide(Player, Unit, "S:" .. Key)
				end
			end
		end
	end
end

local function RemoveSegmentsOf(Player, Uid)
	for Key, Segment in pairs(Segments[Player] or {}) do
		if Segment.A == Uid or Segment.B == Uid then
			Segments[Player][Key] = nil
			Segment.Model:Destroy()
			Restore(Player, "S:" .. Key)
		end
	end
end

local function SpawnAll(Player)
	local Data = Cache[Player]
	local Plot = GetPlot(Player)
	if not Data or not Plot then
		return
	end
	for Index, Entry in ipairs(Data.Placed) do
		if not Models[Player][Entry.U] then
			Spawn(Player, Plot, Entry)
		end
		if Index % 20 == 0 then
			task.wait()
			if Cache[Player] ~= Data then
				return
			end
		end
	end
	-- Every post is in place, so each join is found exactly once (SyncFence skips a pair it already made).
	-- SPREAD OVER FRAMES (v3.9.471): every post against every post is ~50 ms for a full island of fences,
	-- which would stall the whole server on that player's join.
	local Synced = 0
	for _, Entry in ipairs(Data.Placed) do
		local Model = Models[Player][Entry.U]
		if Model and Model.Parent and DecorationConfig.Items[Entry.I].Fence then
			SyncFence(Player, Plot, Model)
			Synced += 1
			if Synced % 20 == 0 then
				task.wait()
				if Cache[Player] ~= Data then
					return
				end
			end
		end
	end
end

local function ClearWorld(Player)
	for _, Model in pairs(Models[Player] or {}) do
		Model:Destroy()
	end
	Models[Player] = {}
	Covers[Player] = {}
	Hidden[Player] = {}
	Segments[Player] = {}
end

-- Takes everything off the island and puts back what it was hiding - unlike ClearWorld, which is for a
-- reset whose tiles are being thrown away anyway.
local function RemoveAll(Player)
	for Uid, Model in pairs(Models[Player] or {}) do
		RemoveSegmentsOf(Player, Uid)
		Model:Destroy()
		Restore(Player, Uid)
	end
	Models[Player] = {}
end

local function Load(Player)
	local Store = GetStore()
	if not Store then
		return
	end

	-- Profile proven loaded first (Wallet is on every profile) - the same guard EnchantmentService uses,
	-- for the same reason: nil from an unloaded profile cached as "owns nothing" would be saved over
	-- everything they own on the next change.
	local Raw = nil
	local Loaded = false
	for _ = 1, 8 do
		if not Player.Parent then
			return
		end
		if Store.Get(Player, "Wallet", 15) ~= nil then
			Raw = Store.Get(Player, KEY, 1)
			Loaded = true
			break
		end
	end
	if not Loaded or not Player.Parent then
		warn("[DecorationService] profile never loaded for " .. Player.Name .. "; decorations left off")
		return
	end

	ClearWorld(Player)
	local Data = Normalize(Raw)
	Cache[Player] = Data
	Publish(Player, Data)
	-- The island's limit for the catalog (v3.9.496); spawned, since it waits on the pass load. Re-read when a
	-- pass is gifted or forced (/gift writes ForcedGamepasses); a purchase is caught in Start.
	task.spawn(IslandCap, Player)
	local Ok, Signal = pcall(Store.BindToUpdate, Player, "ForcedGamepasses")
	if Ok and Signal then
		Signal:Connect(function()
			task.delay(0.5, IslandCap, Player)
		end)
	end

	-- The island has to be in the world before anything can stand on it or hide what is under it.
	-- Whatever the cache holds by THEN is spawned - creative mode may have restored a set meanwhile.
	while Player.Parent and Player:GetAttribute("PlotLoaded") ~= true do
		task.wait(0.5)
	end
	if Player.Parent and Cache[Player] then
		Spawned[Player] = true
		SpawnAll(Player)
	end
end

local function Refuse(Message)
	return { Ok = false, Error = Message }
end

-- A whole number in [Min, Max], or nil. NaN and infinities fail the range test by construction.
local function WholeNumber(Value, Min, Max)
	local N = tonumber(Value)
	if not N or N ~= N or N < Min or N > Max then
		return nil
	end
	return math.floor(N)
end

local function Buy(Player, Id, Amount)
	if DecorationConfig.BuyEnabled ~= true then
		return Refuse("Decorations can't be bought yet")
	end
	local Entry = type(Id) == "string" and DecorationConfig.Items[Id]
	if not Entry then
		return Refuse(DecorationUtils.Reasons.Unknown)
	end
	local Data = Cache[Player]
	if not Data then
		return Refuse("Still loading - try again in a moment")
	end
	local N = WholeNumber(Amount == nil and 1 or Amount, 1, DecorationConfig.MaxBuyAtOnce)
	if not N then
		return Refuse("Not a valid amount")
	end
	local Inventory = GetInventory()
	if not Inventory or not Inventory.SpendCurrency(Player, DecorationConfig.Currency, Entry.Price * N) then
		return Refuse("Not enough " .. DecorationConfig.Currency)
	end
	Data.Owned[Id] = (Data.Owned[Id] or 0) + N
	Save(Player)
	return { Ok = true }
end

-- WHOSE ISLAND a request is about (v3.9.486). Flags.Owner names it by user id; your own when it is absent or
-- yours. Anybody else's has to be in the server and has to have granted you the DECORATE permission - asked
-- of IslandPermissionService every time, never remembered. Returns the owner, or nil and why not.
local function ResolveOwner(Player, Flags)
	if type(Flags) ~= "table" or Flags.Owner == nil then
		return Player
	end
	local OwnerId = WholeNumber(Flags.Owner, 1, 2 ^ 53)
	if not OwnerId then
		return nil, DecorationUtils.Reasons.NotYourLand
	end
	if OwnerId == Player.UserId then
		return Player
	end
	local Ok, Owner = pcall(Players.GetPlayerByUserId, Players, OwnerId)
	if not Ok or not Owner then
		return nil, "That island's owner isn't here"
	end
	local Permissions = GetPermissions()
	if not Permissions or Permissions.IsAllowed(Owner, Player, "Decorate") ~= true then
		return nil, "You don't have permission to decorate " .. Owner.DisplayName .. "'s island"
	end
	return Owner
end

-- The Master Builder pass, from RIVET's own ownership table. Never fatal: anything going wrong reads as
-- "not owned", which only means the ordinary rules apply.
local function OwnsMasterBuilder(Player)
	local Purchases = GetPurchases()
	if not Purchases then
		return false
	end
	local Ok, Owned = pcall(Purchases.PlayerOwnsPass, Player, DecorationConfig.MasterBuilderPass)
	return Ok and Owned == true
end

-- HOW MANY THIS ISLAND HOLDS (v3.9.496): MaxPlaced, or MaxPlacedMasterBuilder when its OWNER has the pass -
-- whoever is placing. Published on the owner so the catalog's counter shows the same number. Can wait on the
-- pass load, so callers ask it before reading anything they rely on.
function IslandCap(Owner)
	local Cap = OwnsMasterBuilder(Owner) and (DecorationConfig.MaxPlacedMasterBuilder or DecorationConfig.MaxPlaced)
		or DecorationConfig.MaxPlaced
	if Owner.Parent and Owner:GetAttribute(DecorationConfig.MaxAttribute or "DecorMax") ~= Cap then
		Owner:SetAttribute(DecorationConfig.MaxAttribute or "DecorMax", Cap)
	end
	return Cap
end

local function Place(Player, Id, LX, LZ, Rot, HintY, OnUid, Flags)
	if type(Id) ~= "string" or not DecorationConfig.Items[Id] then
		return Refuse(DecorationUtils.Reasons.Unknown)
	end
	-- A SPOT THE RULES REFUSE IS RARE FROM THE REAL CLIENT, which only asks for one its own ghost judged green with
	-- these same rules (v3.9.499). Judging is by real shapes now and can cost a few milliseconds in a crowded spot,
	-- so a client asking for refused spots over and over is held off for a moment instead of paid for every time.
	local Strikes = Refusals[Player]
	if Strikes and os.clock() - Strikes.Since < REFUSAL_WINDOW and Strikes.Count >= MAX_REFUSALS then
		return Refuse("Slow down")
	end
	LX, LZ = tonumber(LX), tonumber(LZ)
	HintY, OnUid = tonumber(HintY), tonumber(OnUid)
	-- NaN fails both comparisons, so this catches it as well as an absurd distance.
	if not LX or not LZ or not (math.abs(LX) < 4000) or not (math.abs(LZ) < 4000) then
		return Refuse(DecorationUtils.Reasons.NotYourLand)
	end
	-- A rotation step 0-7; anything else (NaN, a huge number, a string) is step 0.
	Rot = WholeNumber(Rot, -1e6, 1e6) or 0
	Rot %= 8
	if type(Flags) ~= "table" then
		Flags = {}
	end

	-- THE PASS FIRST, before anything is read: PlayerOwnsPass can wait on the ownership load, and nothing
	-- read before a yield could be trusted after it. Everything below runs without yielding.
	local WantsClip, WantsFine = Flags.Clip == true, Flags.Fine == true
	local Builder = (WantsClip or WantsFine) and OwnsMasterBuilder(Player) or false
	local Clip, Fine = WantsClip and Builder, WantsFine and Builder

	local Owner, Why = ResolveOwner(Player, Flags)
	if not Owner then
		return Refuse(Why)
	end
	-- Before anything is read: it can wait on the owner's pass load.
	local Cap = IslandCap(Owner)
	if Bulldozing[Owner] then
		return Refuse("Busy")
	end

	local Data = Cache[Owner]
	local Plot = GetPlot(Owner)
	if not Data or not Plot or not Models[Owner] then
		return Refuse("Still loading - try again in a moment")
	end
	if (Data.Owned[Id] or 0) < 1 then
		return Refuse(Owner == Player and "You don't have that decoration"
			or (Owner.DisplayName .. " doesn't have that decoration"))
	end
	if #Data.Placed >= Cap then
		return Refuse(Owner == Player and "Your island can't fit more decorations"
			or (Owner.DisplayName .. "'s island can't fit more decorations"))
	end

	local Base = nil
	if OnUid then
		-- One of THIS island's decorations, looked up by the server, never a model the client points at.
		Base = Models[Owner][OnUid]
		if not Base then
			return Refuse(DecorationUtils.Reasons.NotSupported)
		end
	end

	-- Snapped again here, so a client cannot place off the grid - the fine one only with the pass, and on a
	-- surface the surface's own grid (DecorationUtils.SnapOnBase).
	local Frame = DecorationUtils.GetIslandFrame(Plot)
	if Base then
		LX, LZ = DecorationUtils.SnapOnBase(Plot, Id, Base, Frame * Vector3.new(LX, 0, LZ), Rot, Fine)
	else
		LX, LZ = DecorationUtils.Snap(Plot, Id, Frame * Vector3.new(LX, 0, LZ), Rot, Fine)
	end

	-- The cursor's height only ever chooses WHICH ground; it still has to be this island's ground, found
	-- by the server's own probe. Kept near the island so it cannot point the probe somewhere absurd.
	if HintY and not (math.abs(HintY - Frame.Position.Y) < 500) then
		HintY = nil
	end
	local Ok, Result, Units = DecorationUtils.Resolve(Plot, Id, LX, LZ, Rot, { HintY = HintY, Base = Base, Clip = Clip })
	if not Ok then
		local Now = os.clock()
		if not Strikes or Now - Strikes.Since >= REFUSAL_WINDOW then
			Strikes = { Since = Now, Count = 0 }
			Refusals[Player] = Strikes
		end
		Strikes.Count += 1
		return Refuse(Result)
	end

	Data.Owned[Id] -= 1
	if Data.Owned[Id] <= 0 then
		Data.Owned[Id] = nil
	end

	local Local = Frame:PointToObjectSpace(Result.Position)
	local Entry = {
		U = Data.NextUid,
		I = Id,
		X = Round(Local.X),
		Y = Round(Local.Y),
		Z = Round(Local.Z),
		R = Rot,
		S = Base and OnUid or nil,
	}
	Data.NextUid += 1
	table.insert(Data.Placed, Entry)
	local Model = Spawn(Owner, Plot, Entry, Result, Units)
	if Model and DecorationConfig.Items[Id].Fence then
		SyncFence(Owner, Plot, Model)
	end
	-- A NEW RECORD for the island advances its owner's achievement by however far past the old one it went
	-- (v3.9.539). The first placement after this shipped also credits whatever was already standing there.
	local Standing = #Data.Placed
	if Standing > (Data.Best or 0) then
		local Gain = Standing - (Data.Best or 0)
		Data.Best = Standing
		local Achievements = GetAchievements()
		if Achievements then
			pcall(Achievements.Advance, Owner, "DecorationsPlaced", Gain)
		end
	end
	Save(Owner)
	return { Ok = true, Uid = Entry.U }
end

-- What rests on a decoration's top: a piece aimed at it (S) is obvious, but one straddling two boxes
-- only recorded the one it was aimed at, so the top is also checked for anything standing on it.
--
-- SURFACES ONLY (v3.9.465; stackables only until v3.9.486). Anything standing on a 0.05-stud PATH has its base
-- at the path's top, so without this picking up a path also picked up the bench on it. On a surface,
-- everything that can stand on one and has its base at the surface's top is resting on it.
local function RestingOn(Player, Model)
	local Resting = {}
	if not DecorationUtils.IsSurface(Model) then
		return Resting
	end
	local Top = DecorationUtils.TopOf(Model)
	local BoxCFrame, BoxSize = Model:GetBoundingBox()
	local Params = OverlapParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = { Model.Parent }
	local Slab = CFrame.new(BoxCFrame.Position.X, Top + 0.1, BoxCFrame.Position.Z) * BoxCFrame.Rotation
	for _, Part in ipairs(workspace:GetPartBoundsInBox(Slab, Vector3.new(BoxSize.X, 0.2, BoxSize.Z), Params)) do
		local Other = Part
		while Other.Parent ~= Model.Parent do
			Other = Other.Parent
		end
		if Other ~= Model and DecorationUtils.CanStandOnSurface(Other:GetAttribute("DecorId"))
			and math.abs(Other:GetPivot().Position.Y - Top) <= DecorationConfig.StackTolerance then
			Resting[Other:GetAttribute("DecorUid")] = true
		end
	end
	return Resting
end

-- One entry back into the inventory, and everything stacked on it after it. Not saved here.
-- Removed (optional) collects where things came off, for the nearby fence re-join in PickUp.
local function TakeBack(Player, Data, Uid, Removed)
	for Index, Entry in ipairs(Data.Placed) do
		if Entry.U == Uid then
			table.remove(Data.Placed, Index)
			RemoveSegmentsOf(Player, Uid)
			local Model = Models[Player][Uid]
			Models[Player][Uid] = nil
			local Resting = Model and RestingOn(Player, Model) or {}
			if Model then
				if Removed then
					table.insert(Removed, Model:GetPivot().Position)
				end
				Model:Destroy()
			end
			Restore(Player, Uid)
			Data.Owned[Entry.I] = (Data.Owned[Entry.I] or 0) + 1

			local OnTop = {}
			for _, Other in ipairs(Data.Placed) do
				if Other.S == Uid or Resting[Other.U] then
					table.insert(OnTop, Other.U)
				end
			end
			for _, Other in ipairs(OnTop) do
				TakeBack(Player, Data, Other, Removed)
			end
			return true
		end
	end
	return false
end

local function PickUp(Player, Uid, Flags)
	Uid = WholeNumber(Uid, 1, 2 ^ 53)
	local Owner, Why = ResolveOwner(Player, Flags)
	if not Owner then
		return Refuse(Why)
	end
	if Bulldozing[Owner] then
		return Refuse("Busy")
	end
	-- Somebody else's decorations come off one at a time, no faster than Timber 2 allows.
	local Cooldown = tonumber(DecorationConfig.HelperPickUpCooldown) or 1.5
	if Owner ~= Player and HelperPickUpAt[Player] and os.clock() - HelperPickUpAt[Player] < Cooldown then
		return Refuse(string.format("Wait %.1fs before picking up another", Cooldown - (os.clock() - HelperPickUpAt[Player])))
	end
	local Data = Cache[Owner]
	if not Uid or not Data or not Models[Owner] then
		return Refuse("Nothing to pick up")
	end
	local Removed = {}
	if not TakeBack(Owner, Data, Uid, Removed) then
		return Refuse("Nothing to pick up")
	end
	if Owner ~= Player then
		HelperPickUpAt[Player] = os.clock()
	end

	-- Whatever was taken away may have been standing between two posts and keeping them apart, so the
	-- fences are joined up again - otherwise moving the bench out of the way left the fence broken until
	-- another post went down. SyncFence skips pairs it already made, so this only fills gaps.
	--
	-- ONLY POSTS NEAR WHAT CAME OFF (v3.9.471). Re-checking every post against every post cost ~50 ms on a
	-- fully fenced island - on every single pick-up, stalling the server for everyone. A segment that
	-- crossed the removed spot has both posts within a fence length of it, so that radius is enough.
	local Plot = GetPlot(Owner)
	if Plot and #Removed > 0 then
		local Radius = FenceReach()
		for _, Model in pairs(Models[Owner]) do
			if DecorationConfig.Items[Model:GetAttribute("DecorId")].Fence then
				local At = Model:GetPivot().Position
				for _, Spot in ipairs(Removed) do
					if Vector3.new(At.X - Spot.X, 0, At.Z - Spot.Z).Magnitude <= Radius then
						SyncFence(Owner, Plot, Model)
						break
					end
				end
			end
		end
	end
	Save(Owner)
	return { Ok = true }
end

-- BULLDOZE (v3.9.467) [Marc: "add a bulldoze option that removes all of your decorations from your
-- island"]. Nothing is lost: each one goes back into the inventory through TakeBack, the same path as a
-- single pick-up - so whatever they were hiding comes back and their fence segments go with them.
local function PickUpAll(Player)
	local Data = Cache[Player]
	if not Data or not Models[Player] then
		return Refuse("Still loading - try again in a moment")
	end
	local Count = #Data.Placed
	if Count == 0 then
		return Refuse("There are no decorations on your island")
	end
	-- Bottom of a stack first or last does not matter: TakeBack returns what stood on a piece with it, and a
	-- uid already taken is simply not found again.
	local Uids = {}
	for _, Entry in ipairs(Data.Placed) do
		table.insert(Uids, Entry.U)
	end
	-- Spread over frames for a full island (v3.9.471); Busy keeps the player's other requests out meanwhile,
	-- and Bulldozing a helper's (v3.9.486). Cleared by Guarded however this ends.
	Bulldozing[Player] = true
	for Index, Uid in ipairs(Uids) do
		TakeBack(Player, Data, Uid)
		if Index % 25 == 0 then
			task.wait()
			-- Left (or reset) meanwhile: their tables are gone, and so is anything to save.
			if Cache[Player] ~= Data or not Models[Player] then
				return Refuse("Something went wrong")
			end
		end
	end
	Save(Player)
	return { Ok = true, Count = Count }
end

-- More than RequestsPerSecond requests in a second is refused - far above anyone placing by hand, far below
-- what a script hammering the remote would send.
local function RateLimited(Player)
	local Now = os.clock()
	local State = Rates[Player]
	if not State or Now - State.Since >= 1 then
		State = { Since = Now, Count = 0 }
		Rates[Player] = State
	end
	State.Count += 1
	return State.Count > (tonumber(DecorationConfig.RequestsPerSecond) or 10)
end

local function Guarded(Handler)
	return function(Player, ...)
		if RateLimited(Player) then
			return Refuse("Slow down")
		end
		if Busy[Player] then
			return Refuse("Busy")
		end
		Busy[Player] = true
		local Ok, Result = pcall(Handler, Player, ...)
		Busy[Player] = nil
		Bulldozing[Player] = nil
		if not Ok then
			warn("[DecorationService] " .. tostring(Result))
			return Refuse("Something went wrong")
		end
		return Result
	end
end

function DecorationService.GetData(Player)
	local Data = Cache[Player]
	if not Data then
		return nil
	end
	local Placed = {}
	for Index, Entry in ipairs(Data.Placed) do
		Placed[Index] = table.clone(Entry)
	end
	return { Owned = table.clone(Data.Owned), Placed = Placed, NextUid = Data.NextUid }
end

-- CREATIVE MODE'S RESTORE (v3.9.463). Without it, decorations bought for free in creative mode were kept
-- when it ended - the wallet was put back, the decorations were not. Rebuilds the island's set: what is
-- placed now comes off (and what it hid comes back), the parked set goes on.
function DecorationService.SetData(Player, Raw)
	local Store = GetStore()
	local Data = Normalize(Raw)
	if Spawned[Player] then
		RemoveAll(Player)
	end
	Cache[Player] = Data
	if Store then
		Save(Player)
	end
	if Spawned[Player] then
		SpawnAll(Player)
	end
	return true
end

-- CREATIVE MODE (v3.9.486) [Marc: "make the \"/creative\" command give every single decoration"]: at least
-- Amount of every decoration, MAX not overwrite. Creative mode parks the real set first (GetData) and puts it
-- back after (SetData), so nothing granted here outlives it. Only the inventory changes - what is placed
-- stays put.
function DecorationService.GrantEach(Player, Amount)
	local Data = Cache[Player]
	if not Data then
		return false
	end
	local N = WholeNumber(Amount, 1, 1e6) or 1
	for Id in pairs(DecorationConfig.Items) do
		Data.Owned[Id] = math.max(Data.Owned[Id] or 0, N)
	end
	Save(Player)
	return true
end

-- /reset-data: the profile has just been wiped to the template. The island's tiles are about to be
-- rebuilt, so what was hidden is simply forgotten rather than put back into tiles that are going away.
function DecorationService.ResetPlayer(Player)
	ClearWorld(Player)
	Cache[Player] = nil
	local Store = GetStore()
	local Data = Normalize(Store and Store.Get(Player, KEY, 1))
	Cache[Player] = Data
	Publish(Player, Data)
end

function DecorationService.Start()
	if IsStarted then
		return
	end
	IsStarted = true
	if DecorationConfig.Enabled == false then
		return
	end

	local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Decorations")
	Folder:WaitForChild("Buy").OnServerInvoke = Guarded(Buy)
	Folder:WaitForChild("Place").OnServerInvoke = Guarded(Place)
	Folder:WaitForChild("PickUp").OnServerInvoke = Guarded(PickUp)
	Folder:WaitForChild("PickUpAll").OnServerInvoke = Guarded(PickUpAll)

	Players.PlayerAdded:Connect(function(Player)
		task.spawn(Load, Player)
	end)
	-- Buying Master Builder raises the island's limit on the spot (v3.9.496). Delayed a moment so RIVET has
	-- marked the pass owned first.
	game:GetService("MarketplaceService").PromptGamePassPurchaseFinished:Connect(function(Player, _, Bought)
		if Bought and Player.Parent then
			task.delay(1, IslandCap, Player)
		end
	end)
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(Load, Player)
	end
	Players.PlayerRemoving:Connect(function(Player)
		-- The models go with the plot folder; only the bookkeeping is ours to drop.
		Cache[Player] = nil
		Models[Player] = nil
		Covers[Player] = nil
		Hidden[Player] = nil
		Segments[Player] = nil
		Spawned[Player] = nil
		Busy[Player] = nil
		Bulldozing[Player] = nil
		Rates[Player] = nil
		HelperPickUpAt[Player] = nil
		Refusals[Player] = nil
	end)
end

return DecorationService
