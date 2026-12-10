-- PurchaseManager.lua
-- Handles gamepass ownership, subscription ownership, dev product receipts, and premium spend tracking.

local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Communication = ReplicatedStorage:WaitForChild("Communication")
local RivetFolder = (script:FindFirstAncestor("Server") or ServerScriptService):WaitForChild("RIVET")

local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local Wallet = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("Wallet"))
local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local FunnelAnalytics = require(RivetFolder:WaitForChild("Analytics"):WaitForChild("FunnelAnalytics"))
local PurchaseReporter = require(RivetFolder:WaitForChild("Commerce"):WaitForChild("PurchaseReporter"))
local ProductRewardHandler = require(RivetFolder:WaitForChild("Commerce"):WaitForChild("ProductRewardHandler"))

local BalancingConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Balance"):WaitForChild("BalancingConfig"))
local MarketInfo = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("MarketInfo"))
local StarterpackConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("StarterpackConfig"))

local PurchaseManager = {}

local PurchaseFolder = Communication:WaitForChild("GAME"):WaitForChild("Purchases")
local OwnedUpdateRemote = PurchaseFolder:WaitForChild("OwnedUpdate")
local GetOwnedRemote = PurchaseFolder:WaitForChild("GetOwned")
local ThankPurchaseRemote = PurchaseFolder:WaitForChild("ThankPurchase")

local PreviousPurchases = DataStoreService:GetDataStore("PreviousPurchases")

local OwnedByPlayer = {}
local ProductCosts = {}
local GetCache = {}
local IsStarted = false

local function LoadProductCosts()
	for Name in pairs(MarketInfo.Products) do
		ProductCosts[Name] = 0
	end
	for Name in pairs(MarketInfo.Passes) do
		ProductCosts[Name] = 0
	end

	task.spawn(function()
		for Name, Id in pairs(MarketInfo.Passes) do
			local Ok, Result = pcall(function()
				return MarketplaceService:GetProductInfo(Id, Enum.InfoType.GamePass)
			end)
			if Ok and Result then
				ProductCosts[Name] = Result.PriceInRobux or 0
			end
		end

		for Name, Id in pairs(MarketInfo.Products) do
			local Ok, Result = pcall(function()
				return MarketplaceService:GetProductInfo(Id, Enum.InfoType.Product)
			end)
			if Ok and Result then
				ProductCosts[Name] = Result.PriceInRobux or 0
			end
		end
	end)
end

local function MarkOwned(Player, ProductName)
	if not OwnedByPlayer[Player] then
		OwnedByPlayer[Player] = {}
	end

	OwnedByPlayer[Player][ProductName] = true
	OwnedUpdateRemote:FireClient(Player, ProductName)
end

local function ApplyStarterpackReward(Player, ProductName)
	local Starterpacks = GameStore.Get(Player, "Starterpacks") or {}
	local PackState = Starterpacks[ProductName]
	if not PackState then
		return
	end

	PackState.Bought = true
	Starterpacks[ProductName] = PackState
	GameStore.Set(Player, "Starterpacks", Starterpacks)

	local PackConfig = StarterpackConfig.Packs[ProductName]
	local Reward = PackConfig and PackConfig.Reward or {}

	for CurrencyName, Amount in pairs(Reward) do
		if type(CurrencyName) ~= "string" then
			continue
		end
		if tonumber(Amount) == nil then
			continue
		end

		Wallet.IncrementCurrency(Player, CurrencyName, Amount)
	end

	ToastsService:SpawnNotification((PackConfig and PackConfig.ToastMessage) or "Starter pack purchased!", 4, Color3.fromRGB(255, 191, 28), Player)
end

local function ResolveGiftTarget(Player)
	local GiftTargetName = Player:GetAttribute("GiftTo")
	if type(GiftTargetName) ~= "string" or GiftTargetName == "" then
		return Player
	end

	return Players:FindFirstChild(GiftTargetName) or Player
end

-- How long PlayerOwnsPass waits for a player's passes before it answers false. 30s matches the
-- GetOwnedRemote deadline further down this file, and PlotSignConfig.PassesLoadedTimeout.
local PASSES_LOADED_TIMEOUT = 30

function PurchaseManager.PlayerOwnsPass(Player, PassName)
	if type(PassName) ~= "string" then
		return false
	end

	-- BOUNDED, for the reason already written out over the GetOwnedRemote wait below: a player who
	-- never gets the attribute leaves an open `repeat` spinning for the rest of the session. That
	-- reasoning was only ever applied down there. THIS function - the one every gameplay service
	-- actually calls - kept the unbounded version.
	--
	-- WHAT IT COST. Eight callers: MagicEventService, ResourceNodeService, ProcessingService,
	-- MerchantService, WorkerService, GiftService, and BoatService twice. Whichever asks first, before
	-- the load finishes, stops dead in its own thread and takes everything downstream of it with it.
	--
	-- WorkerService is where it was caught. ApplyLevel asks this FIVE LINES BEFORE SpawnWorker
	-- connects the worker's locomotion, so a worker bought from the hut before passes had loaded was
	-- parented, became visible, and then never moved: no Heartbeat, no overhead badge, no appearance,
	-- and the Miner rig's authored "OnlyTwentyCharacter's" name tag still on show, because the code
	-- that hides it sits downstream of this same yield. Reported twice by players - one recovered
	-- after six minutes when the flag finally flipped, the other only on rejoin.
	--
	-- Player.Parent is checked too, so someone leaving mid-wait releases the thread immediately
	-- instead of holding it to the deadline.
	if not Player:GetAttribute("PassesLoaded") then
		local Deadline = os.clock() + PASSES_LOADED_TIMEOUT
		while not Player:GetAttribute("PassesLoaded") and Player.Parent and os.clock() < Deadline do
			task.wait()
		end

		-- FALLING THROUGH ANSWERS "NOT OWNED", which is the safe way round: a pass holder is briefly
		-- under-served, where hanging stopped the caller outright. Warned rather than silent, because
		-- reaching this at all means the pass load is failing and that is worth seeing.
		if not Player:GetAttribute("PassesLoaded") and Player.Parent then
			warn(string.format(
				"[PurchaseManager] PlayerOwnsPass(%s, %s) gave up on PassesLoaded after %ds - answering false",
				Player.Name, PassName, PASSES_LOADED_TIMEOUT))
		end
	end

	return OwnedByPlayer[Player] and OwnedByPlayer[Player][PassName] == true or false
end

function PurchaseManager.GiveGamepass(Player, Name)
	local ForcedGamepasses = GameStore.Get(Player, "ForcedGamepasses") or {}
	if table.find(ForcedGamepasses, Name) then
		return
	end

	table.insert(ForcedGamepasses, Name)
	GameStore.Set(Player, "ForcedGamepasses", ForcedGamepasses)
end

function PurchaseManager.GetOwnedByPlayer(Player)
	return OwnedByPlayer[Player] or {}
end

local function HandlePlayerAdded(Player)
	OwnedByPlayer[Player] = {}
	GetCache[Player] = false

	Player:SetAttribute("PassesLoaded", false)
	Player:SetAttribute("Premium", false)

	pcall(function()
		Player:SetAttribute("Premium", Player.MembershipType == Enum.MembershipType.Premium)
	end)

	local ForcedGamepasses = GameStore.Get(Player, "ForcedGamepasses") or {}

	-- EVERY PASS AND SUBSCRIPTION IS ASKED AT ONCE, not one after another (RIVET 1.13.47, GAME v3.9.476)
	-- [live error report: "PlayerOwnsPass(<Player>, DoubleResources) gave up on PassesLoaded after 30s"
	-- x145]. Each answer is a web call, and asked in turn their delays added up end to end - seven passes
	-- today. Until PassesLoaded is set, PlayerOwnsPass makes every caller WAIT, and that includes the
	-- Double Resources check on every chop payout, for players who own nothing too. Asked together, the
	-- wait is the slowest single answer rather than the sum of them all.
	--
	-- A late answer for someone who has already left is dropped: MarkOwned recreates a missing entry, so it
	-- would otherwise put a departed Player back into OwnedByPlayer for good.
	local Pending = 0
	local function Ask(Name, Query)
		Pending += 1
		task.spawn(function()
			local Ok, Owned = pcall(Query)
			if Ok and Owned == true and Player.Parent and OwnedByPlayer[Player] then
				MarkOwned(Player, Name)
			end
			Pending -= 1
		end)
	end

	for Name, Id in pairs(MarketInfo.Passes) do
		if table.find(ForcedGamepasses, Name) ~= nil then
			MarkOwned(Player, Name)
		else
			Ask(Name, function()
				return MarketplaceService:UserOwnsGamePassAsync(Player.UserId, Id) == true
			end)
		end
	end

	for Name, Id in pairs(MarketInfo.Subscriptions) do
		Ask(Name, function()
			local Result = MarketplaceService:GetUserSubscriptionStatusAsync(Player, Id)
			return Result ~= nil and Result.IsSubscribed == true
		end)
	end

	while Pending > 0 and Player.Parent do
		task.wait()
	end

	GameStore.BindToUpdate(Player, "ForcedGamepasses"):Connect(function(UpdatedForcedGamepasses)
		for _, Name in ipairs(UpdatedForcedGamepasses or {}) do
			if OwnedByPlayer[Player] and OwnedByPlayer[Player][Name] ~= true then
				MarkOwned(Player, Name)
			end
		end
	end)

	Player:SetAttribute("PassesLoaded", true)
end

local function HandlePlayerRemoving(Player)
	OwnedByPlayer[Player] = nil
	GetCache[Player] = nil
end

local function ResolveProductNameById(ProductId)
	for Name, Id in pairs(MarketInfo.Products) do
		if Id == ProductId then
			return Name
		end
	end
	return nil
end

local function HandleReceipt(ReceiptInfo)
	local ReceiptTag = ReceiptInfo.PlayerId .. "-" .. tostring(ReceiptInfo.PurchaseId)

	local Ok, AlreadyProcessed = pcall(function()
		return PreviousPurchases:GetAsync(ReceiptTag)
	end)
	if Ok and AlreadyProcessed then
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end

	local Player = Players:GetPlayerByUserId(ReceiptInfo.PlayerId)
	if not Player then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local PurchasedName = ResolveProductNameById(ReceiptInfo.ProductId)
	if not PurchasedName then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end

	local GiftTarget = ResolveGiftTarget(Player)
	local SplitName = string.split(PurchasedName, "_")
	local Target = SplitName[1]
	local TypeName = SplitName[2]

	if Target == "Starterpack" then
		ApplyStarterpackReward(Player, PurchasedName)
	elseif Target == "Cash" then
		local CashAmount = BalancingConfig.GetCashProduct(tonumber(TypeName), GameStore.Get(Player, "Rebirth"))
		local NewBalance = Wallet.IncrementCurrency(Player, "Cash", CashAmount)
		FunnelAnalytics.Economy(Player, "Source", "Cash", CashAmount, NewBalance, "IAP", PurchasedName)
	end

	ThankPurchaseRemote:FireClient(Player)
	ProductRewardHandler.Apply(PurchasedName, GiftTarget)

	pcall(function()
		PreviousPurchases:SetAsync(ReceiptTag, true)
	end)

	local Cost = ProductCosts[PurchasedName]
	if Cost and Cost > 0 then
		GameStore.Increment(Player, "RobuxSpent", Cost)
		FunnelAnalytics.Economy(Player, "Sink", "Robux", Cost, GameStore.Get(Player, "RobuxSpent") or 0, "IAP", PurchasedName)
	end

	PurchaseReporter.ReportDevProduct(ReceiptInfo)

	-- ONE PER HONOURED RECEIPT, for the funnel's last rung (v3.9.170).
	--
	-- Reached only after PreviousPurchases has recorded the receipt, so a Roblox retry of one already
	-- granted returns long before here and cannot count twice.
	--
	-- SEPARATE FROM RobuxSpent, which is an amount. The funnel asks whether they have EVER bought
	-- anything, and a spend total answers a different question - a free product or a price change would
	-- make it the wrong test.
	GameStore.Increment(Player, "PurchaseCount", 1)

	return Enum.ProductPurchaseDecision.PurchaseGranted
end

function PurchaseManager.Start()
	if IsStarted then
		return
	end

	IsStarted = true
	LoadProductCosts()

	GetOwnedRemote.OnServerInvoke = function(Player)
		-- The wait is the point: PassesLoaded is only set after the last UserOwnsGamePassAsync returns,
		-- and answering before then hands back a half-filled table.
		--
		-- A player who joined BEFORE this ran has no attribute at all - see the backfill in Start - so
		-- this is bounded rather than an open repeat. Waiting forever on a player who will never have
		-- the attribute leaves the invoke hanging and the client with no answer at all.
		local Deadline = os.clock() + 30
		while not Player:GetAttribute("PassesLoaded") and os.clock() < Deadline do
			task.wait()
		end

		-- ANSWERED EVERY TIME, not once.
		--
		-- This used to return nil to any caller after the first, which made a second ask useless: a menu
		-- that wanted to re-check ownership got nothing back and fell through to whatever the first
		-- answer had been. Returning the table again costs nothing - it is already in memory.
		GetCache[Player] = true
		return PurchaseManager.GetOwnedByPlayer(Player)
	end

	Players.PlayerAdded:Connect(HandlePlayerAdded)
	Players.PlayerRemoving:Connect(HandlePlayerRemoving)

	-- PLAYERS ALREADY IN THE SERVER WHEN THIS STARTED.
	--
	-- PlayerAdded does not fire for them, so their ownership was never loaded: no OwnedByPlayer entry,
	-- PassesLoaded never set, and GetOwned therefore answering with nothing. Every pass then reads as
	-- unowned for the whole session.
	--
	-- This is the normal case in Studio, where the local player exists before server scripts run - and
	-- it happens on a live server too, to whoever joins in the same instant the server boots.
	-- ONCE (RIVET 1.13.47). This loop was in the file twice, so anyone here at boot - always the player in
	-- Studio - had their ownership loaded by two threads at the same moment, the second resetting
	-- OwnedByPlayer to {} and PassesLoaded to false underneath the first, and BindToUpdate connected twice.
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(HandlePlayerAdded, Player)
	end

	MarketplaceService.PromptSubscriptionPurchaseFinished:Connect(function(Player, Id, WasPurchased)
		if WasPurchased ~= true then
			return
		end

		for Name, SubscriptionId in pairs(MarketInfo.Subscriptions) do
			if SubscriptionId == Id then
				MarkOwned(Player, Name)
				ThankPurchaseRemote:FireClient(Player)
				break
			end
		end
	end)

	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(Player, Id, WasPurchased)
		if WasPurchased ~= true then
			return
		end

		for Name, GamePassId in pairs(MarketInfo.Passes) do
			if GamePassId == Id then
				MarkOwned(Player, Name)
				ThankPurchaseRemote:FireClient(Player)

				local Cost = ProductCosts[Name]
				if Cost and Cost > 0 then
					GameStore.Increment(Player, "RobuxSpent", Cost)
				end
				break
			end
		end
	end)

	MarketplaceService.PromptPremiumPurchaseFinished:Connect(function(Player)
		if Player.MembershipType == Enum.MembershipType.Premium then
			Player:SetAttribute("Premium", true)
		end
	end)

	MarketplaceService.ProcessReceipt = HandleReceipt
	PurchaseReporter.StartGamePassReporting()
end

return PurchaseManager
