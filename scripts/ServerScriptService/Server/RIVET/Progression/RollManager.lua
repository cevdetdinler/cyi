-- RollManager.luau
-- Server-authoritative RIVET roll handler.
--
-- API:
--   RollManager.Start()
--   RollManager.Roll(Player) -> table
--   RollManager.SetSpecialRollPaused(Player, Kind, Paused) -> table
--
-- Remotes:
--   Communication.RIVET.Rolling.RequestRoll RemoteFunction
--   Communication.RIVET.Rolling.SetSpecialRollPaused RemoteFunction

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ConfigFolder = Shared:WaitForChild("CONFIG")
local RivetShared = Shared:WaitForChild("RIVET")
local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local RivetServer = ServerRoot:WaitForChild("RIVET")

local RollingConfig = require(ConfigFolder:WaitForChild("Progression"):WaitForChild("RollingConfig"))
local Wallet = require(RivetShared:WaitForChild("Data"):WaitForChild("Wallet"))
local RollStats = require(RivetShared:WaitForChild("Progression"):WaitForChild("Rolling"):WaitForChild("RollStats"))
local SpecialRolls = require(RivetShared:WaitForChild("Progression"):WaitForChild("Rolling"):WaitForChild("SpecialRolls"))
local RollResolver = require(RivetShared:WaitForChild("Progression"):WaitForChild("Rolling"):WaitForChild("RollResolver"))
local GameStore = require(RivetServer:WaitForChild("Data"):WaitForChild("GameStore"))

local RollManager = {}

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

local function GetRollingFolder()
	local Communication = ReplicatedStorage:FindFirstChild("Communication")
	local RivetFolder = Communication and Communication:FindFirstChild("RIVET")
	local RollingFolder = RivetFolder and RivetFolder:FindFirstChild("Rolling")

	if RollingFolder and RollingFolder:IsA("Folder") then
		return RollingFolder
	end

	return nil
end

local function GetRemoteFunction(Name)
	local RollingFolder = GetRollingFolder()
	local Remote = RollingFolder and RollingFolder:FindFirstChild(Name)

	if Remote and Remote:IsA("RemoteFunction") then
		return Remote
	end

	return nil
end

local function NormalizeRollData(Value)
	local Data = type(Value) == "table" and DeepCopy(Value) or DeepCopy(RollingConfig.DefaultRollData)

	Data.TotalRolls = math.max(math.floor(tonumber(Data.TotalRolls) or 0), 0)
	Data.DiscoveredItems = type(Data.DiscoveredItems) == "table" and Data.DiscoveredItems or {}
	Data.LastResults = type(Data.LastResults) == "table" and Data.LastResults or {}
	Data.ActiveSpecialRolls = type(Data.ActiveSpecialRolls) == "table" and Data.ActiveSpecialRolls or {}
	Data.SpecialRollProgression = type(Data.SpecialRollProgression) == "table" and Data.SpecialRollProgression or {}
	Data.Upgrades = type(Data.Upgrades) == "table" and Data.Upgrades or {}

	return Data
end

local function GetRollData(Player)
	return NormalizeRollData(GameStore.Get(Player, "RollData", 10))
end

local function SetRollData(Player, RollData)
	GameStore.Set(Player, "RollData", NormalizeRollData(RollData))
end

local function GetNewItems(Results, DiscoveredItems)
	local NewItems = {}
	local KnownItems = type(DiscoveredItems) == "table" and DiscoveredItems or {}

	for _, Column in ipairs(type(Results) == "table" and Results or {}) do
		for _, Result in ipairs(type(Column) == "table" and Column or {}) do
			local ItemId = type(Result) == "table" and Result.ItemId or nil
			if type(Result) == "table" and Result.Type == "Item" and type(ItemId) == "string" and KnownItems[ItemId] ~= true then
				KnownItems[ItemId] = true
				table.insert(NewItems, {
					ItemId = ItemId,
				})
			end
		end
	end

	return NewItems
end

local function ResolveRollTable(RollData, SpecialLuckBonus)
	return RollStats.Resolve({
		UpgradesOwned = RollData.Upgrades,
		SpecialLuckBonus = SpecialLuckBonus,
		ZoneLuckBonus = math.max((tonumber(RollData.FurthestZone) or 1) - 1, 0),
	})
end

function RollManager.Roll(Player)
	local RollData = GetRollData(Player)
	local NextRollNumber = RollData.TotalRolls + 1
	local ActiveSpecialRolls, NextProgression, SpecialLuckBonus = SpecialRolls.ResolveRoll(RollData.SpecialRollProgression, RollData.Upgrades)
	local RollTable = ResolveRollTable(RollData, SpecialLuckBonus)
	local Results = RollResolver.GetForcedRollResults(NextRollNumber) or RollResolver.RollResults(RollTable, RollData.FurthestZone)
	local NewItems = GetNewItems(Results, RollData.DiscoveredItems)
	local AwardedRollCurrency = math.max(math.floor(RollResolver.GetResultsCurrencyValue(Results) * (RollTable.RollCurrencyMultiplier or 1)), 0)

	RollData.TotalRolls = NextRollNumber
	RollData.LastResults = Results
	RollData.ActiveSpecialRolls = ActiveSpecialRolls
	RollData.SpecialRollProgression = NextProgression
	RollData.LastRollAt = os.time()

	SetRollData(Player, RollData)

	if AwardedRollCurrency > 0 then
		Wallet.IncrementCurrency(Player, RollingConfig.Currency.Name, AwardedRollCurrency)
	end

	return {
		Ok = true,
		Results = Results,
		RollTable = RollTable,
		NewItems = NewItems,
		ActiveSpecialRolls = ActiveSpecialRolls,
		SpecialRollProgression = NextProgression,
		AwardedRollCurrency = AwardedRollCurrency,
		TotalRolls = RollData.TotalRolls,
	}
end

function RollManager.SetSpecialRollPaused(Player, Kind, Paused)
	if type(Kind) ~= "string" or Kind == "" then
		return {
			Ok = false,
			Error = "Special roll not found",
		}
	end

	local RollData = GetRollData(Player)
	RollData.SpecialRollProgression = SpecialRolls.SetPaused(RollData.SpecialRollProgression, Kind, Paused == true, RollData.Upgrades)
	SetRollData(Player, RollData)

	return {
		Ok = true,
		SpecialRollProgression = RollData.SpecialRollProgression,
	}
end

function RollManager.Start()
	if IsStarted then
		return true
	end

	local RequestRoll = GetRemoteFunction("RequestRoll")
	local SetSpecialRollPaused = GetRemoteFunction("SetSpecialRollPaused")

	if not RequestRoll or not SetSpecialRollPaused then
		return false
	end

	RequestRoll.OnServerInvoke = function(Player)
		return RollManager.Roll(Player)
	end

	SetSpecialRollPaused.OnServerInvoke = function(Player, Kind, Paused)
		return RollManager.SetSpecialRollPaused(Player, Kind, Paused)
	end

	IsStarted = true
	return true
end

return RollManager
