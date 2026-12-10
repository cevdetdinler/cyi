-- RollItemCatalogReader.luau
-- RIVET reader for Shared.CONFIG.Content.RollItemCatalog.
--
-- API:
--   RollItemCatalogReader.GetItem(ItemId) -> table?
--   RollItemCatalogReader.GetSortedItems() -> array
--   RollItemCatalogReader.GetRollableItems(Zone?) -> array
--   RollItemCatalogReader.GetOdds(ItemId) -> number
--   RollItemCatalogReader.GetDenominator(ItemId) -> number
--   RollItemCatalogReader.GetRarityTier(ItemIdOrOdds) -> table
--   RollItemCatalogReader.GetImage(ItemId) -> string
--   RollItemCatalogReader.GetDisplayName(ItemId) -> string

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ConfigFolder = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG")
local RollItemCatalog = require(ConfigFolder:WaitForChild("Content"):WaitForChild("RollItemCatalog"))

local RollItemCatalogReader = {}

local SortedItems = nil
local TotalRollableWeight = nil

local function DeepCopy(Value)
	if type(Value) ~= "table" then
		return Value
	end

	local Copy = {}
	for Key, NestedValue in pairs(Value) do
		Copy[Key] = DeepCopy(NestedValue)
	end

	return Copy
end

local function EnsureBuilt()
	if SortedItems and TotalRollableWeight then
		return
	end

	local WeightTotal = 0
	local Items = {}

	for ItemId, Item in pairs(RollItemCatalog.Items) do
		local Entry = DeepCopy(Item)
		Entry.Id = ItemId
		Entry.Weight = math.max(tonumber(Entry.Weight) or 0, 0)
		Entry.MinZone = math.max(math.floor(tonumber(Entry.MinZone) or 1), 1)

		if Entry.Weight > 0 and Entry.Craftable ~= true then
			WeightTotal += Entry.Weight
		end

		table.insert(Items, Entry)
	end

	table.sort(Items, function(Left, Right)
		if Left.Weight == Right.Weight then
			return Left.Id < Right.Id
		end

		return Left.Weight > Right.Weight
	end)

	for LayoutOrder, Item in ipairs(Items) do
		Item.LayoutOrder = LayoutOrder
		if Item.Weight > 0 and WeightTotal > 0 then
			Item.Odds = Item.Weight / WeightTotal
		else
			Item.Odds = 0
		end
	end

	SortedItems = Items
	TotalRollableWeight = WeightTotal
end

function RollItemCatalogReader.GetItem(ItemId)
	if type(ItemId) ~= "string" then
		return nil
	end

	local Item = RollItemCatalog.Items[ItemId]
	if not Item then
		return nil
	end

	local Copy = DeepCopy(Item)
	Copy.Id = ItemId
	Copy.Weight = math.max(tonumber(Copy.Weight) or 0, 0)
	if TotalRollableWeight == nil then
		EnsureBuilt()
	end
	Copy.Odds = TotalRollableWeight > 0 and Copy.Weight / TotalRollableWeight or 0

	return Copy
end

function RollItemCatalogReader.GetSortedItems()
	EnsureBuilt()
	return DeepCopy(SortedItems)
end

function RollItemCatalogReader.GetRollableItems(Zone)
	EnsureBuilt()

	local ZoneNumber = math.max(math.floor(tonumber(Zone) or 1), 1)
	local RollableItems = {}

	for _, Item in ipairs(SortedItems) do
		if Item.Weight > 0 and Item.Craftable ~= true and ZoneNumber >= Item.MinZone then
			table.insert(RollableItems, DeepCopy(Item))
		end
	end

	if #RollableItems == 0 then
		local Fallback = RollItemCatalogReader.GetItem(RollItemCatalog.DefaultItemId)
		if Fallback then
			table.insert(RollableItems, Fallback)
		end
	end

	return RollableItems
end

function RollItemCatalogReader.GetOdds(ItemId)
	local Item = RollItemCatalogReader.GetItem(ItemId)
	return Item and math.max(tonumber(Item.Odds) or 0, 0) or 0
end

function RollItemCatalogReader.GetDenominator(ItemId)
	local Odds = RollItemCatalogReader.GetOdds(ItemId)
	if Odds <= 0 then
		return math.huge
	end

	return 1 / Odds
end

function RollItemCatalogReader.GetRarityTier(ItemIdOrOdds)
	local Odds = type(ItemIdOrOdds) == "number" and ItemIdOrOdds or RollItemCatalogReader.GetOdds(ItemIdOrOdds)
	local Denominator = Odds > 0 and 1 / Odds or math.huge
	local BestTier = RollItemCatalog.RarityTiers[1]

	for _, Tier in ipairs(RollItemCatalog.RarityTiers) do
		if Denominator >= Tier.Threshold then
			BestTier = Tier
		end
	end

	return DeepCopy(BestTier)
end

function RollItemCatalogReader.GetImage(ItemId)
	local Item = RollItemCatalogReader.GetItem(ItemId)
	return Item and Item.Image or ""
end

function RollItemCatalogReader.GetDisplayName(ItemId)
	local Item = RollItemCatalogReader.GetItem(ItemId)
	return Item and (Item.DisplayName or Item.Id) or tostring(ItemId or "")
end

return RollItemCatalogReader
