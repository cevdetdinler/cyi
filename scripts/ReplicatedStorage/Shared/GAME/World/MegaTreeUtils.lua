-- MegaTreeUtils.luau
-- Finding a Mega Tree, and measuring how close you are to it.
--
-- WHY THIS EXISTS: a Mega Tree is 34 studs across and 48 tall, and its model pivot sits at the middle
-- of its own bounds - about 24 studs up, inside the canopy. Measuring to that pivot means the VERTICAL
-- offset eats most of the range: standing right against the trunk reads as 24.7 studs away when the
-- real gap is 12.6. Chop range failed outright and the axe barely armed.
--
-- So range is measured FLAT, on XZ, against the trunk. That is also what "am I at the tree" means to a
-- player, who cannot see the pivot and does not care how tall it is.
--
-- Shared so the client's aim, the client's axe, and the server's own re-check all use one measurement.
--
-- API:
--   MegaTreeUtils.FindTree(LandFolder, Biome) -> Model?
--   MegaTreeUtils.GetAnchor(Tree) -> Vector3?     the trunk centre, or the bounds centre
--   MegaTreeUtils.GetFlatDistance(Tree, Position) -> number?
--   MegaTreeUtils.GetBaseCentre(Tree) -> Vector3?  ground level under the trunk

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MegaTreeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MegaTreeConfig"))
local BiomeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BiomeConfig"))

local MegaTreeUtils = {}

function MegaTreeUtils.FindTree(LandFolder, Biome)
	if typeof(LandFolder) ~= "Instance" or type(Biome) ~= "string" then
		return nil
	end

	local Coords = (BiomeConfig.MegaTreePlots or {})[Biome]
	if not Coords then
		return nil
	end

	local Tile = LandFolder:FindFirstChild(Coords)
	if not Tile then
		return nil
	end

	return Tile:FindFirstChild((MegaTreeConfig.ModelPrefix or "MegaTree_") .. Biome, true)
end

-- The point range is measured against: the trunk, which is the part a player walks up to.
function MegaTreeUtils.GetAnchor(Tree)
	if typeof(Tree) ~= "Instance" then
		return nil
	end

	local Inner = Tree:FindFirstChild(MegaTreeConfig.InnerModelName or "MegaTree")
	local Trunk = Inner and Inner:FindFirstChild(MegaTreeConfig.TrunkName or "Trunk")
	if Trunk and Trunk:IsA("BasePart") then
		return Trunk.Position
	end

	local Ok, Frame = pcall(function()
		return Tree:GetBoundingBox()
	end)
	return Ok and Frame and Frame.Position or nil
end

-- Ground level under the trunk. Effects launched from the model pivot start inside the canopy.
function MegaTreeUtils.GetBaseCentre(Tree)
	if typeof(Tree) ~= "Instance" then
		return nil
	end

	local Ok, Frame, Size = pcall(function()
		return Tree:GetBoundingBox()
	end)
	if not Ok or not Frame then
		return nil
	end

	return Vector3.new(Frame.Position.X, Frame.Position.Y - (Size.Y / 2), Frame.Position.Z)
end

-- FLAT distance, ignoring height entirely.
function MegaTreeUtils.GetFlatDistance(Tree, Position)
	local Anchor = MegaTreeUtils.GetAnchor(Tree)
	if not Anchor or typeof(Position) ~= "Vector3" then
		return nil
	end

	return (Vector3.new(Anchor.X, 0, Anchor.Z) - Vector3.new(Position.X, 0, Position.Z)).Magnitude
end

return MegaTreeUtils
