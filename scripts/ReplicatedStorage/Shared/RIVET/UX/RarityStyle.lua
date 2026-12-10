-- RarityStyle.lua
-- Applies rarity gradient and stroke styling to a GUI instance.
--
-- API:
--   RarityStyle.ApplyRarityStyle(GuiObject, RarityNameOrData)
--
-- RarityNameOrData can be:
--   - a string key into ItemCatalog.RarityGradients
--   - a data table with .Gradient and .Color fields

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))

local RarityStyle = {}

function RarityStyle.ApplyRarityStyle(instance, rarityNameOrData)
	if not instance then return end
	local data = type(rarityNameOrData) == "string" and ItemCatalog.RarityGradients[rarityNameOrData] or rarityNameOrData
	if not data or not data.Gradient or not data.Color then return end
	local ug = instance:FindFirstChild("UIGradient")
	if ug then ug.Color = data.Gradient end
	local stroke = instance:FindFirstChild("UIStroke")
	if stroke then stroke.Color = data.Color end
end

return RarityStyle
