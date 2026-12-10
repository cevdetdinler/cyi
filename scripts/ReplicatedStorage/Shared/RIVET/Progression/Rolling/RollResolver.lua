-- RollResolver.luau
-- Server-safe weighted roll resolver for generic RIVET roll items.
--
-- API:
--   RollResolver.RollResults(RollTable, Zone?) -> array
--   RollResolver.GetForcedRollResults(RollNumber) -> array?
--   RollResolver.GetResultsCurrencyValue(Results) -> number

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ConfigFolder = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG")
local RollingConfig = require(ConfigFolder:WaitForChild("Progression"):WaitForChild("RollingConfig"))
local RollItemCatalogReader = require(script.Parent:WaitForChild("RollItemCatalogReader"))

local RollResolver = {}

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

local function IsNonItemRoll(Result)
	return type(Result) == "table" and Result.Type ~= "Item"
end

local function IsLuckRoll(Result)
	return type(Result) == "table" and Result.Type == "Luck"
end

local function IsBonusRoll(Result)
	return type(Result) == "table" and Result.Type == "Bonus"
end

local function GetBonusChances(RollTable)
	local BonusChance = math.clamp(tonumber(RollTable.BonusRollChance) or RollingConfig.DefaultStats.BonusRollChance, 0, 1)
	local StartChance = math.clamp(BonusChance * RollingConfig.DefaultStats.BonusTeaseMultiplier, BonusChance, RollingConfig.DefaultStats.MaxBonusStartChance)
	local ContinueChance = StartChance > 0 and math.clamp(math.sqrt(BonusChance / StartChance), 0, 1) or 0

	return StartChance, ContinueChance
end

local function RollWeightedItem(RollTable, Zone)
	local Items = RollItemCatalogReader.GetRollableItems(Zone)
	local Luck = math.max(tonumber(RollTable.Luck) or 1, 1)

	for Index = #Items, 1, -1 do
		local Item = Items[Index]
		local Odds = math.clamp(tonumber(Item.Odds) or 0, 0, 1)
		if Odds > 0 and math.random() < 1 - (1 - Odds) ^ Luck then
			return Item
		end
	end

	return Items[1]
end

local function RollNonItemType(RollTable, ForcedType)
	local BonusStartChance, BonusContinueChance = GetBonusChances(RollTable)
	local LuckRollChance = math.clamp(tonumber(RollTable.LuckRollChance) or RollingConfig.DefaultStats.LuckRollChance, 0, 1)

	if ForcedType == "Luck" then
		return math.random() < LuckRollChance and "Luck" or nil
	end

	if ForcedType == "Bonus" then
		return math.random() < BonusContinueChance and "Bonus" or nil
	end

	if math.random() < BonusStartChance then
		return "Bonus"
	end
	if math.random() < LuckRollChance then
		return "Luck"
	end

	return nil
end

local function RollResult(RollTable, NonItemRollCount, ForcedType, LuckMultiplier, Zone)
	local Count = tonumber(NonItemRollCount) or 0
	local Multiplier = math.max(tonumber(LuckMultiplier) or 1, 1)

	if Count >= RollingConfig.DefaultStats.MaxNonItemRolls then
		local Item = RollWeightedItem({
			Luck = (tonumber(RollTable.Luck) or 1) * Multiplier,
		}, Zone)
		return {
			Type = "Item",
			ItemId = Item.Id,
		}
	end

	local NonItemType = RollNonItemType(RollTable, ForcedType)
	if NonItemType == "Luck" then
		return {
			Type = "Luck",
			Multiplier = Multiplier * 2,
		}
	end
	if NonItemType == "Bonus" then
		return {
			Type = "Bonus",
		}
	end

	local Item = RollWeightedItem({
		Luck = (tonumber(RollTable.Luck) or 1) * Multiplier,
	}, Zone)

	return {
		Type = "Item",
		ItemId = Item.Id,
	}
end

local function RollColumn(RollTable, Zone)
	local Results = {}
	local ForcedType = nil
	local LuckMultiplier = 1
	local BonusCount = 0

	repeat
		local Result = RollResult(RollTable, #Results, ForcedType, LuckMultiplier, Zone)

		if IsLuckRoll(Result) then
			ForcedType = "Luck"
			LuckMultiplier = Result.Multiplier or LuckMultiplier
		elseif IsBonusRoll(Result) then
			ForcedType = "Bonus"
			BonusCount += 1
		end

		table.insert(Results, Result)
	until BonusCount >= RollingConfig.DefaultStats.BonusChainLengthForJackpot or not IsNonItemRoll(Result)

	return Results
end

function RollResolver.RollResults(RollTable, Zone)
	local Results = {}
	local ColumnCount = math.max(math.floor(tonumber(RollTable.Columns) or RollingConfig.DefaultStats.BaseColumns), 1)
	local MaxColumns = math.max(math.floor(tonumber(RollTable.MaxColumns) or RollingConfig.DefaultStats.MaxColumns), ColumnCount)
	local ExtraRollChance = math.clamp(tonumber(RollTable.ExtraRollChance) or 0, 0, 1)

	if ColumnCount < MaxColumns and math.random() < ExtraRollChance then
		ColumnCount += 1
	end

	for ColumnIndex = 1, math.clamp(ColumnCount, 1, MaxColumns) do
		Results[ColumnIndex] = RollColumn(RollTable, Zone)
	end

	return Results
end

function RollResolver.GetForcedRollResults(RollNumber)
	local ForcedResults = RollingConfig.ForcedRollResults[math.floor(tonumber(RollNumber) or 0)]
	if not ForcedResults then
		return nil
	end

	return DeepCopy(ForcedResults)
end

function RollResolver.GetResultCurrencyValue(Result)
	if type(Result) ~= "table" then
		return 0
	end

	if Result.Type == "Luck" then
		return RollingConfig.Currency.LuckReward
	end
	if Result.Type == "Bonus" then
		return RollingConfig.Currency.BonusReward
	end
	if Result.Type ~= "Item" then
		return 0
	end

	local Denominator = RollItemCatalogReader.GetDenominator(Result.ItemId)
	if Denominator == math.huge then
		return RollingConfig.Currency.BaseReward
	end

	return math.clamp(math.floor(Denominator / RollingConfig.Currency.ItemDenominatorDivisor), RollingConfig.Currency.BaseReward, RollingConfig.Currency.MaxItemReward)
end

function RollResolver.GetResultsCurrencyValue(Results)
	local Total = 0

	for _, Column in ipairs(type(Results) == "table" and Results or {}) do
		for _, Result in ipairs(type(Column) == "table" and Column or {}) do
			Total += RollResolver.GetResultCurrencyValue(Result)
		end
	end

	return Total
end

RollResolver.IsLuckRoll = IsLuckRoll
RollResolver.IsBonusRoll = IsBonusRoll
RollResolver.IsNonItemRoll = IsNonItemRoll

return RollResolver
