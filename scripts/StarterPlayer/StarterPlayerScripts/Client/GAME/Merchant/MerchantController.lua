-- MerchantController.luau
-- Client side of the merchant: opens the menu while the player stands on their own merchant station,
-- shows each sellable material as one stack slot, and sends sell requests.
--
-- The server owns the transaction entirely. This module only sends WHICH items the player wants to
-- sell; prices, held amounts and validity are decided server-side (Server.GAME.Merchant.MerchantService).
--
-- UI CONTRACT (StarterGui.GameUI.<MerchantConfig.MenuName>):
--   Header, Close (ImageButton), Inner {
--     ScrollingFrame.Hold (UIGridLayout), Footer { SellButton, SellAllButton },
--     SlotTemplate { Icon, Count, Price, Check, ActualButton }
--   }
--   Each slot is one STACK: the icon, its total count top-right, and its value on the slot itself.
--   Clicking toggles the check overlay; selection is multi-select, then SELL sells every selected
--   stack in full.
--   Hold may contain authored PREVIEW slots so the menu can be designed in Studio with content in
--   it; every child of Hold is cleared at Start before the real slots are built.
--
-- WHY NOT RivetUI.Menus
--   RIVET's MenuController.OpenUI only opens menus present in its OriginalMenuPositions table, which
--   is filled ONCE in MenuController.Start behind an IsStarted guard and keyed by INSTANCE. RivetUI
--   has ResetOnSpawn = true, so every respawn destroys and re-clones those instances and the table is
--   never rebuilt - after one death no RIVET menu can be opened at all. Rather than patch framework
--   code, this menu lives in GameUI (ResetOnSpawn = false), survives respawns intact, and does its
--   own open/close. Buttonize is still used for the buttons; it needs no registration.
--
-- API:
--   MerchantController.Start()
--
-- RESPAWN
--   RivetUI has ResetOnSpawn = true, so the whole ScreenGui is destroyed and re-cloned every time the
--   player dies. Everything wired here points at the OLD instance after that, which left the menu
--   opening but completely dead - no working buttons, no slots. Setup is therefore split into
--   BindMenu, which is re-run whenever a fresh RivetUI appears, matching how RIVET's own
--   TopBarController rebinds its wallet bar.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local InventoryClient = require(RivetClient:WaitForChild("Inventory"):WaitForChild("InventoryClient"))
local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))
local MenuGate = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("MenuGate"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local MaterialPopEffect = require(script.Parent.Parent:WaitForChild("Resources"):WaitForChild("MaterialPopEffect"))
local InventoryHintController = require(script.Parent.Parent:WaitForChild("Inventory"):WaitForChild("InventoryHintController"))
local FireworkEffect = require(script.Parent.Parent:WaitForChild("Effects"):WaitForChild("FireworkEffect"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local MerchantConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MerchantConfig"))
-- RestockAt is a server stamp, so the countdown has to be measured against the server's clock rather
-- than the player's own. See ServerClock.
local ServerClock = require(Shared:WaitForChild("GAME"):WaitForChild("Time"):WaitForChild("ServerClock"))
local RarityConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("RarityConfig"))
local PlayerDataClient = require(RivetClient:WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local PurchaseController = require(RivetClient:WaitForChild("Commerce"):WaitForChild("PurchaseController"))
local MarketInfo = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("MarketInfo"))
-- Golden / Diamond fish share their base fish's image; this tints and glints them (v3.9.240).
local ItemVariantStyle = require(script.Parent.Parent:WaitForChild("Inventory"):WaitForChild("ItemVariantStyle"))

local MerchantController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local SellRemote = nil
local BuyRemote = nil
local IntentRemote = nil
local BuyCards = {} -- ItemName -> card Frame
local BuyInFlight = false
local RestockThread = nil
-- Declared UP HERE, not beside ShowTab where it used to live. OpenMenu reads it to decide whether to
-- build the buy grid, and OpenMenu is defined earlier in the file - so left further down this was a nil
-- GLOBAL at that point, which compiles cleanly and silently reads nil. That is the same fault that took
-- out both tabs in 3.4.7 and the backpack icon in 3.0.9.
local ActiveTab = "Sell"
local Menu = nil
local Slots = {} -- ItemName -> slot Frame
local Selected = {} -- ItemName -> true
local IsOpen = false
local SellInFlight = false
local RestPosition = nil -- captured once, so the slide always returns to the authored spot
local SellButtonFrame = nil
local SellAllButtonFrame = nil
local SoldSoundIndex = 0
local CheckAccumulator = 0
local CHECK_INTERVAL = 0.2

-- Settles the raw hitbox test before it is acted on. Standing on the edge of the pad used to flip the
-- menu open and shut every poll, replaying the open sound and rebuilding the slots each time - and
-- MenuExclusivity closed whatever else was on screen with every one of those opens. See MenuGate.
local Gate = MenuGate.New()

-- Set when the player closes the shop THEMSELVES, and cleared by walking away from the pad.
--
-- Without it the shop cannot be closed while you are stood on it: the poll finds the menu shut with
-- the player still there and reopens it, so CLOSE did nothing. Same flag and same reasoning as
-- WorkerMenuController and KitchenController.
local SuppressReopen = false

local function GetDisplayName(ItemName)
	local Entry = ItemCatalog.Items and ItemCatalog.Items[ItemName]
	return (Entry and Entry.DisplayName) or ItemName
end

local function GetIcon(ItemName)
	local Entry = ItemCatalog.Items and ItemCatalog.Items[ItemName]
	return Entry and Entry.Image or ""
end

local function FormatCash(Amount)
	return "$" .. ValueFormatUtils.FormatCompactNumber(math.floor(Amount))
end

-- A sale's value in whatever it pays (v3.9.227): fish pay Gems, everything else Cash. Gems show as the
-- bare number with the gem icon beside it (see ApplyGemIcon); Cash keeps its $.
local function FormatSale(ItemName, Amount)
	if MerchantConfig.GetSellCurrency(ItemName) == "Gems" then
		return ValueFormatUtils.FormatCompactNumber(math.floor(Amount))
	end
	return FormatCash(Amount)
end

local GemGradient = ColorSequence.new(Color3.fromRGB(40, 150, 255), Color3.fromRGB(150, 235, 255))

-- FISH SLOTS SHOW THE GEM ICON next to their price, tinted like the wallet's gem number.
--
-- The price label is centred and TextScaled, so the icon cannot simply be laid out beside it. Instead
-- the icon is placed just left of where the text actually drew (TextBounds), and the label is nudged
-- right by half the icon so the pair stays centred on the slot. Re-run whenever the text resizes.
local function PlaceGemIcon(Slot)
	local Price = Slot:FindFirstChild("Price")
	local Gem = Slot:FindFirstChild("GemIcon")
	if not Price or not Gem or not Gem.Visible then
		return
	end
	local IconWidth = Gem.AbsoluteSize.X
	local TextWidth = Price.TextBounds.X
	local SlotWidth = Slot.AbsoluteSize.X
	if SlotWidth <= 0 then
		return
	end
	Price.Position = UDim2.new(0.5, math.floor(IconWidth / 2), Price.Position.Y.Scale, Price.Position.Y.Offset)
	local Left = (SlotWidth / 2) + (IconWidth / 2) - (TextWidth / 2) - 2
	Gem.Position = UDim2.new(0, math.floor(Left), Price.Position.Y.Scale, Price.Position.Y.Offset)
end

local function ApplyGemIcon(Slot, ItemName)
	local Gem = Slot:FindFirstChild("GemIcon")
	local Price = Slot:FindFirstChild("Price")
	if not Gem or not Price then
		return
	end
	local IsGems = MerchantConfig.GetSellCurrency(ItemName) == "Gems"
	Gem.Visible = IsGems
	if not IsGems then
		return
	end
	local Gradient = Price:FindFirstChildOfClass("UIGradient")
	if Gradient then
		Gradient.Color = GemGradient
	end
	if not Slot:GetAttribute("GemIconBound") then
		Slot:SetAttribute("GemIconBound", true)
		Price:GetPropertyChangedSignal("TextBounds"):Connect(function()
			PlaceGemIcon(Slot)
		end)
		Slot:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			PlaceGemIcon(Slot)
		end)
	end
	PlaceGemIcon(Slot)
end

-- The sparkle burst SELL and SELL ALL have always had, made callable from anywhere.
--
-- Every button in this menu is a press worth acknowledging, and only the sell side was. The Robux
-- buttons in particular went to a Roblox purchase prompt with no local reaction at all, so a press
-- that had clearly registered still felt like nothing had happened.
--
-- Given the FRAME rather than the ActualButton inside it: Sparkles emits into whatever it is handed,
-- and the invisible full-bleed TextButton has no visual body for them to burst from.
local function SparkleButton(Frame)
	-- Parent checked too: a refresh can destroy the card between the click and this call, and emitting
	-- into an orphan is wasted work.
	if typeof(Frame) ~= "Instance" or not Frame:IsA("GuiObject") or not Frame.Parent then
		return
	end

	local Count = tonumber(MerchantConfig.SellSparkleCount) or 0
	if Count <= 0 then
		return
	end

	-- pcall'd because this is pure decoration: a sparkle that fails must never take a purchase with it.
	pcall(MenuController.Sparkles, Frame, Count)
end

-- Cycles through MerchantConfig.SoldSoundNames one per sale, so back-to-back sales alternate instead
-- of replaying the same clip.
local function PlaySoldSound()
	local Names = MerchantConfig.SoldSoundNames
	if typeof(Names) ~= "table" or #Names == 0 then
		return
	end

	SoldSoundIndex = (SoldSoundIndex % #Names) + 1
	local SoundName = Names[SoldSoundIndex]
	if typeof(SoundName) ~= "string" or SoundName == "" then
		return
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(SoundName, true)
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Template or not Template:IsA("Sound") or not Root then
		return
	end

	local Sound = Template:Clone()
	Sound.Parent = Root
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
	Sound:Play()
end

-- ---------------------------------------------------------------------------------------------
-- Menu resolution
-- ---------------------------------------------------------------------------------------------

-- Resolves the station the player is standing on, so the payout bursts from the merchant itself
-- rather than from the player's feet. Falls back to the character when the station cannot be found,
-- which keeps the sale feeling acknowledged instead of silently dropping the effect.
local function GetStationPosition()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)

	if Plot then
		for _, Descendant in ipairs(Plot:GetDescendants()) do
			if Descendant.Name == MerchantConfig.StationPartName then
				local Hitbox = Descendant:FindFirstChild(MerchantConfig.StationHitboxName)
				if Hitbox and Hitbox:IsA("BasePart") then
					return Hitbox.Position
				end
			end
		end
	end

	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	return Root and Root.Position or nil
end

-- Launched from the merchant pad when a sale actually returns value, so an empty SELL stays quiet.
-- Uses the same shared effect as plot expansion but with the merchant's own, smaller timings - this
-- can fire repeatedly as the player sells, where a plot is bought once.
local function PlaySellFirework()
	local Config = MerchantConfig
	if not Config.FireworkVfxName or Config.FireworkVfxName == "" then
		return
	end

	local Origin = GetStationPosition()
	if not Origin then
		return
	end

	FireworkEffect.Play(Origin, {
		AssetFolder = Config.FireworkVfxFolderName,
		AssetName = Config.FireworkVfxName,
		StartHeight = Config.FireworkStartHeight,
		LaunchStuds = Config.FireworkLaunchStuds,
		LaunchSeconds = Config.FireworkLaunchSeconds,
		BurstSeconds = Config.FireworkBurstSeconds,
		FlySeconds = Config.FireworkFlySeconds,
		Count = Config.FireworkCount,
		SpreadStuds = Config.FireworkSpreadStuds,
		StaggerSeconds = Config.FireworkStaggerSeconds,
		HeightVariance = Config.FireworkHeightVariance,
	})
end

local function PlaySellPop(Result)
	local Config = MerchantConfig.SellPop
	if not Config or Config.Enabled == false then
		return
	end

	local Origin = GetStationPosition()
	if not Origin then
		return
	end
	local At = Origin + Vector3.new(0, Config.HeightOffset or 3, 0)

	-- WHAT FLIES MATCHES WHAT WAS PAID (v3.9.230): money icons for Cash, gem icons for Gems (fish),
	-- and both for a mixed sale. A sale with no breakdown (older caller) shows money as before.
	local Cash = type(Result) == "table" and (tonumber(Result.TotalValue) or 0) or 1
	local Gems = type(Result) == "table" and (tonumber(Result.TotalGems) or 0) or 0
	if Cash > 0 then
		MaterialPopEffect.PlayImage(At, Config.Image, Config.Count)
	end
	if Gems > 0 then
		MaterialPopEffect.PlayImage(At, Config.GemImage or "rbxassetid://111201659987970", Config.Count)
	end
end

local function ResolveMenu()
	if Menu and Menu.Parent then
		return Menu
	end

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 15)
	Menu = GameUI and GameUI:FindFirstChild(MerchantConfig.MenuName)
	return Menu
end

-- ---------------------------------------------------------------------------------------------
-- Slots
-- ---------------------------------------------------------------------------------------------

local function SetSelected(ItemName, Value)
	Selected[ItemName] = Value or nil

	local Slot = Slots[ItemName]
	if Slot then
		local Check = Slot:FindFirstChild("Check")
		if Check then
			Check.Visible = Value == true
		end
		Slot.BackgroundTransparency = Value and 0.05 or 0.25
	end
end

local function BuildSlot(ItemName, Template, Hold, Order)
	local Slot = Template:Clone()
	Slot.Name = ItemName
	Slot.LayoutOrder = Order
	Slot.Visible = true
	Slot.Parent = Hold

	-- Registered IMMEDIATELY, before anything that can yield. MenuController.Buttonize below may
	-- yield, and RefreshSlots is driven by BOTH the menu opening and the inventory-update signal, so
	-- registering at the end of this function let a second refresh slip in mid-build, see no slot for
	-- the item, and create a duplicate. That is why a second plank stack appeared once planks existed.
	Slots[ItemName] = Slot

	local Icon = Slot:FindFirstChild("Icon")
	if Icon then
		Icon.Image = GetIcon(ItemName)
		ItemVariantStyle.Apply(Icon, ItemName)
	end

	-- THE SAME HOVER PANEL the buy cards and the inventory use: name, class and description. The sell
	-- grid is where a player decides what an item is worth to them, so it is where the description
	-- matters most - and it was the one grid without it.
	InventoryHintController.Bind(Slot, ItemName)

	local Check = Slot:FindFirstChild("Check")
	if Check then
		Check.Image = MerchantConfig.CheckIcon or Check.Image
		Check.Visible = false
	end

	local Button = Slot:FindFirstChild("ActualButton")
	if Button then
		MenuController.Buttonize(Button, Slot)
		Button.Activated:Connect(function()
			SetSelected(ItemName, not Selected[ItemName])
		end)
	end

	return Slot
end
-- Rebuilds the grid from the replicated inventory. One slot per sellable material the player
-- actually holds, so an empty inventory shows nothing rather than a wall of zeroes.
local function RefreshSlots()
	if not Menu then
		return
	end

	local Inner = Menu.Inner
	local Template = Inner:FindFirstChild("SlotTemplate")
	-- Scoped to SellSection, then recursive within it.
	--
	-- The sell grid moved into SellSection when the tabs were added, so a shallow lookup returned nil
	-- and the whole sell side silently stopped working. A plain recursive search would have found it,
	-- but BuySection has a ScrollingFrame too - so which one it got would depend on child order.
	--
	-- Falls back to Inner if SellSection is missing, so this cannot be worse than before.
	local Scroll = (Inner:FindFirstChild("SellSection") or Inner):FindFirstChild("ScrollingFrame", true)
	local Hold = Scroll and Scroll:FindFirstChild("Hold")
	if not Template or not Hold then
		return
	end

	local Order = 0

	for ItemName, Price in pairs(MerchantConfig.SellPrices) do
		local Held = math.floor(InventoryClient.GetAmount(ItemName) or 0)
		local Slot = Slots[ItemName]

		if Held > 0 then
			Order += 1

			if not Slot or not Slot.Parent then
				Slot = BuildSlot(ItemName, Template, Hold, Order)
			end

			Slot.LayoutOrder = Order
			Slot.Visible = true

			local Count = Slot:FindFirstChild("Count")
			if Count then
				Count.Text = ValueFormatUtils.FormatCompactNumber(Held)
			end

			local PriceLabel = Slot:FindFirstChild("Price")
			if PriceLabel then
				PriceLabel.Text = FormatSale(ItemName, Held * Price)
			end
			ApplyGemIcon(Slot, ItemName)
		elseif Slot then
			-- Sold out: drop the slot and its selection so SELL cannot target an empty stack.
			Slots[ItemName] = nil
			Selected[ItemName] = nil
			Slot:Destroy()
		end
	end

	-- Belt and braces: anything left in Hold that is not the slot currently tracked for its item is a
	-- stray - an older duplicate, or a slot whose item is no longer sellable. Removing it here means
	-- the grid self-heals rather than showing two stacks of the same material.
	for _, Child in ipairs(Hold:GetChildren()) do
		if not Child:IsA("UIComponent") and Slots[Child.Name] ~= Child then
			Child:Destroy()
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Buy tab
-- ---------------------------------------------------------------------------------------------
--
-- Every lookup below is scoped to BuySection and NEVER a bare recursive search from Inner. SellSection
-- and BuySection each contain a ScrollingFrame, so an unscoped search returns whichever child order
-- happens to yield - which is exactly what broke both tabs in 3.4.7 and the sell grid in 3.4.8.

local function ResolveBuySection()
	local Inner = Menu and Menu:FindFirstChild("Inner")
	return Inner and Inner:FindFirstChild("BuySection")
end

local function ResolveBuyHold()
	local Section = ResolveBuySection()
	local Scroll = Section and Section:FindFirstChild("ScrollingFrame")
	return Scroll and Scroll:FindFirstChild("Hold")
end

-- Reads the player's own shelves - which is only ever what is LEFT of each item. WHICH items are
-- carried and the AMOUNT they refill to are both global (MerchantConfig.GetStockedItems, .BuyStock);
-- this is what is LEFT of it for this player.
local function GetStockState()
	local State = PlayerDataClient.Get("MerchantStock")
	if typeof(State) ~= "table" then
		return { Remaining = {}, RestockAt = 0 }
	end
	if typeof(State.Remaining) ~= "table" then
		State.Remaining = {}
	end
	return State
end

-- Hold is authored with Sample1..6 so the tab can be laid out in Studio with content on screen. They
-- are design-time only. CardTemplate and the GridSizer LocalScript must survive - the first is what
-- every real card is cloned from, the second sizes the grid.
local function ClearAuthoredBuyCards()
	local Hold = ResolveBuyHold()
	if not Hold then
		return
	end

	for _, Child in ipairs(Hold:GetChildren()) do
		if not Child:IsA("UIComponent") and Child.Name ~= "CardTemplate" and not Child:IsA("LocalScript") then
			Child:Destroy()
		end
	end
	table.clear(BuyCards)
end

-- Colours come from RarityConfig, which was authored by reading these very cards - so this restores
-- what was designed rather than approximating it. Nothing here hardcodes a colour.
local function ApplyRarity(Card, RarityName)
	local Tier = RarityConfig.Tiers[RarityName] or RarityConfig.Tiers[RarityConfig.Default]
	if not Tier then
		return
	end

	local Background = Card:FindFirstChild("BackgroundGradient")
	local Gradient = Background and Background:FindFirstChildOfClass("UIGradient")
	if Gradient then
		Gradient.Color = Tier.CardGradient
		if Tier.CardGradientRotation then
			Gradient.Rotation = Tier.CardGradientRotation
		end
	end

	local Stroke = Card:FindFirstChildOfClass("UIStroke")
	if Stroke and Tier.CardStroke then
		Stroke.Color = Tier.CardStroke
	end

	local Rarity = Card:FindFirstChild("Rarity")
	if Rarity then
		Rarity.Text = string.upper(RarityName or "")
		local TextGradient = Rarity:FindFirstChildOfClass("UIGradient")
		if TextGradient and Tier.TextGradient then
			TextGradient.Color = Tier.TextGradient
		end
		local TextStroke = Rarity:FindFirstChildOfClass("UIStroke")
		if TextStroke and Tier.TextStroke then
			TextStroke.Color = Tier.TextStroke
		end
	end
end

-- Roblox's price for a product as a BARE NUMBER, or nil when there is no product to price.
--
-- THE NUMBER ONLY, NO SYMBOL. Every one of these buttons is authored with its own Robux Icon
-- ImageLabel sitting beside the Price label, but PurchaseController.FormatProductCost returns
-- " <robux glyph> 64" - so writing that straight to the label drew the coin TWICE, the authored one
-- and a glyph. FormatProductCost is RIVET and used elsewhere, so the price is read off
-- PurchaseController.ProductCosts here and formatted locally rather than stripping the glyph back off
-- a string, which would break the moment the symbol or its padding changed.
--
-- FormatProductCost is still CALLED though, and not just for its answer: it runs PurchaseController
-- .Start and WaitForPrices, which is what fills ProductCosts. Reading that table without it races an
-- unloaded price and quietly shows nothing.
--
-- STILL LOAD-BEARING even though the buy tiers are now registered: neither restock product has an id,
-- so those buttons still have no price to fetch. FormatProductCost answers the literal string "Error"
-- for an unregistered id, and writing that onto a button put the word "Error" where a price belongs.
-- Checking the registry first tells "not configured" apart from a real price, and lets the authored
-- placeholder stand until the ids exist.
local function ResolveProductCost(ProductName)
	if not (ProductName and MarketInfo.Products and MarketInfo.Products[ProductName]) then
		return nil
	end

	local Ok, Formatted = pcall(PurchaseController.FormatProductCost, ProductName)
	if not Ok or Formatted == nil or Formatted == "Error" or Formatted == "" then
		return nil
	end

	local Cost = tonumber(PurchaseController.ProductCosts[ProductName])
	if not Cost or Cost <= 0 then
		return nil
	end

	return ValueFormatUtils.FormatCompactNumber(Cost)
end

-- One path for every Robux button in the menu - buy, restock one, restock all.
--
-- They all prompt the SAME five tier products, so the product name alone cannot say which button was
-- pressed. The latch is what carries that, and it must go FIRST: the receipt can only be answered by
-- an intent the server already holds, and a prompt cannot be completed before it has been shown, so
-- firing after would be a race against the player's own click.
--
-- Sparkled on the PRESS, not on a completed purchase. The Roblox prompt is a separate window the
-- player may well cancel, and the receipt comes back through ProductRewardHandler on the server - so
-- there is nothing here to wait for. This is acknowledging the click, which is all a button owes.
local function PromptMerchantPurchase(Action, ItemName, SourceButton)
	SparkleButton(SourceButton)

	if IntentRemote then
		IntentRemote:FireServer(Action, ItemName)
	end

	PurchaseController.PromptProduct(MerchantConfig.GetActionProduct(Action, ItemName))
end

local RequestBuy -- forward declared: BuildBuyCard wires it before it is defined below

local function BuildBuyCard(ItemName, Entry, Template, Hold, Order)
	local Card = Template:Clone()
	Card.Name = ItemName
	Card.LayoutOrder = Order
	Card.Visible = true

	local CatalogEntry = ItemCatalog.Items and ItemCatalog.Items[ItemName]
	local RarityName = (CatalogEntry and CatalogEntry.Rarity) or RarityConfig.Default

	local NameLabel = Card:FindFirstChild("ItemName")
	if NameLabel then
		NameLabel.Text = GetDisplayName(ItemName)
	end

	local Icon = Card:FindFirstChild("Icon")
	if Icon then
		Icon.Image = GetIcon(ItemName)
	end

	local PriceTag = Card:FindFirstChild("PriceTag")
	local PriceLabel = PriceTag and PriceTag:FindFirstChild("Price")
	if PriceLabel then
		-- Initial value only. RefreshBuyCards rewrites this every pass, because cards are REUSED and a
		-- card built at full price would otherwise keep quoting it once a Discount Tag starts.
		--
		-- ItemName passed so the label matches what the server will charge: the Discount Tag is excluded
		-- from its own discount, and a card that quoted the cut price would be lying.
		PriceLabel.Text = ValueFormatUtils.FormatCompactNumber(
			MerchantConfig.GetDiscountedPrice(Entry.Price, LocalPlayer:GetAttribute("MerchantDiscount"), LocalPlayer, ItemName)
		)
	end

	ApplyRarity(Card, RarityName)

	-- Hover description, the same panel the inventory uses.
	--
	-- Bound to the ITEM parts - the icon and the name - rather than the whole card, so the panel does
	-- not follow the cursor onto the Buy and Robux buttons, which say what they do already.
	--
	-- Only for items that HAVE a catalog entry: the hint reads its title, class and description from
	-- there, and a merchant-only entry would show an empty panel.
	if CatalogEntry then
		if Icon then
			InventoryHintController.Bind(Icon, ItemName)
		end
		if NameLabel then
			InventoryHintController.Bind(NameLabel, ItemName)
		end
	end

	local BuyButton = Card:FindFirstChild("BuyButton")
	local BuyActual = BuyButton and BuyButton:FindFirstChild("ActualButton")
	if BuyActual then
		MenuController.Buttonize(BuyActual, BuyButton)
		BuyActual.Activated:Connect(function()
			RequestBuy(ItemName, BuyButton)
		end)
	end

	-- Robux paths. Prices are asked of Roblox rather than trusting the authored placeholders, so what
	-- the player reads is what they will actually be charged.
	local RobuxButton = Card:FindFirstChild("RobuxButton")
	local RobuxActual = RobuxButton and RobuxButton:FindFirstChild("ActualButton")
	if RobuxActual then
		-- A TIER, not a product of this item's own. Five dev products cover every item and every action,
		-- chosen by the item's rarity - so the product name below is shared with every other item of
		-- that rarity AND with that item's restock button. The latch is what tells them apart.
		local ProductName = MerchantConfig.GetActionProduct("Buy", ItemName)
		MenuController.Buttonize(RobuxActual, RobuxButton)
		RobuxActual.Activated:Connect(function()
			PromptMerchantPurchase("Buy", ItemName, RobuxButton)
		end)
		local RobuxPrice = RobuxButton:FindFirstChild("Price")
		if RobuxPrice then
			local Cost = ResolveProductCost(ProductName)
			if Cost then
				RobuxPrice.Text = tostring(Cost)
			end
		end
	end

	local SoldOut = Card:FindFirstChild("SoldOut")
	local SoldRobux = SoldOut and SoldOut:FindFirstChild("RobuxButton")
	local SoldActual = SoldRobux and SoldRobux:FindFirstChild("ActualButton")
	if SoldActual then
		-- The SAME product this item's BUY button prompts, since both price off its rarity. Restocking
		-- is the better deal at that price - a whole shelf rather than one item - which is the point:
		-- once something has sold out, refilling it should beat buying a single unit.
		local ProductName = MerchantConfig.GetActionProduct("Restock", ItemName)
		MenuController.Buttonize(SoldActual, SoldRobux)
		SoldActual.Activated:Connect(function()
			PromptMerchantPurchase("Restock", ItemName, SoldRobux)
		end)
		local SoldPrice = SoldRobux:FindFirstChild("Price")
		if SoldPrice then
			local Cost = ResolveProductCost(ProductName)
			if Cost then
				SoldPrice.Text = tostring(Cost)
			end
		end
	end

	Card.Parent = Hold
	BuyCards[ItemName] = Card
	return Card
end

local function RefreshBuyCards()
	local Hold = ResolveBuyHold()
	local Template = Hold and Hold:FindFirstChild("CardTemplate")
	if not Hold or not Template then
		return
	end

	local State = GetStockState()

	-- Ordered by rarity rank, then name, so the grid does not reshuffle between refreshes. pairs() has
	-- no order, and a grid that reorders itself as you buy is worse than one that is merely wrong.
	local Names = {}
	for ItemName in pairs(MerchantConfig.BuyStock) do
		table.insert(Names, ItemName)
	end
	table.sort(Names, function(Left, Right)
		local LeftEntry = ItemCatalog.Items and ItemCatalog.Items[Left]
		local RightEntry = ItemCatalog.Items and ItemCatalog.Items[Right]
		local LeftTier = RarityConfig.Tiers[(LeftEntry and LeftEntry.Rarity) or RarityConfig.Default]
		local RightTier = RarityConfig.Tiers[(RightEntry and RightEntry.Rarity) or RarityConfig.Default]
		local LeftRank = (LeftTier and LeftTier.Rank) or 0
		local RightRank = (RightTier and RightTier.Rank) or 0
		if LeftRank ~= RightRank then
			return LeftRank > RightRank
		end
		return Left < Right
	end)

	for Order, ItemName in ipairs(Names) do
		local Entry = MerchantConfig.BuyStock[ItemName]
		local Card = BuyCards[ItemName]
		if not Card or not Card.Parent then
			Card = BuildBuyCard(ItemName, Entry, Template, Hold, Order)
		end
		Card.LayoutOrder = Order

		-- Rewritten every pass, not just on build. The same attribute the SERVER charges from, so the
		-- quoted price and the charged price cannot disagree, and it reverts on its own when the
		-- Discount Tag lapses.
		local PriceTag = Card:FindFirstChild("PriceTag")
		local PriceLabel = PriceTag and PriceTag:FindFirstChild("Price")
		if PriceLabel then
			PriceLabel.Text = ValueFormatUtils.FormatCompactNumber(
				MerchantConfig.GetDiscountedPrice(Entry.Price, LocalPlayer:GetAttribute("MerchantDiscount"), LocalPlayer, ItemName)
			)
		end

		local Remaining = math.max(0, math.floor(tonumber(State.Remaining[ItemName]) or 0))

		local Stock = Card:FindFirstChild("Stock")
		if Stock then
			Stock.Text = tostring(Remaining) .. "x"
		end

		-- SOLD! covers the card and the BUY button goes with it, so the only thing left to press is the
		-- Robux restock. The server refuses an empty buy anyway; this stops it being offered.
		local SoldOut = Card:FindFirstChild("SoldOut")
		if SoldOut then
			SoldOut.Visible = Remaining <= 0
		end
		local BuyButton = Card:FindFirstChild("BuyButton")
		if BuyButton then
			BuyButton.Visible = Remaining > 0
		end
	end
end

-- Counts down to RestockAt, which is an absolute server timestamp - so this needs no duration synced
-- from the server and stays correct across a rejoin. Runs only while the Buy tab is actually on screen.
local function StopRestockTimer()
	if RestockThread then
		task.cancel(RestockThread)
		RestockThread = nil
	end
end

local function StartRestockTimer()
	StopRestockTimer()

	local Section = ResolveBuySection()
	local Bar = Section and Section:FindFirstChild("RestockBar")
	local TimeLabel = Bar and Bar:FindFirstChild("Time")
	if not TimeLabel then
		return
	end

	RestockThread = task.spawn(function()
		while true do
			local State = GetStockState()
			local Left = math.max(0, (tonumber(State.RestockAt) or 0) - ServerClock.Now())
			TimeLabel.Text = string.format("%d:%02d", math.floor(Left / 60), Left % 60)

			-- The server refills lazily on read, so when the clock runs out the grid needs a nudge to
			-- ask again rather than sitting on an empty shelf until the menu is reopened.
			if Left <= 0 then
				RefreshBuyCards()
			end

			task.wait(1)
		end
	end)
end

function RequestBuy(ItemName, SourceButton)
	if BuyInFlight or not BuyRemote then
		return
	end
	BuyInFlight = true

	local Ok, Result = pcall(function()
		return BuyRemote:InvokeServer(ItemName)
	end)

	BuyInFlight = false

	if not Ok or not Result then
		return
	end

	-- The sell side's celebration, minus the cash pop.
	--
	-- The fireworks are a "something good happened" flourish and fit either way. The POP is a cash
	-- icon flying out of the stall, which is right for being PAID and backwards for paying - so it
	-- is deliberately left out rather than reused wholesale.
	PlaySoldSound()
	PlaySellFirework()
	SparkleButton(SourceButton)
	RefreshBuyCards()
end

-- RESTOCK ALL, the one button on the bar rather than on a card, so it is wired once per bind instead of
-- per card.
local function WireRestockBar()
	local Section = ResolveBuySection()
	local Bar = Section and Section:FindFirstChild("RestockBar")
	local Button = Bar and Bar:FindFirstChild("RestockButton")
	local Actual = Button and Button:FindFirstChild("ActualButton")
	if not Actual then
		return
	end

	MenuController.Buttonize(Actual, Button)
	Actual.Activated:Connect(function()
		PromptMerchantPurchase("RestockAll", nil, Button)
	end)

	-- THE TOP TIER, because this one has no item to price off. It refills every shelf at once, so it
	-- has to sit above any single-item restock or nobody would press one of those again.
	--
	-- Asked of Roblox rather than trusting the authored "29", so the number on the button is the number
	-- the player is charged. Left as authored if the product is not registered yet.
	local Price = Button:FindFirstChild("Price")
	if Price then
		local Cost = ResolveProductCost(MerchantConfig.GetActionProduct("RestockAll", nil))
		if Cost then
			Price.Text = tostring(Cost)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Open / close
-- ---------------------------------------------------------------------------------------------

-- Hold is authored with preview slots so the menu can be laid out in Studio with content visible.
-- Those are design-time only: clear everything before the first real refresh, or they would sit
-- alongside the runtime slots as duplicates that no code owns.
local function ClearAuthoredSlots()
	local Inner = Menu and Menu:FindFirstChild("Inner")
	local Scroll = Inner and (Inner:FindFirstChild("SellSection") or Inner):FindFirstChild("ScrollingFrame", true)
	local Hold = Scroll and Scroll:FindFirstChild("Hold")
	if not Hold then
		return
	end

	for _, Child in ipairs(Hold:GetChildren()) do
		if not Child:IsA("UIComponent") then
			Child:Destroy()
		end
	end

	table.clear(Slots)
	table.clear(Selected)
end

-- UIGridLayout takes its CellSize from the container, so a scale-only cell height would drift out of
-- square whenever the panel is resized - and a zero height makes every slot render 0px tall and
-- vanish, which is exactly what hid the plank slot. Driving the height in PIXELS from the container's
-- measured width keeps cells square at any panel size.
local function KeepCellsSquare()
	local Inner = Menu and Menu:FindFirstChild("Inner")
	local Scroll = Inner and (Inner:FindFirstChild("SellSection") or Inner):FindFirstChild("ScrollingFrame", true)
	local Hold = Scroll and Scroll:FindFirstChild("Hold")
	local Grid = Hold and Hold:FindFirstChildOfClass("UIGridLayout")
	if not Grid then
		return
	end

	local function Apply()
		local WidthScale = Grid.CellSize.X.Scale
		local Pixels = math.floor(WidthScale * Hold.AbsoluteSize.X)
		if WidthScale > 0 and Pixels > 0 then
			Grid.CellSize = UDim2.new(WidthScale, 0, 0, Pixels)
		end
	end

	Apply()
	Hold:GetPropertyChangedSignal("AbsoluteSize"):Connect(Apply)
end

local function OpenMenu()
	if IsOpen or not ResolveMenu() or not RestPosition then
		return
	end

	IsOpen = true

	Notify.MenuOpen()
	RefreshSlots()
	if ActiveTab == "Buy" then
		RefreshBuyCards()
		StartRestockTimer()
	end

	-- Own slide rather than MenuController.OpenUI, which cannot open a menu it has not registered.
	-- Starts below the resting spot and eases up into it.
	Menu.Position = RestPosition + UDim2.fromScale(0, 0.35)
	Menu.Visible = true
	TweenService:Create(
		Menu,
		TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Position = RestPosition }
	):Play()
end

local function CloseMenu()
	if not IsOpen then
		return
	end

	Notify.MenuClose()
	IsOpen = false
	StopRestockTimer()
	for ItemName in pairs(Selected) do
		SetSelected(ItemName, false)
	end

	if not Menu or not Menu.Parent or not RestPosition then
		return
	end

	local Target = RestPosition + UDim2.fromScale(0, 0.35)
	TweenService:Create(
		Menu,
		TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ Position = Target }
	):Play()

	-- Hidden only after the slide finishes, and only if it was not reopened in the meantime.
	task.delay(0.18, function()
		if not IsOpen and Menu and Menu.Parent then
			Menu.Visible = false
			Menu.Position = RestPosition
		end
	end)
end

local function IsInsideHitbox(Hitbox, Position)
	local Local = Hitbox.CFrame:PointToObjectSpace(Position)
	local Half = Hitbox.Size / 2
	return math.abs(Local.X) <= Half.X and math.abs(Local.Y) <= Half.Y and math.abs(Local.Z) <= Half.Z
end

-- THE STATION HITBOXES ARE FOUND ONCE, NOT FIVE TIMES A SECOND (v3.9.265) [Marc: "why are the worker
-- and golden farmer movements so choppy especially in client"].
--
-- IsAtMerchant walked the player's WHOLE island looking for stations on every poll - 11,441
-- descendants on an expanded island, ~4-6ms on a desktop, every CHECK_INTERVAL (0.2s), all session.
-- On a phone that is a stall five times a second, and steady motion - walking workers, the gold
-- farmer - shows it first.
--
-- Now the list is kept and only rebuilt when it can have changed: a part named like a station or its
-- hitbox arriving under the plot (a tile bought), a cached hitbox leaving it, or the plot itself being
-- replaced (a data reset rebuilds it).
local StationPlot = nil
local StationHitboxes = {}
local StationDirty = true
local StationAddedConnection = nil

local function GetStationHitboxes(Plot)
	if Plot ~= StationPlot then
		if StationAddedConnection then
			StationAddedConnection:Disconnect()
		end
		StationPlot = Plot
		StationDirty = true
		StationAddedConnection = Plot.DescendantAdded:Connect(function(Descendant)
			if Descendant.Name == MerchantConfig.StationPartName or Descendant.Name == MerchantConfig.StationHitboxName then
				StationDirty = true
			end
		end)
	end

	if not StationDirty then
		for _, Hitbox in ipairs(StationHitboxes) do
			if not Hitbox:IsDescendantOf(Plot) then
				StationDirty = true
				break
			end
		end
	end

	if StationDirty then
		StationDirty = false
		table.clear(StationHitboxes)
		for _, Descendant in ipairs(Plot:GetDescendants()) do
			if Descendant.Name == MerchantConfig.StationPartName then
				local Hitbox = Descendant:FindFirstChild(MerchantConfig.StationHitboxName)
				if Hitbox and Hitbox:IsA("BasePart") then
					table.insert(StationHitboxes, Hitbox)
				end
			end
		end
	end

	return StationHitboxes
end

-- Polled rather than Touched: Touched fires unreliably for a character standing still on a pad, and
-- the menu must also CLOSE when the player walks off, which Touched alone does not give reliably.
local function IsAtMerchant()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return false
	end

	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	if not Plot then
		return false
	end

	for _, Hitbox in ipairs(GetStationHitboxes(Plot)) do
		if IsInsideHitbox(Hitbox, Root.Position) then
			return true
		end
	end

	return false
end

-- ---------------------------------------------------------------------------------------------
-- Selling
-- ---------------------------------------------------------------------------------------------

-- SourceButton is the button the player actually pressed, so the sparkle burst lands where their
-- attention already is rather than always on SELL.
local function RequestSell(ItemNames, SourceButton)
	if SellInFlight or not SellRemote then
		return
	end
	SellInFlight = true

	task.spawn(function()
		local Ok, Result = pcall(function()
			return SellRemote:InvokeServer(ItemNames)
		end)

		SellInFlight = false

		-- Only celebrate a sale that actually returned value, so pressing SELL with nothing selected
		-- (or SELL ALL with an empty inventory) stays silent and still.
		if Ok and Result and ((tonumber(Result.TotalValue) or 0) + (tonumber(Result.TotalGems) or 0)) > 0 then
			PlaySoldSound()
			PlaySellPop(Result)
			PlaySellFirework()
			SparkleButton(SourceButton)
		end

		for ItemName in pairs(Selected) do
			Selected[ItemName] = nil
		end
		RefreshSlots()
	end)
end

local function SellSelected()
	local Names = {}
	for ItemName in pairs(Selected) do
		table.insert(Names, ItemName)
	end

	if #Names == 0 then
		return
	end

	RequestSell(Names, SellButtonFrame)
end

local function WireFooter()
	-- Recursive, for the same reason as the grid: Footer moved into SellSection.
	local Footer = Menu and (Menu.Inner:FindFirstChild("SellSection") or Menu.Inner):FindFirstChild("Footer", true)
	if not Footer then
		return
	end

	local Sell = Footer:FindFirstChild("SellButton")
	local SellAll = Footer:FindFirstChild("SellAllButton")

	SellButtonFrame = Sell
	SellAllButtonFrame = SellAll

	if Sell and Sell:FindFirstChild("ActualButton") then
		MenuController.Buttonize(Sell.ActualButton, Sell)
		Sell.ActualButton.Activated:Connect(SellSelected)
	end

	if SellAll and SellAll:FindFirstChild("ActualButton") then
		MenuController.Buttonize(SellAll.ActualButton, SellAll)
		-- nil request = sell every sellable material, decided server-side
		SellAll.ActualButton.Activated:Connect(function()
			RequestSell(nil, SellAllButtonFrame)
		end)
	end
end

-- Which section is showing.
-- Sell is the landing section: a player walks up to the merchant with things to sell far more
-- often than with cash to spend, so opening on Buy made the common case an extra tap.

-- Applies a tab's SELECTED or ACTIVE look.
--
-- Both looks are stored ON THE TAB as a disabled UIGradient plus attributes, captured from what
-- was authored - so re-colouring a tab in Studio still works and nothing here hardcodes a colour.
local function PaintTab(Tab, IsSelected)
	if not Tab then
		return
	end

	local Key = IsSelected and "Selected" or "Active"
	local Stored = Tab:FindFirstChild(Key .. "Gradient")
	local Live = Tab:FindFirstChildOfClass("UIGradient")

	if Stored and Live then
		Live.Color = Stored.Color
		Live.Rotation = Stored.Rotation
	end

	local Stroke = Tab:FindFirstChildOfClass("UIStroke")
	if Stroke then
		local Colour = Tab:GetAttribute(Key .. "Stroke")
		if Colour then
			Stroke.Color = Colour
		end
		local Alpha = Tab:GetAttribute(Key .. "StrokeTransparency")
		if Alpha then
			Stroke.Transparency = Alpha
		end
	end

	local Background = Tab:GetAttribute(Key .. "BackgroundTransparency")
	if Background then
		Tab.BackgroundTransparency = Background
	end
end

-- Shows one section and hides the other.
--
-- Safe to call with the tab already active: it repaints and returns rather than toggling, so a
-- second click on BUY does not flip you to SELL.
local function ShowTab(Name)
	if not Menu then
		return
	end

	local Inner = Menu:FindFirstChild("Inner")
	if not Inner then
		return
	end

	ActiveTab = Name

	local Buy = Inner:FindFirstChild("BuySection")
	local Sell = Inner:FindFirstChild("SellSection")
	if Buy then
		Buy.Visible = Name == "Buy"
	end
	if Sell then
		Sell.Visible = Name == "Sell"
	end

	local Tabs = Inner:FindFirstChild("Tabs")
	if Tabs then
		PaintTab(Tabs:FindFirstChild("BuyTab"), Name == "Buy")
		PaintTab(Tabs:FindFirstChild("SellTab"), Name == "Sell")
	end

	-- The buy grid is only built and ticked while it is actually on screen. The countdown in particular
	-- must not keep running behind the sell tab or a closed menu.
	if Name == "Buy" then
		RefreshBuyCards()
		StartRestockTimer()
	else
		StopRestockTimer()
	end
end

local function WireClose()
	local Close = Menu and Menu:FindFirstChild("Close")
	if Close then
		-- The tabs, wired like every other button here: Buttonize for the hover growth, sparkles on
	-- press, and the click.
	--
	-- Inner is resolved from Menu HERE rather than read from an outer scope. It was picking up a nil
	-- global after this block moved, so Tabs was always nil and NEITHER tab was ever bound - the
	-- menu only looked right because BuySection was left visible in Studio.
	local InnerFrame = Menu and Menu:FindFirstChild("Inner")
	local Tabs = InnerFrame and InnerFrame:FindFirstChild("Tabs")
	if Tabs then
		for _, Pair in ipairs({ { "BuyTab", "Buy" }, { "SellTab", "Sell" } }) do
			local Tab = Tabs:FindFirstChild(Pair[1])
			local Button = Tab and Tab:FindFirstChild("ActualButton")
			if Button then
				MenuController.Buttonize(Button, Tab)

				Button.Activated:Connect(function()
					-- Nothing happens if it is already the open section - no sound, no sparkles, no
					-- repaint. Rewarding a click that changed nothing makes the UI feel unresponsive
					-- rather than responsive.
					if ActiveTab == Pair[2] then
						return
					end

					ShowTab(Pair[2])

					-- The normal button CLICK, not the menu-open sound. A tab switch is navigation
					-- inside a panel that is already open, so announcing it like a new menu made the
					-- merchant sound as though it reopened every time.
					--
					-- Buttonize handles the HOVER sound but not the click, so this is ours to play.
					local Sfx = SoundService:FindFirstChild("SFX")
					local Template = Sfx and Sfx:FindFirstChild("Click", true)
					if Template and Template:IsA("Sound") then
						local Sound = Template:Clone()
						Sound.Parent = Tab
						Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
						Sound:Play()
					end

					pcall(function()
						MenuController.Sparkles(Tab, 10)
					end)
				end)
			end
		end
	end

	-- Sell is the landing section. This also paints both tabs correctly on first open rather than
	-- trusting whatever was left in Studio.
	ShowTab("Sell")

	MenuController.Buttonize(Close, Close)
		Close.Activated:Connect(function()
			SuppressReopen = true
			CloseMenu()
		end)
	end
end

-- Everything that touches the RivetUI instance lives here so it can be re-run from scratch when the
-- GUI is replaced on respawn. Safe to call repeatedly: it always resolves the CURRENT menu and drops
-- any state left over from the previous one.
local function BindMenu()
	Menu = nil
	table.clear(Slots)
	table.clear(Selected)
	table.clear(BuyCards)
	StopRestockTimer()
	IsOpen = false
	SellButtonFrame = nil
	SellAllButtonFrame = nil

	if not ResolveMenu() then
		return
	end

	-- Captured before anything moves the menu, so the slide always returns to the authored spot even
	-- if a rebind lands while it is mid-animation.
	if not RestPosition then
		RestPosition = Menu.Position
	end

	Menu.Visible = false
	Menu.Position = RestPosition
	ClearAuthoredSlots()
	ClearAuthoredBuyCards()
	KeepCellsSquare()
	WireFooter()
	WireClose()
	WireRestockBar()
end

function MerchantController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local MerchantRemotes = Communication:WaitForChild("GAME"):WaitForChild("Merchant")
		SellRemote = MerchantRemotes:WaitForChild("Sell")
		BuyRemote = MerchantRemotes:WaitForChild("Buy")
		IntentRemote = MerchantRemotes:WaitForChild("SetPurchaseIntent")

		PlayerDataClient.Start()

		InventoryClient.Start()

		BindMenu()

		-- GameUI does not reset on spawn, so this is only a safety net for the GUI being replaced by
		-- some other means.
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		PlayerGui.ChildAdded:Connect(function(Child)
			if Child.Name == "GameUI" then
				task.defer(BindMenu)
			end
		end)

		pcall(function()
			InventoryClient.BindToInventoryUpdate():Connect(function()
				if IsOpen then
					RefreshSlots()
				end
			end)
		end)

		-- The server writes stock straight to the profile and replication carries it back, so the grid
		-- follows a purchase or a restock without needing its own push remote.
		pcall(function()
			PlayerDataClient.BindToUpdate("MerchantStock"):Connect(function()
				if IsOpen and ActiveTab == "Buy" then
					RefreshBuyCards()
				end
			end)
		end)

		-- A Discount Tag starting or lapsing has to redraw the prices under an OPEN shop, or the player
		-- watches a 30 second timer tick down beside prices that never changed.
		--
		-- Player attributes replicate, so this fires on both the grant and the expiry with no remote of
		-- its own.
		-- A following Cow's shop discount (v3.9.357) redraws the same way: equipping/unequipping pets changes
		-- PetList, and a petted (Happy) Cow's bigger discount starts and ends with PetHappyUntil.
		for _, Attribute in ipairs({ "MerchantDiscount", "PetList", "PetHappyUntil" }) do
			LocalPlayer:GetAttributeChangedSignal(Attribute):Connect(function()
				if IsOpen and ActiveTab == "Buy" then
					RefreshBuyCards()
				end
			end)
		end

		RunService.Heartbeat:Connect(function(DeltaTime)
			CheckAccumulator += DeltaTime
			if CheckAccumulator < CHECK_INTERVAL then
				return
			end
			CheckAccumulator = 0

			if Gate:ShouldBeOpen(IsAtMerchant()) then
				if not SuppressReopen then
					OpenMenu()
				end
			else
				-- Leaving re-arms the shop, so walking back opens it again. "Leaving" means longer
				-- than the gate's grace, not a single poll.
				SuppressReopen = false
				CloseMenu()
			end
		end)
	end)
end

return MerchantController
