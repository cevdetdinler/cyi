-- SpecialRolls.luau
-- Progression helpers for periodic high-luck rolls.
--
-- API:
--   SpecialRolls.GetKinds() -> array
--   SpecialRolls.ResolveProgression(SavedProgression, OwnedUpgrades) -> table
--   SpecialRolls.ResolveRoll(SavedProgression, OwnedUpgrades) -> ActiveKinds, NextProgression, LuckBonus
--   SpecialRolls.SetPaused(SavedProgression, Kind, Paused, OwnedUpgrades) -> table

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ConfigFolder = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG")
local RollingConfig = require(ConfigFolder:WaitForChild("Progression"):WaitForChild("RollingConfig"))
local UpgradeTree = require(script.Parent.Parent:WaitForChild("Upgrades"):WaitForChild("UpgradeTree"))

local SpecialRolls = {}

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

local function GetConfig(Kind)
	for _, Config in pairs(RollingConfig.SpecialRollKinds) do
		if Config.Key == Kind then
			return Config
		end
	end

	return nil
end

local function GetUpgradeLevel(Kind, OwnedUpgrades)
	local Config = GetConfig(Kind)
	if not Config then
		return 0
	end

	return UpgradeTree.GetUpgradeLevel(Config.UpgradeKey, OwnedUpgrades)
end

local function GetCadence(Kind, OwnedUpgrades)
	local Level = GetUpgradeLevel(Kind, OwnedUpgrades)
	if Level <= 0 then
		return nil
	end

	return UpgradeTree.GetSpecialRollCadence(Kind, Level) or (GetConfig(Kind) and GetConfig(Kind).BaseCadence)
end

local function GetBaseCadence(Kind)
	local Config = GetConfig(Kind)
	return Config and Config.BaseCadence or 1
end

local function GetLuckMultiplier(Kind, OwnedUpgrades)
	local Config = GetConfig(Kind)
	if not Config then
		return 1
	end

	if GetUpgradeLevel(Kind, OwnedUpgrades) >= 4 then
		return Config.EnhancedMultiplier
	end

	return Config.DefaultMultiplier
end

function SpecialRolls.GetKinds()
	local Kinds = {}
	for _, Config in pairs(RollingConfig.SpecialRollKinds) do
		table.insert(Kinds, Config.Key)
	end

	table.sort(Kinds)
	return Kinds
end

function SpecialRolls.ResolveProgression(SavedProgression, OwnedUpgrades)
	local Progression = type(SavedProgression) == "table" and SavedProgression or {}
	local Resolved = {}

	for _, Kind in ipairs(SpecialRolls.GetKinds()) do
		local Cadence = GetCadence(Kind, OwnedUpgrades)
		local BaseCadence = Cadence or GetBaseCadence(Kind)
		local Saved = type(Progression[Kind]) == "table" and Progression[Kind] or {}
		local RollsUntilNext = tonumber(Saved.RollsUntilNext)

		if not RollsUntilNext then
			RollsUntilNext = BaseCadence
		end

		Resolved[Kind] = {
			RollsUntilNext = math.clamp(math.floor(RollsUntilNext), 0, BaseCadence),
			Paused = Saved.Paused == true,
			Unlocked = Cadence ~= nil,
			Cadence = BaseCadence,
		}
	end

	return Resolved
end

function SpecialRolls.ResolveRoll(SavedProgression, OwnedUpgrades)
	local Resolved = SpecialRolls.ResolveProgression(SavedProgression, OwnedUpgrades)
	local ActiveKinds = {}
	local NextProgression = {}
	local LuckBonus = 0

	for _, Kind in ipairs(SpecialRolls.GetKinds()) do
		local State = Resolved[Kind]
		local Cadence = GetCadence(Kind, OwnedUpgrades)

		NextProgression[Kind] = {
			RollsUntilNext = State.RollsUntilNext,
			Paused = State.Paused,
		}

		if not Cadence then
			NextProgression[Kind].RollsUntilNext = GetBaseCadence(Kind)
			continue
		end

		if State.Paused then
			NextProgression[Kind].RollsUntilNext = math.clamp(State.RollsUntilNext, 0, Cadence)
			continue
		end

		if State.RollsUntilNext <= 0 then
			ActiveKinds[Kind] = true
			NextProgression[Kind].RollsUntilNext = Cadence
			LuckBonus += GetLuckMultiplier(Kind, OwnedUpgrades) - 1
		else
			NextProgression[Kind].RollsUntilNext = State.RollsUntilNext - 1
		end
	end

	return ActiveKinds, NextProgression, LuckBonus
end

function SpecialRolls.SetPaused(SavedProgression, Kind, Paused, OwnedUpgrades)
	local Resolved = SpecialRolls.ResolveProgression(SavedProgression, OwnedUpgrades)
	if not Resolved[Kind] then
		return DeepCopy(SavedProgression or {})
	end

	Resolved[Kind].Paused = Paused == true

	local NextProgression = {}
	for ProgressionKind, State in pairs(Resolved) do
		NextProgression[ProgressionKind] = {
			RollsUntilNext = State.RollsUntilNext,
			Paused = State.Paused,
		}
	end

	return NextProgression
end

SpecialRolls.GetCadence = GetCadence
SpecialRolls.GetLuckMultiplier = GetLuckMultiplier

return SpecialRolls
