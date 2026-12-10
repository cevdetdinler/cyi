-- RarityHelpers.luau
-- UI-friendly helpers around roll item rarity tiers.
--
-- API:
--   RarityHelpers.GetTier(ItemIdOrOdds) -> table
--   RarityHelpers.Apply(GuiObject, ItemIdOrOdds)

local RollItemCatalogReader = require(script.Parent:WaitForChild("RollItemCatalogReader"))

local RarityHelpers = {}

function RarityHelpers.GetTier(ItemIdOrOdds)
	return RollItemCatalogReader.GetRarityTier(ItemIdOrOdds)
end

function RarityHelpers.Apply(GuiObject, ItemIdOrOdds)
	if typeof(GuiObject) ~= "Instance" or not GuiObject:IsA("GuiObject") then
		return
	end

	local Tier = RarityHelpers.GetTier(ItemIdOrOdds)
	local Gradient = GuiObject:FindFirstChildWhichIsA("UIGradient")
	local Stroke = GuiObject:FindFirstChildWhichIsA("UIStroke")

	if Gradient and Tier.Gradient then
		Gradient.Color = Tier.Gradient
	end
	if Stroke and Tier.Color then
		Stroke.Color = Tier.Color
	end
end

return RarityHelpers
