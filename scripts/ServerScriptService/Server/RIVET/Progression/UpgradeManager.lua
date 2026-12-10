-- UpgradeManager.luau
-- Server-authoritative RIVET upgrade unlock handler.
--
-- API:
--   UpgradeManager.Start()
--   UpgradeManager.Unlock(Player, UpgradeId) -> table
--
-- Remotes:
--   Communication.RIVET.Upgrades.RequestUnlock RemoteFunction

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RivetShared = Shared:WaitForChild("RIVET")
local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local RivetServer = ServerRoot:WaitForChild("RIVET")

local Wallet = require(RivetShared:WaitForChild("Data"):WaitForChild("Wallet"))
local UpgradeValidator = require(RivetShared:WaitForChild("Progression"):WaitForChild("Upgrades"):WaitForChild("UpgradeValidator"))
local GameStore = require(RivetServer:WaitForChild("Data"):WaitForChild("GameStore"))

local UpgradeManager = {}

local IsStarted = false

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

local function GetUpgradesFolder()
	local Communication = ReplicatedStorage:FindFirstChild("Communication")
	local RivetFolder = Communication and Communication:FindFirstChild("RIVET")
	local UpgradesFolder = RivetFolder and RivetFolder:FindFirstChild("Upgrades")

	if UpgradesFolder and UpgradesFolder:IsA("Folder") then
		return UpgradesFolder
	end

	return nil
end

local function GetRequestUnlockRemote()
	local UpgradesFolder = GetUpgradesFolder()
	local Remote = UpgradesFolder and UpgradesFolder:FindFirstChild("RequestUnlock")

	if Remote and Remote:IsA("RemoteFunction") then
		return Remote
	end

	return nil
end

local function GetRollData(Player)
	local RollData = GameStore.Get(Player, "RollData", 10)
	if type(RollData) ~= "table" then
		RollData = {}
	end

	RollData = DeepCopy(RollData)
	RollData.Upgrades = type(RollData.Upgrades) == "table" and RollData.Upgrades or {}

	return RollData
end

local function SetRollData(Player, RollData)
	GameStore.Set(Player, "RollData", RollData)
end

function UpgradeManager.Unlock(Player, UpgradeId)
	if type(UpgradeId) ~= "string" or UpgradeId == "" then
		return {
			Ok = false,
			Error = "Upgrade not found",
		}
	end

	local RollData = GetRollData(Player)
	local WalletData = Wallet.Get(Player, 10)
	local CanUnlock, ErrorMessage, Upgrade = UpgradeValidator.CanUnlock(UpgradeId, RollData.Upgrades, WalletData)

	if not CanUnlock then
		return {
			Ok = false,
			Error = ErrorMessage or "Upgrade cannot be purchased",
		}
	end

	local Cost = type(Upgrade.Cost) == "table" and Upgrade.Cost or {}
	local CurrencyName = UpgradeValidator.NormalizeCurrencyName(Cost.Currency or "RollCurrency")
	local Amount = math.max(tonumber(Cost.Amount) or 0, 0)

	if Amount > 0 then
		Wallet.IncrementCurrency(Player, CurrencyName, -Amount)
	end

	RollData.Upgrades[UpgradeId] = true
	SetRollData(Player, RollData)

	return {
		Ok = true,
		UpgradeId = UpgradeId,
		RollData = RollData,
		Wallet = Wallet.Get(Player, 0),
	}
end

function UpgradeManager.Start()
	if IsStarted then
		return true
	end

	local RequestUnlock = GetRequestUnlockRemote()
	if not RequestUnlock then
		return false
	end

	RequestUnlock.OnServerInvoke = function(Player, UpgradeId)
		return UpgradeManager.Unlock(Player, UpgradeId)
	end

	IsStarted = true
	return true
end

return UpgradeManager
