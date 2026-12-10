-- DecorShopController.luau
-- The Decor Shop (v3.9.529): opens GameUI.DecorShopMenu while the player stands on the pad in front of the
-- Decor_Shop building (plot "-4,5"), and closes it when they walk off - exactly the Merchant's behaviour.
--
-- THE PAD: a part named DecorShopPad with a child part HITBOX, anywhere on the player's own island. Named
-- DecorShopPad and NOT "Visual" on purpose - MerchantController, MerchantTeleportController and the
-- processors all treat any "Visual" + HITBOX as THEIR station, so a pad called Visual would open the
-- Merchant instead.
--
-- THE MENU started as a copy of MerchantMenu's BUY page: a SearchBar on top, a card per decoration with its Gem
-- price (unlimited stock), and the category sorts along the bottom. Opens and closes like the Merchant (slide,
-- Close button, MenuGate debounce, SuppressReopen after a manual close). BUY spends Gems through
-- DecorationService's Buy remote; bought pieces go to the player's decorations, placed from the build catalog.
--
-- API:
--   DecorShopController.Start()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))
local MenuGate = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("MenuGate"))
local DecorShopCards = require(script.Parent:WaitForChild("DecorShopCards"))
local DecorationConfig = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DecorationConfig"))
local ButtonSparkle = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ButtonSparkle"))
local InventoryHintController = require(script.Parent.Parent:WaitForChild("Inventory"):WaitForChild("InventoryHintController"))
local ToastsService = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local PlatformUiConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("PlatformUiConfig"))

local DecorShopController = {}

local MENU_NAME = "DecorShopMenu"
local PAD_NAME = "DecorShopPad"
local HITBOX_NAME = "HITBOX"
local CHECK_INTERVAL = 0.2

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local IsOpen = false
local SuppressReopen = false
local Menu = nil
local RestPosition = nil
local Gate = MenuGate.New()

-- ---------------------------------------------------------------------------------------------
-- Buying (v3.9.536) - DecorationService's Buy remote, Gems, one per press
-- ---------------------------------------------------------------------------------------------

local BuyRemote = nil
local Buying = false
local RED = Color3.fromRGB(255, 75, 78)
local GEM_PURPLE = Color3.fromRGB(196, 92, 255)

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

-- Amount (v3.9.574 LIVE HOTFIX): 1 from the BUY 1 button, 10 from BUY 10. The server caps one purchase at
-- DecorationConfig.MaxBuyAtOnce (10) and charges Price x Amount, all or nothing.
local function Buy(Id, Button, Amount)
	Amount = Amount or 1
	if Buying then
		return
	end
	if not BuyRemote then
		local Communication = ReplicatedStorage:FindFirstChild("Communication")
		local Folder = Communication and Communication:FindFirstChild("GAME")
		Folder = Folder and Folder:FindFirstChild("Decorations")
		BuyRemote = Folder and Folder:FindFirstChild("Buy")
		if not BuyRemote then
			Toast("The shop is still loading")
			return
		end
	end

	Buying = true
	local Ok, Result = pcall(function()
		return BuyRemote:InvokeServer(Id, Amount)
	end)
	Buying = false

	local Item = DecorationConfig.Items[Id]
	if Ok and type(Result) == "table" and Result.Ok then
		PlaySound("Purchase1")
		Toast("Bought " .. (Amount > 1 and (Amount .. " x ") or "") .. ((Item and Item.DisplayName) or Id) .. "!", GEM_PURPLE)
		if Button then
			ButtonSparkle.Burst(Button, 4, 1)
		end
		return
	end

	PlaySound("MenuCancel")
	Toast((Ok and type(Result) == "table" and Result.Error) or "Could not buy that")
end

-- ---------------------------------------------------------------------------------------------
-- Sorts and search (v3.9.535) - the inventory's filters, copied in behaviour and look
-- ---------------------------------------------------------------------------------------------
--
-- Inner.FilterBar holds one ImageButton per DecorationConfig category, NAMED EXACTLY AS THE CATEGORY
-- (Paths, Fences, Furniture, Plants, Props, Lights). One at a time; pressing the lit one clears it, so
-- nothing lit = everything. The lit icon turns bright blue and stays a size up, the rest fade back, a
-- star burst on every press, and hovering shows the name - all exactly as InventoryController does it.
-- Inner.SearchBar.Box narrows by name or category on top of the sort, ignoring case.

local HOVER_SCALE = 1.08
local BUTTON_OPTIONS = { IconRotation = false }
local SELECTED_GROWTH = 1.15
local SELECTED_TINT = Color3.fromRGB(0, 162, 255)

local ActiveFilter = nil -- a category name, or nil for all
local SearchText = ""
local FilterRestSizes = {}
local FilterRestTints = {}

local function GetHold()
	local Inner = Menu and Menu:FindFirstChild("Inner")
	local Section = Inner and Inner:FindFirstChild("BuySection")
	local Scroll = Section and Section:FindFirstChild("ScrollingFrame")
	return Scroll and Scroll:FindFirstChild("Hold")
end

local function ApplyFilters()
	local Hold = GetHold()
	if not Hold then
		return
	end
	for _, Card in ipairs(Hold:GetChildren()) do
		if Card:IsA("GuiObject") and Card:GetAttribute("DecorId") then
			local Show = ActiveFilter == nil or Card:GetAttribute("Category") == ActiveFilter
			if Show and SearchText ~= "" then
				Show = string.find(Card:GetAttribute("SearchText") or "", SearchText, 1, true) ~= nil
			end
			Card.Visible = Show
		end
	end
	local Scroll = Hold.Parent
	if Scroll and Scroll:IsA("ScrollingFrame") then
		Scroll.CanvasPosition = Vector2.zero
	end
end

local function PaintFilters()
	local Bar = Menu and Menu.Inner:FindFirstChild("FilterBar")
	if not Bar then
		return
	end
	for _, Button in ipairs(Bar:GetChildren()) do
		if Button:IsA("ImageButton") then
			local On = Button.Name == ActiveFilter
			Button.BackgroundTransparency = 1
			Button.ImageTransparency = (ActiveFilter ~= nil and not On) and 0.45 or 0

			local RestTint = FilterRestTints[Button]
			if not RestTint then
				RestTint = Button.ImageColor3
				FilterRestTints[Button] = RestTint
			end
			Button.ImageColor3 = On and SELECTED_TINT or RestTint

			local Rest = FilterRestSizes[Button]
			if not Rest then
				Rest = Button.Size
				FilterRestSizes[Button] = Rest
			end
			local Wanted = On and UDim2.new(Rest.X.Scale * SELECTED_GROWTH, Rest.X.Offset, Rest.Y.Scale * SELECTED_GROWTH, Rest.Y.Offset) or Rest
			if Button.Size ~= Wanted then
				TweenService:Create(Button, TweenInfo.new(0.12, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Size = Wanted }):Play()
			end
		end
	end
end

local function BindFilters()
	ActiveFilter = nil
	SearchText = ""
	table.clear(FilterRestSizes)
	table.clear(FilterRestTints)

	local Bar = Menu.Inner:FindFirstChild("FilterBar")
	if Bar then
		for _, Button in ipairs(Bar:GetChildren()) do
			if Button:IsA("ImageButton") then
				MenuController.Buttonize(Button, Button:FindFirstChildOfClass("UIScale") or Button, HOVER_SCALE, BUTTON_OPTIONS)
				pcall(InventoryHintController.BindMaterial, Button, Button.Name)
				Button.Activated:Connect(function()
					ActiveFilter = (ActiveFilter ~= Button.Name) and Button.Name or nil
					PaintFilters()
					ApplyFilters()
					ButtonSparkle.Burst(Button, 4, 1.2)
				end)
			end
		end
		PaintFilters()
	end

	local SearchBar = Menu.Inner:FindFirstChild("SearchBar")
	local Box = SearchBar and SearchBar:FindFirstChild("Box")
	if Box and Box:IsA("TextBox") then
		Box.Text = ""
		Box:GetPropertyChangedSignal("Text"):Connect(function()
			local Wanted = string.lower(Box.Text:match("^%s*(.-)%s*$") or "")
			if Wanted ~= SearchText then
				SearchText = Wanted
				ApplyFilters()
			end
		end)
	end
end

-- THE SHOULDER BUTTONS step the sorts on a controller, as in the inventory (PlatformUiConfig.InventoryFilterKeys:
-- LB/RB, L1/R1). Bound only while the shop is open, at High priority and sunk, so nothing behind the menu
-- reacts; unbound on close so the bumpers are untouched everywhere else.
local FILTER_ACTION = "DecorShopFilterCycleGamepad"
local FilterOrder = { "", "Paths", "Fences", "Furniture", "Plants", "Props", "Lights" } -- "" is All

local function CycleFilter(Step)
	local Index = table.find(FilterOrder, ActiveFilter or "") or 1
	Index = ((Index - 1 + Step) % #FilterOrder) + 1
	local Key = FilterOrder[Index]
	ActiveFilter = (Key ~= "") and Key or nil
	PaintFilters()
	ApplyFilters()
	local Bar = Menu and Menu.Inner:FindFirstChild("FilterBar")
	local Button = ActiveFilter and Bar and Bar:FindFirstChild(ActiveFilter)
	if Button then
		ButtonSparkle.Burst(Button, 4, 1.2)
	end
end

local function SetFilterKeysBound(Wanted)
	local Keys = PlatformUiConfig.InventoryFilterKeys
	if not Keys then
		return
	end
	if Wanted then
		ContextActionService:BindActionAtPriority(FILTER_ACTION, function(_, State, Input)
			if State == Enum.UserInputState.Begin then
				CycleFilter(Input.KeyCode == Keys.Previous and -1 or 1)
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value, Keys.Previous, Keys.Next)
	else
		ContextActionService:UnbindAction(FILTER_ACTION)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Menu
-- ---------------------------------------------------------------------------------------------

local function ResolveMenu()
	if Menu and Menu.Parent then
		return Menu
	end
	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 15)
	Menu = GameUI and GameUI:FindFirstChild(MENU_NAME)
	return Menu
end

local function OpenMenu()
	if IsOpen or not ResolveMenu() or not RestPosition then
		return
	end
	IsOpen = true
	Notify.MenuOpen()
	SetFilterKeysBound(true)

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
	SetFilterKeysBound(false)

	if not Menu or not Menu.Parent or not RestPosition then
		return
	end
	TweenService:Create(
		Menu,
		TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ Position = RestPosition + UDim2.fromScale(0, 0.35) }
	):Play()
	task.delay(0.18, function()
		if not IsOpen and Menu and Menu.Parent then
			Menu.Visible = false
			Menu.Position = RestPosition
		end
	end)
end

-- Re-runnable, like MerchantController.BindMenu, in case GameUI is ever replaced.
--
-- THE CARDS (v3.9.532): one per decoration in DecorationConfig, in its own order (GetOrder), each filled
-- by DecorShopCards from a clone of BuySection.ScrollingFrame.Hold.CardTemplate. The Preview_ cards
-- authored into the menu in Studio are design samples and are cleared first. Built ONCE per bind - the
-- shop's contents only change when DecorationConfig does. Each card's BUY buys one (v3.9.536); its BUY 10 beside
-- it (BuyTenButton, a clone of BuyButton in the template) buys DecorationConfig.MaxBuyAtOnce (v3.9.574).
local function BuildCards()
	local Inner = Menu and Menu:FindFirstChild("Inner")
	local Section = Inner and Inner:FindFirstChild("BuySection")
	local Scroll = Section and Section:FindFirstChild("ScrollingFrame")
	local Hold = Scroll and Scroll:FindFirstChild("Hold")
	local Template = Hold and Hold:FindFirstChild("CardTemplate")
	if not Template then
		return
	end
	Template.Visible = false

	for _, Child in ipairs(Hold:GetChildren()) do
		if Child:IsA("GuiObject") and Child ~= Template then
			Child:Destroy()
		end
	end

	local Order = DecorationConfig.GetOrder and DecorationConfig.GetOrder() or {}
	for Index, Id in ipairs(Order) do
		local Card = Template:Clone()
		Card.Name = Id
		Card.LayoutOrder = Index
		Card.Visible = true
		DecorShopCards.Fill(Card, Id)
		local BuyButton = Card:FindFirstChild("BuyButton")
		local Actual = BuyButton and BuyButton:FindFirstChild("ActualButton")
		if Actual then
			MenuController.Buttonize(Actual, BuyButton:FindFirstChildOfClass("UIScale") or BuyButton, 1.06, BUTTON_OPTIONS)
			Actual.Activated:Connect(function()
				Buy(Id, BuyButton, 1)
			end)
		end
		local BuyTen = Card:FindFirstChild("BuyTenButton")
		local TenActual = BuyTen and BuyTen:FindFirstChild("ActualButton")
		if TenActual then
			local Bulk = math.max(1, math.floor(tonumber(DecorationConfig.MaxBuyAtOnce) or 10))
			local Label = BuyTen:FindFirstChild("TextLabel")
			if Label then
				Label.Text = "BUY " .. Bulk
			end
			MenuController.Buttonize(TenActual, BuyTen:FindFirstChildOfClass("UIScale") or BuyTen, 1.06, BUTTON_OPTIONS)
			TenActual.Activated:Connect(function()
				Buy(Id, BuyTen, Bulk)
			end)
		end
		Card.Parent = Hold
	end
end

local function BindMenu()
	Menu = nil
	IsOpen = false
	if not ResolveMenu() then
		return
	end
	if not RestPosition then
		RestPosition = Menu.Position
	end
	-- It is left VISIBLE in Studio as a design preview; the game always starts it hidden.
	Menu.Visible = false
	Menu.Position = RestPosition
	BuildCards()
	BindFilters()

	local Close = Menu:FindFirstChild("Close")
	if Close then
		MenuController.Buttonize(Close, Close)
		Close.Activated:Connect(function()
			SuppressReopen = true
			CloseMenu()
		end)
	end
end

-- ---------------------------------------------------------------------------------------------
-- The pad (found once, rebuilt only when the island changes - same caching as the Merchant)
-- ---------------------------------------------------------------------------------------------

local PadPlot = nil
local PadHitboxes = {}
local PadDirty = true
local PadAddedConnection = nil

local function GetPadHitboxes(Plot)
	if Plot ~= PadPlot then
		if PadAddedConnection then
			PadAddedConnection:Disconnect()
		end
		PadPlot = Plot
		PadDirty = true
		PadAddedConnection = Plot.DescendantAdded:Connect(function(Descendant)
			if Descendant.Name == PAD_NAME or Descendant.Name == HITBOX_NAME then
				PadDirty = true
			end
		end)
	end

	if not PadDirty then
		for _, Hitbox in ipairs(PadHitboxes) do
			if not Hitbox:IsDescendantOf(Plot) then
				PadDirty = true
				break
			end
		end
	end

	if PadDirty then
		PadDirty = false
		table.clear(PadHitboxes)
		for _, Descendant in ipairs(Plot:GetDescendants()) do
			if Descendant.Name == PAD_NAME then
				local Hitbox = Descendant:FindFirstChild(HITBOX_NAME)
				if Hitbox and Hitbox:IsA("BasePart") then
					table.insert(PadHitboxes, Hitbox)
				end
			end
		end
	end

	return PadHitboxes
end

local function IsInsideHitbox(Hitbox, Position)
	local Local = Hitbox.CFrame:PointToObjectSpace(Position)
	local Half = Hitbox.Size / 2
	return math.abs(Local.X) <= Half.X and math.abs(Local.Y) <= Half.Y and math.abs(Local.Z) <= Half.Z
end

-- Polled rather than Touched, for the Merchant's reason: Touched is unreliable for a player standing still,
-- and the menu also has to close when they walk off.
local function IsAtDecorShop()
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
	for _, Hitbox in ipairs(GetPadHitboxes(Plot)) do
		if IsInsideHitbox(Hitbox, Root.Position) then
			return true
		end
	end
	return false
end

function DecorShopController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		BindMenu()

		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		PlayerGui.ChildAdded:Connect(function(Child)
			if Child.Name == "GameUI" then
				task.defer(BindMenu)
			end
		end)

		local Accumulator = 0
		RunService.Heartbeat:Connect(function(DeltaTime)
			Accumulator += DeltaTime
			if Accumulator < CHECK_INTERVAL then
				return
			end
			Accumulator = 0

			if Gate:ShouldBeOpen(IsAtDecorShop()) then
				if not SuppressReopen then
					OpenMenu()
				end
			else
				SuppressReopen = false
				CloseMenu()
			end
		end)
	end)
end

return DecorShopController
