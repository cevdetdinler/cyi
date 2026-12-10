-- InventoryClient.lua
-- Client helper for querying replicated inventory state and listening for item-level updates.
--
-- API:
--   local InventoryClient = require(Client.RIVET.Inventory.InventoryClient)
--   InventoryClient.Start()
--   InventoryClient.GetInventory() -> InventoryTable
--   InventoryClient.HasItem(ItemName, Count?) -> boolean
--   InventoryClient.HasMetaOfType(ItemName) -> boolean
--   InventoryClient.GetAmount(ItemName) -> number
--   InventoryClient.ReadMeta(Hash) -> table?
--   InventoryClient.BindToUpdate(ItemName):Connect(function(NewAmount) end)
--   InventoryClient.BindToInventoryUpdate():Connect(function(NewInventory) end)
--
-- NOTES:
--   This is RIVET's replacement for OldCode.InventoryUtil.
--   It wraps the replicated Inventory profile key and exposes higher-level client convenience helpers.
--   Requiring the module does not start it; call Start or a query method when inventory data is needed.

local Signal = require(script.Parent.Parent:WaitForChild("Core"):WaitForChild("Signal"))
local PlayerDataClient = require(script.Parent.Parent:WaitForChild("Data"):WaitForChild("PlayerDataClient"))

local InventoryClient = {}

local IsStarted = false
local InventoryCache = {
	Generic = {},
	Metas = {},
}

local InventoryUpdatedSignal = Signal.New()
local ItemSignals = {}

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

local function NormalizeInventory(InventoryValue)
	local NormalizedInventory = {
		Generic = {},
		Metas = {},
	}

	if type(InventoryValue) ~= "table" then
		return NormalizedInventory
	end

	if type(InventoryValue.Generic) == "table" then
		for ItemName, Count in pairs(InventoryValue.Generic) do
			if type(ItemName) == "string" then
				NormalizedInventory.Generic[ItemName] = math.max(0, tonumber(Count) or 0)
			end
		end
	end

	if type(InventoryValue.Metas) == "table" then
		for Hash, MetaData in pairs(InventoryValue.Metas) do
			NormalizedInventory.Metas[tostring(Hash)] = DeepCopy(MetaData)
		end
	end

	return NormalizedInventory
end

local function GetItemSignal(ItemName)
	local SignalObject = ItemSignals[ItemName]
	if SignalObject then
		return SignalObject
	end

	SignalObject = Signal.New()
	ItemSignals[ItemName] = SignalObject
	return SignalObject
end

local function ApplyInventoryUpdate(NewInventoryValue)
	local PreviousInventory = InventoryCache
	local NewInventory = NormalizeInventory(NewInventoryValue)
	InventoryCache = NewInventory

	local ChangedItems = {}

	for ItemName, Count in pairs(NewInventory.Generic) do
		if PreviousInventory.Generic[ItemName] ~= Count then
			ChangedItems[ItemName] = true
		end
	end

	for ItemName in pairs(PreviousInventory.Generic) do
		if NewInventory.Generic[ItemName] == nil then
			ChangedItems[ItemName] = true
		end
	end

	InventoryUpdatedSignal:Fire(DeepCopy(NewInventory))

	for ItemName in pairs(ChangedItems) do
		GetItemSignal(ItemName):Fire(NewInventory.Generic[ItemName] or 0)
	end
end

function InventoryClient.Start()
	if IsStarted then
		return
	end

	IsStarted = true
	InventoryCache = NormalizeInventory(PlayerDataClient.Get("Inventory"))

	PlayerDataClient.BindToUpdate("Inventory"):Connect(function(NewInventory)
		ApplyInventoryUpdate(NewInventory)
	end)
end

function InventoryClient.GetInventory()
	InventoryClient.Start()
	return DeepCopy(InventoryCache)
end

function InventoryClient.HasItem(ItemName, Count)
	InventoryClient.Start()
	if type(ItemName) ~= "string" then
		return false
	end

	local RequiredCount = math.max(1, math.floor(tonumber(Count) or 1))
	return (InventoryCache.Generic[ItemName] or 0) >= RequiredCount
end

function InventoryClient.HasMetaOfType(ItemName)
	InventoryClient.Start()
	if type(ItemName) ~= "string" then
		return false
	end

	for _, MetaData in pairs(InventoryCache.Metas) do
		if type(MetaData) == "table" and MetaData[1] == ItemName then
			return true
		end
	end

	return false
end

function InventoryClient.GetAmount(ItemName)
	InventoryClient.Start()
	if type(ItemName) ~= "string" then
		return 0
	end

	return InventoryCache.Generic[ItemName] or 0
end

function InventoryClient.ReadMeta(Hash)
	InventoryClient.Start()
	return DeepCopy(InventoryCache.Metas[tostring(Hash)])
end

function InventoryClient.BindToUpdate(ItemName)
	InventoryClient.Start()
	if type(ItemName) ~= "string" then
		return Signal.New()
	end

	return GetItemSignal(ItemName)
end

function InventoryClient.BindToInventoryUpdate()
	InventoryClient.Start()
	return InventoryUpdatedSignal
end

return InventoryClient
