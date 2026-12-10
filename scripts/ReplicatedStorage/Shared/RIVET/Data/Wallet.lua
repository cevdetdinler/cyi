-- Wallet.lua
-- Shared helper for all wallet-backed currencies in player data.
--
-- SERVER API:
--   local Wallet = require(Shared.RIVET.Data.Wallet)
--   Wallet.Get(Player, Timeout?) -> WalletTable
--   Wallet.Set(Player, WalletTable)
--   Wallet.GetCurrency(Player, CurrencyName, Timeout?) -> number
--   Wallet.SetCurrency(Player, CurrencyName, Amount) -> number
--   Wallet.IncrementCurrency(Player, CurrencyName, Amount) -> number
--   Wallet.BindToUpdate(Player) -> SignalLike
--   Wallet.Sync(Player)
--   Wallet.MigrateLegacyProfile(Profile) -> boolean
--
-- CLIENT API:
--   local Wallet = require(Shared.RIVET.Data.Wallet)
--   Wallet.Get() -> WalletTable
--   Wallet.GetCurrency(CurrencyName) -> number
--   Wallet.BindToUpdate() -> SignalLike
--
-- NOTES:
--   Wallet data lives under the top-level "Wallet" profile key.
--   Cash and Gems are the default currencies, but any string key can be added per game.
--   MigrateLegacyProfile(...) moves old top-level Cash/Gems values into Wallet and removes the legacy keys.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local IsServer = RunService:IsServer()

local Wallet = {}

local DefaultCurrencies = {
	Cash = 0,
	Gems = 0,
}

local CachedGameStore = nil
local CachedPlayerDataProxy = nil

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

local function BuildNormalizedWallet(Value)
	local NormalizedWallet = {}

	if type(Value) == "table" then
		for Key, Amount in pairs(Value) do
			if type(Key) == "string" then
				NormalizedWallet[Key] = math.max(0, tonumber(Amount) or 0)
			end
		end
	end

	for CurrencyName, DefaultAmount in pairs(DefaultCurrencies) do
		if NormalizedWallet[CurrencyName] == nil then
			NormalizedWallet[CurrencyName] = DefaultAmount
		end
	end

	return NormalizedWallet
end

local function GetGameStore()
	if CachedGameStore then
		return CachedGameStore
	end

	local ServerScriptService = game:GetService("ServerScriptService")
	-- RIVET may sync directly under ServerScriptService or wrapped (ServerScriptService.Server.RIVET).
	local RivetFolder = ServerScriptService:FindFirstChild("RIVET")
		or (ServerScriptService:FindFirstChild("Server") and ServerScriptService.Server:WaitForChild("RIVET"))
		or ServerScriptService:WaitForChild("RIVET")
	CachedGameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
	return CachedGameStore
end

local function GetPlayerDataProxy()
	if CachedPlayerDataProxy then
		return CachedPlayerDataProxy
	end

	CachedPlayerDataProxy = require(script.Parent:WaitForChild("PlayerDataProxy"))
	return CachedPlayerDataProxy
end

function Wallet.Get(Player, Timeout)
	if IsServer then
		return BuildNormalizedWallet(GetGameStore().Get(Player, "Wallet", Timeout))
	end

	return BuildNormalizedWallet(GetPlayerDataProxy().Get("Wallet"))
end

function Wallet.Set(Player, WalletData)
	if not IsServer then
		return nil
	end

	local NormalizedWallet = BuildNormalizedWallet(WalletData)
	GetGameStore().Set(Player, "Wallet", NormalizedWallet)
	return DeepCopy(NormalizedWallet)
end

function Wallet.GetCurrency(PlayerOrCurrencyName, CurrencyNameOrTimeout, Timeout)
	if IsServer then
		local Player = PlayerOrCurrencyName
		local CurrencyName = CurrencyNameOrTimeout
		if type(CurrencyName) ~= "string" or CurrencyName == "" then
			return 0
		end

		return math.max(0, tonumber(Wallet.Get(Player, Timeout)[CurrencyName]) or 0)
	end

	local CurrencyName = PlayerOrCurrencyName
	if type(CurrencyName) ~= "string" or CurrencyName == "" then
		return 0
	end

	return math.max(0, tonumber(Wallet.Get()[CurrencyName]) or 0)
end

function Wallet.SetCurrency(Player, CurrencyName, Amount)
	if not IsServer then
		return 0
	end
	if type(CurrencyName) ~= "string" or CurrencyName == "" then
		return 0
	end

	local WalletData = Wallet.Get(Player)
	WalletData[CurrencyName] = math.max(0, tonumber(Amount) or 0)
	Wallet.Set(Player, WalletData)
	return WalletData[CurrencyName]
end

function Wallet.IncrementCurrency(Player, CurrencyName, Amount)
	if not IsServer then
		return 0
	end
	if type(CurrencyName) ~= "string" or CurrencyName == "" then
		return 0
	end

	local CurrentAmount = Wallet.GetCurrency(Player, CurrencyName)
	return Wallet.SetCurrency(Player, CurrencyName, CurrentAmount + (tonumber(Amount) or 0))
end

function Wallet.BindToUpdate(Player)
	if IsServer then
		return GetGameStore().BindToUpdate(Player, "Wallet")
	end

	return GetPlayerDataProxy().BindToUpdate("Wallet")
end

function Wallet.Sync(Player)
	if not IsServer then
		return
	end

	GetGameStore().Sync(Player, "Wallet")
end

function Wallet.MigrateLegacyProfile(Profile)
	if not IsServer then
		return false
	end
	if type(Profile) ~= "table" or type(Profile.Data) ~= "table" then
		return false
	end

	local Data = Profile.Data
	local WalletData = BuildNormalizedWallet(Data.Wallet)
	local Changed = false

	for CurrencyName, DefaultAmount in pairs(DefaultCurrencies) do
		local LegacyAmount = tonumber(Data[CurrencyName])
		if LegacyAmount ~= nil and WalletData[CurrencyName] == DefaultAmount then
			WalletData[CurrencyName] = math.max(0, LegacyAmount)
			Changed = true
		end

		if Data[CurrencyName] ~= nil then
			Data[CurrencyName] = nil
			Changed = true
		end
	end

	if type(Data.Wallet) ~= "table" then
		Changed = true
	else
		for CurrencyName, Amount in pairs(WalletData) do
			if tonumber(Data.Wallet[CurrencyName]) ~= Amount then
				Changed = true
				break
			end
		end

		if not Changed then
			for CurrencyName in pairs(Data.Wallet) do
				if WalletData[CurrencyName] == nil then
					Changed = true
					break
				end
			end
		end
	end

	Data.Wallet = WalletData
	return Changed
end

Wallet.DefaultCurrencies = DeepCopy(DefaultCurrencies)

return Wallet
