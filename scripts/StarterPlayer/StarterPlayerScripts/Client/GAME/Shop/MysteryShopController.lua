-- MysteryShopController.luau
-- The Mystery Shop's menu, its pad prompt, and the shutter that opens on the hour.
--
-- The SCHEDULE is computed locally from os.time() rather than waited for, so the shutter and the
-- countdown are right from the first frame - the server pushes state on the second it changes, but a
-- client that joined mid-hour should not stare at a shut shop until the next push.
--
-- API:
--   MysteryShopController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local BannerQueue = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("BannerQueue"))
local FireworkEffect = require(script.Parent.Parent:WaitForChild("Effects"):WaitForChild("FireworkEffect"))
local MysteryShopConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MysteryShopConfig"))
-- THE SERVER'S CLOCK. The whole schedule is derived from a timestamp rather than replicated, which is
-- the design - but it only holds while both sides read the SAME clock. On the player's own os.time()
-- a skewed machine opened and shut the shop at its own moment, and could press Buy on a shop the
-- server had already closed. See ServerClock.
local ServerClock = require(Shared:WaitForChild("GAME"):WaitForChild("Time"):WaitForChild("ServerClock"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
-- The hover panel the inventory and the merchant already use.
local InventoryHintController = require(script.Parent.Parent:WaitForChild("Inventory"):WaitForChild("InventoryHintController"))
local RarityConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("RarityConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local MerchantConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MerchantConfig"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local PurchaseController = require(RivetClient:WaitForChild("Commerce"):WaitForChild("PurchaseController"))
-- The same pad debounce the merchant, worker hut, tool stands and cooking station use. This menu had
-- a guard of its own that did not work - see the poll in Start.
local MenuGate = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("MenuGate"))

local MysteryShopController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local Menu, Hold, Template, TimerBar = nil, nil, nil, nil
local StateRemote, BuyRemote = nil, nil
local State = { Open = false, SecondsLeft = 0, Items = {} }
local Cards = {}
local WasOpen = nil

-- WHETHER A MENU THE PLAYER CLOSED BY HAND MAY COME BACK IS THIS FILE'S BUSINESS, not MenuGate's -
-- same split as WorkerMenuController's SuppressReopen, which the other three copy. Cleared by walking
-- away, because "closed by hand" and "stood off the pad" are different facts.
local SuppressReopen = false
-- What we last DID, as opposed to Menu.Visible, which anything may write. The two disagreeing is how a
-- close by something other than our own button is noticed.
local MenuIsOpen = false
local Gate = MenuGate.New()
-- Her authored position, captured once so the closed-shutter offset cannot accumulate.
local NpcRestCFrame = nil
local NpcInward = Vector3.zero
-- The merchant's intent remote, reused: it latches WHAT a coming Robux purchase is for.
local IntentRemote = nil

local function PlaySound(Name)
	if not Name or Name == "" then
		return
	end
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

local function Format(Seconds)
	Seconds = math.max(0, math.floor(tonumber(Seconds) or 0))
	return string.format("%d:%02d", math.floor(Seconds / 60), Seconds % 60)
end

-- THE PAD'S OWN CLOCK (v3.9.407) [Marc: "it would be nice if the opening time was also displayed above
-- the white box on the ground"]. The pad's Visual already carried a BillboardGui - a leftover copy of
-- the buy-pad label, still reading "Expand / $200". It is reused as the shop's clock, in the same font
-- and style as every buy pad: OPENS IN while the shutter is down, CLOSES IN while it is up, counted on
-- the server's clock like the menu's own timer. Hidden on a tile the shop is not on yet.
local FindShop

local function UpdatePadClock()
	local Tile = FindShop()
	local Visual = Tile and Tile:FindFirstChild(MysteryShopConfig.VisualPartName)
	local Board = Visual and Visual:FindFirstChildOfClass("BillboardGui")
	if not Board then
		return
	end
	local Group = Board:FindFirstChildOfClass("CanvasGroup") or Board
	local Title = Group:FindFirstChild("Expand")
	local Time = Group:FindFirstChild("Price")
	if not (Title and Time) then
		return
	end

	local Now = ServerClock.Now()
	local Open = MysteryShopConfig.IsOpen(Now)
	Title.Text = Open and (MysteryShopConfig.PadClosesText or "CLOSES IN")
		or (MysteryShopConfig.PadOpensText or "OPENS IN")
	Time.Text = Format(MysteryShopConfig.SecondsUntilChange(Now))
	-- SHOWN, not just enabled (v3.9.412) [Marc: "no text is being shown"]. PlotService.HideAuthoredBuyPads
	-- disables every authored pad billboard on the server, and the template's CanvasGroup is authored at
	-- GroupTransparency 1 like every hidden buy-pad label - so v3.9.407 wrote the text into an invisible
	-- group. Both are undone here.
	Board.Enabled = true
	-- A DISTANCE LIMIT (v3.9.413) [Marc: "did you not add a distance falloff"]. The template is the buy-pad
	-- label - MaxDistance inf, AlwaysOnTop - which is fine for buy pads (only the tile you stand on shows
	-- them) but this one is always on, so it read across the whole island and through the building.
	Board.MaxDistance = tonumber(MysteryShopConfig.PadClockMaxDistance) or 60
	if Group:IsA("CanvasGroup") and Group.GroupTransparency ~= 0 then
		Group.GroupTransparency = 0
	end
end

-- The shop model on the player's own plot.
function FindShop()
	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	local Tile = Land and Land:FindFirstChild(MysteryShopConfig.PlotCoords)
	return Tile
end

-- Opens or shuts the shutter and the pad.
--
-- Tweened rather than set, and only ON A CHANGE - this is called every second, and re-tweening to a
-- value it already holds restarts the fade continuously.
local function ApplyWorldState(Open, Instant)
	local Tile = FindShop()
	if not Tile then
		return
	end

	local Model = Tile:FindFirstChild(MysteryShopConfig.ModelName)
	local Shutter = Model and Model:FindFirstChild(MysteryShopConfig.ShutterName, true)
	local Visual = Tile:FindFirstChild(MysteryShopConfig.VisualPartName)

	local Seconds = Instant and 0 or (tonumber(MysteryShopConfig.ShutterFadeSeconds) or 1.2)
	local Info = TweenInfo.new(Seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

	if Shutter then
		local Goal = Open and 1 or 0
		if Instant then
			Shutter.Transparency = Goal
		else
			TweenService:Create(Shutter, Info, { Transparency = Goal }):Play()
		end
		-- A shutter faded to invisible must not still be solid, or the player walks into a wall that
		-- is not there.
		Shutter.CanCollide = not Open
	end

	-- SHE STEPS BACK when the shutter comes down.
	--
	-- Her rest position is captured ONCE, the first time this runs, and every move is computed from it
	-- - reading her current CFrame back would let the offset accumulate and walk her through the far
	-- wall over a few cycles.
	--
	-- Inward is derived from the model rather than hardcoded as an axis, so moving or rotating the shop
	-- on the plot cannot send her out through the front.
	local Npc = Model and Model:FindFirstChild(MysteryShopConfig.NpcName)
	local Root = Npc and Npc:FindFirstChild("HumanoidRootPart")
	if Root then
		if not NpcRestCFrame then
			NpcRestCFrame = Root.CFrame
			local ModelCentre = Model:GetBoundingBox()
			local Inward = ModelCentre.Position - Root.Position
			-- Flattened: she should step back, not up into the roof.
			Inward = Vector3.new(Inward.X, 0, Inward.Z)
			NpcInward = (Inward.Magnitude > 0.01) and Inward.Unit or Vector3.zero
		end

		local Inset = Open and 0 or (tonumber(MysteryShopConfig.NpcClosedInset) or 3)
		local Goal = NpcRestCFrame + (NpcInward * Inset)
		if Instant then
			Root.CFrame = Goal
		else
			TweenService:Create(Root, TweenInfo.new(
				tonumber(MysteryShopConfig.NpcMoveSeconds) or 0.9,
				Enum.EasingStyle.Quad, Enum.EasingDirection.InOut), { CFrame = Goal }):Play()
		end
	end

	-- The pad's DECAL is what is actually seen; the part itself is authored invisible.
	if Visual then
		local Decal = Visual:FindFirstChildOfClass("Decal")
		if Decal then
			-- FADED, NOT GONE, while shut (v3.9.411) [Marc: "the pad is not there when the shop is closed"]. The
			-- pad now carries the OPENS IN clock (v3.9.407), and a countdown floating over bare ground read as
			-- detached from anything. The prompt is still off while shut - the pad is a marker, not a door.
			local Goal = Open and (tonumber(MysteryShopConfig.VisualOpenTransparency) or 0)
				or (tonumber(MysteryShopConfig.VisualClosedTransparency) or 0.6)
			if Instant then
				Decal.Transparency = Goal
			else
				TweenService:Create(Decal, TweenInfo.new(
					tonumber(MysteryShopConfig.VisualFadeSeconds) or 0.8), { Transparency = Goal }):Play()
			end
		end

	end
end

-- Rarity colouring, lifted from the merchant so both shops read identically.
--
-- The cards ARE the merchant's cards, so the same tier data drives them. Nothing here hardcodes a
-- colour: RarityConfig was authored by reading these very frames.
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

-- One card, built from the merchant's own template so the layout is identical.
local function BuildCard(Offer, Order)
	local Entry = ItemCatalog.Items[Offer.Item]
	if not Entry then
		return nil
	end

	local Card = Template:Clone()
	Card.Name = Offer.Item
	Card.LayoutOrder = Order
	Card.Visible = true

	local Name = Card:FindFirstChild("ItemName")
	if Name then
		Name.Text = Entry.DisplayName or Offer.Item
	end
	local Rarity = Card:FindFirstChild("Rarity")
	if Rarity then
		Rarity.Text = string.upper(tostring(Entry.Rarity or "COMMON"))
	end
	-- Colours the card, its stroke and the rarity text from the same tier data the merchant uses.
	ApplyRarity(Card, Entry.Rarity)
	local Icon = Card:FindFirstChild("Icon")
	if Icon then
		Icon.Image = Entry.Image or ""
	end
	local Stock = Card:FindFirstChild("Stock")
	if Stock then
		Stock.Text = Offer.Left .. "x"
	end

	-- HOVER DATA [Marc, v3.9.156], the same panel the inventory and the merchant use.
	--
	-- BOUND TO THE ICON AND THE NAME rather than the whole card, exactly as MerchantController does it,
	-- so the panel does not follow the cursor onto the Buy and Robux buttons - those say what they do.
	--
	-- Safe without a catalogue check here: BuildCard has already returned nil above for an offer whose
	-- item has no entry, so Entry is known to exist by this point.
	if Icon then
		InventoryHintController.Bind(Icon, Offer.Item)
	end
	if Name then
		InventoryHintController.Bind(Name, Offer.Item)
	end

	-- THE CASH PRICE IS ON THE CARD'S PriceTag, NOT INSIDE THE BUY BUTTON.
	--
	-- This looked for BuyButton.Price, which does not exist on the template: the buy button holds only
	-- its BUY label and the invisible ActualButton. So the write found nothing, did nothing, and every
	-- card kept the template's authored placeholder - 250 - whatever the offer actually cost. Harmless
	-- while the whole pool was priced at 5 for testing, and wrong in the player's favour the moment the
	-- real 800-11,000 prices went in: the shelf quoted 250 and the server charged the real price.
	--
	-- PriceTag is where the merchant writes its price, and these ARE the merchant's cards. BuyButton
	-- .Price is still honoured as a fallback so a template that ever moves the label there keeps working.
	local Buy = Card:FindFirstChild("BuyButton")
	local PriceTag = Card:FindFirstChild("PriceTag")
	local Price = (PriceTag and PriceTag:FindFirstChild("Price")) or (Buy and Buy:FindFirstChild("Price"))
	if Price then
		-- Compact, like the merchant's cards and the wallet it is spent from - the tag is narrow, and a
		-- bare 11000 either clips or shrinks to something unreadable.
		Price.Text = ValueFormatUtils.FormatCompactNumber(tonumber(Offer.Price) or 0)
	end

	-- SOLD OUT is the template's own cover, so it looks the same as the merchant's.
	local SoldOut = Card:FindFirstChild("SoldOut")
	if SoldOut then
		SoldOut.Visible = Offer.Left <= 0
	end

	local Actual = Buy and Buy:FindFirstChild("ActualButton")
	if Actual then
		MenuController.Buttonize(Actual, Buy:FindFirstChildOfClass("UIScale") or Buy, 1.06,
			{ IconRotation = false })
		Actual.Activated:Connect(function()
			if BuyRemote then
				BuyRemote:FireServer(Offer.Item)
			end
		end)
	end

	-- THE ROBUX BUTTON, riding the merchant's own tier products.
	--
	-- The intent is latched on the SERVER before the prompt opens, because a receipt arrives with only a
	-- product id - the tier - and no idea which item it was for. That is the merchant's existing
	-- mechanism and the reason this shop needs no products of its own.
	local Robux = Card:FindFirstChild("RobuxButton")
	local RobuxActual = Robux and Robux:FindFirstChild("ActualButton")
	if Robux then
		local ProductName = MerchantConfig.GetActionProduct("MysteryBuy", Offer.Item)

		-- Priced from the product itself rather than a number kept here, so the label and the charge
		-- cannot drift apart.
		local PriceLabel = Robux:FindFirstChild("Price")
		if PriceLabel and ProductName then
			-- THE NUMBER ONLY. FormatProductCost returns the cost WITH a robux glyph, and this button
			-- already has its own Icon ImageLabel beside the label - writing the string straight in
			-- draws the coin twice. The merchant hit this and reads ProductCosts directly instead.
			--
			-- FormatProductCost is still CALLED, and not for its answer: it runs PurchaseController
			-- .Start and WaitForPrices, which is what fills ProductCosts. Reading that table without
			-- it races an unloaded price and quietly shows nothing.
			pcall(function()
				return PurchaseController.FormatProductCost(ProductName)
			end)
			local Costs = PurchaseController.ProductCosts
			local Cost = Costs and Costs[ProductName]
			if Cost then
				PriceLabel.Text = tostring(Cost)
			end
		end

		-- Hidden rather than dead if the item has no tier - a button that does nothing when pressed is
		-- worse than no button.
		Robux.Visible = ProductName ~= nil

		if RobuxActual and ProductName then
			MenuController.Buttonize(RobuxActual, Robux:FindFirstChildOfClass("UIScale") or Robux, 1.06,
				{ IconRotation = false })
			RobuxActual.Activated:Connect(function()
				if IntentRemote then
					IntentRemote:FireServer("MysteryBuy", Offer.Item)
				else
					warn("[MysteryShop] NO INTENT REMOTE - a receipt would grant the wrong item")
				end
				PurchaseController.PromptProduct(ProductName)
			end)
		end
	end


	-- THE SOLD OUT OVERLAY HAS ITS OWN ROBUX BUTTON, and it was never wired.
	--
	-- The overlay covers the whole card at ZIndex 12, so once an item sells out the card's own Robux
	-- button is buried underneath and unreachable - this is the one the player can actually see and
	-- press, and it did nothing at all.
	--
	-- The merchant points its copy at a RESTOCK, which refills the shelf. There is no restocking here:
	-- the stock is per player and resets on the cycle. So it buys the item again, which is what
	-- GrantRobuxPurchase already allows - it deliberately skips the stock check, because the Robux is
	-- spent by the time the receipt lands and refusing would take the money and give nothing.
	local SoldOut = Card:FindFirstChild("SoldOut")
	local SoldRobux = SoldOut and SoldOut:FindFirstChild("RobuxButton")
	local SoldActual = SoldRobux and SoldRobux:FindFirstChild("ActualButton")
	if SoldActual then
		local ProductName = MerchantConfig.GetActionProduct("MysteryBuy", Offer.Item)

		local SoldPrice = SoldRobux:FindFirstChild("Price")
		if SoldPrice and ProductName then
			pcall(function()
				return PurchaseController.FormatProductCost(ProductName)
			end)
			local Costs = PurchaseController.ProductCosts
			local Cost = Costs and Costs[ProductName]
			if Cost then
				SoldPrice.Text = tostring(Cost)
			end
		end

		SoldRobux.Visible = ProductName ~= nil

		if ProductName then
			MenuController.Buttonize(SoldActual, SoldRobux:FindFirstChildOfClass("UIScale") or SoldRobux,
				1.06, { IconRotation = false })
			SoldActual.Activated:Connect(function()
				if IntentRemote then
					IntentRemote:FireServer("MysteryBuy", Offer.Item)
				end
				PurchaseController.PromptProduct(ProductName)
			end)
		end
	end

	Card.Parent = Hold
	return Card
end

local function Refresh()
	if not Menu or not Hold then
		return
	end

	-- EVERY card is cleared, not just the ones this controller made.
	--
	-- Tracking only its own left the authored EXAMPLE cards - the menu ships with a few so it can be
	-- styled in the Explorer - to be removed by a ONE-OFF clear in Start. Six cards kept coming back,
	-- which means something was putting them there after that clear had run. I never proved what.
	--
	-- So this stops depending on knowing. Clearing "everything except the template" is idempotent: it
	-- does not matter how a card got into the frame, how many there are, or how many times this runs.
	-- Start's clear is now belt and braces rather than the only defence.
	for _, Child in ipairs(Hold:GetChildren()) do
		if Child:IsA("GuiObject") and Child ~= Template then
			Child:Destroy()
		end
	end
	Cards = {}

	for Index, Offer in ipairs(State.Items or {}) do
		local Card = BuildCard(Offer, Index)
		if Card then
			Cards[Offer.Item] = Card
		end
	end
end

local function UpdateTimer()
	if not TimerBar then
		return
	end
	local Now = ServerClock.Now()
	local Time = TimerBar:FindFirstChild("Time")
	if Time then
		Time.Text = Format(MysteryShopConfig.SecondsUntilChange(Now))
	end

	-- The label is left alone at its authored "CLOSES IN".
	--
	-- There is no OPENS IN state to show: the pad prompt is disabled while the shop is shut and the
	-- menu closes itself on the hour, so this timer is only ever on screen during the ten minutes the
	-- shop is open. Swapping the wording would have been writing a branch nobody can reach.
end

-- DOES THIS PLAYER ACTUALLY HAVE THE SHOP? It is built into plot 3,4, so somebody who has not expanded
-- that far has no shop, no pad and no way in.
--
-- The tile existing IS the unlock - PlotService only ever spawns tiles the player owns - so there is no
-- second source of truth to keep in step here, and no need to read the saved plot list.
local function HasShop()
	return FindShop() ~= nil
end

-- The opening banner, queued rather than shown directly.
--
-- Going through BannerQueue is what stops it landing on top of a plot or biome unlock that happened to
-- fire in the same second - it waits its turn, and at priority 3 it always yields to those.
--
-- GATED ON OWNING THE PLOT. Everything else about the shop already was, but only by accident: the pad
-- prompt needs the Visual part and ApplyWorldState needs the shutter, and neither exists without the
-- tile. The banner needed nothing, so it announced "MYSTERY SHOP - OPEN" on the hour to every player in
-- the server, including those who have never seen the building it is talking about.
local function ShowOpenBanner()
	if not HasShop() then
		return
	end

	local PlayerGui = LocalPlayer:FindFirstChild("PlayerGui")
	local GameUI = PlayerGui and PlayerGui:FindFirstChild("GameUI")
	local Banner = GameUI and GameUI:FindFirstChild(MysteryShopConfig.BannerName or "MysteryShopBanner")
	if not Banner then
		return
	end

	local Seconds = tonumber(MysteryShopConfig.BannerSeconds) or 3.2

	BannerQueue.Enqueue({
		Priority = BannerQueue.Priority.MysteryShop,
		Seconds = Seconds,
		Show = function()
			local Content = Banner:FindFirstChild("Content")
			local Labels = Banner:FindFirstChild("Labels", true)
			local Title = Labels and Labels:FindFirstChild("Title")
			local Name = Labels and Labels:FindFirstChild("PlotName")
			if Title then
				Title.Text = MysteryShopConfig.BannerTitle or "MYSTERY SHOP"
			end
			if Name then
				Name.Text = MysteryShopConfig.BannerOpenText or "OPEN"
			end
			if MysteryShopConfig.BannerIcon ~= "" then
				local Icon = Banner:FindFirstChild("Icon", true)
				if Icon then
					Icon.Image = MysteryShopConfig.BannerIcon
				end
			end

			-- FADED IN, not just shown.
			--
			-- Content is a CanvasGroup authored at GroupTransparency 1, and every other banner tweens that
			-- to 0 on show. Setting Visible alone left it on screen and completely invisible - which is
			-- exactly what happened, and exactly what caught me when previewing it by hand.
			local Scale = Banner:FindFirstChildOfClass("UIScale")
			if not Scale then
				Scale = Instance.new("UIScale")
				Scale.Parent = Banner
			end
			Scale.Scale = 0.55

			if Content then
				Content.GroupTransparency = 1
			end
			Banner.Visible = true

			if Content then
				TweenService:Create(Content,
					TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ GroupTransparency = 0 }):Play()
			end
			-- Back easing so it overshoots and settles, matching the unlock banners.
			TweenService:Create(Scale,
				TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ Scale = 1 }):Play()

			-- Burst from the BANNER, not Content: a CanvasGroup renders its children into a canvas its own
			-- size, so sparkles flying outward would be clipped at the edge.
			pcall(function()
				MenuController.Sparkles(Banner, 30)
			end)

			PlaySound(MysteryShopConfig.BannerSoundName)

			task.delay(Seconds - 0.45, function()
				if not Banner.Parent then
					return
				end
				if Content then
					TweenService:Create(Content,
						TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
						{ GroupTransparency = 1 }):Play()
				end
				task.delay(0.45, function()
					if Banner.Parent then
						Banner.Visible = false
					end
				end)
			end)
		end,
	})
end

-- Fireworks around the player on a successful buy, the same shared effect the merchant uses - so a
-- change to how a firework looks lands in both.
local function PlayBuyFireworks()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local Count = math.max(1, tonumber(MysteryShopConfig.BuyFireworkCount) or 3)
	local Spread = tonumber(MysteryShopConfig.BuyFireworkSpread) or 7

	for Index = 1, Count do
		-- Evenly ringed rather than random: random points clump and read as one firework.
		local Angle = (math.pi * 2) * ((Index - 1) / Count)
		local Offset = Vector3.new(math.cos(Angle) * Spread, 0, math.sin(Angle) * Spread)

		FireworkEffect.Play(Root.Position + Offset, {
			AssetFolder = "FX_Assets",
			AssetName = "Firework",
			Count = 1,
			StartHeight = 2,
			LaunchStuds = 14,
			LaunchSeconds = 0.4,
			BurstSeconds = 0.25,
			FlySeconds = 0.4,
			SpreadStuds = 0,
			StaggerSeconds = Index * 0.1,
			HeightVariance = 0,
		})
	end
end

-- Starts the shopkeeper's idle.
--
-- Played through the Humanoid's ANIMATOR rather than the Humanoid directly: LoadAnimation on a
-- Humanoid is deprecated and does nothing in newer engine versions.
--
-- Guarded on IsPlaying, because this is called whenever the plot is rescanned and re-loading the same
-- track every second restarts it from frame one, which looks like a twitch rather than an idle.
local IdleTrack = nil
local IdleWarned = false
local function PlayIdle()
	local Tile = FindShop()
	local Model = Tile and Tile:FindFirstChild(MysteryShopConfig.ModelName)
	local Npc = Model and Model:FindFirstChild(MysteryShopConfig.NpcName)
	local Humanoid = Npc and Npc:FindFirstChildOfClass("Humanoid")
	local Animator = Humanoid and Humanoid:FindFirstChildOfClass("Animator")
	if not Animator then
		return
	end

	if IdleTrack and IdleTrack.IsPlaying then
		return
	end

	local Animation = Instance.new("Animation")
	Animation.AnimationId = MysteryShopConfig.NpcIdleAnimationId

	local Ok, Track = pcall(function()
		return Animator:LoadAnimation(Animation)
	end)
	if Ok and Track then
		Track.Looped = true
		Track.Priority = Enum.AnimationPriority.Idle
		Track:Play()
		IdleTrack = Track
	else
		-- WARNS rather than failing quietly, and only once.
		--
		-- LoadAnimation refuses an asset the place owner does not own, and refuses a rig-type mismatch -
		-- an R6 animation on an R15 rig. Both leave her standing in her default pose with nothing in the
		-- output, which is indistinguishable from the code never running.
		if not IdleWarned then
			IdleWarned = true
			warn(string.format(
				"[MysteryShop] could not load the shopkeeper idle %s: %s. Check the asset is owned by the "
				.. "place owner and was uploaded for %s.",
				tostring(MysteryShopConfig.NpcIdleAnimationId),
				tostring(Track),
				tostring(Humanoid.RigType)))
		end
	end
end

function MysteryShopController.Open()
	if not Menu then
		return
	end
	Menu.Visible = true
	MenuIsOpen = true
	Refresh()
	UpdateTimer()
	PlaySound("MenuPopUp")
end

function MysteryShopController.Start()
	if IsStarted or MysteryShopConfig.Enabled == false then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Folder = Communication:WaitForChild("GAME"):WaitForChild("MysteryShop")
		StateRemote = Folder:WaitForChild("State")
		BuyRemote = Folder:WaitForChild("Buy")

		-- The merchant's intent remote, not one of ours: the tier products belong to the merchant
		-- and so does the latch that says what a receipt was for.
		local MerchantRemotes = Communication:WaitForChild("GAME"):FindFirstChild("Merchant")
		-- WaitForChild, as the merchant does. FindFirstChild returns nil if the Merchant folder has not
		-- replicated yet, and the prompt would then open with nothing latched - granting the wrong item.
		IntentRemote = MerchantRemotes and MerchantRemotes:WaitForChild("SetPurchaseIntent", 10)
		if not IntentRemote then
			warn("[MysteryShop] SetPurchaseIntent missing - Robux buys would grant the wrong item")
		end

		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		Menu = GameUI and GameUI:WaitForChild(MysteryShopConfig.MenuName, 20)
		if not Menu then
			return
		end
		Menu.Visible = false

		local Section = Menu:FindFirstChild("Inner") and Menu.Inner:FindFirstChild("ShopSection")
		-- The cards live in a plain Frame now, not a scroll: three items never need scrolling, so the
		-- ScrollingFrame and its GridSizer were removed.
		Hold = Section and Section:FindFirstChild("Cards")
		Template = Hold and Hold:FindFirstChild(MysteryShopConfig.CardTemplateName)
		TimerBar = Section and Section:FindFirstChild("TimerBar")
		if Template then
			Template.Visible = false
		end

		-- THE AUTHORED EXAMPLE CARDS ARE CLEARED AT STARTUP.
		--
		-- The menu ships with a few real-looking cards in it so it can be styled in the Explorer, and
		-- Refresh ADDS to whatever is already there - so without this the player saw the three examples
		-- plus the three real ones, six cards wrapping to a second row and spilling out of the frame.
		--
		-- Cleared here rather than deleted from the menu, so the examples stay available to style against.
		if Hold then
			for _, Child in ipairs(Hold:GetChildren()) do
				if Child:IsA("GuiObject") and Child ~= Template then
					Child:Destroy()
				end
			end
		end

		local Close = Menu:FindFirstChild("Close")
		if Close then
			MenuController.Buttonize(Close, Close, 1.06, { IconRotation = false })
			Close.Activated:Connect(function()
				Menu.Visible = false
				-- Set here as well as caught by the poll, so the press cannot be undone by an open that
				-- lands in the quarter second before the poll next runs.
				MenuIsOpen = false
				SuppressReopen = true
				PlaySound("MenuCancel")
			end)
		end

		StateRemote.OnClientEvent:Connect(function(New)
			if type(New) == "table" then
				State = New
				Refresh()
				UpdateTimer()
			end
		end)

		BuyRemote.OnClientEvent:Connect(function(Ok, Reason)
			PlaySound(Ok and MysteryShopConfig.BuySoundName or "MenuCancel")
			if Ok then
				PlayBuyFireworks()
				return
			end

			-- SAYS WHY IT REFUSED.
			--
			-- This played a cancel noise and nothing else, so a refusal was indistinguishable from a
			-- broken button - and with the seeds at 3 cash and the potions at 11000, "you cannot afford
			-- it" is by far the likeliest reason and the one the player most needs told.
			local Messages = {
				CannotAfford = "Not enough cash",
				SoldOut = "You have bought all of those this cycle",
				Closed = "The shop just closed",
				NotOffered = "That is not in stock right now",
				Busy = "Hold on a second",
				GrantFailed = "Your inventory would not take it",
			}
			local Text = Messages[tostring(Reason)] or "Could not buy that"
			pcall(function()
				ToastsService:SpawnNotification(Text, 2.5, Color3.fromRGB(255, 75, 78), LocalPlayer)
			end)
		end)		-- OPENED BY STANDING ON THE PAD, not by a prompt.
		--
		-- DISTANCE, not Touched. The pad is 0.0035 studs thick - a plate that thin can be stepped over
		-- between physics frames, so Touched misses. Measuring the player against its centre cannot.
		--
		-- Flat XZ distance: the pad sits on the terrace and the player stands on top of it, so counting
		-- the height between them would push the reading outside the radius while they are stood on it.
		-- THE OLD GUARD HERE MEASURED THE WRONG EVENT [v3.9.43].
		--
		-- It was "more than 1.5s since the last OPEN", with a comment claiming it stopped the menu
		-- reopening the instant the player closed it while stood on the pad. It cannot do that. LastOpen
		-- only moved when the menu OPENED, so by the time anyone had read the shop and pressed Close the
		-- 1.5s was long spent, and the next poll - at most a quarter second later - opened it straight
		-- back up. The menu was effectively undismissable without walking off the pad, which is worst on
		-- a controller, where closing means driving a cursor to the button rather than flicking at it.
		--
		-- What is needed is a cooldown measured from the CLOSE, and the game already has one: MenuGate
		-- plus a SuppressReopen flag, used by the merchant, the worker hut, the tool stands and the
		-- cooking station. This menu is now the fifth.
		task.spawn(function()
			while true do
				task.wait(0.25)

				-- ANY disappearance counts as a close, not just our own button. MenuExclusivity hides this
				-- menu when another one opens, and without this the poll would fight it back open every
				-- quarter second for as long as the player stood on the pad.
				--
				-- POLLED rather than hung off a Visible signal, for the reason KitchenController documents:
				-- under deferred signals a changed handler runs after the writing function returned, so a
				-- "was that write mine?" guard is unreliable. A poll cannot get that wrong.
				if MenuIsOpen and not (Menu and Menu.Visible) then
					MenuIsOpen = false
					SuppressReopen = true
				end

				-- MEASURED EVERY POLL NOW, including while the menu is open - the gate has to keep seeing
				-- the player to notice them leave, and leaving is the only thing that re-arms the pad.
				--
				-- DISTANCE, not Touched. The pad is 0.0035 studs thick - a plate that thin can be stepped
				-- over between physics frames, so Touched misses. Flat XZ, because the player stands on top
				-- of the pad and counting the height between them would read as outside the radius.
				local IsAtPad = false
				local Character = LocalPlayer.Character
				local Root = Character and Character:FindFirstChild("HumanoidRootPart")
				local Tile = Root and FindShop()
				local Visual = Tile and Tile:FindFirstChild(MysteryShopConfig.VisualPartName)

				if Visual then
					local Delta = Root.Position - Visual.Position
					local Flat = Vector2.new(Delta.X, Delta.Z).Magnitude
					local Radius = math.max(Visual.Size.X, Visual.Size.Z) * 0.5
					IsAtPad = Flat <= Radius
				end

				local At = Gate:ShouldBeOpen(IsAtPad)

				if not At then
					-- Leaving re-arms the pad, so walking back opens it again as it always did. "Leaving"
					-- means for longer than the gate's grace, not for a single frame of a bobbing root.
					SuppressReopen = false
				elseif not SuppressReopen
					and MysteryShopConfig.IsOpen(ServerClock.Now())
					and Menu
					and not Menu.Visible
				then
					MysteryShopController.Open()
				end
			end
		end)

		-- Applied instantly on the first pass, so a player joining mid-hour sees the right shutter
		-- rather than watching it fade open a second after they arrive.
		WasOpen = MysteryShopConfig.IsOpen(ServerClock.Now())
		ApplyWorldState(WasOpen, true)
		PlayIdle()

		task.spawn(function()
			while true do
				task.wait(1)
				UpdateTimer()
				UpdatePadClock()
				-- Retried until the plot exists, and a no-op once she is dancing.
				PlayIdle()

				local Open = MysteryShopConfig.IsOpen(ServerClock.Now())
				if Open ~= WasOpen then
					WasOpen = Open
					ApplyWorldState(Open, false)
					if Open then
						-- Same gate as the banner: a player with no shop on their island should not hear
						-- it open either.
						if HasShop() then
							PlaySound(MysteryShopConfig.OpenSoundName)
						end
						ShowOpenBanner()
					elseif Menu and Menu.Visible then
						-- Shut under them, or they can press Buy on a shop the server has closed.
						--
						-- MenuIsOpen is cleared HERE so the poll does not read the hour ending as the
						-- player having dismissed it. If it did, the shop reopening next hour would find
						-- them suppressed and refuse to open until they stepped off the pad and back on.
						Menu.Visible = false
						MenuIsOpen = false
					end
				else
					-- The plot streams in after the client starts, so the world state is re-applied until
					-- it exists. Instant, since nothing changed - this is catching up, not animating.
					--
					-- THE NPC IS PART OF THE CHECK, not just the shutter.
					--
					-- Testing the shutter alone worked only by luck. Joining while OPEN finds it authored
					-- solid and needing to be clear, so the mismatch fires and everything is applied. But
					-- joining while CLOSED finds it already matching its authored state - nothing fires,
					-- and she is left standing in her open position, clipping through it.
					--
					-- NpcRestCFrame is nil until she has been positioned once, so it doubles as the
					-- "has she been placed yet" flag without needing a second one.
					local Tile = FindShop()
					if Tile then
						local Model = Tile:FindFirstChild(MysteryShopConfig.ModelName)
						local Shutter = Model and Model:FindFirstChild(MysteryShopConfig.ShutterName, true)
						local ShutterWrong = Shutter and Shutter.Transparency ~= (Open and 1 or 0)
						local NpcUnplaced = NpcRestCFrame == nil
							and Model and Model:FindFirstChild(MysteryShopConfig.NpcName) ~= nil

						if ShutterWrong or NpcUnplaced then
							ApplyWorldState(Open, true)
						end
					end
				end
			end
		end)
	end)
end

return MysteryShopController
