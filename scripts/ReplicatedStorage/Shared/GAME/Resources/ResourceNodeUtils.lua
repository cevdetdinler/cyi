-- ResourceNodeUtils.luau
-- Stateless helpers for the resource node system, shared by server and client. All node/tag/asset
-- resolution lives here so ResourceNodeService and the client controllers agree on the contract.
--
-- API:
--   ResourceNodeUtils.GetTagPrefix()                 -> string
--   ResourceNodeUtils.BuildTagList()                 -> { "ResourceNode_Tree", ... } (one per node)
--   ResourceNodeUtils.GetNodeNameFromTag(Tag)        -> NodeName? (strips the prefix)
--   ResourceNodeUtils.GetNodeNameFromInstance(Inst)  -> NodeName? (reads its ResourceNode_* tag)
--   ResourceNodeUtils.GetEntry(NodeName)             -> catalog node entry?
--   ResourceNodeUtils.GetCategory(NodeName)          -> categoryEntry?, categoryName?
--   ResourceNodeUtils.GetToolName(NodeName)          -> "Axe" | "Pickaxe" | nil
--   ResourceNodeUtils.GetChopRange(NodeName)         -> number
--   ResourceNodeUtils.GetMaterialRange(NodeName)     -> Min, Max (inclusive material-per-hit range)
--   ResourceNodeUtils.IsInteractive(NodeName)        -> boolean (has a click/tap interaction now)
--   ResourceNodeUtils.CanPlayerBreak(Player, NodeName) -> boolean (their tool tier is high enough)
--   ResourceNodeUtils.IsLiveNodeInstance(Inst)       -> boolean (real workspace node, not a visual clone)
--   ResourceNodeUtils.IsNestedNode(Inst)             -> boolean (tagged inside another tagged node)
--   ResourceNodeUtils.CanBecomeLiveNode(Inst)        -> boolean (tagged clone may enter workspace soon)
--   ResourceNodeUtils.WaitForLiveNode(Inst, Timeout) -> boolean
--   ResourceNodeUtils.StripResourceTags(Inst)        -> nil (remove ResourceNode_* tags from clone tree)
--   ResourceNodeUtils.GetMaxState()                  -> number (count of destroyed states)
--   ResourceNodeUtils.GetNodePivot(Instance)         -> CFrame
--   ResourceNodeUtils.GetStateModelTemplate(NodeName, StateIndex) -> Model? (1..MaxState)
--   ResourceNodeUtils.WaitForOwningTileSettled(Node) -> yields until the node's plot tile finishes rising

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))

local ResourceNodeUtils = {}

function ResourceNodeUtils.GetTagPrefix()
	return ResourceNodeCatalog.Settings.TagPrefix
end

function ResourceNodeUtils.BuildTagList()
	local Prefix = ResourceNodeCatalog.Settings.TagPrefix
	local Tags = {}
	for NodeName in pairs(ResourceNodeCatalog.Nodes) do
		table.insert(Tags, Prefix .. NodeName)
	end
	return Tags
end

function ResourceNodeUtils.GetNodeNameFromTag(Tag)
	local Prefix = ResourceNodeCatalog.Settings.TagPrefix
	if typeof(Tag) ~= "string" or Tag:sub(1, #Prefix) ~= Prefix then
		return nil
	end

	local NodeName = Tag:sub(#Prefix + 1)
	if ResourceNodeCatalog.Nodes[NodeName] then
		return NodeName
	end

	return nil
end

function ResourceNodeUtils.GetNodeNameFromInstance(Instance)
	if not Instance then
		return nil
	end

	for _, Tag in ipairs(CollectionService:GetTags(Instance)) do
		local NodeName = ResourceNodeUtils.GetNodeNameFromTag(Tag)
		if NodeName then
			return NodeName
		end
	end

	return nil
end

function ResourceNodeUtils.IsResourceVisual(Instance)
	local Current = Instance
	while Current and Current ~= workspace do
		if Current:GetAttribute("ResourceNodeVisual") == true then
			return true
		end
		Current = Current.Parent
	end

	return false
end

-- A tagged Model nested inside ANOTHER tagged Model is a duplicate tag. Authoring commonly puts the
-- ResourceNode_* tag on both a tree Model and its inner mesh Model. The OUTERMOST tagged Model owns
-- the node - it is the one carrying the authored Holder/PrimaryPart at the base. Registering the inner
-- one as well creates a second runtime that fights the first over the same authored parts' visibility
-- and aligns its destroyed states to an arbitrary mesh part, so states render at the wrong height.
function ResourceNodeUtils.IsNestedNode(Instance)
	if typeof(Instance) ~= "Instance" then
		return false
	end

	local Ancestor = Instance.Parent
	while Ancestor and Ancestor ~= game do
		if Ancestor:IsA("Model") and ResourceNodeUtils.GetNodeNameFromInstance(Ancestor) then
			return true
		end
		Ancestor = Ancestor.Parent
	end

	return false
end

function ResourceNodeUtils.IsLiveNodeInstance(Instance)
	if typeof(Instance) ~= "Instance" or not Instance:IsA("Model") then
		return false
	end

	if not Instance:IsDescendantOf(workspace) then
		return false
	end

	if ResourceNodeUtils.IsResourceVisual(Instance) or ResourceNodeUtils.IsNestedNode(Instance) then
		return false
	end

	return ResourceNodeUtils.GetNodeNameFromInstance(Instance) ~= nil
end

function ResourceNodeUtils.CanBecomeLiveNode(Instance)
	if typeof(Instance) ~= "Instance" or not Instance:IsA("Model") then
		return false
	end

	if Instance:IsDescendantOf(ReplicatedStorage) then
		return false
	end

	if ResourceNodeUtils.IsResourceVisual(Instance) or ResourceNodeUtils.IsNestedNode(Instance) then
		return false
	end

	return ResourceNodeUtils.GetNodeNameFromInstance(Instance) ~= nil
end

function ResourceNodeUtils.WaitForLiveNode(Instance, TimeoutSeconds)
	if ResourceNodeUtils.IsLiveNodeInstance(Instance) then
		return true
	end

	if not ResourceNodeUtils.CanBecomeLiveNode(Instance) then
		return false
	end

	local Deadline = os.clock() + (TimeoutSeconds or 5)
	while os.clock() < Deadline do
		if ResourceNodeUtils.IsLiveNodeInstance(Instance) then
			return true
		end
		if not ResourceNodeUtils.CanBecomeLiveNode(Instance) then
			return false
		end
		RunService.Heartbeat:Wait()
	end

	return ResourceNodeUtils.IsLiveNodeInstance(Instance)
end

function ResourceNodeUtils.StripResourceTags(Instance)
	if typeof(Instance) ~= "Instance" then
		return
	end

	local Prefix = ResourceNodeCatalog.Settings.TagPrefix
	local function Strip(Subject)
		for _, Tag in ipairs(CollectionService:GetTags(Subject)) do
			if Tag:sub(1, #Prefix) == Prefix then
				CollectionService:RemoveTag(Subject, Tag)
			end
		end
	end

	Strip(Instance)
	for _, Descendant in ipairs(Instance:GetDescendants()) do
		Strip(Descendant)
	end
end

function ResourceNodeUtils.GetEntry(NodeName)
	return ResourceNodeCatalog.Nodes[NodeName]
end

function ResourceNodeUtils.GetCategory(NodeName)
	local Entry = ResourceNodeCatalog.Nodes[NodeName]
	if not Entry then
		return nil, nil
	end

	local CategoryName = Entry.Category
	return ResourceNodeCatalog.Categories[CategoryName], CategoryName
end

function ResourceNodeUtils.GetToolName(NodeName)
	local Category = ResourceNodeUtils.GetCategory(NodeName)
	return Category and Category.Tool or nil
end

function ResourceNodeUtils.GetChopRange(NodeName)
	local Category = ResourceNodeUtils.GetCategory(NodeName)
	return Category and Category.ChopRange or 6
end

-- Material granted per hit, as an inclusive range. A node with no MaterialPerHitMax returns the same
-- number twice, so callers can always treat it as a range. Rolling within it is the SERVER's job -
-- never the client's, or two players would disagree about what was granted.
function ResourceNodeUtils.GetMaterialRange(NodeName)
	local Entry = ResourceNodeCatalog.Nodes[NodeName]
	if not Entry then
		return 0, 0
	end

	local Min = math.max(0, math.floor(tonumber(Entry.MaterialPerHit) or 0))
	local Max = math.max(Min, math.floor(tonumber(Entry.MaterialPerHitMax) or Min))
	return Min, Max
end

function ResourceNodeUtils.IsInteractive(NodeName)
	local Entry = ResourceNodeCatalog.Nodes[NodeName]
	return Entry ~= nil and Entry.Interaction ~= nil
end

-- Whether this player's tools are good enough to break this node at all.
--
-- The gate that MATTERS is server-side, in ResourceNodeService's chop path - a client deciding what it
-- may chop would decide it may chop everything. This is the same rule made readable, so the client can
-- decline to AIM at something it already knows will be refused: a rocket that flies the length of the
-- plot into a bamboo stand and does nothing looks like the power is broken.
--
-- Reads the Player ATTRIBUTE published by ToolUpgradeService, which is what the server's own gate
-- reads, and RequiredTool names WHICH tool - or a pickaxe node would be checked against the axe.
-- ResourceNodeService calls this too, so there is one implementation rather than two that can drift.
function ResourceNodeUtils.CanPlayerBreak(Player, NodeName)
	local Entry = ResourceNodeCatalog.Nodes[NodeName]
	if not Entry then
		return false
	end

	-- Ungated nodes are breakable by anyone holding the right tool at all.
	if not Entry.RequiredToolLevel then
		return true
	end

	if typeof(Player) ~= "Instance" then
		return false
	end

	local RequiredTool = Entry.RequiredTool or "Axe"
	local Level = tonumber(Player:GetAttribute(RequiredTool .. "Level")) or 1
	return Level >= Entry.RequiredToolLevel
end

function ResourceNodeUtils.GetMaxState()
	return #ResourceNodeCatalog.DestroyStates
end

function ResourceNodeUtils.GetNodePivot(Instance)
	if typeof(Instance) == "Instance" then
		if Instance:IsA("Model") then
			return Instance:GetPivot()
		elseif Instance:IsA("BasePart") then
			return Instance.CFrame
		end
	end

	return CFrame.new()
end

-- Resolves the destroyed-state template model for a node (StateIndex 1..MaxState).
-- Assets.GAME.<AssetsFolderName>.<CategorySubfolder>.<NodeName>.<DestroyedStatesFolderName>.<StateName>
function ResourceNodeUtils.GetStateModelTemplate(NodeName, StateIndex)
	local StateName = ResourceNodeCatalog.DestroyStates[StateIndex]
	if not StateName then
		return nil
	end

	local Category = ResourceNodeUtils.GetCategory(NodeName)
	if not Category then
		return nil
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local AssetsRoot = GameAssets and GameAssets:FindFirstChild(ResourceNodeCatalog.Settings.AssetsFolderName)
	local CategoryFolder = AssetsRoot and AssetsRoot:FindFirstChild(Category.AssetSubfolder)
	local NodeFolder = CategoryFolder and CategoryFolder:FindFirstChild(NodeName)
	local StatesFolder = NodeFolder and NodeFolder:FindFirstChild(ResourceNodeCatalog.Settings.DestroyedStatesFolderName)
	local Template = StatesFolder and StatesFolder:FindFirstChild(StateName)

	if Template and Template:IsA("Model") then
		return Template
	end

	return nil
end

-- Yields until the plot tile that owns this node has finished its buy-rise animation, so callers
-- capture a RESTING pivot/position instead of a transient one mid-rise (otherwise the node system
-- and the plot rise tween fight over the same parts). The plot system marks a bought tile with a
-- "JustBought" attribute (server-set before it replicates) and a "Tweening" attribute that is true
-- during the client rise and false when done. Returns immediately for nodes not on a rising tile.
function ResourceNodeUtils.WaitForOwningTileSettled(Node)
	local Tile = nil
	local Ancestor = Node.Parent
	while Ancestor and Ancestor ~= workspace do
		if Ancestor:GetAttribute("JustBought") ~= nil then
			Tile = Ancestor
			break
		end
		Ancestor = Ancestor.Parent
	end

	if not Tile then
		return
	end

	-- Wait only while the tile is EXPLICITLY tweening. The old condition was `~= false`, which treated
	-- a MISSING attribute as "still tweening" and stalled for the full deadline. That fired constantly
	-- once StreamingEnabled was on: "Tweening" is a client-only attribute so it does not survive a
	-- stream-out, while the server's "JustBought" does - so any owned plot the player walked away from
	-- and came back to arrived with JustBought set and Tweening gone, and every tree on it took 5
	-- seconds to become choppable.
	--
	-- Registering during a rise is harmless anyway: since v0.3.14 the real tile sits at its
	-- server-final pivot for the whole animation and only a clone moves, so the pivot captured at
	-- registration is correct either way. Erring toward registering early is strictly better than
	-- erring toward a five second stall.
	local Deadline = os.clock() + 5
	while Tile.Parent and Tile:GetAttribute("Tweening") == true and os.clock() < Deadline do
		RunService.Heartbeat:Wait()
	end
end

return ResourceNodeUtils
