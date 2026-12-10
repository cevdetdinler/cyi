-- PurchaseReporter.lua
-- Optional external purchase reporting for gamepasses and dev products.

local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MasterConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("MasterConfig"))

local PurchaseReporter = {}

local UniverseId = game.GameId
local NameCache = {}

local function ResolveProductInfo(ProductId, InfoType)
	local CacheKey = tostring(InfoType) .. "_" .. tostring(ProductId)
	if NameCache[CacheKey] then
		return NameCache[CacheKey]
	end

	local FallbackPrefix = (InfoType == Enum.InfoType.GamePass) and "GamePass_" or "DevProduct_"

	local Ok, ProductInfo = pcall(function()
		return MarketplaceService:GetProductInfo(ProductId, InfoType)
	end)

	if Ok and ProductInfo then
		local Entry = {
			Name = ProductInfo.Name or (FallbackPrefix .. ProductId),
			Robux = ProductInfo.PriceInRobux or 0,
		}
		NameCache[CacheKey] = Entry
		return Entry
	end

	return {
		Name = FallbackPrefix .. ProductId,
		Robux = 0,
	}
end

local function SendPurchase(PurchaseId, ProductId, ProductName, Robux)
	if MasterConfig.PurchaseAnalytics.Enabled ~= true then
		return
	end
	if MasterConfig.PurchaseAnalytics.ServerUrl == "" or MasterConfig.PurchaseAnalytics.IngestToken == "" then
		return
	end

	local Body = HttpService:JSONEncode({
		purchaseId = PurchaseId,
		universeId = UniverseId,
		productId = ProductId,
		productName = ProductName,
		robux = math.floor(Robux * 0.7),
		ts = math.floor(os.time() * 1000),
	})

	pcall(function()
		HttpService:RequestAsync({
			Url = MasterConfig.PurchaseAnalytics.ServerUrl .. "/api/purchase",
			Method = "POST",
			Headers = {
				["Content-Type"] = "application/json",
				["Authorization"] = "Bearer " .. MasterConfig.PurchaseAnalytics.IngestToken,
			},
			Body = Body,
		})
	end)
end

function PurchaseReporter.ReportDevProduct(ReceiptInfo)
	local PurchaseId = tostring(ReceiptInfo.PurchaseId)
	local ProductId = ReceiptInfo.ProductId
	local ProductInfo = ResolveProductInfo(ProductId, Enum.InfoType.Product)

	task.spawn(function()
		SendPurchase(PurchaseId, ProductId, ProductInfo.Name, ProductInfo.Robux)
	end)
end

function PurchaseReporter.ReportGamePass(Player, GamePassId)
	local PurchaseId = "GP_" .. GamePassId .. "_" .. Player.UserId .. "_" .. os.time()
	local ProductInfo = ResolveProductInfo(GamePassId, Enum.InfoType.GamePass)

	task.spawn(function()
		SendPurchase(PurchaseId, GamePassId, ProductInfo.Name, ProductInfo.Robux)
	end)
end

function PurchaseReporter.StartGamePassReporting()
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(Player, GamePassId, WasPurchased)
		if WasPurchased then
			PurchaseReporter.ReportGamePass(Player, GamePassId)
		end
	end)
end

return PurchaseReporter
