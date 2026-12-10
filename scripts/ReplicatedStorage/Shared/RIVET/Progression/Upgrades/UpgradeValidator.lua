-- UpgradeValidator.luau
-- Server-safe validation helpers for RIVET upgrade unlock requests.
--
-- API:
--   UpgradeValidator.CanUnlock(UpgradeId, OwnedUpgrades, WalletData) -> boolean, string?, table?

local UpgradeTree = require(script.Parent:WaitForChild("UpgradeTree"))

local UpgradeValidator = {}

local function NormalizeCurrencyName(CurrencyName)
	if CurrencyName == "coins" or CurrencyName == "Coins" then
		return "Cash"
	end
	if CurrencyName == "rollCurrency" then
		return "RollCurrency"
	end

	return CurrencyName
end

function UpgradeValidator.CanUnlock(UpgradeId, OwnedUpgrades, WalletData)
	local Upgrade = UpgradeTree.GetUpgrade(UpgradeId)
	if not Upgrade then
		return false, "Upgrade not found", nil
	end

	local Owned = type(OwnedUpgrades) == "table" and OwnedUpgrades or {}
	if Owned[UpgradeId] == true then
		return false, "Upgrade already owned", Upgrade
	end

	local Dependency = Upgrade.Dependency
	if type(Dependency) == "string" and Dependency ~= "" and Dependency ~= UpgradeTree.OriginDependency and Owned[Dependency] ~= true then
		return false, "Upgrade dependency locked", Upgrade
	end

	local Cost = type(Upgrade.Cost) == "table" and Upgrade.Cost or {}
	local CurrencyName = NormalizeCurrencyName(Cost.Currency or "RollCurrency")
	local Amount = math.max(tonumber(Cost.Amount) or 0, 0)
	local Balance = 0

	if type(WalletData) == "table" then
		Balance = math.max(tonumber(WalletData[CurrencyName]) or 0, 0)
	end

	if Balance < Amount then
		return false, "Not enough currency", Upgrade
	end

	return true, nil, Upgrade
end

UpgradeValidator.NormalizeCurrencyName = NormalizeCurrencyName

return UpgradeValidator
