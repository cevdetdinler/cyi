-- UpgradeTree.luau
-- RIVET reader for Shared.CONFIG.Progression.UpgradeTreeConfig.
--
-- API:
--   UpgradeTree.GetTrees() -> table
--   UpgradeTree.GetAllUpgrades() -> array
--   UpgradeTree.GetUpgrade(UpgradeId) -> table?
--   UpgradeTree.OwnsUpgrade(UpgradeId, OwnedUpgrades) -> boolean
--   UpgradeTree.GetUpgradeLevel(Prefix, OwnedUpgrades) -> number
--   UpgradeTree.GetUpgradeValue(ValueName, Level) -> any

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ConfigFolder = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG")
local UpgradeTreeConfig = require(ConfigFolder:WaitForChild("Progression"):WaitForChild("UpgradeTreeConfig"))

local UpgradeTree = {}

local FlatUpgrades = nil
local SortedUpgrades = nil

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

local function CalculateCoords(Tree, UpgradeId)
	local Upgrade = Tree[UpgradeId]
	local Coords = UpgradeTreeConfig.Coords[Upgrade.Side] or Vector2.new(0, 0)
	local Layers = 0
	local CurrentId = UpgradeId

	while Tree[CurrentId] and Tree[CurrentId].Dependency ~= UpgradeTreeConfig.OriginDependency do
		CurrentId = Tree[CurrentId].Dependency
		if not Tree[CurrentId] then
			break
		end

		Coords += UpgradeTreeConfig.Coords[Tree[CurrentId].Side] or Vector2.new(0, 0)
		Layers += 1
	end

	return Coords, Layers
end

local function EnsureBuilt()
	if FlatUpgrades and SortedUpgrades then
		return
	end

	local BuiltFlat = {}
	local BuiltSorted = {}

	for TreeName, Tree in pairs(UpgradeTreeConfig.Trees) do
		for UpgradeId, Upgrade in pairs(Tree) do
			local Entry = DeepCopy(Upgrade)
			local Coords, Layers = CalculateCoords(Tree, UpgradeId)

			Entry.Id = UpgradeId
			Entry.ParentTree = TreeName
			Entry.Coords = Coords
			Entry.Layers = Layers

			BuiltFlat[UpgradeId] = Entry
			table.insert(BuiltSorted, Entry)
		end
	end

	table.sort(BuiltSorted, function(Left, Right)
		if Left.Layers == Right.Layers then
			return Left.Id < Right.Id
		end

		return Left.Layers < Right.Layers
	end)

	FlatUpgrades = BuiltFlat
	SortedUpgrades = BuiltSorted
end

function UpgradeTree.GetTrees()
	return DeepCopy(UpgradeTreeConfig.Trees)
end

function UpgradeTree.GetAllUpgrades()
	EnsureBuilt()
	return DeepCopy(SortedUpgrades)
end

function UpgradeTree.GetUpgrade(UpgradeId)
	if type(UpgradeId) ~= "string" or UpgradeId == "" then
		return nil
	end

	EnsureBuilt()
	return DeepCopy(FlatUpgrades[UpgradeId])
end

function UpgradeTree.OwnsUpgrade(UpgradeId, OwnedUpgrades)
	return type(UpgradeId) == "string" and type(OwnedUpgrades) == "table" and OwnedUpgrades[UpgradeId] == true
end

function UpgradeTree.GetUpgradeLevel(Prefix, OwnedUpgrades)
	if type(Prefix) ~= "string" or Prefix == "" then
		return 0
	end

	local Owned = type(OwnedUpgrades) == "table" and OwnedUpgrades or {}
	local BestLevel = Owned[Prefix] == true and 1 or 0
	local PrefixLength = string.len(Prefix)

	for UpgradeId, IsOwned in pairs(Owned) do
		if IsOwned ~= true or type(UpgradeId) ~= "string" then
			continue
		end
		if string.sub(UpgradeId, 1, PrefixLength) ~= Prefix then
			continue
		end

		local Suffix = string.sub(UpgradeId, PrefixLength + 1)
		local NumericLevel = tonumber(Suffix)
		if NumericLevel and NumericLevel > BestLevel then
			BestLevel = NumericLevel
		end
	end

	return BestLevel
end

function UpgradeTree.GetUpgradeValue(ValueName, Level)
	if type(ValueName) ~= "string" then
		return 0
	end

	local Values = UpgradeTreeConfig.LevelValues[ValueName]
	if type(Values) ~= "table" then
		return 0
	end

	local NumericLevel = math.max(math.floor(tonumber(Level) or 0), 0)
	if Values[NumericLevel] ~= nil then
		return Values[NumericLevel]
	end

	return Values[0] or 0
end

function UpgradeTree.GetSpecialRollCadence(Kind, Level)
	local ValuesByKind = UpgradeTreeConfig.LevelValues.SpecialRollCadence
	local Values = type(ValuesByKind) == "table" and ValuesByKind[Kind] or nil
	if type(Values) ~= "table" then
		return nil
	end

	local NumericLevel = math.max(math.floor(tonumber(Level) or 0), 1)
	return Values[NumericLevel] or Values[1]
end

UpgradeTree.OriginDependency = UpgradeTreeConfig.OriginDependency

return UpgradeTree
