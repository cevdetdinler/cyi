-- ToolEquipController.luau
-- Client proximity detection for auto-equipping the right tool. Finds the single CLOSEST resource
-- node within Settings.ToolEquipRange and asks the server to equip that node's tool (Axe for Wood,
-- Pickaxe for Stone). When both a Wood and Stone node are in range, the closer one wins. The server
-- (Server.GAME.Resources.ResourceNodeService) actually parents the tool so all players see it.
--
-- The request fires when the desired tool CHANGES, and additionally re-fires if the expected tool is
-- not actually on the character. A request can be dropped server-side (character still assembling,
-- node not tracked yet), and firing only on change would leave the player empty-handed until they
-- walked out of range and back. The verify pass makes that self-healing.
--
-- API:
--   ToolEquipController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")

local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))
local ToolAnimator = require(script.Parent:WaitForChild("ToolAnimator"))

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

local ResourceNodeUtils = require(ResolveSharedGameFolder():WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))
local ItemSpawnConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("ItemSpawnConfig"))
local MegaTreeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MegaTreeConfig"))
local MagicEventConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MagicEventConfig"))
local BiomeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BiomeConfig"))
-- Standing on a 5,5 dock arms the fishing rod.
local FishingConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("FishingConfig"))
local MegaTreeUtils = require(ResolveSharedGameFolder():WaitForChild("World"):WaitForChild("MegaTreeUtils"))

local ToolEquipController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local NodeInfo = {} -- Node -> { Position, Tool }
local Registering = {} -- Node -> true while waiting for its tile to settle
local EquipToolRemote = nil
local LastRequestedTool = nil
local LastRequestClock = 0
local CheckAccumulator = 0
local CHECK_INTERVAL = 0.15 -- seconds between proximity scans
local RETRY_INTERVAL = 1 -- seconds before re-asking when the expected tool is missing

local function RegisterNode(Node)
	if NodeInfo[Node] or Registering[Node] then
		return
	end

	if not ResourceNodeUtils.IsLiveNodeInstance(Node) and not ResourceNodeUtils.CanBecomeLiveNode(Node) then
		return
	end

	local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Node)
	local Tool = NodeName and ResourceNodeUtils.GetToolName(NodeName)
	if not Tool then
		return
	end

	Registering[Node] = true

	-- Capture the node position only after the owning tile's buy-rise finishes, so proximity uses the
	-- node's resting spot instead of a sunk/moving one mid-rise.
	task.spawn(function()
		if not ResourceNodeUtils.WaitForLiveNode(Node, 5) then
			Registering[Node] = nil
			return
		end

		ResourceNodeUtils.WaitForOwningTileSettled(Node)
		Registering[Node] = nil

		if not ResourceNodeUtils.IsLiveNodeInstance(Node) or NodeInfo[Node] then
			return
		end

		NodeInfo[Node] = {
			Position = ResourceNodeUtils.GetNodePivot(Node).Position,
			Tool = Tool,
		}
	end)
end

local function UnregisterNode(Node)
	Registering[Node] = nil
	NodeInfo[Node] = nil
end

-- Set while something else owns the character - currently a boat seat, which welds the player on.
--
-- SUPPRESSION IS EXPRESSED AS "NOTHING IS IN RANGE", not as skipping the loop, and that is the whole
-- trick: the equip logic still runs and still UNEQUIPS, so stepping aboard puts the axe away instead
-- of leaving the player sailing about holding it.
local Suppressed = false

local function GetDesiredTool(RootPosition)
	if Suppressed then
		return nil
	end

	-- ON A DOCK, THE ROD WINS OUTRIGHT. The 5,5 tile holds no resource nodes, and standing on it is
	-- the only thing that arms the rod - so there is nothing to rank it against.
	if FishingConfig.Enabled ~= false and FishingConfig.IsInZone(RootPosition) then
		return FishingConfig.ToolName
	end

	local Range = ResourceNodeCatalog.Settings.ToolEquipRange
	local ClosestTool = nil
	local ClosestDistance = math.huge

	-- DISTANCE FIRST, THEN THE LIVE CHECK (v3.9.360, live "ToolEquipController:127: Script timeout").
	-- NodeInfo holds every node on every plot in the server, and this runs every CHECK_INTERVAL.
	-- IsLiveNodeInstance walks ancestors (IsDescendantOf, nested and visual checks), so running it on
	-- every node first was thousands of ancestor walks a few times a second on a full server. Only nodes
	-- that are in range and closer than the best so far can change the answer, so only they pay for it.
	for Node, Info in pairs(NodeInfo) do
		local Distance = (Info.Position - RootPosition).Magnitude
		if Distance <= Range and Distance < ClosestDistance and ResourceNodeUtils.IsLiveNodeInstance(Node) then
			ClosestDistance = Distance
			ClosestTool = Info.Tool
		end
	end

	-- Spawned props are chopped with the same swing as a tree, so they arm the player the same way.
	-- Without this you walk up to a bomb empty-handed and have to swing at nothing before the axe
	-- appears. Only the local player's own spawns count, and only ones that have not gone off.
	if ItemSpawnConfig.Enabled ~= false then
		local Prefix = ItemSpawnConfig.TagPrefix or "ItemSpawn_"

		for ItemName, Entry in pairs(ItemSpawnConfig.Items) do
			if Entry.Tool then
				for _, Item in ipairs(CollectionService:GetTagged(Prefix .. ItemName)) do
					if Item:IsDescendantOf(workspace)
						and not Item:GetAttribute("Exploded")
						and Item:GetAttribute("SpawnOwner") == LocalPlayer.Name
					then
						local Ok, Position = pcall(function()
							return Item:GetPivot().Position
						end)

						if Ok then
							local Distance = (Position - RootPosition).Magnitude
							if Distance <= Range and Distance < ClosestDistance then
								ClosestDistance = Distance
								ClosestTool = Entry.Tool
							end
						end
					end
				end
			end
		end
	end

	-- A Mega Tree arms the player the same way a normal tree does, so you walk up to the boss with the
	-- axe already in hand rather than swinging at nothing once.
	--
	-- FLAT distance against the trunk, not to the model pivot. The pivot sits ~24 studs up inside the
	-- canopy, so measuring to it put a player touching the trunk at 24.7 studs and the axe never armed.
	if MegaTreeConfig.Enabled ~= false then
		local World = workspace:FindFirstChild("GAME")
		local Plots = World and World:FindFirstChild("Plots")
		local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
		local Land = Plot and Plot:FindFirstChild("Land")

		if Land then
			local MegaRange = tonumber(MegaTreeConfig.ToolEquipRange) or 30
			for Biome in pairs(BiomeConfig.MegaTreePlots or {}) do
				local Tree = MegaTreeUtils.FindTree(Land, Biome)
				if Tree then
					local Distance = MegaTreeUtils.GetFlatDistance(Tree, RootPosition)
					-- Compared against its OWN range but ranked on raw distance, so a nearer normal node
					-- still wins.
					if Distance and Distance <= MegaRange and Distance < ClosestDistance then
						ClosestDistance = Distance
						ClosestTool = MegaTreeConfig.Tool or "Axe"
					end
				end
			end
		end
	end

	-- The Magic Mega Tree arms the player the same way, and needs a much wider range than the Mega
	-- Tree's 30: its trunk mesh alone is 75 studs across, so its SURFACE is ~38 studs from the centre
	-- the distance is measured to. At 30 the axe would never arm anywhere a player could stand.
	--
	-- One tree in the world, not one per plot, so this walks workspace rather than the player's island.
	if MagicEventConfig.Enabled ~= false then
		local Island = workspace:FindFirstChild(MagicEventConfig.ModelName or "MagicEvent")
		local MagicTree = Island and Island:FindFirstChild(MagicEventConfig.TreeName or "Magic_Tree")
		if MagicTree then
			local Ok, Frame = pcall(function()
				return MagicTree:GetBoundingBox()
			end)
			if Ok and Frame then
				-- FLAT, matching the measurement MagicEventService re-checks hits with.
				local Distance = (Vector3.new(Frame.Position.X, 0, Frame.Position.Z)
					- Vector3.new(RootPosition.X, 0, RootPosition.Z)).Magnitude
				local MagicRange = tonumber(MagicEventConfig.ToolEquipRange) or 80
				if Distance <= MagicRange and Distance < ClosestDistance then
					ClosestDistance = Distance
					ClosestTool = MagicEventConfig.Tool or "Axe"
				end
			end
		end
	end

	return ClosestTool
end

local function Scan()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	-- FROZEN FOR THE CUTSCENE. MegaTreeCutscene takes the tool off at its own moment - the peak of the
	-- white wash, so it is never seen leaving the player's hand - and this must not put it back on the
	-- next scan, 0.15s later, in the middle of the void.
	--
	-- IT WOULD, TOO. The Mega Tree's range test below is FLAT (XZ only), and the cutscene lifts the
	-- player 6000 studs STRAIGHT UP - so their flat distance to the tree never changes and the tree
	-- reads as in range for the entire cutscene. That is also why the axe stayed in their hand through
	-- the whole thing before this: nothing ever considered them to have walked away from it.
	--
	-- FROZEN rather than "request nil": returning here leaves LastRequestedTool holding the tool while
	-- the character has none, which is exactly the case the verify pass below already re-arms. So the
	-- tool comes back on its own once the cutscene ends, with no restore code anywhere.
	if LocalPlayer:GetAttribute("InCutscene") then
		return
	end

	local DesiredTool = GetDesiredTool(Root.Position)

	if DesiredTool == LastRequestedTool then
		-- Nothing to hold, or already holding it: nothing to do.
		if DesiredTool == nil or Character:FindFirstChild(DesiredTool) then
			return
		end

		-- We asked for this tool and it is not on the character. Either the request was dropped or the
		-- tool was lost. Ask again, rate-limited so a genuinely missing asset cannot spam the remote.
		if (os.clock() - LastRequestClock) < RETRY_INTERVAL then
			return
		end
	end

	LastRequestedTool = DesiredTool
	LastRequestClock = os.clock()
	EquipToolRemote:FireServer(DesiredTool)
	ToolAnimator.SetHeldTool(DesiredTool) -- client-predicted idle; matches the server-equipped tool
end

-- Called by BoatController on sitting and standing. Nothing else should need it: auto-equip is
-- otherwise meant to be always-on.
function ToolEquipController.SetEnabled(Enabled)
	Suppressed = (Enabled == false)
end

function ToolEquipController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		EquipToolRemote = Communication:WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("EquipTool")

		for _, Tag in ipairs(ResourceNodeUtils.BuildTagList()) do
			for _, Node in ipairs(CollectionService:GetTagged(Tag)) do
				RegisterNode(Node)
			end
			CollectionService:GetInstanceAddedSignal(Tag):Connect(RegisterNode)
			CollectionService:GetInstanceRemovedSignal(Tag):Connect(UnregisterNode)
		end

		LocalPlayer.CharacterAdded:Connect(function()
			LastRequestedTool = nil -- server drops the tool on respawn; force a re-equip request
			LastRequestClock = 0
		end)

		RunService.Heartbeat:Connect(function(DeltaTime)
			CheckAccumulator += DeltaTime
			if CheckAccumulator < CHECK_INTERVAL then
				return
			end
			CheckAccumulator = 0
			Scan()
		end)
	end)
end

return ToolEquipController
