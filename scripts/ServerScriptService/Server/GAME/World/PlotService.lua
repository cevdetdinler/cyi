-- PlotService.luau
-- Server-authoritative island plot system, ported from Timber 2's expansion system.
-- Owns island slot assignment, per-player plot folders, plot spawning from templates,
-- and validated expansion purchases.
--
-- WORLD CONTRACT (see PlotExpansionConfig for names):
--   workspace.GAME.Plots         -> authored folder of numbered slot parts ("1", "2", ...), and
--                                   runtime container for one folder per player:
--                                   Plots.<PlayerName> { Origin (Part), Owner (ObjectValue), Land (Folder) }.
--                                   If no numbered slot parts exist, temporary anchors are generated.
--   ReplicatedStorage.Assets.GAME.Plot -> authored tile models named by coord, e.g. "0,0".
--                                   Every tile is unique; there is no generic fallback chunk.
--
-- DATA:
--   Profile key "PlotsUnlocked" = array of "X,Y" coord strings. Fresh/empty saves are seeded from
--   PlotExpansionConfig.StartingPlots.
--
-- REMOTES (pre-created under Communication.GAME.Plots):
--   BuyPlot (RemoteEvent) client->server: (Coords "X,Y") request to unlock a chunk.
--
-- PLOT MODS:
--   Optional per-plot server behavior. Add a ModuleScript named after the coord (e.g. "0,0") under
--   Server.GAME.World.PlotMods returning function(Player, Land) -> { RBXScriptConnection, ... }.
--   Returned connections are disconnected when the plot or player goes away.
--
-- API:
--   PlotService.Start()
--   PlotService.GetPlotFolder(Player) -> Folder?
--   PlotService.AddPlot(Player, Coords, JustBought?) -> Model?

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local CollectionService = game:GetService("CollectionService")

local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerRoot:WaitForChild("RIVET")
local GameFolder = script:FindFirstAncestor("GAME") or ServerRoot:WaitForChild("GAME")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local InventoryService = require(GameFolder:WaitForChild("Inventory"):WaitForChild("InventoryService"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
-- Read-only here, for the balance behind a CURRENCY line on a buy pad. Spending still goes through
-- InventoryService.SpendCurrency so the analytics and the wallet sync stay in one place.
local Wallet = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("Wallet"))
local PlotExpansionConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlotExpansionConfig"))
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))

local function ResolveSharedGameFolder()
	for _ = 1, 50 do
		for _, Child in ipairs(Shared:GetChildren()) do
			if Child.Name == "GAME" and Child:FindFirstChild("World") then
				return Child
			end
		end
		task.wait(0.1)
	end

	return Shared:WaitForChild("GAME")
end

local PlotExpansionUtils = require(ResolveSharedGameFolder():WaitForChild("World"):WaitForChild("PlotExpansionUtils"))
local BiomeUtils = require(ResolveSharedGameFolder():WaitForChild("World"):WaitForChild("BiomeUtils"))
local PlotLevelUtils = require(ResolveSharedGameFolder():WaitForChild("World"):WaitForChild("PlotLevelUtils"))
local BiomeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BiomeConfig"))

-- Achievements go through a SHIM rather than the manager directly.
--
-- Requiring the manager at the top of a service puts it in that service's critical path, and
-- it runs code at module scope - so anything wrong in it takes this service down and the
-- bootstrap with it. The shim resolves lazily and swallows failures.
local Achievements = require(script:FindFirstAncestor("GAME"):WaitForChild("Progression"):WaitForChild("Achievements"))

local PlotService = {}

local IsStarted = false
local PlotFolders = {} -- Player -> Folder
local SlotAssignments = {} -- Player -> anchor Part
local BuyInFlight = {} -- Player -> true while a purchase is processing
local PlotModConnections = {} -- Player -> { [Land] = { RBXScriptConnection, ... } }
local SessionUnlockedPlots = {} -- Player -> { "X,Y", ... } fallback/cache for the live server

-- ISLANDS ARE BUILT AND TORN DOWN A FEW TILES PER FRAME (v3.9.278). A full island is ~8,300 instances;
-- building it in one go MEASURED 235ms of server frame in Studio (clone 166 + parent 69), and tearing it
-- down ~100ms - a freeze every player on the server felt, on every endgame player's join and leave.
-- Each frame now gets this much of the work, then yields.
local ISLAND_FRAME_BUDGET = 0.006
-- Player -> the number of the load currently allowed to run. A UNIQUE number per load, never a per-player
-- count: /reset-data unloads and immediately reloads, and a count restarting from 1 would let the old,
-- still-running load match the new one and put the wiped tiles back.
local LoadGeneration = {}
local NextLoadGeneration = 0

local FALLBACK_SLOT_COUNT = 6
local FALLBACK_SLOT_SPACING = 1000
local FALLBACK_SLOT_HEIGHT = 100

local function GetGameWorldFolder()
	local GameFolder = workspace:FindFirstChild("GAME")
	if not GameFolder then
		GameFolder = Instance.new("Folder")
		GameFolder.Name = "GAME"
		GameFolder.Parent = workspace
	end
	return GameFolder
end

local function GetPlotsContainer()
	local GameFolder = GetGameWorldFolder()
	local Container = GameFolder:FindFirstChild(PlotExpansionConfig.PlotsFolderName)
	if not Container then
		Container = Instance.new("Folder")
		Container.Name = PlotExpansionConfig.PlotsFolderName
		Container.Parent = GameFolder
	end
	return Container
end

local function GetAnchorCFrame(Anchor)
	if Anchor:IsA("BasePart") then
		return Anchor.CFrame
	end

	if Anchor:IsA("Model") then
		return Anchor:GetPivot()
	end

	return nil
end

local function HasSlotAnchors(Container)
	for _, Child in ipairs(Container:GetChildren()) do
		if tonumber(Child.Name) and GetAnchorCFrame(Child) then
			return true
		end
	end

	return false
end

local function GetIslandSlots()
	local Slots = GetPlotsContainer()
	if HasSlotAnchors(Slots) then
		return Slots
	end

	warn("PlotService: workspace.GAME." .. PlotExpansionConfig.PlotsFolderName
		.. " has no numbered slot parts. Generating temporary fallback island anchors.")

	for Index = 1, FALLBACK_SLOT_COUNT do
		local Anchor = Instance.new("Part")
		Anchor.Name = tostring(Index)
		Anchor.Anchored = true
		Anchor.CanCollide = false
		Anchor.Transparency = 1
		Anchor.Size = Vector3.new(1, 1, 1)
		Anchor.Position = Vector3.new((Index - 1) * FALLBACK_SLOT_SPACING, FALLBACK_SLOT_HEIGHT, 0)
		Anchor.Parent = Slots
	end

	return Slots
end

local function GetGameAssetsFolder()
	local Assets = ReplicatedStorage:WaitForChild("Assets")
	local GameAssets = Assets:WaitForChild("GAME", 10)

	if not GameAssets then
		warn("PlotService: ReplicatedStorage.Assets.GAME is missing. Add GAME assets before plots can spawn.")
	end

	return GameAssets
end

local function GetPlotAssetRoot()
	local GameAssets = GetGameAssetsFolder()
	local PlotRoot = GameAssets and GameAssets:WaitForChild(PlotExpansionConfig.PlotModelName, 10)

	if not PlotRoot then
		warn("PlotService: ReplicatedStorage.Assets.GAME." .. PlotExpansionConfig.PlotModelName
			.. " is missing. Add the authored plot model before plots can spawn.")
	end

	return PlotRoot
end

local function NormalizeCoords(Coords)
	local X, Y = PlotExpansionUtils.ParseCoords(Coords)
	if not X then
		return nil
	end

	return PlotExpansionUtils.ToCoords(X, Y)
end

local function FindPlotTemplate(Coords)
	local NormalizedCoords = NormalizeCoords(Coords)
	if not NormalizedCoords then
		return nil
	end

	local PlotRoot = GetPlotAssetRoot()
	if not PlotRoot then
		return nil
	end

	return PlotRoot:FindFirstChild(NormalizedCoords)
end

local function ResolvePrimaryPart(Model)
	if Model.PrimaryPart then
		return Model.PrimaryPart
	end

	local LandPart = Model:FindFirstChild("Land", true)
	if LandPart and LandPart:IsA("BasePart") then
		Model.PrimaryPart = LandPart
		return LandPart
	end

	local FallbackPart = Model:FindFirstChildWhichIsA("BasePart", true)
	if FallbackPart then
		Model.PrimaryPart = FallbackPart
	end

	return FallbackPart
end

local function GetHorizontalRotation(CFrameValue)
	local FlatLookVector = Vector3.new(CFrameValue.LookVector.X, 0, CFrameValue.LookVector.Z)
	if FlatLookVector.Magnitude < 0.001 then
		return CFrame.new()
	end

	return CFrame.lookAt(Vector3.zero, FlatLookVector.Unit)
end

local function GetHorizontalFrame(CFrameValue)
	local Position = CFrameValue.Position
	return CFrame.new(Position.X, 0, Position.Z) * GetHorizontalRotation(CFrameValue)
end

local function GetTemplateOriginFrame()
	local PlotRoot = GetPlotAssetRoot()
	local OriginTemplate = PlotRoot and PlotRoot:FindFirstChild(PlotExpansionConfig.StartingPlots[1] or "0,0")

	if not OriginTemplate or not OriginTemplate:IsA("Model") then
		return CFrame.new()
	end

	local OriginPivot = OriginTemplate:GetPivot()
	return CFrame.new(OriginPivot.Position) * GetHorizontalRotation(OriginPivot)
end

local function PlaceTileFromTemplate(Origin, Land)
	local TemplateOriginFrame = GetTemplateOriginFrame()
	local PlacementTransform = GetHorizontalFrame(Origin.CFrame) * GetHorizontalFrame(TemplateOriginFrame):Inverse()

	-- Apply one yaw/XZ transform to the model so every authored offset stays rigid. Because the
	-- transform has no Y translation or pitch, every descendant also keeps its exact authored Y.
	Land:PivotTo(PlacementTransform * Land:GetPivot())
end

-- Anchors everything placed, so nothing drifts or falls.
--
-- SKIPS ANIMATED RIGS. A part driven by a Motor6D has to be unanchored for the joint to move it, so
-- anchoring a character's limbs freezes it in its rest pose - the animation loads, plays, and moves
-- nothing. That is what happened to the Mystery Shop's shopkeeper, and it is the same reason 3.8.25
-- had to skip the boat wheel from the welding loop.
--
-- The rig's ROOT is still anchored, which is what actually holds an NPC in place; the limbs hang off
-- it through the joints.
local function AnchorPlotGeometry(Land)
	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.AssemblyLinearVelocity = Vector3.zero
			Descendant.AssemblyAngularVelocity = Vector3.zero

			-- Inside a Humanoid model and not the root: leave it to the joints.
			local Model = Descendant:FindFirstAncestorOfClass("Model")
			local IsRigPart = false
			while Model do
				if Model:FindFirstChildOfClass("Humanoid") then
					IsRigPart = Descendant.Name ~= "HumanoidRootPart"
					break
				end
				Model = Model:FindFirstAncestorOfClass("Model")
			end

			if not IsRigPart then
				Descendant.Anchored = true
			end
		end
	end
end

local function GetResourceNodeName(Instance)
	local Prefix = ResourceNodeCatalog.Settings.TagPrefix
	for _, Tag in ipairs(CollectionService:GetTags(Instance)) do
		if Tag:sub(1, #Prefix) == Prefix then
			local NodeName = Tag:sub(#Prefix + 1)
			if ResourceNodeCatalog.Nodes[NodeName] then
				return NodeName
			end
		end
	end

	return nil
end

local function CountBaseParts(Instance)
	local Count = 0
	for _, Descendant in ipairs(Instance:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Count += 1
		end
	end

	return Count
end

local function StampResourceNodePartCounts(Land)
	if GetResourceNodeName(Land) then
		Land:SetAttribute("ExpectedResourceParts", CountBaseParts(Land))
	end

	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("Model") and GetResourceNodeName(Descendant) then
			Descendant:SetAttribute("ExpectedResourceParts", CountBaseParts(Descendant))
		end
	end
end

local function ClaimIslandSlot(Player)
	local IslandSlots = GetIslandSlots()
	local Anchors = {}

	for _, Child in ipairs(IslandSlots:GetChildren()) do
		if tonumber(Child.Name) and GetAnchorCFrame(Child) then
			table.insert(Anchors, Child)
		end
	end

	table.sort(Anchors, function(A, B)
		return (tonumber(A.Name) or math.huge) < (tonumber(B.Name) or math.huge)
	end)

	for _, Anchor in ipairs(Anchors) do
		local Taken = false
		for _, ClaimedAnchor in pairs(SlotAssignments) do
			if ClaimedAnchor == Anchor then
				Taken = true
				break
			end
		end

		if not Taken then
			SlotAssignments[Player] = Anchor
			return Anchor
		end
	end

	warn("PlotService: no free island slot for " .. Player.Name .. " - add more numbered parts to workspace.GAME."
		.. PlotExpansionConfig.PlotsFolderName .. ".")
	return nil
end

local function GetUnlockedPlots(Player)
	if SessionUnlockedPlots[Player] then
		return SessionUnlockedPlots[Player]
	end

	local Unlocked = GameStore.Get(Player, "PlotsUnlocked", 30)

	if typeof(Unlocked) ~= "table" or #Unlocked == 0 then
		Unlocked = table.clone(PlotExpansionConfig.StartingPlots)
	end

	local NormalizedUnlocked = {}
	local Seen = {}
	for _, Coords in ipairs(Unlocked) do
		local NormalizedCoords = NormalizeCoords(Coords)
		if NormalizedCoords and not Seen[NormalizedCoords] then
			Seen[NormalizedCoords] = true
			table.insert(NormalizedUnlocked, NormalizedCoords)
		end
	end

	for _, Coords in ipairs(PlotExpansionConfig.StartingPlots) do
		local NormalizedCoords = NormalizeCoords(Coords)
		if NormalizedCoords and not Seen[NormalizedCoords] then
			Seen[NormalizedCoords] = true
			table.insert(NormalizedUnlocked, NormalizedCoords)
		end
	end

	if #NormalizedUnlocked == 0 then
		NormalizedUnlocked = table.clone(PlotExpansionConfig.StartingPlots)
	end

	SessionUnlockedPlots[Player] = NormalizedUnlocked
	GameStore.Set(Player, "PlotsUnlocked", NormalizedUnlocked)

	return SessionUnlockedPlots[Player]
end

local function RunPlotMods(Player, Land)
	local PlotModsFolder = script.Parent:FindFirstChild("PlotMods")
	if not PlotModsFolder then
		return
	end

	local ModModule = PlotModsFolder:FindFirstChild(Land.Name)
	if not ModModule or not ModModule:IsA("ModuleScript") then
		return
	end

	local Ok, Connections = pcall(require(ModModule), Player, Land)
	if not Ok then
		warn("PlotService: PlotMod for " .. Land.Name .. " errored: " .. tostring(Connections))
		return
	end

	if typeof(Connections) ~= "table" then
		return
	end

	PlotModConnections[Player] = PlotModConnections[Player] or {}
	PlotModConnections[Player][Land] = Connections

	Land.Destroying:Connect(function()
		local PlayerMods = PlotModConnections[Player]
		if not PlayerMods or not PlayerMods[Land] then
			return
		end

		for _, Connection in pairs(PlayerMods[Land]) do
			if typeof(Connection) == "RBXScriptConnection" then
				Connection:Disconnect()
			end
		end
		PlayerMods[Land] = nil
	end)
end

function PlotService.GetPlotFolder(Player)
	return PlotFolders[Player]
end

local function GetStarterPlot(Player)
	local Plot = PlotFolders[Player]
	local LandFolder = Plot and Plot:FindFirstChild("Land")
	if not LandFolder then
		return nil
	end

	local StarterCoords = NormalizeCoords(PlotExpansionConfig.StartingPlots[1] or "0,0") or "0,0"
	return LandFolder:FindFirstChild(StarterCoords)
end

local function GetStarterSpawnPart(Player)
	local StarterPlot = GetStarterPlot(Player)
	if not StarterPlot then
		return nil, nil
	end

	local SpawnPart = StarterPlot:FindFirstChild(PlotExpansionConfig.StarterSpawnName, true)
	if SpawnPart and SpawnPart:IsA("BasePart") then
		return SpawnPart, StarterPlot
	end

	return nil, StarterPlot
end

local function ConfigurePlayerRespawnLocation(Player)
	local SpawnPart = GetStarterSpawnPart(Player)
	if SpawnPart and SpawnPart:IsA("SpawnLocation") then
		Player.RespawnLocation = SpawnPart
	end
end

local function GetCharacterSpawnCFrame(Player, Character)
	local SpawnPart, StarterPlot = GetStarterSpawnPart(Player)
	if SpawnPart then
		local RootPart = Character:FindFirstChild("HumanoidRootPart")
		local Humanoid = Character:FindFirstChildOfClass("Humanoid")
		local RootOffset = math.max(
			3,
			(Humanoid and Humanoid.HipHeight or 0) + ((RootPart and RootPart.Size.Y or 2) / 2)
		)

		return SpawnPart.CFrame * CFrame.new(0, (SpawnPart.Size.Y / 2) + RootOffset, 0)
	end

	local SpawnRoot = (StarterPlot and StarterPlot:IsA("Model")) and ResolvePrimaryPart(StarterPlot) or nil
	local Plot = PlotFolders[Player]
	local Origin = Plot and Plot:FindFirstChild("Origin")
	SpawnRoot = SpawnRoot or Origin

	if not SpawnRoot then
		return nil
	end

	return SpawnRoot.CFrame * CFrame.new(0, PlotExpansionConfig.PlayerSpawnHeight, 0)
end

-- Some authored tiles carry a BUY PAD OF THEIR OWN - a part named "Visual" with the Expand/Price
-- billboard on it, left in the template from whenever that tile was laid out. Nothing owns them: the
-- only pads the game manages are the four in the BuyPrompts ring, and that ring is BUILT AT RUNTIME by
-- PlotExpansionController from Assets.GAME.BuyPrompts, so it never overlaps with these.
--
-- The effect is a plot the player has already bought sitting there advertising "Expand $200" forever.
-- Four tiles have one ("1,2", "1,7", "2,0" and "0,-1"), and "0,-1" is the one that gets noticed,
-- because the MERCHANT STALL STANDS ON IT - so walking up to the merchant shows a buy prompt for land
-- you already own.
--
-- THE BILLBOARD ONLY, deliberately. The part itself has to stay - the merchant's HITBOX is parented to
-- it and MerchantConfig resolves the station by that exact name - and so does the Decal, which is the
-- floor graphic marking where to stand. It is only the price label that is lying.
local function HideAuthoredBuyPads(Land)
	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("BillboardGui")
			and Descendant.Parent
			and Descendant.Parent.Name == "Visual"
			and not Descendant:FindFirstAncestor(PlotExpansionConfig.BuyPromptsName or "BuyPrompts")
		then
			Descendant.Enabled = false
		end
	end
end

function PlotService.AddPlot(Player, Coords, JustBought)
	local X, Y = PlotExpansionUtils.ParseCoords(Coords)
	if not X then
		return nil
	end

	local Plot = PlotFolders[Player]
	if not Plot then
		return nil
	end

	local Origin = Plot:FindFirstChild("Origin")
	local LandFolder = Plot:FindFirstChild("Land")
	if not Origin or not LandFolder then
		return nil
	end

	local Template = FindPlotTemplate(Coords)

	if not Template then
		warn("PlotService: no authored plot tile found for " .. Coords .. " under Assets.GAME."
			.. PlotExpansionConfig.PlotModelName .. ".")
		return nil
	end

	local Land = Template:Clone()
	Land.Name = PlotExpansionUtils.ToCoords(X, Y)

	AnchorPlotGeometry(Land)
	PlaceTileFromTemplate(Origin, Land)
	AnchorPlotGeometry(Land)
	StampResourceNodePartCounts(Land)
	HideAuthoredBuyPads(Land)
	ResolvePrimaryPart(Land)

	-- THE PART COUNT GOES ON EVERY TILE, not only bought ones (v3.9.405). The client's buy pads wait for it
	-- before measuring the ground (PlotExpansionController.WaitForTileSettled). Without it, a tile restored
	-- on join fell back to "the count stopped changing for 0.3 s", which a busy live server breaks: the
	-- tile was measured half-arrived, every pad found no ground, walked in to the tile centre and stacked
	-- there in mid-air [Marc: "the bottom buy button floats mid air" / "they also overlap in the air" -
	-- -2,2's -X and -Y pads, one on top of the other]. Only JustBought tiles rise, so this starts no tween.
	local PartCount = 0
	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			PartCount += 1
		end
	end
	Land:SetAttribute("ExpectedParts", PartCount)

	if JustBought then
		-- Hand the client an authoritative final pivot so its rise tween can move the whole tile once
		-- the part count above has replicated (parts stream in after the Model does).
		Land:SetAttribute("RisePivot", Land:GetPivot())
		Land:SetAttribute("JustBought", true)
	end

	Land.Parent = LandFolder

	RunPlotMods(Player, Land)
	ConfigurePlayerRespawnLocation(Player)

	return Land
end

local function MoveCharacterToIsland(Player, Character)
	local Plot = PlotFolders[Player]
	local Origin = Plot and Plot:FindFirstChild("Origin")
	if not Origin or not Character then
		return
	end

	ConfigurePlayerRespawnLocation(Player)

	local SpawnCFrame = GetCharacterSpawnCFrame(Player, Character)
	if not SpawnCFrame then
		return
	end

	local Root = Character:FindFirstChild("HumanoidRootPart")
	local Humanoid = Character:FindFirstChildOfClass("Humanoid")

	-- ANCHORED while placing. The character is unanchored from the moment it spawns, so between
	-- spawning at the default location and this teleport landing it is already falling - and the plot
	-- geometry is often still replicating, so there is nothing beneath it to catch it. That is the
	-- occasional "spawned under the map" on join.
	local WasAnchored = Root and Root.Anchored
	if Root then
		Root.Anchored = true
		-- Anchoring FREEZES a velocity, it does not clear one. A character that has been falling since
		-- it spawned reaches here at around -100 studs/s and keeps that number for the whole hold, so
		-- the instant it is released it travels roughly two studs per frame downward and tunnels
		-- straight through the tile it was placed on. It is then pushed back out by the solver and ends
		-- up jammed inside the terrain mesh, in Freefall, jittering for seconds - the "lodged in the map
		-- and glitching on spawn" report. Cleared here and AGAIN at the release below, because the
		-- humanoid keeps accumulating while it waits.
		Root.AssemblyLinearVelocity = Vector3.zero
		Root.AssemblyAngularVelocity = Vector3.zero
	end

	-- Double-set like Timber 2 so late spawn logic can't override the island placement.
	Character:PivotTo(SpawnCFrame)
	task.wait()
	Character:PivotTo(SpawnCFrame)

	if not Root then
		return
	end

	-- Held until there is actually ground underneath, rather than released on a fixed timer that
	-- would be too short on a slow load and needlessly long on a fast one.
	task.spawn(function()
		local Params = RaycastParams.new()
		Params.FilterType = Enum.RaycastFilterType.Exclude
		Params.FilterDescendantsInstances = { Character }
		-- A raycast hits non-collidable parts by default, and the island is full of them - decals,
		-- hitboxes, the spawn pad itself. Without this the probe returns a surface the character cannot
		-- actually stand on, seats it three studs above that, and it visibly pops up and drops again.
		Params.RespectCanCollide = true

		-- Probed from the SPAWN POINT downward, not from the root. The root is the thing that may have
		-- sunk into or through the floor while we were waiting, so using it as the origin measures from
		-- wherever the bug already put it; the authored spawn point is fixed and sits above the pad.
		local ProbeFrom = SpawnCFrame.Position
			+ Vector3.new(0, tonumber(PlotExpansionConfig.SpawnGroundProbeHeight) or 30, 0)
		local ProbeDepth = tonumber(PlotExpansionConfig.SpawnGroundProbeDepth) or 200

		local Deadline = os.clock() + 5
		local Ground = nil

		while os.clock() < Deadline do
			if not Root.Parent then
				return
			end

			local Hit = workspace:Raycast(ProbeFrom, Vector3.new(0, -ProbeDepth, 0), Params)
			if Hit then
				Ground = Hit.Position
				break
			end

			task.wait(0.1)
		end

		if not Root.Parent then
			return
		end

		-- Seated ON the surface that was actually found, at the humanoid's own standing height, rather
		-- than left at the authored pad height and trusted to settle. There is then nothing to fall
		-- through and nothing to be ejected from, which is the difference between landing and wedging.
		if Ground then
			local StandHeight = ((Humanoid and Humanoid.HipHeight) or 2) + (Root.Size.Y / 2)
			Character:PivotTo(CFrame.new(Ground + Vector3.new(0, StandHeight, 0)) * (SpawnCFrame - SpawnCFrame.Position))
		end

		-- Released either way. A stuck deadline must never leave the player frozen in place - falling
		-- is recoverable, being unable to move is not.
		Root.AssemblyLinearVelocity = Vector3.zero
		Root.AssemblyAngularVelocity = Vector3.zero
		Root.Anchored = WasAnchored or false
	end)
end

local function LoadPlayerIsland(Player)
	local Unlocked = GetUnlockedPlots(Player)
	if not Player.Parent then
		return
	end

	local Plot = PlotFolders[Player]

	-- REUSED rather than rebuilt when the player already has one. /reset-data clears the TILES out of
	-- Land but deliberately leaves Plot, Origin and Land themselves alive, and this is the half that
	-- honours that: the client resolves its LandFolder exactly ONCE, at startup
	-- (PlotExpansionController, `LandFolder = Plot:WaitForChild("Land")`), and never looks again.
	-- Destroying and recreating the folder therefore leaves every client-side reader holding a dead
	-- instance. The first symptom is buy pads that never come back after a reset, but the deposit poll
	-- and the standing-tile lookup read the same variable and would go with them.
	if not (Plot and Plot.Parent) then
		local Anchor = ClaimIslandSlot(Player)
		if not Anchor then
			return
		end
		local AnchorCFrame = GetAnchorCFrame(Anchor)
		if not AnchorCFrame then
			return
		end

		Plot = Instance.new("Folder")
		Plot.Name = Player.Name
		Plot:SetAttribute("ID", tonumber(Anchor.Name))

		local Owner = Instance.new("ObjectValue")
		Owner.Name = "Owner"
		Owner.Value = Player
		Owner.Parent = Plot

		local Origin = Instance.new("Part")
		Origin.Name = "Origin"
		Origin.Anchored = true
		Origin.CanCollide = false
		Origin.Transparency = 1
		Origin.Size = Vector3.new(1, 1, 1)
		Origin.CFrame = AnchorCFrame
		Origin.Parent = Plot

		local LandFolder = Instance.new("Folder")
		LandFolder.Name = "Land"
		LandFolder.Parent = Plot

		Plot.Parent = GetPlotsContainer()
		PlotFolders[Player] = Plot
	end

	NextLoadGeneration += 1
	local Generation = NextLoadGeneration
	LoadGeneration[Player] = Generation

	-- Spread over frames (see ISLAND_FRAME_BUDGET). Between frames the load re-checks it is still wanted:
	-- the player may have left, or a reset may have started a newer load - either way this one stops,
	-- and it does NOT set PlotLoaded for tiles it never finished.
	local FrameStart = os.clock()
	for _, Coords in ipairs(Unlocked) do
		if os.clock() - FrameStart >= ISLAND_FRAME_BUDGET then
			task.wait()
			FrameStart = os.clock()
			if not Player.Parent or LoadGeneration[Player] ~= Generation or PlotFolders[Player] ~= Plot then
				return
			end
		end
		PlotService.AddPlot(Player, Coords, false)
	end
	if LoadGeneration[Player] == Generation then
		LoadGeneration[Player] = nil
	end

	Player:SetAttribute("PlotLoaded", true)

	if Player.Character then
		MoveCharacterToIsland(Player, Player.Character)
	end
end

-- Assigned in Start and read by OnDepositPlot, so it lives at module scope rather than inside Start.
local DepositRemote = nil

-- How many deposit ticks a CURRENCY line is meant to take, whatever it costs.
--
-- Materials fill at one unit a tick (ramping up as the fill runs), which reads well because the numbers
-- are small - forty planks is forty pops. Cash is an order of magnitude bigger for the same size of
-- ask, so filling it a unit at a time would leave the pad counting up in ones long after every material
-- line was done. Dividing the line by this makes a cash fill take about as long as the materials
-- beside it regardless of the amount, and the per-tick chunk ramp still applies as a floor.
local CurrencyFillTicks = 30

-- Declared up front because OnDepositPlot completes a purchase by calling OnBuyPlot, which is
-- defined below it. Without this the name resolves to a nil global and a completed fill errors instead
-- of unlocking the plot.
local OnBuyPlot

-- What a player has already put toward a plot they have not bought.
local function GetDeposits(Player)
	local Stored = GameStore.Get(Player, "PlotDeposits")
	return type(Stored) == "table" and Stored or {}
end

-- Whether a plot borders land the player already owns AND sits on ground they can actually expand
-- onto from it.
--
-- ONE COPY, because there are two callers - the buy and the deposit - and they were previously two
-- verbatim copies of the same loop. Two copies of a rule eventually stop agreeing, and the half that
-- drifts is whichever one nobody is testing.
--
-- The TERRACE half is the new part: the island is three flat levels joined by ramps, and expansion
-- may not cross between them except over a ramp. Without it a player stood on low ground beside a
-- cliff could buy the plot on top of the cliff and walk up the side of the island. The client hides
-- those pads; this is what makes hiding them a rule rather than a suggestion.
local function HasConnectedNeighbor(Unlocked, Coords)
	for _, NeighborCoords in ipairs(PlotExpansionUtils.GetNeighborCoords(Coords)) do
		if table.find(Unlocked, NeighborCoords) and PlotLevelUtils.AreConnected(NeighborCoords, Coords) then
			return true
		end
	end

	return false
end

-- Everything still owed on a plot: its cost minus what is already in.
local function GetRemainingCost(Player, Coords)
	-- Player passed through so /dev quotes this caller FREE while everyone else on the server pays.
	local Cost = PlotExpansionUtils.GetPlotCost(Coords, Player)
	local Deposits = GetDeposits(Player)[Coords] or {}
	local Remaining = {}

	for MaterialName, Amount in pairs(Cost) do
		local Paid = tonumber(Deposits[MaterialName]) or 0
		local Owed = math.max(0, Amount - Paid)
		if Owed > 0 then
			Remaining[MaterialName] = Owed
		end
	end

	return Remaining, Cost
end

-- Feeds one chunk into a plot's fill.
--
-- Deliberately partial: it takes whatever the player can spare up to DepositPerTick per material and
-- BANKS it, so someone with 3 of the 20 logs needed still makes progress rather than being told no.
-- The plot completes the moment nothing is outstanding.
local function OnDepositPlot(Player, Coords)
	if BuyInFlight[Player] then
		return
	end

	local X, Y = PlotExpansionUtils.ParseCoords(Coords)
	if not X then
		return
	end
	Coords = PlotExpansionUtils.ToCoords(X, Y)

	if not PlotExpansionUtils.IsWithinBounds(X, Y) or not Player:GetAttribute("PlotLoaded") then
		return
	end

	local Unlocked = GetUnlockedPlots(Player)
	if table.find(Unlocked, Coords) then
		return
	end

	-- Same adjacency rule as buying, from the same helper so the two cannot drift.
	if not HasConnectedNeighbor(Unlocked, Coords) or not FindPlotTemplate(Coords) then
		return
	end

	-- Biome gates, checked on the DEPOSIT path too and not only on the buy.
	--
	-- Depositing is a purchase in slow motion: it banks materials and calls OnBuyPlot the moment the
	-- cost is met. Gating only the buy would let a player pour a whole plot's worth of materials into
	-- a locked pad and have it refused at the last unit.
	if not PlotService.CanUnlockPlot(Player, Coords) then
		return
	end

	-- A free plot has nothing to fill, so it completes immediately.
	if PlotExpansionConfig.FreePlotUnlocks == true then
		OnBuyPlot(Player, Coords)
		return
	end

	local Remaining, Cost = GetRemainingCost(Player, Coords)
	if next(Remaining) == nil then
		OnBuyPlot(Player, Coords)
		return
	end

	-- CHUNK RAMP - the half of the acceleration that has no ceiling.
	--
	-- The client already shortens the GAP between ticks as a fill builds, but that bottoms out at the
	-- interval floor, and one unit per tick then caps the whole thing at roughly 28 units a second no
	-- matter how long the player stands there. Past DepositChunkRampAfterUnits each tick starts
	-- carrying more instead, so a long fill keeps getting faster rather than flattening off.
	--
	-- Computed from what is already banked on THIS plot, server-side, so the rate is never something
	-- the client can claim - it only chooses how often to ask.
	local Paid = 0
	for MaterialName, Amount in pairs(Cost) do
		Paid += math.max(0, Amount - (Remaining[MaterialName] or 0))
	end

	local PerTick = math.max(1, math.floor(tonumber(PlotExpansionConfig.DepositPerTick) or 1))
	local ChunkAfter = math.max(0, math.floor(tonumber(PlotExpansionConfig.DepositChunkRampAfterUnits) or 8))
	local ChunkEvery = math.max(1, math.floor(tonumber(PlotExpansionConfig.DepositChunkRampEveryUnits) or 6))
	local ChunkMax = math.max(PerTick, math.floor(tonumber(PlotExpansionConfig.DepositMaxPerTick) or 20))

	if Paid > ChunkAfter then
		PerTick = math.clamp(PerTick + math.floor((Paid - ChunkAfter) / ChunkEvery), PerTick, ChunkMax)
	end
	local Taken = {}
	local MovedAny = false

	for MaterialName, Owed in pairs(Remaining) do
		-- A CURRENCY LINE FILLS EXACTLY LIKE A MATERIAL ONE, out of the wallet instead of the bag, so a
		-- cash cost inherits the whole deposit mechanic for free: the same ramp, the same banked partial
		-- fill, the same refund on settle. The only difference is which balance it reads.
		local IsCurrency = PlotExpansionUtils.IsCurrency(MaterialName)
		local Held

		if IsCurrency then
			Held = Wallet.GetCurrency(Player, MaterialName) or 0
		else
			Held = InventoryService.GetAmount(Player, MaterialName) or 0
		end

		-- Cash moves in whole CHUNKS rather than one unit a tick. A plank cost of 40 and a cash cost of
		-- 400 are the same size of ask, but at one-a-tick the cash line would take ten times as long to
		-- fill and the pad would sit there counting pennies long after the materials were in.
		local Step = IsCurrency
			and math.max(PerTick, math.ceil((Cost[MaterialName] or 0) / CurrencyFillTicks))
			or PerTick
		local Move = math.min(Step, Owed, Held)

		if Move > 0 then
			-- Spent one material at a time rather than through PayCost, which is all-or-nothing and
			-- would refuse the whole thing when the player is short on any single item.
			local Spent
			if IsCurrency then
				Spent = InventoryService.SpendCurrency(Player, MaterialName, Move)
			else
				Spent = InventoryService.SpendItem(Player, MaterialName, Move)
			end

			if Spent then
				Taken[MaterialName] = Move
				MovedAny = true
			end
		end
	end

	if not MovedAny then
		return
	end

	local Deposits = GetDeposits(Player)
	local Entry = Deposits[Coords] or {}
	for MaterialName, Amount in pairs(Taken) do
		Entry[MaterialName] = (tonumber(Entry[MaterialName]) or 0) + Amount
	end
	Deposits[Coords] = Entry
	GameStore.Set(Player, "PlotDeposits", Deposits)

	-- Tell the client exactly what moved, so it can fly those materials into the pad.
	if DepositRemote then
		DepositRemote:FireClient(Player, Coords, Taken)
	end

	-- Fully paid now? Buy it. OnBuyPlot re-checks affordability, so the banked amount is handed back
	-- first and immediately spent, keeping a single place that owns the purchase.
	local StillOwed = GetRemainingCost(Player, Coords)
	if next(StillOwed) == nil then
		local Refund = Deposits[Coords] or {}
		for MaterialName, Amount in pairs(Refund) do
			if PlotExpansionUtils.IsCurrency(MaterialName) then
				InventoryService.GrantCurrency(Player, MaterialName, Amount)
			else
				InventoryService.GrantItem(Player, MaterialName, Amount, { Source = "PlotDepositSettle" })
			end
		end

		Deposits[Coords] = nil
		GameStore.Set(Player, "PlotDeposits", Deposits)

		OnBuyPlot(Player, Coords)
	end
end

-- The set of biomes whose Mega Tree this player has beaten.
--
-- Persisted, and only ever added to. The tree regrows so it can be beaten again for its reward, but
-- the biome it opened must never close behind the player.
function PlotService.GetDefeatedMegaTrees(Player)
	local Defeated = GameStore.Get(Player, BiomeConfig.DefeatedStoreKey, 30)
	if typeof(Defeated) ~= "table" then
		Defeated = {}
	end

	return Defeated
end

-- Records a Mega Tree kill. Idempotent: beating a tree that is already recorded changes nothing, which
-- is what lets it regrow and be farmed without touching progression.
--
-- Returns true only on the FIRST kill for that biome, so a caller can tell an unlock from a repeat.
function PlotService.MarkMegaTreeDefeated(Player, Biome)
	if type(Biome) ~= "string" or Biome == "" then
		return false
	end

	local Defeated = PlotService.GetDefeatedMegaTrees(Player)
	if Defeated[Biome] then
		return false
	end

	Defeated[Biome] = true
	GameStore.Set(Player, BiomeConfig.DefeatedStoreKey, Defeated)
	return true
end

-- How many plots this player owns.
--
-- Reads the SESSION CACHE, so this is a table length rather than a datastore round trip - which is
-- what makes it safe to call from a regrow, where it runs on every felled node.
--
-- Returns 0 rather than nil for a player whose profile has not loaded, so callers can do arithmetic
-- on it without guarding. A brand new island counts its starting plots, which is correct: those are
-- owned.
function PlotService.GetPlotCount(Player)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return 0
	end

	-- The cache only, never GetUnlockedPlots: that one falls through to GameStore.Get with a 30 second
	-- timeout, and a regrow must not be able to yield for half a minute.
	local Unlocked = SessionUnlockedPlots[Player]
	return Unlocked and #Unlocked or 0
end

-- Whether the biome rules allow this plot. Cost and adjacency are the caller's own checks.
function PlotService.CanUnlockPlot(Player, Coords)
	return BiomeUtils.CanUnlock(Coords, GetUnlockedPlots(Player), PlotService.GetDefeatedMegaTrees(Player))
end

-- Hands a player a plot outright: no cost, no adjacency, no biome gate.
--
-- FOR DEBUG COMMANDS ONLY. Every normal route in is OnBuyPlot or OnDepositPlot, which check all three.
-- This exists so a tester can reach content that sits behind sixty-nine purchases without spending an
-- afternoon on it.
--
-- Returns false if the plot is already owned or has no authored tile, so a caller can count what it
-- actually granted.
function PlotService.GrantPlot(Player, Coords)
	local X, Y = PlotExpansionUtils.ParseCoords(Coords)
	if not X or not PlotExpansionUtils.IsWithinBounds(X, Y) then
		return false
	end
	Coords = PlotExpansionUtils.ToCoords(X, Y)

	if not FindPlotTemplate(Coords) then
		return false
	end

	local Unlocked = GetUnlockedPlots(Player)
	if table.find(Unlocked, Coords) then
		return false
	end

	table.insert(Unlocked, Coords)
	GameStore.Set(Player, "PlotsUnlocked", Unlocked)

	-- JustBought is deliberately NOT set: sixty-nine rise tweens and unlock banners at once would be a
	-- fireworks show of its own and would drown the thing being tested.
	PlotService.AddPlot(Player, Coords, false)
	return true
end

function OnBuyPlot(Player, Coords)
	if BuyInFlight[Player] then
		return
	end

	local X, Y = PlotExpansionUtils.ParseCoords(Coords)
	if not X then
		return
	end
	Coords = PlotExpansionUtils.ToCoords(X, Y)

	if not PlotExpansionUtils.IsWithinBounds(X, Y) then
		return
	end

	if not Player:GetAttribute("PlotLoaded") then
		return
	end

	BuyInFlight[Player] = true

	local Unlocked = GetUnlockedPlots(Player)

	if table.find(Unlocked, Coords) then
		BuyInFlight[Player] = nil
		return
	end

	if not HasConnectedNeighbor(Unlocked, Coords) then
		BuyInFlight[Player] = nil
		return
	end

	-- Biome gates. The client hides the cost and shows the reason on a gated pad, so reaching here
	-- means either a race or a modified client - either way it is simply refused.
	local Allowed, Reason = PlotService.CanUnlockPlot(Player, Coords)
	if not Allowed then
		if Reason then
			ToastsService:SpawnNotification(Reason, 2.5, Color3.fromRGB(255, 75, 78), Player)
		end
		BuyInFlight[Player] = nil
		return
	end

	local Cost = PlotExpansionUtils.GetPlotCost(Coords, Player)

	if not FindPlotTemplate(Coords) then
		BuyInFlight[Player] = nil
		return
	end

	-- AN EMPTY COST SKIPS THE CHARGE ENTIRELY (v3.8.55).
	--
	-- The FreePlotUnlocks flag used to be the only way a cost came back empty, so testing the flag and
	-- testing the cost were the same test. /dev added a second way, and paying an empty cost - while it
	-- would in fact succeed, since PayCost over no lines has nothing to refuse - would still walk the
	-- whole affordability path for a plot that costs nothing. Testing the COST says what is meant.
	if next(Cost) ~= nil then
		-- SPLIT FIRST. A plot cost is a flat map that may carry a currency key alongside its materials,
		-- and NormalizeCost reads a flat table as ALL ITEMS - so passing it straight through would look
		-- for an inventory item called "Cash", find none, and refuse every plot with a cash line on it.
		local Charge = PlotExpansionUtils.SplitCost(Cost)

		local CanAfford = InventoryService.CanAffordCost(Player, Charge)
		if not CanAfford then
			ToastsService:SpawnNotification("You don't have enough materials!", 2, Color3.fromRGB(255, 75, 78), Player)
			BuyInFlight[Player] = nil
			return
		end

		local Paid = InventoryService.PayCost(Player, Charge)
		if not Paid then
			ToastsService:SpawnNotification("You don't have enough materials!", 2, Color3.fromRGB(255, 75, 78), Player)
			BuyInFlight[Player] = nil
			return
		end
	end

	table.insert(Unlocked, Coords)
	GameStore.Set(Player, "PlotsUnlocked", Unlocked)

	-- Counted here rather than in AddPlot: AddPlot also runs on JOIN for every plot the player
	-- already owns, which would re-award the achievement on every login.
	Achievements.Advance(Player, "PlotsUnlocked", 1)

	PlotService.AddPlot(Player, Coords, true)

	-- THE FREE FIRST EGG (v3.9.425): buying the Animal Farm offers it. Here, not in AddPlot, for the same
	-- reason as the achievement above - AddPlot also rebuilds owned plots on join.
	local EggModule = script.Parent.Parent:FindFirstChild("Pets") and script.Parent.Parent.Pets:FindFirstChild("EggService")
	if EggModule then
		pcall(function()
			require(EggModule).OnPlotBought(Player, Coords)
		end)
	end

	BuyInFlight[Player] = nil
end

local function OnPlayerAdded(Player)
	Player.CharacterAdded:Connect(function(Character)
		if Player:GetAttribute("PlotLoaded") then
			MoveCharacterToIsland(Player, Character)
		end
	end)

	task.spawn(LoadPlayerIsland, Player)
end

-- Tears a player's island down, and every per-player cache with it.
--
-- PUBLIC because /reset-data needs the same teardown a leave does. SessionUnlockedPlots is the one
-- that matters there - it is the cache GetUnlockedPlots reads FIRST, so a reset that skipped this
-- would wipe the save and then rebuild the old island straight back out of memory.
--
-- KeepIsland is what separates a RESET from a LEAVE. With it, only the tiles inside Land are removed;
-- the Plot folder, its Origin and the Land folder itself all survive, and the island slot stays
-- claimed. That is not tidiness - the client resolves its LandFolder once and holds it forever, so
-- replacing the folder breaks every client-side reader of it. A real leave passes nothing and the
-- whole thing goes, freeing the slot for the next player.
--
-- PlotLoaded is cleared here rather than by the caller so the flag can never outlive the tiles it
-- describes. WorkerService waits on it, and a stale true would send workers looking for a plot that
-- has just been emptied.
function PlotService.UnloadPlayer(Player, KeepIsland)
	local PlayerMods = PlotModConnections[Player]
	if PlayerMods then
		for _, Connections in pairs(PlayerMods) do
			for _, Connection in pairs(Connections) do
				if typeof(Connection) == "RBXScriptConnection" then
					Connection:Disconnect()
				end
			end
		end
		PlotModConnections[Player] = nil
	end

	-- Any load still building this island stops at its next frame.
	LoadGeneration[Player] = nil

	local Plot = PlotFolders[Player]
	if Plot then
		if KeepIsland then
			local LandFolder = Plot:FindFirstChild("Land")
			if LandFolder then
				LandFolder:ClearAllChildren()
			end
		else
			PlotFolders[Player] = nil

			-- TORN DOWN OVER A FEW FRAMES (v3.9.278), not in one Destroy. Renamed FIRST, so for every lookup
			-- by player name - and for the same player rejoining - it is already gone; only its tiles linger
			-- for the fraction of a second the teardown takes. The SLOT stays claimed until the last tile is
			-- gone, so a new arrival can never be built on top of an island still being removed.
			Plot.Name = "_Unloading_" .. Plot.Name
			local Slot = SlotAssignments[Player]
			task.spawn(function()
				local LandFolder = Plot:FindFirstChild("Land")
				local FrameStart = os.clock()
				for _, Tile in ipairs(LandFolder and LandFolder:GetChildren() or {}) do
					if os.clock() - FrameStart >= ISLAND_FRAME_BUDGET then
						task.wait()
						FrameStart = os.clock()
					end
					Tile:Destroy()
				end
				Plot:Destroy()
				if SlotAssignments[Player] == Slot then
					SlotAssignments[Player] = nil
				end
			end)
		end
	end

	BuyInFlight[Player] = nil
	SessionUnlockedPlots[Player] = nil

	if Player.Parent then
		Player:SetAttribute("PlotLoaded", false)
	end
end

-- Builds the island from whatever is saved right now, and moves the character onto it.
--
-- Deliberately NOT OnPlayerAdded. That also connects Player.CharacterAdded, and a reset does not tear
-- that connection down - calling it again would leave two handlers teleporting the same character to
-- the island on every future spawn. This is the half that is safe to run more than once.
function PlotService.LoadPlayer(Player)
	LoadPlayerIsland(Player)
end

local function OnPlayerRemoving(Player)
	PlotService.UnloadPlayer(Player)
end

-- Warns about authored plots the game cannot reach.
--
-- A plot outside MaxPlotX/MaxPlotY fails IsWithinBounds, which means no buy pad and a refused
-- purchase - it is simply invisible to the game, with no error anywhere. Thirty-three plots were added
-- past y=9 and sat dead until the bound was raised, so this shouts rather than letting it repeat.
--
-- Also flags a plot with no Biome attribute: BiomeUtils treats those as unassigned, so they are
-- ungated AND do not count toward their biome's completion for the Mega Tree gate.
local function ValidatePlotAssets()
	local Root = GetPlotAssetRoot()
	if not Root then
		return
	end

	local OutOfBounds, Untagged, Furthest = 0, 0, 0

	for _, Child in ipairs(Root:GetChildren()) do
		local X, Y = PlotExpansionUtils.ParseCoords(Child.Name)
		if X then
			Furthest = math.max(Furthest, math.abs(Y))

			if not PlotExpansionUtils.IsWithinBounds(X, Y) then
				OutOfBounds += 1
			end

			local Biome = Child:GetAttribute("Biome")
			if type(Biome) ~= "string" or Biome == "" then
				Untagged += 1
			end
		end
	end

	if OutOfBounds > 0 then
		warn(string.format(
			"PlotService: %d plot assets are outside MaxPlotX=%d / MaxPlotY=%d and can never be bought. "
				.. "Furthest authored |y| is %d.",
			OutOfBounds, PlotExpansionConfig.MaxPlotX, PlotExpansionConfig.MaxPlotY, Furthest))
	end

	if Untagged > 0 then
		warn(string.format(
			"PlotService: %d plot assets have no Biome attribute, so they are ungated and do not count "
				.. "toward any biome's Mega Tree gate.",
			Untagged))
	end
end

function PlotService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	ValidatePlotAssets()

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local GameCommunication = Communication:WaitForChild("GAME")
	local PlotsCommunication = GameCommunication:WaitForChild("Plots")
	local BuyPlotRemote = PlotsCommunication:WaitForChild("BuyPlot")
	DepositRemote = PlotsCommunication:WaitForChild("DepositPlot")

	BuyPlotRemote.OnServerEvent:Connect(OnBuyPlot)
	DepositRemote.OnServerEvent:Connect(OnDepositPlot)

	Players.PlayerAdded:Connect(OnPlayerAdded)
	Players.PlayerRemoving:Connect(OnPlayerRemoving)

	for _, Player in ipairs(Players:GetPlayers()) do
		OnPlayerAdded(Player)
	end
end

return PlotService
