-- LimitedProductManager.lua
-- Tracks global stock for limited premium items and syncs the counts to clients.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Communication = ReplicatedStorage:WaitForChild("Communication")

local LimitedProductsFolder = Communication:WaitForChild("GAME"):WaitForChild("LimitedProducts")
local SyncStockRemote = LimitedProductsFolder:WaitForChild("SyncStock")
local GetStockRemote = LimitedProductsFolder:WaitForChild("GetStock")

local LimitedProductConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("LimitedProductConfig"))
local LimitedStore = DataStoreService:GetDataStore(LimitedProductConfig.DataStoreKey)

local LimitedProductManager = {}

local StockCache = {}

local function BuildStockSnapshot()
	local Snapshot = {}
	for ProductName, Limit in pairs(LimitedProductConfig.Limits) do
		Snapshot[ProductName] = {
			Sold = StockCache[ProductName] or 0,
			Limit = Limit,
		}
	end
	return Snapshot
end

local function LoadStock(ProductName)
	local Ok, Count = pcall(function()
		return LimitedStore:GetAsync(ProductName)
	end)
	StockCache[ProductName] = Ok and (Count or 0) or (StockCache[ProductName] or 0)
end

function LimitedProductManager.Start()
	for ProductName in pairs(LimitedProductConfig.Limits) do
		LoadStock(ProductName)
	end

	GetStockRemote.OnServerInvoke = function()
		return BuildStockSnapshot()
	end

	Players.PlayerAdded:Connect(function(Player)
		task.defer(function()
			SyncStockRemote:FireClient(Player, BuildStockSnapshot())
		end)
	end)
end

function LimitedProductManager.IsInStock(ProductName)
	local Limit = LimitedProductConfig.Limits[ProductName]
	if not Limit then
		return true
	end
	return (StockCache[ProductName] or 0) < Limit
end

function LimitedProductManager.GetStock(ProductName)
	return StockCache[ProductName] or 0, LimitedProductConfig.Limits[ProductName]
end

function LimitedProductManager.Consume(ProductName)
	local Limit = LimitedProductConfig.Limits[ProductName]
	if not Limit then
		return true
	end

	local CurrentCount = StockCache[ProductName] or 0
	if CurrentCount >= Limit then
		return false
	end

	local Ok, NewCount = pcall(function()
		return LimitedStore:UpdateAsync(ProductName, function(OldValue)
			local Value = OldValue or 0
			if Value >= Limit then
				return nil
			end
			return Value + 1
		end)
	end)

	if not Ok or not NewCount then
		LoadStock(ProductName)
		return false
	end

	StockCache[ProductName] = NewCount
	SyncStockRemote:FireAllClients(BuildStockSnapshot())

	return true
end

return LimitedProductManager
