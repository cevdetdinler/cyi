-- RollStats.luau
-- Resolves roll stats from upgrade ownership and optional temporary modifiers.
--
-- API:
--   RollStats.Resolve({
--   	UpgradesOwned = {},
--   	SpecialLuckBonus = 0,
--   	ZoneLuckBonus = 0,
--   	Modifiers = {},
--   	LuckOverrideEnabled = false,
--   	LuckOverrideValue = 1,
--   }) -> table

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ConfigFolder = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG")
local RollingConfig = require(ConfigFolder:WaitForChild("Progression"):WaitForChild("RollingConfig"))
local UpgradeTree = require(script.Parent.Parent:WaitForChild("Upgrades"):WaitForChild("UpgradeTree"))

local RollStats = {}

local function AddModifier(Modifiers, Modifier)
	if type(Modifier) ~= "table" then
		return
	end

	local Mode = Modifier.Mode or Modifier.mode
	local Value = tonumber(Modifier.Value or Modifier.value)
	if Mode == "multiply" and Value == 1 then
		return
	end
	if Mode == "add" and Value == 0 then
		return
	end

	table.insert(Modifiers, Modifier)
end

local function GetModifierStat(Modifier)
	return Modifier.Stat or Modifier.stat
end

local function GetModifierMode(Modifier)
	return Modifier.Mode or Modifier.mode or "add"
end

local function GetModifierValue(Modifier)
	return tonumber(Modifier.Value or Modifier.value) or 0
end

local function ApplyAddOrMultiply(CurrentValue, Modifier)
	local Mode = GetModifierMode(Modifier)
	local Value = GetModifierValue(Modifier)

	if Mode == "multiply" then
		return CurrentValue * Value
	end

	return CurrentValue + Value
end

local function BuildUpgradeModifiers(OwnedUpgrades)
	local Modifiers = {}
	local Owned = type(OwnedUpgrades) == "table" and OwnedUpgrades or {}

	AddModifier(Modifiers, {
		Id = "upgrades.luck",
		Stat = "Luck",
		Mode = "multiply",
		Value = UpgradeTree.GetUpgradeValue("Luck", UpgradeTree.GetUpgradeLevel("luck", Owned)),
	})
	AddModifier(Modifiers, {
		Id = "upgrades.rollSpeed",
		Stat = "RollSpeed",
		Mode = "multiply",
		Value = UpgradeTree.GetUpgradeValue("RollSpeed", UpgradeTree.GetUpgradeLevel("rollSpeed", Owned)),
	})
	AddModifier(Modifiers, {
		Id = "upgrades.cloverRolls",
		Stat = "LuckRollChance",
		Mode = "multiply",
		Value = UpgradeTree.GetUpgradeValue("CloverRolls", UpgradeTree.GetUpgradeLevel("cloverRolls", Owned)),
	})
	AddModifier(Modifiers, {
		Id = "upgrades.bonusRolls",
		Stat = "BonusRollChance",
		Mode = "multiply",
		Value = UpgradeTree.GetUpgradeValue("BonusRolls", UpgradeTree.GetUpgradeLevel("bonusRolls", Owned)),
	})

	return Modifiers
end

function RollStats.Resolve(Config)
	local Params = type(Config) == "table" and Config or {}
	local Modifiers = {}

	for _, Modifier in ipairs(BuildUpgradeModifiers(Params.UpgradesOwned)) do
		AddModifier(Modifiers, Modifier)
	end

	local SpecialLuckBonus = tonumber(Params.SpecialLuckBonus) or 0
	if SpecialLuckBonus > 0 then
		AddModifier(Modifiers, {
			Id = "specialRolls.luck",
			Stat = "Luck",
			Mode = "multiply",
			Value = 1 + SpecialLuckBonus,
		})
	end

	local ZoneLuckBonus = tonumber(Params.ZoneLuckBonus) or 0
	if ZoneLuckBonus > 0 then
		AddModifier(Modifiers, {
			Id = "zones.luck",
			Stat = "Luck",
			Mode = "add",
			Value = ZoneLuckBonus,
		})
	end

	for _, Modifier in ipairs(type(Params.Modifiers) == "table" and Params.Modifiers or {}) do
		AddModifier(Modifiers, Modifier)
	end

	local Luck = RollingConfig.DefaultStats.BaseLuck
	local MaxLuck = Luck
	local RollSpeed = 1
	local LuckRollChance = RollingConfig.DefaultStats.LuckRollChance
	local BonusRollChance = RollingConfig.DefaultStats.BonusRollChance

	for _, Modifier in ipairs(Modifiers) do
		local Stat = GetModifierStat(Modifier)
		if Stat == "luck" or Stat == "Luck" then
			if GetModifierMode(Modifier) == "multiply" then
				Luck += GetModifierValue(Modifier) - 1
			else
				Luck = ApplyAddOrMultiply(Luck, Modifier)
			end
		elseif Stat == "rollSpeed" or Stat == "RollSpeed" then
			RollSpeed = ApplyAddOrMultiply(RollSpeed, Modifier)
		elseif Stat == "luckRollChance" or Stat == "LuckRollChance" then
			LuckRollChance = ApplyAddOrMultiply(LuckRollChance, Modifier)
		elseif Stat == "bonusRollChance" or Stat == "BonusRollChance" then
			BonusRollChance = ApplyAddOrMultiply(BonusRollChance, Modifier)
		end
	end

	MaxLuck = math.max(Luck, 1)
	local LuckOverridden = false

	if Params.LuckOverrideEnabled == true and type(Params.LuckOverrideValue) == "number" and Params.LuckOverrideValue == Params.LuckOverrideValue then
		Luck = math.clamp(math.floor(Params.LuckOverrideValue), 1, math.max(math.floor(MaxLuck), 1))
		LuckOverridden = true
	end

	local Owned = type(Params.UpgradesOwned) == "table" and Params.UpgradesOwned or {}
	local RollSpeedMultiplier = math.max(RollSpeed, 0.05)
	local RollTime = math.max(RollingConfig.DefaultStats.BaseRollTime / RollSpeedMultiplier, RollingConfig.DefaultStats.MinRollTime)

	return {
		Luck = math.max(Luck, 1),
		MaxLuck = MaxLuck,
		LuckOverridden = LuckOverridden,
		Columns = RollingConfig.DefaultStats.BaseColumns,
		MaxColumns = RollingConfig.DefaultStats.MaxColumns,
		ExtraRollChance = UpgradeTree.GetUpgradeValue("ExtraRollChance", UpgradeTree.GetUpgradeLevel("extraRollChance", Owned)),
		LuckRollChance = math.clamp(LuckRollChance, 0, 1),
		BonusRollChance = math.clamp(BonusRollChance, 0, 1),
		RollTime = RollTime,
		RollSpeedMultiplier = RollSpeedMultiplier,
		RollCurrencyMultiplier = UpgradeTree.GetUpgradeValue("RollCurrencyMultiplier", UpgradeTree.GetUpgradeLevel("goldenRolls", Owned)),
		Modifiers = Modifiers,
	}
end

return RollStats
