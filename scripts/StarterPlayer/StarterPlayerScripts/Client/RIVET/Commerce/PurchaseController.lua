-- PurchaseController.lua
-- Client-side marketplace helper for owned passes, price lookups, and purchase prompts.
--
-- API:
--   local PurchaseController = require(Client.RIVET.Commerce.PurchaseController)
--   PurchaseController.Start()
--   PurchaseController.FormatProductCost(ProductName) -> string
--   PurchaseController.GetProductDescription(PassName) -> string
--   PurchaseController.OwnsPass(PassName) -> boolean
--   PurchaseController.PromptSubscription(Name)
--   PurchaseController.GetSubscriptionPrice(Name) -> string?
--   PurchaseController.IsRenewingSubscription(Name) -> boolean
--   PurchaseController.PromptPass(PassName)
--   PurchaseController.PromptProduct(ProductName)
--   PurchaseController.Updated:Connect(function(ProductName) end)
--   PurchaseController.OnUpdate:Connect(function(ProductName) end)
--   PurchaseController.Thanked:Connect(function() end)
--   PurchaseController.Cache[PassName] -> boolean?
--   PurchaseController.ProductCosts[ProductName] -> number
--   PurchaseController.ProductDescs[PassName] -> string
--
-- NOTES:
--   This is RIVET's replacement for OldCode.LocalMarketModule.
--   Ownership data comes from Communication.GAME.Purchases, with legacy Communication.Market* fallback when present.
--   Product and pass ids come from Shared.CONFIG.Commerce.MarketInfo.

local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Signal = require(script.Parent.Parent:WaitForChild("Core"):WaitForChild("Signal"))

local LocalPlayer = Players.LocalPlayer
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Communication = ReplicatedStorage:WaitForChild("Communication")

local MarketInfo = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("MarketInfo"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))

local ProductDescriptions = {}
local OwnedCache = {}

local PurchaseController = {
	RobuxSymbol = "\u{E002}",
	ProductCosts = {},
	ProductDescriptions = ProductDescriptions,
	ProductDescs = ProductDescriptions,
	Cache = OwnedCache,
	PricesLoaded = false,
}

local UpdatedSignal = Signal.New()
local ThankedSignal = Signal.New()

local IsStarted = false
local PricesLoaded = false
local RemotesResolved = false
local OwnedUpdateRemote = nil
local GetOwnedRemote = nil
local ThankPurchaseRemote = nil
local ConfirmGiftRemote = nil

local function GetMarketInfoSection(SectionName)
	local Section = MarketInfo[SectionName]
	if type(Section) == "table" then
		return Section
	end

	return {}
end

local function IsConfiguredId(Value)
	return type(Value) == "number" or (type(Value) == "string" and Value ~= "")
end

local function ResolvePurchaseRemotes()
	if RemotesResolved then
		return
	end

	RemotesResolved = true
	local GameFolder = Communication:FindFirstChild("GAME")
	local PurchaseFolder = GameFolder and GameFolder:FindFirstChild("Purchases")
	if PurchaseFolder then
		OwnedUpdateRemote = PurchaseFolder:FindFirstChild("OwnedUpdate")
		GetOwnedRemote = PurchaseFolder:FindFirstChild("GetOwned")
		ThankPurchaseRemote = PurchaseFolder:FindFirstChild("ThankPurchase")
		ConfirmGiftRemote = PurchaseFolder:FindFirstChild("ConfirmGift")
	end

	OwnedUpdateRemote = OwnedUpdateRemote or Communication:FindFirstChild("MarketUpdate")
	GetOwnedRemote = GetOwnedRemote or Communication:FindFirstChild("MarketGet")
	ThankPurchaseRemote = ThankPurchaseRemote or Communication:FindFirstChild("ThankPurchase")
	ConfirmGiftRemote = ConfirmGiftRemote or Communication:FindFirstChild("ConfirmGift")
end

local function CopyOwnedCache(Result)
	if type(Result) ~= "table" then
		return
	end

	table.clear(OwnedCache)
	for Key, Value in pairs(Result) do
		OwnedCache[Key] = Value
	end
end

-- PRICES ARE FETCHED PER PLAYER, AND THAT IS THE WHOLE POINT OF DOING IT HERE.
--
-- This runs on the CLIENT, so what comes back is priced for the person looking at it. The dictionary
-- carries both numbers and they are not the same:
--
--   UserBasePriceInRobux   the list price, one number for everybody
--   PriceInRobux           what THIS player is actually charged
--
-- A Roblox Plus subscriber pays 10% less, rising to 20% after two months, and regional pricing moves it
-- again. So there is no single correct digit to write into a label - a hardcoded price is wrong for
-- whole countries and for every subscriber. PriceInRobux is the one to show, and it is what
-- FormatProductCost returns.
--
-- GetProductInfoAsync, NOT GetProductInfo. The old call is deprecated, and Roblox's regional-pricing
-- guide names the Async one as the call for displaying region-correct prices. Measured in play against
-- seven passes and five products, the two agree today - this is about not being on a deprecated path
-- when pricing behaviour next changes, since pricing is the one place where being quietly wrong costs
-- either money or trust.
--
-- THE SERVER'S COPY IN PurchaseManager IS DELIBERATELY LEFT ALONE. There is no viewing player there, so
-- it can only ever see the list price - which is the right thing for the RobuxSpent counter it feeds.
local function LoadProductInfo()
	task.spawn(function()
		for ProductName in pairs(GetMarketInfoSection("Products")) do
			PurchaseController.ProductCosts[ProductName] = 0
		end
		for PassName in pairs(GetMarketInfoSection("Passes")) do
			PurchaseController.ProductCosts[PassName] = 0
			ProductDescriptions[PassName] = ""
		end

		for PassName, PassId in pairs(GetMarketInfoSection("Passes")) do
			local Ok, Result = pcall(function()
				return MarketplaceService:GetProductInfoAsync(PassId, Enum.InfoType.GamePass)
			end)
			if Ok and type(Result) == "table" then
				PurchaseController.ProductCosts[PassName] = Result.PriceInRobux or 0
				ProductDescriptions[PassName] = Result.Description or ""
			end
		end

		for ProductName, ProductId in pairs(GetMarketInfoSection("Products")) do
			local Ok, Result = pcall(function()
				return MarketplaceService:GetProductInfoAsync(ProductId, Enum.InfoType.Product)
			end)
			if Ok and type(Result) == "table" then
				PurchaseController.ProductCosts[ProductName] = Result.PriceInRobux or 0
			end
		end

		PricesLoaded = true
		PurchaseController.PricesLoaded = true
	end)
end

local function WaitForPrices()
	while PricesLoaded ~= true do
		task.wait()
	end
end

local function ResolveGiftTarget()
	local GiftTargetName = LocalPlayer:GetAttribute("GiftTo")
	if type(GiftTargetName) ~= "string" or GiftTargetName == "" then
		return nil
	end

	return Players:FindFirstChild(GiftTargetName)
end

local function ConfirmGift(GiftTarget)
	ResolvePurchaseRemotes()
	if not GiftTarget or not ConfirmGiftRemote then
		return false
	end

	if ConfirmGiftRemote:IsA("RemoteFunction") then
		local Ok, Confirmed = pcall(function()
			return ConfirmGiftRemote:InvokeServer(GiftTarget.Name)
		end)
		return Ok and Confirmed == true
	end

	if ConfirmGiftRemote:IsA("BindableFunction") then
		local Ok, Confirmed = pcall(function()
			return ConfirmGiftRemote:Invoke(GiftTarget.Name)
		end)
		return Ok and Confirmed == true
	end

	return false
end

function PurchaseController.Start()
	if IsStarted then
		return
	end

	IsStarted = true
	LoadProductInfo()
	ResolvePurchaseRemotes()

	if GetOwnedRemote and GetOwnedRemote:IsA("RemoteFunction") then
		local Ok, Result = pcall(function()
			return GetOwnedRemote:InvokeServer()
		end)
		if Ok then
			CopyOwnedCache(Result)
		end
	end

	if OwnedUpdateRemote and OwnedUpdateRemote:IsA("RemoteEvent") then
		OwnedUpdateRemote.OnClientEvent:Connect(function(ProductName)
			if type(ProductName) ~= "string" then
				return
			end

			OwnedCache[ProductName] = true
			UpdatedSignal:Fire(ProductName)
		end)
	end

	if ThankPurchaseRemote and ThankPurchaseRemote:IsA("RemoteEvent") then
		ThankPurchaseRemote.OnClientEvent:Connect(function()
			ThankedSignal:Fire()
		end)
	end
end

function PurchaseController.FormatProductCost(ProductName)
	PurchaseController.Start()
	WaitForPrices()

	local Cost = PurchaseController.ProductCosts[ProductName]
	if not Cost or Cost <= 0 then
		return "Error"
	end

	return " " .. PurchaseController.RobuxSymbol .. " " .. ValueFormatUtils.FormatCompactNumber(Cost)
end

function PurchaseController.GetProductDescription(PassName)
	PurchaseController.Start()
	WaitForPrices()
	return ProductDescriptions[PassName] or ""
end

function PurchaseController.OwnsPass(PassName)
	PurchaseController.Start()
	return OwnedCache[PassName] == true
end

function PurchaseController.PromptSubscription(Name)
	local SubscriptionId = GetMarketInfoSection("Subscriptions")[Name]
	if not IsConfiguredId(SubscriptionId) then
		return
	end

	MarketplaceService:PromptSubscriptionPurchase(LocalPlayer, SubscriptionId)
end

function PurchaseController.GetSubscriptionPrice(Name)
	local SubscriptionId = GetMarketInfoSection("Subscriptions")[Name]
	if not IsConfiguredId(SubscriptionId) then
		return nil
	end

	local Ok, Result = pcall(function()
		return MarketplaceService:GetSubscriptionProductInfoAsync(LocalPlayer, SubscriptionId)
	end)
	if not Ok or type(Result) ~= "table" then
		return nil
	end

	return Result.DisplayPrice
end

function PurchaseController.IsRenewingSubscription(Name)
	local SubscriptionId = GetMarketInfoSection("Subscriptions")[Name]
	if not IsConfiguredId(SubscriptionId) then
		return false
	end

	local Ok, Result = pcall(function()
		return MarketplaceService:GetUserSubscriptionStatusAsync(LocalPlayer, SubscriptionId)
	end)
	if not Ok or type(Result) ~= "table" then
		return false
	end

	return Result.IsRenewing == true
end

function PurchaseController.PromptPass(PassName)
	local PassId = GetMarketInfoSection("Passes")[PassName]
	if type(PassId) ~= "number" then
		return
	end

	local GiftTarget = ResolveGiftTarget()
	if GiftTarget then
		local GiftProductName = PassName .. "_Gift"
		if type(GetMarketInfoSection("Products")[GiftProductName]) == "number" then
			if ConfirmGift(GiftTarget) then
				PurchaseController.PromptProduct(GiftProductName)
				return
			end
		end
	end

	MarketplaceService:PromptGamePassPurchase(LocalPlayer, PassId)
end

function PurchaseController.PromptProduct(ProductName)
	local ProductId = GetMarketInfoSection("Products")[ProductName]
	if type(ProductId) ~= "number" then
		return
	end

	MarketplaceService:PromptProductPurchase(LocalPlayer, ProductId)
end

PurchaseController.Updated = UpdatedSignal
PurchaseController.OnUpdate = UpdatedSignal
PurchaseController.Thanked = ThankedSignal

return PurchaseController
