-- ItemSpawnService.luau
-- Server-authoritative rare props that appear on a player's own plots. Currently just the Bomb:
-- chop it and it detonates, felling every tree in a radius and paying out far more than chopping
-- them by hand would have.
--
-- The server decides everything: whether something spawns, where, who owns it, whether a pop request
-- is legitimate, and what the payout is. The client only renders and asks.
--
-- WORLD CONTRACT (see Shared.CONFIG.World.ItemSpawnConfig):
--   Spawned under workspace.GAME.Plots.<Player>, tagged <TagPrefix><ItemName>, carrying
--   "SpawnOwner" and, on detonation, "Exploded". Clients watch those rather than needing a VFX remote.
--
-- REMOTES (pre-created under Communication.GAME.ItemSpawns):
--   PopItem (RemoteEvent) client->server: (Item) "I chopped this".
--
-- API:
--   ItemSpawnService.Start()
--   ItemSpawnService.SpawnNamed(Player, ItemName, AvoidPoints) -> Item?, Reason?
--   ItemSpawnService.GetItemNames() -> { string }
--   ItemSpawnService.UnloadPlayer(Player)
--
-- SpawnNamed exists for the /spawn-powerups developer command, which needs a NAMED item on demand
-- rather than the weighted roll. It is the same spawn path - scaling, seating, the hit-count roll,
-- the tag, the despawn timer and the ActiveItems bookkeeping all still happen - so a commanded item
-- is indistinguishable from a rolled one once it is on the ground. It deliberately does NOT check
-- MaxActivePerPlayer: that cap exists to stop the island filling up on its own, and a developer
-- asking for one of everything is not that. The natural roll keeps checking it, so it simply will
-- not add more while commanded items are still out.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")

local GameFolder = script:FindFirstAncestor("GAME")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local ResourceNodeService = require(GameFolder:WaitForChild("Resources"):WaitForChild("ResourceNodeService"))

-- Resolved lazily, the same way MeteorEventService and MagicEventService do it. Defaults to FALSE when
-- the service is missing, so a broken require means spawns carry on for everyone rather than stopping.
local CachedTutorialService = nil

local function IsInTutorial(Player)
	if CachedTutorialService == nil then
		local Module = GameFolder:FindFirstChild("Progression")
		Module = Module and Module:FindFirstChild("TutorialService")
		local Ok, Service = pcall(function()
			return Module and require(Module)
		end)
		CachedTutorialService = (Ok and Service) or false
	end

	return CachedTutorialService ~= false and CachedTutorialService.IsInTutorial(Player) == true
end
local ItemSpawnConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("ItemSpawnConfig"))
local PlotExpansionConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlotExpansionConfig"))
local ResourceNodeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))

-- Achievements go through a SHIM rather than the manager directly.
--
-- Requiring the manager at the top of a service puts it in that service's critical path, and
-- it runs code at module scope - so anything wrong in it takes this service down and the
-- bootstrap with it. The shim resolves lazily and swallows failures.
local Achievements = require(script:FindFirstAncestor("GAME"):WaitForChild("Progression"):WaitForChild("Achievements"))

-- UpgradesService, resolved LAZILY to avoid a load-time cycle: it requires InventoryService, which
-- reaches back across the GAME folder on its payout path.
local CachedUpgradesService = nil

local function GetUpgradesService()
	if CachedUpgradesService == nil then
		local Progression = GameFolder and GameFolder:FindFirstChild("Progression")
		local Module = Progression and Progression:FindFirstChild("UpgradesService")
		CachedUpgradesService = Module and require(Module) or false
	end

	return CachedUpgradesService or nil
end

local ItemSpawnService = {}

local IsStarted = false
local PopRemote = nil
local HitRemote = nil
local ActiveItems = {} -- Player -> { Item -> true }
-- Whether the first spawn roll has happened, so it can use its own timing.
local RolledOnce = false

local function GetPlot(Player)
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	return Plots and Plots:FindFirstChild(Player.Name)
end

local function CountActive(Player)
	local Set = ActiveItems[Player]
	if not Set then
		return 0
	end

	local Count = 0
	for Item in pairs(Set) do
		if Item.Parent then
			Count += 1
		else
			Set[Item] = nil
		end
	end
	return Count
end

-- Weighted pick across whatever is defined. Relative weights, sorted for a deterministic result.
local function PickItemName()
	local Names = {}
	local Total = 0

	for Name, Entry in pairs(ItemSpawnConfig.Items) do
		local Weight = math.max(0, tonumber(Entry.Weight) or 0)
		if Weight > 0 then
			Names[#Names + 1] = Name
			Total += Weight
		end
	end

	if Total <= 0 then
		return nil
	end

	table.sort(Names)
	local Roll = math.random() * Total

	for _, Name in ipairs(Names) do
		Roll -= math.max(0, tonumber(ItemSpawnConfig.Items[Name].Weight) or 0)
		if Roll <= 0 then
			return Name
		end
	end

	return Names[1]
end

-- Reused across every placement attempt; only the filter list changes, so this is built once rather
-- than per raycast. INCLUDE, not Exclude: the probe below must only ever be able to hit the tile it is
-- asking about.
local SurfaceParams = RaycastParams.new()
SurfaceParams.FilterType = Enum.RaycastFilterType.Include
SurfaceParams.IgnoreWater = true

-- Picks a spot on a tile the player actually owns. Tries a few random points and rejects any that
-- land too close to a resource node, so a bomb never spawns buried inside a tree.
local function FindSpawnPoint(Plot, AvoidPoints, Separation)
	-- Tiles live in Plot.Land, NOT as direct children of the plot. A player plot is
	-- { Origin (Part), Owner (ObjectValue), Land (Folder) }, and every coord Model hangs off Land.
	-- Iterating the plot's own children finds no tiles at all, which is why nothing ever spawned.
	local LandFolder = Plot:FindFirstChild("Land")
	if not LandFolder then
		return nil
	end

	local Notable = ItemSpawnConfig.SkipNotablePlots ~= false
		and PlotExpansionConfig.NotablePlots or nil

	local Tiles = {}
	for _, Child in ipairs(LandFolder:GetChildren()) do
		-- Plots with a building on them are skipped: placement only avoids resource nodes, so a bomb
		-- could otherwise land inside a structure, and those tiles have few trees to clear anyway.
		-- Excluded coords are filtered here alongside the notable ones, so a tile on the list is never
		-- a candidate rather than being rejected attempt by attempt - which would quietly eat the
		-- placement budget and make spawns fail on crowded islands.
		local Excluded = (ItemSpawnConfig.ExcludedPlots or {})[Child.Name] == true
		if Child:IsA("Model") and Child.PrimaryPart and not Excluded and not (Notable and Notable[Child.Name]) then
			Tiles[#Tiles + 1] = Child
		end
	end

	if #Tiles == 0 then
		return nil
	end

	local MinDistance = ItemSpawnConfig.MinDistanceFromNodes or 8

	for _ = 1, ItemSpawnConfig.PlacementAttempts or 12 do
		local Tile = Tiles[math.random(1, #Tiles)]
		local Land = Tile.PrimaryPart

		-- Inset so the item never straddles a tile edge.
		local HalfX = math.max(1, (Land.Size.X / 2) - 4)
		local HalfZ = math.max(1, (Land.Size.Z / 2) - 4)
		local RangeX = math.max(1, math.floor(HalfX * 100))
		local RangeZ = math.max(1, math.floor(HalfZ * 100))
		local Point = Land.CFrame * CFrame.new(
			math.random(-RangeX, RangeX) / 100,
			0,
			math.random(-RangeZ, RangeZ) / 100
		)

		-- THE REAL SURFACE, NOT THE TILE'S COLLISION BOX (v3.9.71).
		--
		-- This used to be the box top and nothing else - Land.Position.Y + Land.Size.Y / 2 - on the
		-- assumption that a tile's PrimaryPart top face IS the ground. IT IS NOT. Every tile carries a
		-- terrain MESH on top of that box, and the mesh is what players, workers and the eye all treat as
		-- the ground.
		--
		-- MEASURED on five Lucky Blocks from one button press: every one seated exactly on the box top,
		-- and four were therefore below the visible ground by PRECISELY the mesh's height above the box -
		-- 1.00, 1.00, 3.48 and 4.03 studs. The fifth looked correct only because its mesh happened to be
		-- flush there (-0.01). That exact correspondence is what identified this line: the seating maths
		-- further down is right, it was being handed the wrong plane to seat against.
		--
		-- INCLUDE-FILTERED TO THIS TILE, so the probe cannot hit a worker walking past, an item already
		-- on the ground, or a player standing on the spot.
		--
		-- STARTED ONLY SurfaceProbeUpStuds ABOVE THE BOX, and floors only. A tile's own resource nodes are
		-- inside it and therefore includable, so a probe dropped from far overhead would happily seat an
		-- item on a tree canopy; starting low and rejecting anything that is not facing up keeps it on
		-- ground. Falls back to the box top if nothing is hit, which is the old behaviour.
		local BoxTop = Land.Position.Y + (Land.Size.Y / 2)
		local Surface = Vector3.new(Point.Position.X, BoxTop, Point.Position.Z)

		local ProbeUp = math.max(1, tonumber(ItemSpawnConfig.SurfaceProbeUpStuds) or 12)
		local ProbeDown = math.max(1, tonumber(ItemSpawnConfig.SurfaceProbeDownStuds) or 16)

		SurfaceParams.FilterDescendantsInstances = { Tile }
		local SurfaceHit = workspace:Raycast(
			Vector3.new(Point.Position.X, BoxTop + ProbeUp, Point.Position.Z),
			Vector3.new(0, -(ProbeUp + ProbeDown), 0),
			SurfaceParams)

		if SurfaceHit and SurfaceHit.Normal.Y >= 0.5 then
			Surface = SurfaceHit.Position
		end

		-- Kept clear of items ALREADY out. Spacing was only ever measured against nodes, which was
		-- fine while one item existed at a time; with several allowed they could otherwise spawn on
		-- top of each other. Checked HERE, before the node walk, so a rejection abandons the whole
		-- placement attempt rather than skipping a single node.
		--
		-- SEPARATION OVERRIDES THE CONFIG GAP when a caller passes one. It used to be ignored here and
		-- only applied to AvoidPoints below, so a caller asking for tighter spacing still got the full
		-- 18 studs against everything already on the ground - which is why the Lucky Button could not
		-- place its last blocks however hard it retried.
		local ItemGap = tonumber(Separation) or tonumber(ItemSpawnConfig.MinDistanceFromItems) or 18
		local TooCloseToItem = false
		for Existing in pairs(ActiveItems[Player] or {}) do
			if Existing.Parent then
				local Ok, ExistingPosition = pcall(function()
					return Existing:GetPivot().Position
				end)
				if Ok then
					local Gap = Vector3.new(ExistingPosition.X - Surface.X, 0, ExistingPosition.Z - Surface.Z)
					if Gap.Magnitude < ItemGap then
						TooCloseToItem = true
						break
					end
				end
			end
		end

		if TooCloseToItem then
			continue
		end

		local MaxDistance = tonumber(ItemSpawnConfig.MaxDistanceFromNodes) or math.huge

		local TooClose = false
		local NearAny = false

		for _, Descendant in ipairs(Tile:GetDescendants()) do
			if Descendant:IsA("Model") and ResourceNodeUtils.GetNodeNameFromInstance(Descendant) then
				local Ok, NodePosition = pcall(function()
					return Descendant:GetPivot().Position
				end)
				if Ok then
					local Flat = Vector3.new(NodePosition.X - Surface.X, 0, NodePosition.Z - Surface.Z)

					if Flat.Magnitude < MinDistance then
						TooClose = true
						break
					end
					-- Near enough to at least one node to be worth detonating.
					if Flat.Magnitude <= MaxDistance then
						NearAny = true
					end
				end
			end
		end

		-- Clear of anything already placed in the SAME call. FindSpawnPoint has no memory between calls,
		-- which is fine for a roll that places one item at a time but not for a command that places one of
		-- every kind at once - without this the bomb and the lucky block can land on the same square metre.
		local Crowded = false
		if AvoidPoints and Separation and Separation > 0 then
			for _, Other in ipairs(AvoidPoints) do
				local Flat = Vector3.new(Other.X - Surface.X, 0, Other.Z - Surface.Z)
				if Flat.Magnitude < Separation then
					Crowded = true
					break
				end
			end
		end

		if not TooClose and NearAny and not Crowded then
			return Surface
		end
	end

	return nil
end

-- ForcedName is the developer command asking for one SPECIFIC item; the natural roll passes nothing
-- and takes the weighted pick. Returns the Item so a caller placing several can space them apart.
local function SpawnItem(Player, ForcedName, AvoidPoints, Separation, FlyFrom, FlyIndex)
	local Plot = GetPlot(Player)
	if not Plot then
		return nil, "NoPlot"
	end

	local ItemName = ForcedName or PickItemName()
	local Entry = ItemName and ItemSpawnConfig.Items[ItemName]
	if not Entry then
		return nil, ForcedName and "UnknownItem" or "NothingConfigured"
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(ItemSpawnConfig.AssetFolder)
	local Template = Folder and Folder:FindFirstChild(ItemName)
	if not Template then
		return nil, "NoAsset"
	end

	-- Spacing is only ever a PREFERENCE. An island too crowded to seat this item away from the ones
	-- already placed should still GET its item, so the spaced attempt falls back to an unspaced one -
	-- the same ladder the worker separation and the spawn fan use, for the same reason.
	local Point = FindSpawnPoint(Plot, AvoidPoints, Separation)
	if not Point and AvoidPoints then
		Point = FindSpawnPoint(Plot)
	end
	if not Point then
		return nil, "NoSpace"
	end

	local Item = Template:Clone()

	-- Inert: it is a prop, not physics. Left queryable so it does not disappear from raycasts.
	for _, Descendant in ipairs(Item:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.Anchored = true
			Descendant.CanCollide = false
			Descendant.CanTouch = false
		end
	end

	-- Scaled BEFORE seating, so the resting height is measured against the final size rather than the
	-- authored one - otherwise a shrunk model floats.
	-- RELATIVE to whatever the model was authored at. Model:ScaleTo sets an ABSOLUTE scale, and this
	-- bomb ships at 0.147, so passing 0.75 straight in would scale it UP roughly fivefold rather than
	-- shrinking it. Multiplying by the current scale makes the config value mean what it reads like.
	local Scale = tonumber(Entry.Scale) or 1
	if Scale ~= 1 then
		pcall(function()
			Item:ScaleTo(Item:GetScale() * Scale)
		end)
	end

	-- Seated so the model rests ON the surface rather than half-sunk into it. The hover is applied
	-- client-side on top of this, so the server's position stays the true resting point.
	local _, Size = Item:GetBoundingBox()
	-- Lifted by the distance from the model's PIVOT to its lowest point, not by half its height.
	--
	-- Half-height assumes the pivot sits at the centre, which is true for a bomb but not for a tall
	-- carved post: the totem's pivot is 0.89 studs above its base while the model is 19.7 tall, so it
	-- was floating nine studs in the air and out of reach.
	local Pivot = Item:GetPivot().Position
	local Lowest = Pivot.Y
	for _, Descendant in ipairs(Item:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Lowest = math.min(Lowest, Descendant.Position.Y - (Descendant.Size.Y / 2))
		end
	end

	local BaseOffset = Pivot.Y - Lowest
	Item:PivotTo(CFrame.new(Point + Vector3.new(0, BaseOffset + (ItemSpawnConfig.GroundOffset or 0), 0)))

	Item:SetAttribute("SpawnOwner", Player.Name)

	-- WHERE IT FLEW FROM, when something threw it rather than it simply appearing.
	--
	-- The server still places it at its FINAL position - the flight is a client-side flourish over the
	-- top, so the item's real position is correct from the first frame for everyone, including players
	-- who never see the animation.
	--
	-- Staggered by index so five do not leave in one clump.
	if typeof(FlyFrom) == "Vector3" then
		Item:SetAttribute("FlyFrom", FlyFrom)
		Item:SetAttribute("FlyIndex", tonumber(FlyIndex) or 0)
	end

	-- Hit count rolled once, on the SERVER, when the item appears. Rolling per hit would let the
	-- count drift; rolling on the client would let a player pick themselves an easy block.
	if Entry.Interaction == "Hit" then
		local Min = math.max(1, math.floor(tonumber(Entry.MinHits) or 1))
		local Max = math.max(Min, math.floor(tonumber(Entry.MaxHits) or Min))
		local Hits = math.random(Min, Max)
		Item:SetAttribute("HitsRemaining", Hits)
		Item:SetAttribute("HitsTotal", Hits)
		-- The authored scale, so the client can grow it RELATIVE to this rather than to 1.
		Item:SetAttribute("BaseScale", Item:GetScale())
	end

	Item.Parent = Plot
	CollectionService:AddTag(Item, (ItemSpawnConfig.TagPrefix or "ItemSpawn_") .. ItemName)

	ActiveItems[Player] = ActiveItems[Player] or {}
	ActiveItems[Player][Item] = true

	-- Clears itself if the player never uses it, so the island does not slowly fill up.
	local Despawn = tonumber(ItemSpawnConfig.DespawnSeconds) or 0
	if Despawn > 0 then
		Debris:AddItem(Item, Despawn)
	end

	return Item
end

-- Hands a power to the player.
--
-- Resolved lazily rather than required at the top, so ItemSpawns does not depend on Powers loading
-- first. NOT wrapped in a silent fallback: if the service is missing the player should be told the
-- power failed, not quietly given nothing - the axe gate taught that lesson.
local PowerServiceModule = nil
local function GetPowerService()
	if PowerServiceModule then
		return PowerServiceModule
	end

	local Ok, Module = pcall(function()
		return require(GameFolder:WaitForChild("Powers"):WaitForChild("PowerService"))
	end)

	if Ok and type(Module) == "table" then
		PowerServiceModule = Module
	else
		warn("ItemSpawnService: PowerService could not be resolved, so powers cannot be granted")
	end

	return PowerServiceModule
end

local function GrantPower(Player, PowerName)
	if not PowerName then
		return
	end

	local Service = GetPowerService()
	if Service then
		Service.Grant(Player, PowerName)
	end
end

-- Resolves an item's config entry from its tag.
local function GetEntryFor(Item)
	local Prefix = ItemSpawnConfig.TagPrefix or "ItemSpawn_"
	for _, Tag in ipairs(CollectionService:GetTags(Item)) do
		if Tag:sub(1, #Prefix) == Prefix then
			local Name = Tag:sub(#Prefix + 1)
			return ItemSpawnConfig.Items[Name], Name
		end
	end
	return nil, nil
end

-- Which achievement an item advances when it is destroyed.
--
-- Keyed off the item's own name rather than a list held at a call site, so adding a spawnable later
-- means adding it to this table and nothing else.
--
-- This USED to live inside OnPop only. OnPop is the walk-into path, and the only item that takes it
-- is the Bomb - which is not in this table. Both items that ARE in it are Interaction = "Hit", so
-- they break through Detonate and the counting never ran for either of them.
local AchievementForItem = {
	LuckyBlock = "LuckyBlocksDestroyed",
	Totem = "TotemsDestroyed",
}

local function CountDestroyed(Player, ItemName)
	local Achievement = AchievementForItem[ItemName]
	if Achievement then
		Achievements.Advance(Player, Achievement, 1)
	end
end

-- Everything that happens when a hit-based item finally breaks.
local function Detonate(Player, Item, Entry, ItemName)
	-- Guarded on the attribute rather than trusted from the caller: ApplyHit and BreakHitItemsNear can
	-- both reach a given item, and a block finished by a bomb in the same frame it took its last swing
	-- would otherwise count twice.
	if Item:GetAttribute("Exploded") then
		return
	end

	Item:SetAttribute("Exploded", true)

	-- Counted here, at the single point where a hit-based item is confirmed destroyed. Covers a player
	-- landing the last swing AND a bomb blast breaking it outright, which is the behaviour a blast is
	-- meant to have - it rewards as if the block had been broken by hand.
	CountDestroyed(Player, ItemName)

	-- Rolled HERE, not on the client, so the reward cannot be chosen by the player.
	local Rewards = Entry.Rewards or {}
	local Total = 0
	for _, R in ipairs(Rewards) do
		Total += (tonumber(R.Weight) or 0)
	end

	local Chosen = nil
	if Total > 0 then
		local Roll = math.random() * Total
		local Running = 0
		for _, R in ipairs(Rewards) do
			Running += (tonumber(R.Weight) or 0)
			if Roll <= Running then
				Chosen = R.Power
				break
			end
		end
	end

	if Chosen then
		-- Stamped so the client knows WHICH power to present. The power itself is granted below.
		Item:SetAttribute("RewardPower", Chosen)
		GrantPower(Player, Chosen)
	end

	-- Left briefly so clients can play the model's own explosion emitters, which live inside it.
	-- Long enough for the last particle to finish. Removing the model sooner blinks every particle
		-- out mid-flight, which is what made the burst end abruptly.
		local Linger = (tonumber(Entry.ExplosionSeconds) or 0.4) + (tonumber(ItemSpawnConfig.ParticleTailSeconds) or 3)
	Debris:AddItem(Item, Linger)

	if ActiveItems[Player] then
		ActiveItems[Player][Item] = nil
	end
end

-- Everything a single hit does to an item.
--
-- Shared by OnHit (a player swinging) and HitNear (sawblades), because the two DID drift: stage
-- shedding and the lean direction were added to OnHit only, so a totem cut down by blades shed no
-- pieces and never reacted. One function means the next addition cannot miss a path.
local function ApplyHit(Player, Item, Entry, ItemName, FromPosition)
	local Now = os.clock()
	Item:SetAttribute("LastHitClock", Now)

	local Remaining = (tonumber(Item:GetAttribute("HitsRemaining")) or 1) - 1
	Item:SetAttribute("HitsRemaining", Remaining)

	-- Which way the hit came from, so the item leans AWAY rather than always the same direction.
	if typeof(FromPosition) == "Vector3" then
		local Ok, Position = pcall(function()
			return Item:GetPivot().Position
		end)
		if Ok then
			local Flat = Vector3.new(Position.X - FromPosition.X, 0, Position.Z - FromPosition.Z)
			Item:SetAttribute("LastHitDir", Flat.Magnitude > 0.001 and Flat.Unit or Vector3.new(0, 0, 1))
		end
	end

	-- Bumped every hit so the client can react to each one, even two of the same value in a row.
	Item:SetAttribute("HitTick", Now)

	-- Staged items shed a piece as damage accumulates. DERIVED from progress rather than counted, so
	-- a rolled count of 8 or 12 still drops all four evenly.
	local Stages = Entry.Stages
	if type(Stages) == "table" and #Stages > 0 then
		local Total = math.max(1, tonumber(Item:GetAttribute("HitsTotal")) or 1)
		local Done = Total - Remaining
		-- ceil, not floor: with floor the first hit showed nothing at all, because a quarter of the
		-- damage had to land before the first piece qualified. ceil drops a piece on hit one.
		Item:SetAttribute("StagesGone", math.min(#Stages, math.ceil((Done / Total) * #Stages)))
	end

	if Remaining <= 0 then
		Detonate(Player, Item, Entry, ItemName)
	end
end

local function OnHit(Player, Item)
	if typeof(Item) ~= "Instance" or not Item:IsDescendantOf(workspace) then
		return
	end

	if Item:GetAttribute("SpawnOwner") ~= Player.Name or Item:GetAttribute("Exploded") then
		return
	end

	local Entry, ItemName = GetEntryFor(Item)
	if not Entry or Entry.Interaction ~= "Hit" then
		return
	end

	local Character = Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local Ok, Position = pcall(function()
		return Item:GetPivot().Position
	end)
	if not Ok or (Root.Position - Position).Magnitude > (Entry.PopRange or 12) + 4 then
		return
	end

	-- Rate limited server-side. Without this a client could send a hit every frame and open the block
	-- instantly regardless of how many swings it is supposed to take.
	local Now = os.clock()
	local Last = Item:GetAttribute("LastHitClock") or 0
	if Now - Last < (tonumber(ItemSpawnConfig.MinHitInterval) or 0.25) then
		return
	end

	-- Root is already resolved above; my edit re-declared it here, shadowing the first.
	ApplyHit(Player, Item, Entry, ItemName, Root.Position)
end

-- Breaks any of a player's hit-based items caught in a blast.
--
-- Shared by a bomb going off and by sawblades, so both destroy a totem outright. A blast obviously
-- should: chipping it one stage at a time from an explosion would read as the bomb barely working.
local function BreakHitItemsNear(Player, Position, Radius)
	local Prefix = ItemSpawnConfig.TagPrefix or "ItemSpawn_"
	local Count = 0

	for ItemName, Entry in pairs(ItemSpawnConfig.Items) do
		if Entry.Interaction == "Hit" then
			for _, Item in ipairs(CollectionService:GetTagged(Prefix .. ItemName)) do
				if Item:IsDescendantOf(workspace)
					and Item:GetAttribute("SpawnOwner") == Player.Name
					and not Item:GetAttribute("Exploded")
				then
					local Ok, ItemPosition = pcall(function()
						return Item:GetPivot().Position
					end)

					if Ok and (ItemPosition - Position).Magnitude <= Radius then
						-- Every stage dropped first, so it does not burst with pieces still standing.
						local Stages = Entry.Stages
						if type(Stages) == "table" then
							Item:SetAttribute("StagesGone", #Stages)
						end

						Item:SetAttribute("HitsRemaining", 0)
						Detonate(Player, Item, Entry, ItemName)
						Count += 1
					end
				end
			end
		end
	end

	return Count
end

local function OnPop(Player, Item)
	if typeof(Item) ~= "Instance" or not Item:IsDescendantOf(workspace) then
		return
	end

	-- Ownership and proximity are both re-checked here rather than trusted from the client.
	if Item:GetAttribute("SpawnOwner") ~= Player.Name or Item:GetAttribute("Exploded") then
		return
	end

	local ItemName = nil
	for _, Tag in ipairs(CollectionService:GetTags(Item)) do
		local Prefix = ItemSpawnConfig.TagPrefix or "ItemSpawn_"
		if Tag:sub(1, #Prefix) == Prefix then
			ItemName = Tag:sub(#Prefix + 1)
			break
		end
	end

	local Entry = ItemName and ItemSpawnConfig.Items[ItemName]
	if not Entry then
		return
	end

	local Character = Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local Ok, Position = pcall(function()
		return Item:GetPivot().Position
	end)
	if not Ok then
		return
	end

	if (Root.Position - Position).Magnitude > (Entry.PopRange or 12) + 4 then
		return
	end

	-- Achievements, counted once the pop is CONFIRMED - after ownership, proximity and the entry
	-- lookup have all passed, so a rejected pop cannot award progress.
	CountDestroyed(Player, ItemName)

	-- Marked before anything else, so a second request in the same frame cannot double-detonate.
	Item:SetAttribute("Exploded", true)

	ResourceNodeService.FellNodesInRadius(Player, Position, Entry.BlastRadius or 40, Entry.MaterialMultiplier or 2)

	-- Anything hit-based caught in the blast breaks outright. A bomb going off beside a totem should
	-- obviously destroy it; chipping one stage off would read as the bomb barely working.
	BreakHitItemsNear(Player, Position, Entry.BlastRadius or 40)

	-- Left in place briefly so clients can play the model's own explosion emitters, which live inside
	-- it. Removing it immediately would take the effect with it.
	-- Long enough for the last particle to finish. Removing the model sooner blinks every particle
		-- out mid-flight, which is what made the burst end abruptly.
		local Linger = (tonumber(Entry.ExplosionSeconds) or 0.4) + (tonumber(ItemSpawnConfig.ParticleTailSeconds) or 3)
	Debris:AddItem(Item, Linger)

	if ActiveItems[Player] then
		ActiveItems[Player][Item] = nil
	end
end

-- Removes every item this service has out for a player, and the record of them.
--
-- A DATA RESET needs this, and it is easy to miss why: spawned items are parented to the PLOT FOLDER
-- itself, beside Land rather than inside it. A reset deliberately keeps that folder alive and empties
-- only Land, so a bomb or a lucky block SURVIVED the wipe and was left hanging in the air over the hole
-- where its tile used to be. Confirmed: a LuckyBlock sat under the plot before and after a reset while
-- the island collapsed from six tiles to one.
--
-- DESTROYED, not detonated. The two existing cleanup paths are the blast and the pop, and both pay a
-- reward out first - which on a reset would land in the profile that was just wiped, i.e. the very
-- thing being fixed. Nothing is owed for an item taken away by a reset.
function ItemSpawnService.UnloadPlayer(Player)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return
	end

	local Set = ActiveItems[Player]
	if Set then
		for Item in pairs(Set) do
			if typeof(Item) == "Instance" and Item.Parent then
				Item:Destroy()
			end
		end
	end

	ActiveItems[Player] = nil
end

-- Every configured item, sorted, so a caller can ask for "one of each" without knowing the catalog.
-- Sorted rather than pairs order so the command places them in the same order every run, which makes
-- a failure reproducible.
function ItemSpawnService.GetItemNames()
	local Names = {}
	for Name in pairs(ItemSpawnConfig.Items or {}) do
		Names[#Names + 1] = Name
	end
	table.sort(Names)
	return Names
end

-- Spawns ONE named item for a player, bypassing the roll and the active cap. See the API note at the
-- top for why the cap is skipped. AvoidPoints is an optional list of Vector3s this spawn should keep
-- Separation studs away from, so a caller placing several does not stack them.
function ItemSpawnService.SpawnNamed(Player, ItemName, AvoidPoints, Separation, FlyFrom, FlyIndex)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return nil, "BadPlayer"
	end

	if ItemSpawnConfig.Enabled == false then
		return nil, "Disabled"
	end

	if type(ItemName) ~= "string" or not (ItemSpawnConfig.Items or {})[ItemName] then
		return nil, "UnknownItem"
	end

	local Ok, Item, Reason = pcall(SpawnItem, Player, ItemName, AvoidPoints, Separation, FlyFrom, FlyIndex)
	if not Ok then
		return nil, "Errored"
	end

	return Item, Reason
end

-- Applies a hit to any of a player's hit-based items within a radius.
--
-- Separate from OnHit, which requires the PLAYER inside PopRange - the blades reach further, and the
-- point of the power is that they work at a distance. Ownership and the per-item rate limit still
-- apply, so blades cannot open a block faster than its hit count allows.
function ItemSpawnService.HitNear(Player, Position, Radius)
	if typeof(Position) ~= "Vector3" then
		return 0
	end

	local Prefix = ItemSpawnConfig.TagPrefix or "ItemSpawn_"
	local Count = 0

	for ItemName, Entry in pairs(ItemSpawnConfig.Items) do
		if Entry.Interaction == "Hit" then
			for _, Item in ipairs(CollectionService:GetTagged(Prefix .. ItemName)) do
				if Item:IsDescendantOf(workspace)
					and Item:GetAttribute("SpawnOwner") == Player.Name
					and not Item:GetAttribute("Exploded")
				then
					local Ok, ItemPosition = pcall(function()
						return Item:GetPivot().Position
					end)

					if Ok and (ItemPosition - Position).Magnitude <= Radius then
						local Now = os.clock()
						local Last = Item:GetAttribute("LastHitClock") or 0

						-- The same floor a hand swing obeys, so a block still takes its rolled number
						-- of hits rather than being opened in a single frame by two blades.
						if Now - Last >= (tonumber(ItemSpawnConfig.MinHitInterval) or 0.25) then
							-- Through the SAME function a player's swing uses, so blades shed stages and
							-- make the item react exactly as a hand hit does. These two drifted apart
							-- once already.
							ApplyHit(Player, Item, Entry, ItemName, ItemPosition)
							Count += 1
						end
					end
				end
			end
		end
	end

	return Count
end

-- Detonates any of a player's bombs within a radius of a point.
--
-- Separate from OnPop, which requires the PLAYER to be inside the bomb's PopRange - the sawblades
-- orbit further out than that, so a blade sweeping a bomb would never have triggered it. Ownership is
-- still checked; only the proximity rule differs.
function ItemSpawnService.DetonateNear(Player, Position, Radius)
	if typeof(Position) ~= "Vector3" then
		return 0
	end

	local Prefix = ItemSpawnConfig.TagPrefix or "ItemSpawn_"
	local Count = 0

	Count += BreakHitItemsNear(Player, Position, Radius)

	for ItemName, Entry in pairs(ItemSpawnConfig.Items) do
		-- Only things that actually explode; hit-based items were handled above.
		if Entry.Interaction ~= "Hit" then
			for _, Item in ipairs(CollectionService:GetTagged(Prefix .. ItemName)) do
				if Item:IsDescendantOf(workspace)
					and Item:GetAttribute("SpawnOwner") == Player.Name
					and not Item:GetAttribute("Exploded")
				then
					local Ok, ItemPosition = pcall(function()
						return Item:GetPivot().Position
					end)

					if Ok and (ItemPosition - Position).Magnitude <= Radius then
						-- Marked first, so two blades passing in the same frame cannot double-detonate.
						Item:SetAttribute("Exploded", true)

						ResourceNodeService.FellNodesInRadius(Player, ItemPosition,
							Entry.BlastRadius or 40, Entry.MaterialMultiplier or 2)

						-- Long enough for the last particle to finish. Removing the model sooner blinks every particle
		-- out mid-flight, which is what made the burst end abruptly.
		local Linger = (tonumber(Entry.ExplosionSeconds) or 0.4) + (tonumber(ItemSpawnConfig.ParticleTailSeconds) or 3)
						Debris:AddItem(Item, Linger)

						if ActiveItems[Player] then
							ActiveItems[Player][Item] = nil
						end

						Count += 1
					end
				end
			end
		end
	end

	return Count
end

function ItemSpawnService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if ItemSpawnConfig.Enabled == false then
		return
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local ItemSpawnsFolder = Communication:WaitForChild("GAME"):WaitForChild("ItemSpawns")
	PopRemote = ItemSpawnsFolder:WaitForChild("PopItem")
	HitRemote = ItemSpawnsFolder:WaitForChild("HitItem")

	PopRemote.OnServerEvent:Connect(function(Player, Item)
		pcall(OnPop, Player, Item)
	end)

	HitRemote.OnServerEvent:Connect(function(Player, Item)
		pcall(OnHit, Player, Item)
	end)

	Players.PlayerRemoving:Connect(function(Player)
		ItemSpawnService.UnloadPlayer(Player)
	end)

	task.spawn(function()
while true do
			-- The FIRST roll is separate: it comes sooner and can be guaranteed, so a spawn can be
			-- checked without sitting through a 45 second cycle at 12% chance. I added these settings
			-- earlier and forgot to read them here, which is why nothing appeared.
			local IsFirst = not RolledOnce
			local Wait = IsFirst and (tonumber(ItemSpawnConfig.FirstRollSeconds) or ItemSpawnConfig.RollIntervalSeconds or 45)
				or (ItemSpawnConfig.RollIntervalSeconds or 45)

			task.wait(Wait)
			RolledOnce = true

			local Guaranteed = IsFirst and ItemSpawnConfig.FirstRollGuaranteed == true

			for _, Player in ipairs(Players:GetPlayers()) do
				-- NO SPAWNS DURING ONBOARDING (v3.9.260) [Marc: "do events happen in tutorial btw it
				-- shouldn't"]. Meteors and the Magic tree already skip tutorial players; this roll did
				-- not, so a bomb could land beside the first tree a new player was being told to chop.
				-- Checked every roll, so the first roll after they finish can spawn as normal.
				--
				-- The active cap still applies to the first roll: guaranteed means the CHANCE is
				-- skipped, not the limit. Dropping this would stack spawns past MaxActivePerPlayer.
				if not IsInTutorial(Player) and CountActive(Player) < (ItemSpawnConfig.MaxActivePerPlayer or 1) then
					-- The Lucky Block Chance upgrade, applied per player because each has their own level.
					--
					-- Multiplies the CHANCE, not the interval, so blocks turn up more often without the
					-- island filling up - MaxActivePerPlayer above still caps how many exist at once.
					-- Clamped to 1, since a chance above certainty just wastes levels.
					local Chance = tonumber(ItemSpawnConfig.SpawnChance) or 0
					local Upgrades = GetUpgradesService()
					if Upgrades then
						local Multiplier = tonumber(Upgrades.GetValue(Player, "LuckyBlockChance")) or 1
						if Multiplier > 1 then
							Chance = math.min(1, Chance * Multiplier)
						end
					end

					if Guaranteed or math.random() < Chance then
						pcall(SpawnItem, Player)
					end
				end
			end
		end
	end)
end

return ItemSpawnService
