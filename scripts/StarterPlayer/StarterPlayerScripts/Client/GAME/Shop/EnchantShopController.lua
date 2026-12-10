-- EnchantShopController.luau
-- The Enchantments shop on plot 2,8: the shopkeeper's animation, the "Shop" prompt that opens the
-- menu, and the cards that sell enchantments for Gems.
--
-- The server is the authority on everything bought (EnchantmentService). This draws the shelf from
-- EnchantmentConfig and the player's EnchantOwned attribute, so a card flips to OWNED the moment a
-- purchase lands with no round trip.
--
-- The shopkeeper is animated on THIS client, on the player's own plot only - the same way the Mystery
-- Shop's MO is. Played through the Humanoid's Animator (LoadAnimation on a Humanoid is deprecated).
--
-- API:
--   EnchantShopController.Start()
--   EnchantShopController.Open()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local RarityConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("RarityConfig"))
local EnchantShopConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("EnchantShopConfig"))
local EnchantmentConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("EnchantmentConfig"))
-- The shared hover panel (name, class, description), the same one the Mystery Shop cards use.
local InventoryHintController = require(script.Parent.Parent:WaitForChild("Inventory"):WaitForChild("InventoryHintController"))
-- So the shopkeeper's dialogue can open the shop from a choice (DialogueConfig action "OpenEnchantShop").
local DialogueController = require(script.Parent.Parent:WaitForChild("Dialogue"):WaitForChild("DialogueController"))
local MerchantConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MerchantConfig"))
-- The server's clock, so the restock timer and the shelf match what the server will accept.
local ServerClock = require(Shared:WaitForChild("GAME"):WaitForChild("Time"):WaitForChild("ServerClock"))
local PurchaseController = require(RivetClient:WaitForChild("Commerce"):WaitForChild("PurchaseController"))

local EnchantShopController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local Menu, Hold, Template = nil, nil, nil
local TimerBar = nil
-- Which rotation cycle the cards on screen belong to; a new cycle rebuilds them.
local BuiltCycle = nil
local BuyRemote = nil
-- The merchant's intent remote: it latches WHAT a coming Robux purchase is for, because a tier receipt
-- arrives with only a product id. Same mechanism the Mystery Shop rides.
local IntentRemote = nil
local Buying = false

local RED = Color3.fromRGB(255, 75, 78)
local ROBUX_GLYPH = "\u{E002}"

local function PlaySound(Name)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Found = Sfx and Sfx:FindFirstChild(Name, true)
	if not Found or not Found:IsA("Sound") then
		return
	end
	local Sound = Found:Clone()
	Sound.Parent = SoundService
	Sound:Play()
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
end

local function Toast(Text, Colour)
	pcall(function()
		ToastsService:SpawnNotification(Text, 2.5, Colour or RED, LocalPlayer)
	end)
end

-- { [Id] = Count } from the "Id:Count" attribute the server mirrors. Enchantments stack, so the shelf
-- never refuses a second copy - it shows how many you already have instead.
local function OwnedCounts()
	local Counts = {}
	local Raw = LocalPlayer:GetAttribute(EnchantmentConfig.OwnedAttribute)
	if type(Raw) == "string" then
		for Pair in Raw:gmatch("[^,]+") do
			local Id, Count = Pair:match("^([^:]+):?(%d*)$")
			if Id then
				Counts[Id] = tonumber(Count) or 1
			end
		end
	end
	return Counts
end

-- The tile on the player's own plot, or nil until it exists (bought and streamed in).
local function FindTile()
	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	return Land and Land:FindFirstChild(EnchantShopConfig.PlotCoords)
end

local function FindNpc()
	local Tile = FindTile()
	return Tile and Tile:FindFirstChild(EnchantShopConfig.NpcName)
end

-- ---------------------------------------------------------------------------------------------
-- The cards
-- ---------------------------------------------------------------------------------------------

-- Only the RARITY TEXT is recoloured. The card's own gradient and outline are authored in Studio and
-- left alone, unlike the Mystery Shop which recolours the whole card.
local function ApplyRarityText(Card, RarityName)
	local Tier = RarityConfig.Tiers[RarityName] or RarityConfig.Tiers[RarityConfig.Default]
	local Rarity = Card:FindFirstChild("Rarity")
	if not Rarity or not Tier then
		return
	end
	Rarity.Text = string.upper(RarityName or "")
	local Gradient = Rarity:FindFirstChildOfClass("UIGradient")
	if Gradient and Tier.TextGradient then
		Gradient.Color = Tier.TextGradient
	end
	local Stroke = Rarity:FindFirstChildOfClass("UIStroke")
	if Stroke and Tier.TextStroke then
		Stroke.Color = Tier.TextStroke
	end
end

local function Buy(Entry)
	if Buying or not BuyRemote then
		return
	end
	Buying = true
	local Ok, Result = pcall(function()
		return BuyRemote:InvokeServer(Entry.Id)
	end)
	Buying = false

	if Ok and type(Result) == "table" and Result.Ok then
		PlaySound(EnchantShopConfig.BuySoundName or "Upgrade_X")
		Toast("Bought " .. Entry.DisplayName .. "!", Color3.fromRGB(196, 92, 255))
		return
	end

	PlaySound("MenuCancel")
	local Messages = {
		CannotAfford = "Not enough Gems",
		Owned = "You already own that",
		SoldOut = "Sold out - it restocks soon",
		NotOffered = "That one just left the shop",
		Busy = "Hold on a second",
	}
	Toast(Messages[type(Result) == "table" and tostring(Result.Error) or ""] or "Could not buy that")
end

local function BuildCard(Entry, Order)
	local Card = Template:Clone()
	Card.Name = Entry.Id
	Card.LayoutOrder = Order or Entry.Order
	Card.Visible = true

	local Name = Card:FindFirstChild("ItemName")
	if Name then
		Name.Text = Entry.DisplayName
	end
	ApplyRarityText(Card, Entry.Rarity)

	local Icon = Card:FindFirstChild("Icon")
	if Icon then
		Icon.Image = Entry.Image or ""
	end

	-- No stock: each enchantment is bought once, and OWNED says when.
	local Stock = Card:FindFirstChild("Stock")
	if Stock then
		Stock.Visible = false
	end

	local PriceTag = Card:FindFirstChild("PriceTag")
	local Price = PriceTag and PriceTag:FindFirstChild("Price")
	if Price then
		Price.Text = ValueFormatUtils.FormatCompactNumber(tonumber(Entry.Price) or 0)
	end

	local BuyButton = Card:FindFirstChild("BuyButton")
	local Actual = BuyButton and BuyButton:FindFirstChild("ActualButton")
	if Actual then
		MenuController.Buttonize(Actual, BuyButton:FindFirstChildOfClass("UIScale") or BuyButton, 1.06,
			{ IconRotation = false })
		Actual.Activated:Connect(function()
			Buy(Entry)
		end)
	end

	-- ROBUX, on the merchant's per-rarity tier products (the Mystery Shop's system). The intent is
	-- latched on the server before the prompt opens, so the receipt knows it was this enchantment.
	local Robux = Card:FindFirstChild("RobuxButton")
	local ProductName = MerchantConfig.GetActionProduct("EnchantBuy", Entry.Id)
	if Robux then
		Robux.Visible = ProductName ~= nil
		local RobuxActual = Robux:FindFirstChild("ActualButton")
		local PriceLabel = Robux:FindFirstChild("Price")
		if ProductName and PriceLabel then
			-- Priced from the product itself so the label and the charge cannot drift. FormatProductCost
			-- is called for its side effect of loading prices; the number is read from ProductCosts.
			task.spawn(function()
				pcall(function()
					return PurchaseController.FormatProductCost(ProductName)
				end)
				local Costs = PurchaseController.ProductCosts
				local Cost = Costs and Costs[ProductName]
				if Cost and PriceLabel.Parent then
					PriceLabel.Text = ROBUX_GLYPH .. " " .. tostring(Cost)
				end
			end)
		end
		if ProductName and RobuxActual then
			MenuController.Buttonize(RobuxActual, Robux:FindFirstChildOfClass("UIScale") or Robux, 1.06,
				{ IconRotation = false })
			RobuxActual.Activated:Connect(function()
				if not IntentRemote then
					warn("[EnchantShop] NO INTENT REMOTE - a receipt would grant the wrong thing")
					return
				end
				IntentRemote:FireServer("EnchantBuy", Entry.Id)
				PurchaseController.PromptProduct(ProductName)
			end)
		end
	end

	-- HOVER DATA through the shared panel, bound to the icon and the name like the Mystery Shop, so it
	-- does not follow the cursor onto the Buy and Robux buttons.
	if Icon then
		InventoryHintController.BindText(Icon, Entry.DisplayName, Entry.Description, "Enchantment")
	end
	if Name then
		InventoryHintController.BindText(Name, Entry.DisplayName, Entry.Description, "Enchantment")
	end

	Card.Parent = Hold
	return Card
end

local function Refresh()
	if not Hold or not Template then
		return
	end

	-- REBUILT ONLY WHEN THE SHELF ROLLS. Between restocks just the OWNED covers change, so the card
	-- under the cursor is never thrown away.
	local Cycle = EnchantShopConfig.GetCycle(ServerClock.Now())
	local Offers = EnchantShopConfig.GetOffers(Cycle)
	if Cycle ~= BuiltCycle then
		BuiltCycle = Cycle
		for _, Child in ipairs(Hold:GetChildren()) do
			if Child:IsA("GuiObject") and Child ~= Template then
				Child:Destroy()
			end
		end
		for Order, Id in ipairs(Offers) do
			local Entry = EnchantmentConfig.Get(Id)
			if Entry then
				BuildCard(Entry, Order)
			end
		end
	end

	local Owned = OwnedCounts()

	-- This restock's purchases, from the "<Cycle>|Id:n,..." attribute the server mirrors. A record
	-- from another cycle means nothing has been bought this restock.
	local BoughtNow = {}
	local Raw = LocalPlayer:GetAttribute(EnchantShopConfig.BoughtAttribute)
	if type(Raw) == "string" then
		local CycleText, List = Raw:match("^(%-?%d+)|(.*)$")
		if tonumber(CycleText) == Cycle and List then
			for Pair in List:gmatch("[^,]+") do
				local Id, Count = Pair:match("^([^:]+):(%d+)$")
				if Id then
					BoughtNow[Id] = tonumber(Count) or 0
				end
			end
		end
	end

	for _, Id in ipairs(Offers) do
		local Card = Hold:FindFirstChild(Id)
		if Card then
			local Count = Owned[Id] or 0
			-- STOCK COUNTS DOWN (v3.9.260): what is LEFT for you this restock, Mystery Shop style ("2x").
			local Left = math.max(0, EnchantShopConfig.GetStock(Id) - (BoughtNow[Id] or 0))
			local SoldOut = Left <= 0
			local OwnedOne = (not EnchantmentConfig.AllowDuplicates) and Count > 0

			local Cover = Card:FindFirstChild("SoldOut")
			if Cover then
				Cover.Visible = SoldOut or OwnedOne
				local Title = Cover:FindFirstChild("Title")
				local Subtitle = Cover:FindFirstChild("Subtitle")
				if Title then
					Title.Text = OwnedOne and "OWNED" or "SOLD OUT"
				end
				if Subtitle then
					Subtitle.Text = OwnedOne and "Already owned" or "Restocks soon"
				end
			end
			local Stock = Card:FindFirstChild("Stock")
			if Stock then
				Stock.Visible = true
				Stock.Text = Left .. "x"
			end
		end
	end
end

local function UpdateTimer()
	local Now = ServerClock.Now()
	local Time = TimerBar and TimerBar:FindFirstChild("Time")
	if Time then
		local Left = EnchantShopConfig.SecondsUntilRestock(Now)
		Time.Text = string.format("%d:%02d", math.floor(Left / 60), Left % 60)
	end
	-- The shelf rolled while the menu was open: swap the cards in front of the player.
	if Menu and Menu.Visible and EnchantShopConfig.GetCycle(Now) ~= BuiltCycle then
		Refresh()
		PlaySound("MenuPopUp")
	end
end

function EnchantShopController.Open()
	if not Menu then
		return
	end
	Refresh()
	UpdateTimer()
	Menu.Visible = true
	PlaySound("MenuPopUp")
end

-- ---------------------------------------------------------------------------------------------
-- The shopkeeper: animation and prompt
-- ---------------------------------------------------------------------------------------------

local function Load(Animator, Id, Priority, Looped)
	if not Id or Id == "" then
		return nil
	end
	local Animation = Instance.new("Animation")
	Animation.AnimationId = Id
	local Ok, Track = pcall(function()
		return Animator:LoadAnimation(Animation)
	end)
	if not Ok or not Track then
		warn("[EnchantShop] could not load shopkeeper animation " .. tostring(Id) .. ": " .. tostring(Track))
		return nil
	end
	Track.Priority = Priority
	Track.Looped = Looped
	return Track
end

-- A re-bought or re-streamed tile is a NEW model, so everything is set up again on it.
local PreparedNpc = nil
local IdleTrack, WaveTrack = nil, nil

local function EnsureNpc()
	local Npc = FindNpc()
	if not Npc then
		return
	end
	if Npc == PreparedNpc and IdleTrack and IdleTrack.IsPlaying then
		return
	end

	local Humanoid = Npc:FindFirstChildOfClass("Humanoid")
	local Animator = Humanoid and Humanoid:FindFirstChildOfClass("Animator")
	local Root = Npc:FindFirstChild("HumanoidRootPart")
	if not Animator or not Root then
		return
	end

	PreparedNpc = Npc
	IdleTrack = Load(Animator, EnchantShopConfig.IdleAnimationId, Enum.AnimationPriority.Idle, true)
	WaveTrack = Load(Animator, EnchantShopConfig.WaveAnimationId, Enum.AnimationPriority.Action, false)
	if IdleTrack then
		IdleTrack:Play()
	end
end

-- THE PROMPT is authored on the tile (<PlotCoords>.EnchantPrompt, a copy of the garden's), so it can be
-- moved in Studio. Bound on the player's OWN tile only - a prompt on somebody else's island does nothing.
local BoundPrompt = nil

local function EnsurePrompt()
	local Tile = FindTile()
	local Part = Tile and Tile:FindFirstChild(EnchantShopConfig.PromptPartName or "EnchantPrompt")
	local Prompt = Part and Part:FindFirstChildWhichIsA("ProximityPrompt", true)
	if not Prompt or Prompt == BoundPrompt then
		return
	end
	BoundPrompt = Prompt
	Prompt.Triggered:Connect(function()
		EnchantShopController.Open()
	end)
end

function EnchantShopController.Start()
	if IsStarted or EnchantShopConfig.Enabled == false then
		return
	end
	IsStarted = true

	DialogueController.RegisterAction("OpenEnchantShop", function()
		EnchantShopController.Open()
	end)

	task.spawn(function()
		local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Enchantments")
		BuyRemote = Folder:WaitForChild("Buy")
		local MerchantRemotes = ReplicatedStorage.Communication:WaitForChild("GAME"):WaitForChild("Merchant", 10)
		IntentRemote = MerchantRemotes and MerchantRemotes:WaitForChild("SetPurchaseIntent", 10)
		if not IntentRemote then
			warn("[EnchantShop] SetPurchaseIntent missing - Robux buys are disabled")
		end

		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		Menu = GameUI and GameUI:WaitForChild(EnchantShopConfig.MenuName, 20)
		if Menu then
			Menu.Visible = false
			local Section = Menu:FindFirstChild("Inner") and Menu.Inner:FindFirstChild("ShopSection")
			Hold = Section and Section:FindFirstChild("Cards")
			TimerBar = Section and Section:FindFirstChild("TimerBar")
			Template = Hold and Hold:FindFirstChild(EnchantShopConfig.CardTemplateName)
			if Template then
				Template.Visible = false
			end

			local Close = Menu:FindFirstChild("Close")
			if Close then
				MenuController.Buttonize(Close, Close, 1.06, { IconRotation = false })
				Close.Activated:Connect(function()
					Menu.Visible = false
					PlaySound("MenuCancel")
				end)
			end

			-- A purchase flips its card to OWNED the moment the server says so.
			LocalPlayer:GetAttributeChangedSignal(EnchantmentConfig.OwnedAttribute):Connect(function()
				if Menu.Visible then
					Refresh()
				end
			end)
			-- ...and its stock counter ticks down (v3.9.260).
			LocalPlayer:GetAttributeChangedSignal(EnchantShopConfig.BoughtAttribute):Connect(function()
				if Menu.Visible then
					Refresh()
				end
			end)
		end

		-- Polled rather than event-driven: the plot streams in after the client starts, and this is a
		-- no-op once everything is set up.
		local SinceWave = 0
		while true do
			task.wait(1)
			EnsureNpc()
			EnsurePrompt()
			UpdateTimer()

			SinceWave += 1
			local Every = tonumber(EnchantShopConfig.WaveEverySeconds) or 0
			if Every > 0 and SinceWave >= Every and WaveTrack and PreparedNpc and PreparedNpc.Parent then
				SinceWave = 0
				WaveTrack:Play()
			end

			-- Walked away with it open: close it, like the other shops do.
			if Menu and Menu.Visible then
				local Character = LocalPlayer.Character
				local Root = Character and Character:FindFirstChild("HumanoidRootPart")
				local Anchor = BoundPrompt and BoundPrompt.Parent
				local AnchorPos = Anchor and (Anchor:IsA("BasePart") and Anchor.Position or (Anchor:IsA("Attachment") and Anchor.WorldPosition))
				if Root and AnchorPos and (Root.Position - AnchorPos).Magnitude > 30 then
					Menu.Visible = false
				end
			end
		end
	end)
end

return EnchantShopController
