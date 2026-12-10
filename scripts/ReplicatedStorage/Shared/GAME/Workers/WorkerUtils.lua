-- WorkerUtils.luau
-- Stateless helpers for the workers, shared by the server and the roster menu. Every rule that both
-- sides need to agree on (what a level is worth, what the next worker costs, which resources a type may
-- be pointed at) lives here so WorkerService and the UI can never drift apart.
--
-- API:
--   WorkerUtils.NormalizeWorkerData(Data)        -> { Count, Level, Workers, HutGranted }
--   WorkerUtils.GetWorkerLevel(Data, Index)      -> number (that worker's own level)
--   WorkerUtils.GetTypes()                       -> { TypeDef } (catalog order)
--   WorkerUtils.GetType(TypeId)                  -> TypeDef?
--   WorkerUtils.GetDefaultType()                 -> TypeDef? (first Available)
--   WorkerUtils.GetTypeMax(TypeId)               -> number (workers of this type allowed)
--   WorkerUtils.CountOfType(Data, TypeId)        -> number
--   WorkerUtils.IsValidTarget(TypeId, ItemName)  -> boolean
--   WorkerUtils.GetDefaultTarget(TypeId)         -> string?
--   WorkerUtils.GetTargetIcon(TypeId, ItemName)  -> string (catalog override, else the item's own art)
--   WorkerUtils.GetTargetNodes(ItemName)         -> { [NodeName] = true } (derived from the node catalog)
--   WorkerUtils.GetTargetToolGate(Player, ItemName) -> Tool?, Level? (what the owner still needs, nil if workable)
--   WorkerUtils.GetLevelStats(Level)             -> { WalkSpeed, ChopInterval }
--   WorkerUtils.GetHireCost(CurrentCount, TypeId, Player?) -> number? (nil = cannot hire another)
--   WorkerUtils.GetUpgradeCost(CurrentLevel, Player?)       -> number? (nil = already maxed)
--   WorkerUtils.GetHutTile(Plot)                 -> Model? (the authored hut tile, if owned)
--   WorkerUtils.ResolveSpawnCFrame(HutTile, Index) -> CFrame?
--   WorkerUtils.IsWithinWorkRadius(SpawnPosition, NodePosition) -> boolean

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local WorkerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("WorkerConfig"))
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local DevModeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("DevModeConfig"))

local WorkerUtils = {}

-- ---------------------------------------------------------------------------------------------
-- Worker types
-- ---------------------------------------------------------------------------------------------

function WorkerUtils.GetTypes()
	return WorkerConfig.Types or {}
end

function WorkerUtils.GetType(TypeId)
	if type(TypeId) ~= "string" then
		return nil
	end

	for _, Definition in ipairs(WorkerUtils.GetTypes()) do
		if Definition.Id == TypeId then
			return Definition
		end
	end

	return nil
end

-- The first type a player can actually have. Used for the free hut worker and as the landing place for
-- an old save's untyped workers, so both answers come from the catalog rather than a hardcoded "Lumberjack".
function WorkerUtils.GetDefaultType()
	for _, Definition in ipairs(WorkerUtils.GetTypes()) do
		if Definition.Available ~= false then
			return Definition
		end
	end

	return WorkerUtils.GetTypes()[1]
end

-- Caps are PER TYPE, so five lumberjacks does not stop you hiring a miner.
function WorkerUtils.GetTypeMax(TypeId)
	local Definition = WorkerUtils.GetType(TypeId)
	local Max = Definition and tonumber(Definition.MaxWorkers) or tonumber(WorkerConfig.MaxWorkers)
	return math.max(0, math.floor(Max or 0))
end

function WorkerUtils.GetDefaultTarget(TypeId)
	local Definition = WorkerUtils.GetType(TypeId)
	if not Definition then
		return nil
	end

	if WorkerUtils.IsValidTarget(TypeId, Definition.DefaultTarget) then
		return Definition.DefaultTarget
	end

	local First = (Definition.Targets or {})[1]
	return First and First.Item or nil
end

-- The art for a resource, for the worker's overhead badge and its roster card. A target may carry its
-- own Icon as an OVERRIDE, but the fallback is the item's own image in ItemCatalog - which is where
-- every material's art already lives, so nothing has to be copied into WorkerConfig and a new material
-- is illustrated the moment it has a catalog entry. "" for an item with no art (Iron, Diamond).
function WorkerUtils.GetTargetIcon(TypeId, ItemName)
	local Definition = WorkerUtils.GetType(TypeId)
	for _, Target in ipairs(Definition and Definition.Targets or {}) do
		if Target.Item == ItemName then
			if type(Target.Icon) == "string" and Target.Icon ~= "" then
				return Target.Icon
			end
			break
		end
	end

	local Entry = ItemCatalog.Items and ItemCatalog.Items[ItemName]
	local Image = Entry and Entry.Image
	return type(Image) == "string" and Image or ""
end

function WorkerUtils.IsValidTarget(TypeId, ItemName)
	if type(ItemName) ~= "string" or ItemName == "" then
		return false
	end

	local Definition = WorkerUtils.GetType(TypeId)
	if not Definition then
		return false
	end

	for _, Target in ipairs(Definition.Targets or {}) do
		if Target.Item == ItemName then
			return true
		end
	end

	return false
end

-- Whether a target is hidden until the player has unlocked that material.
--
-- Shared so the panel and the server cannot disagree about which targets are available - the panel
-- hiding it is cosmetic; the server refusing it is what actually holds.
function WorkerUtils.TargetRequiresUnlock(TypeId, ItemName)
	local Definition = WorkerUtils.GetType(TypeId)
	if not Definition then
		return false
	end

	for _, Target in ipairs(Definition.Targets or {}) do
		if Target.Item == ItemName then
			return Target.RequiresUnlock == true
		end
	end

	return false
end

-- Which NODES yield a target item. DERIVED from ResourceNodeCatalog rather than listed in WorkerConfig:
-- "Logs" resolves to Tree and Palm today and would pick up a third wood node the moment one is added,
-- with no edit here and no chance of the two lists drifting.
--
-- Non-interactive nodes are excluded, so a type pointed at Stone gets an EMPTY set rather than a list of
-- rocks no worker can chop - which is exactly the "nothing to do" the Available flag is guarding.
local TargetNodeCache = {}
function WorkerUtils.GetTargetNodes(ItemName)
	if type(ItemName) ~= "string" or ItemName == "" then
		return {}
	end

	local Cached = TargetNodeCache[ItemName]
	if Cached then
		return Cached
	end

	local Set = {}
	for NodeName, Entry in pairs(ResourceNodeCatalog.Nodes or {}) do
		if Entry.Material == ItemName and Entry.Interaction ~= nil then
			Set[NodeName] = true
		end
	end

	TargetNodeCache[ItemName] = Set
	return Set
end

-- THE OWNER'S TOOL GATE ON A TARGET (v3.9.476) [Marc, on the live error report: workers idling for up to
-- sixteen minutes with "tool too low"]. A target can be UNLOCKED - MaterialsUnlocked is set by any grant of
-- the material, a farm dig or a gift as much as a swing - while the owner's axe or pickaxe still cannot
-- break a single node that yields it. A worker sent there stands idle (WorkerService.OwnerCanBreak), and the
-- panel offered it like any other target.
--
-- Returns the tool and level the owner still needs, or nil when at least one kind of node yielding the item
-- can be broken now (or none is gated at all). The LOWEST level of any yielding node, so the hint names the
-- first upgrade that helps. ResourceNodeUtils.CanPlayerBreak is the one rule, shared with the chop path;
-- required lazily so this module never joins its load chain.
function WorkerUtils.GetTargetToolGate(Player, ItemName)
	local ResourceNodeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))
	local Tool, Level = nil, nil
	for NodeName in pairs(WorkerUtils.GetTargetNodes(ItemName)) do
		if ResourceNodeUtils.CanPlayerBreak(Player, NodeName) then
			return nil
		end
		local Entry = ResourceNodeCatalog.Nodes[NodeName]
		local Needed = Entry and tonumber(Entry.RequiredToolLevel)
		if Needed and (not Level or Needed < Level) then
			Tool, Level = Entry.RequiredTool or "Axe", Needed
		end
	end
	return Tool, Level
end

-- HOW MANY OF A TYPE THE PLAYER HAS HIRED. Both callers price a hire off this, so it answers about
-- HIRES - and a Phone-A-Worker guest is not one.
--
-- Counting them made a two-minute visitor push the permanent ladder up a rung, so the same lumberjack
-- cost more while a guest happened to be standing there; and because GetHireCost returns nil at the
-- cap, a crew one short of full could not hire at all until the guest expired. Normalize already
-- exempts them from the per-type cap for exactly this reason - this is the same rule, applied to the
-- price and the slot.
function WorkerUtils.CountOfType(Data, TypeId)
	local Count = 0
	for _, Entry in ipairs(type(Data) == "table" and Data.Workers or {}) do
		if Entry.Type == TypeId and Entry.ExpiresAt == nil then
			Count += 1
		end
	end
	return Count
end

-- ---------------------------------------------------------------------------------------------
-- Profile data
-- ---------------------------------------------------------------------------------------------

-- Workers is one { Type, Target, Level } record per hired worker, in roster order. It is saved player
-- property sitting OUTSIDE the inventory, so it is normalized defensively - a malformed entry or a type
-- that no longer exists in the catalog would otherwise survive a save and be acted on verbatim.
--
-- Stored is GONE (v1.8.0) and is deliberately not carried through: a worker's yield now lands in the
-- player's inventory on the swing, so the hut holds nothing. WorkerService grants out any leftover
-- Stored from an older profile ONCE on load before it stops being read - dropping it here silently
-- would destroy materials the player had already earned.
--
-- LEVEL IS PER WORKER (v1.7.1). The top-level Level is now DERIVED - the highest level any of the
-- player's workers has reached. Nothing should write it; write the level on the worker.
--
-- MIGRATION: a profile saved before v1.7.0 has only Count, and one saved before v1.7.1 has a crew-wide
-- Level and no per-worker levels. Count expands into records of the default type at its default target,
-- and a record with no Level inherits the old crew-wide value - so an existing crew comes back as
-- lumberjacks at the level they were already paid up to, rather than vanishing or being reset to 1.
-- Count is still WRITTEN on every normalize (always #Workers) so anything reading it keeps working; it
-- is no longer read as the source of truth.
function WorkerUtils.NormalizeWorkerData(Data)
	local Normalized = {
		Count = 0,
		Level = 1,
		Workers = {},
		HutGranted = false,
	}

	if type(Data) ~= "table" then
		return Normalized
	end

	local MaxLevel = math.max(1, WorkerConfig.MaxLevel)
	-- The old crew-wide value, kept only as the level a pre-v1.7.1 record inherits.
	local LegacyLevel = math.clamp(math.floor(tonumber(Data.Level) or 1), 1, MaxLevel)
	Normalized.HutGranted = Data.HutGranted == true

	-- Counted per type as the list is walked, so a save holding more of a type than the cap allows is
	-- trimmed rather than spawning a crowd the menu has no slots for.
	local PerType = {}
	local Now = os.time()
	local function Accept(TypeId, TargetItem, Level, ExpiresAt)
		local Definition = WorkerUtils.GetType(TypeId)
		if not Definition then
			return
		end

		-- TEMPORARY WORKERS expire by WALL CLOCK, and are dropped here rather than by a timer.
		--
		-- The roster is saved, so a timer is the wrong tool: a player who disconnects mid-boost, or a
		-- server that restarts, would leave the extra worker on the save forever. Every read of the
		-- roster passes through this function, so an expired hire simply stops existing - on rejoin,
		-- after a crash, however it is reached.
		ExpiresAt = tonumber(ExpiresAt)
		if ExpiresAt and Now >= ExpiresAt then
			return
		end

		-- A temporary worker does NOT count against the per-type cap.
		--
		-- The cap is what refuses a hire, so counting them would make the boost do nothing at all for a
		-- player with a full crew - which is exactly the player most likely to buy one.
		if not ExpiresAt then
			local Used = (PerType[TypeId] or 0) + 1
			if Used > WorkerUtils.GetTypeMax(TypeId) then
				return
			end
			PerType[TypeId] = Used
		end

		if not WorkerUtils.IsValidTarget(TypeId, TargetItem) then
			TargetItem = WorkerUtils.GetDefaultTarget(TypeId)
		end

		table.insert(Normalized.Workers, {
			Type = TypeId,
			Target = TargetItem,
			Level = math.clamp(math.floor(tonumber(Level) or LegacyLevel), 1, MaxLevel),
			-- Carried through, or the next save would write the worker back as permanent.
			ExpiresAt = ExpiresAt,
		})
	end

	if type(Data.Workers) == "table" then
		for _, Entry in ipairs(Data.Workers) do
			if type(Entry) == "table" then
				Accept(Entry.Type, Entry.Target, Entry.Level, Entry.ExpiresAt)
			end
		end
	else
		local Legacy = math.max(0, math.floor(tonumber(Data.Count) or 0))
		local Default = WorkerUtils.GetDefaultType()
		if Default then
			for _ = 1, Legacy do
				Accept(Default.Id, WorkerUtils.GetDefaultTarget(Default.Id), LegacyLevel)
			end
		end
	end

	Normalized.Count = #Normalized.Workers

	-- DERIVED, never written by a caller: the crew's best level, kept as a single number for anything
	-- that wants to describe the crew at a glance. A player with no workers still reads 1 rather than 0.
	Normalized.Level = 1
	for _, Entry in ipairs(Normalized.Workers) do
		if Entry.Level > Normalized.Level then
			Normalized.Level = Entry.Level
		end
	end

	return Normalized
end

function WorkerUtils.GetWorkerLevel(Data, Index)
	local Entry = type(Data) == "table" and type(Data.Workers) == "table" and Data.Workers[Index] or nil
	return Entry and math.max(1, math.floor(tonumber(Entry.Level) or 1)) or 1
end

-- Falls back to the nearest defined level rather than erroring, so a config edit that shortens the
-- Levels table cannot brick a save that already sits above it.
function WorkerUtils.GetLevelStats(Level)
	local Levels = WorkerConfig.Levels or {}
	local Wanted = math.max(1, math.floor(tonumber(Level) or 1))

	local Stats = Levels[Wanted]
	if not Stats then
		for Index = Wanted, 1, -1 do
			Stats = Levels[Index]
			if Stats then
				break
			end
		end
	end

	Stats = Stats or {}

	return {
		WalkSpeed = math.max(1, tonumber(Stats.WalkSpeed) or 12),
		ChopInterval = math.max(0.1, tonumber(Stats.ChopInterval) or 1.2),
	}
end

-- Cost of the NEXT worker OF A TYPE. nil means there is no next worker: either that type's count cap or
-- the end of its cost list, whichever comes first. CurrentCount is the count of THAT type, not the
-- player's whole crew.
-- PLAYER IS OPTIONAL AND ONLY /dev READS IT (v3.8.55). The caps above it are untouched by dev mode:
-- a cheap worker is still a worker, and MaxWorkers is a design limit rather than a price.
function WorkerUtils.GetHireCost(CurrentCount, TypeId, Player)
	local Count = math.max(0, math.floor(tonumber(CurrentCount) or 0))
	local Definition = TypeId and WorkerUtils.GetType(TypeId) or nil

	local Max = Definition and tonumber(Definition.MaxWorkers) or tonumber(WorkerConfig.MaxWorkers)
	if Count >= math.max(0, Max or 0) then
		return nil
	end

	local Costs = (Definition and Definition.HireCosts) or WorkerConfig.HireCosts or {}
	local Cost = Costs[Count + 1]
	if type(Cost) ~= "number" then
		return nil
	end

	return math.max(0, math.floor(DevModeConfig.Price(Player, Cost)))
end

function WorkerUtils.GetUpgradeCost(CurrentLevel, Player)
	local Level = math.max(1, math.floor(tonumber(CurrentLevel) or 1))
	if Level >= math.max(1, WorkerConfig.MaxLevel) then
		return nil
	end

	local Cost = (WorkerConfig.UpgradeCosts or {})[Level]
	if type(Cost) ~= "number" then
		return nil
	end

	return math.max(0, math.floor(DevModeConfig.Price(Player, Cost)))
end

-- The hut tile, or nil if the player does not own it - which is the gate for having workers at all.
function WorkerUtils.GetHutTile(Plot)
	if typeof(Plot) ~= "Instance" then
		return nil
	end

	local LandFolder = Plot:FindFirstChild("Land")
	if not LandFolder then
		return nil
	end

	local Tile = LandFolder:FindFirstChild(WorkerConfig.HutCoords)
	if Tile and Tile:IsA("Model") then
		return Tile
	end

	return nil
end

-- Where a worker stands when it has nothing to do.
--
-- Prefers the authored WorkerSpawn part. Without one it has to FIND open ground on the tile, and the
-- obvious version of that - raycast down at the tile centre - drops rigs onto the hut ROOF, because
-- the topmost hit at the middle of a tile with a building on it IS the building. So candidate points
-- are tested in a ring and a hit is only accepted if it lands within OpenGroundRise of the tile
-- floor, the same "structures are not ground" rule the buy pads use.
--
-- Index fans multiple rigs sideways so they never spawn inside each other and shove one another off.
-- The fan ALTERNATES (0, +1, -1, +2, -2) and every position it produces is checked for ground before
-- it is used. Marching one way instead put worker 5 sixteen studs out - off the far edge of the
-- 30-stud hut tile, over the gap to the next one - so it spawned with nothing underneath it and fell
-- the moment physics took it. That is the "workers fall when they spawn in" report. Alternating halves
-- the worst-case reach to 8 studs, and a candidate that still finds no floor is pulled back toward the
-- pad rather than used: a crowded hut gives up SPACING before it gives up ground.
function WorkerUtils.ResolveSpawnCFrame(HutTile, Index)
	if typeof(HutTile) ~= "Instance" or not HutTile:IsA("Model") then
		return nil
	end

	local Spacing = tonumber(WorkerConfig.SpawnSpacingStuds) or 4
	local MaxRise = tonumber(WorkerConfig.OpenGroundRise) or 3
	local PerRow = math.max(1, math.floor(tonumber(WorkerConfig.SpawnRowSlots) or 5))
	local Slot = math.max(0, (tonumber(Index) or 1) - 1)

	-- THE FAN WRAPS INTO ROWS rather than reaching ever further along one line (v2.5.1). A single line
	-- runs out of tile: slot 8 wants to sit 16 studs out, finds no floor there, and the {full, half, 0}
	-- ladder below drops it onto 8 - which is slot 4's position, so the two rigs stand inside each other.
	-- Measured with a full crew of ten (5 Lumberjacks + 5 Miners): slots 8 and 10 both collapsed onto
	-- ground another worker already had, leaving the closest pair 1.8 studs apart. It never showed before
	-- because it takes eight workers to reach, and because the fan was only ever used at SPAWN, where the
	-- rigs walk off immediately - it became visible when idle workers started parking on their own slots.
	--
	-- Rows keep every slot inside reach that is known to have floor: the widest column is now 8 studs out
	-- instead of 20, so the ladder goes back to being a last resort rather than the normal path.
	--
	-- ROWS EXTEND IN FRONT OF THE PAD, NOT BEHIND IT. Probed on the authored hut tile: the ground in
	-- front is open terrain at every offset out to 10 studs either side, while BEHIND is the coolhouse.
	-- Four studs back from the pad centre the downward probe lands on the ROOF, 17.2 studs up, which is
	-- correctly rejected as "not ground" - and the slot then falls all the way back to the pad itself, on
	-- top of worker 1. Eight studs back is roof across almost the whole width. Behind the pad is simply
	-- not somewhere a second row fits.
	--
	-- Alternate rows are staggered half a slot sideways: it packs them tighter and stops a row-1 slot
	-- lining up directly in front of its row-0 neighbour.
	local Column = Slot % PerRow
	local Rank = math.floor(Slot / PerRow)
	local Fan = math.ceil(Column / 2) * ((Column % 2 == 1) and 1 or -1) * Spacing
		+ ((Rank % 2 == 1) and (Spacing * 0.5) or 0)
	local Depth = Rank * Spacing

	-- Full offset, then half, then back into the first row, then the pad itself. Depth is given up
	-- ALONGSIDE the fan, so a row that runs out of floor collapses inward rather than off the edge of the
	-- tile - the same "give up spacing before giving up ground" rule the fan itself follows.
	local Attempts = { { Fan, Depth }, { Fan * 0.5, Depth }, { Fan, 0 }, { Fan * 0.5, 0 }, { 0, 0 } }

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = { HutTile }
	-- Only what a rig can actually stand on. A raycast hits non-collidable parts by default, and the
	-- WorkerSpawn pad is itself one of them, so without this the fan seats rigs on decoration.
	Params.RespectCanCollide = true

	-- The height a rig's ROOT should sit at above whatever is under Point, or nil if what is under it
	-- is not the tile floor. ReferenceY carries the same "structures are not ground" rule the ring
	-- search below uses, so a fan position over the hut roof is rejected instead of spawning on it.
	local function StandY(Point, ReferenceY)
		local Result = workspace:Raycast(Point + Vector3.new(0, 60, 0), Vector3.new(0, -120, 0), Params)
		if Result and math.abs(Result.Position.Y - ReferenceY) <= MaxRise then
			return Result.Position.Y + 3
		end
		return nil
	end

	local SpawnPart = HutTile:FindFirstChild(WorkerConfig.HutSpawnPartName, true)
	if SpawnPart and SpawnPart:IsA("BasePart") then
		local Base = SpawnPart.CFrame * CFrame.new(0, (SpawnPart.Size.Y / 2) + 3, 0)
		local Rotation = Base - Base.Position
		local PadY = SpawnPart.Position.Y + (SpawnPart.Size.Y / 2)

		for _, Attempt in ipairs(Attempts) do
			local Point = (Base * CFrame.new(Attempt[1], 0, Attempt[2])).Position
			local Y = StandY(Point, PadY)
			if Y then
				-- Seated on the surface actually found rather than held at the pad's own height, so a
				-- rig fanned onto sloped or slightly raised ground still starts standing on it.
				return CFrame.new(Point.X, Y, Point.Z) * Rotation
			end
		end

		return Base
	end

	local Floor = HutTile.PrimaryPart or HutTile:FindFirstChildWhichIsA("BasePart", true)
	if not Floor then
		return nil
	end

	local FloorY = Floor.Position.Y + (Floor.Size.Y / 2)
	local Radius = tonumber(WorkerConfig.SpawnSearchRadius) or 11

	local Candidates = { Vector2.zero }
	for Step = 0, 7 do
		local Angle = (math.pi / 4) * Step
		table.insert(Candidates, Vector2.new(math.cos(Angle) * Radius, math.sin(Angle) * Radius))
	end

	for _, Candidate in ipairs(Candidates) do
		local X = Floor.Position.X + Candidate.X
		local Z = Floor.Position.Z + Candidate.Y

		-- The fan is applied and re-checked HERE, not multiplied onto the winner afterwards. Offsetting
		-- a validated point without testing it again is exactly how the old version handed back a ring
		-- position it had just proved was ground and then slid the rig straight off it.
		for _, Attempt in ipairs(Attempts) do
			local Y = StandY(Vector3.new(X + Attempt[1], FloorY, Z + Attempt[2]), FloorY)
			if Y then
				return CFrame.new(X + Attempt[1], Y, Z + Attempt[2])
			end
		end
	end

	-- Every candidate was covered by a structure. The tile floor is still better than a rooftop.
	return CFrame.new(Floor.Position.X, FloorY + 3, Floor.Position.Z)
end

function WorkerUtils.IsWithinWorkRadius(SpawnPosition, NodePosition)
	local Radius = tonumber(WorkerConfig.WorkRadius) or 0
	if Radius <= 0 then
		return true -- 0 = the whole island
	end

	if typeof(SpawnPosition) ~= "Vector3" or typeof(NodePosition) ~= "Vector3" then
		return true
	end

	return (SpawnPosition - NodePosition).Magnitude <= Radius
end

return WorkerUtils
