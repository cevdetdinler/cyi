-- UpgradesController.luau
-- The central upgrades menu, client side: draws the rows and asks the server to buy.
--
-- Levels are read from the REPLICATED save rather than a remote round trip, so the panel can price
-- and draw every row the moment it opens.
--
-- API:
--   UpgradesController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local PlayerDataClient = require(RivetClient:WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local PlayerDataProxy = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataProxy"))
local UpgradesConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("UpgradesConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local ButtonSparkle = require(ClientRoot:WaitForChild("GAME"):WaitForChild("UI"):WaitForChild("ButtonSparkle"))
local DisabledGradient = require(ClientRoot:WaitForChild("GAME"):WaitForChild("UI"):WaitForChild("DisabledGradient"))

local UpgradesController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Menu = nil
local RowTemplate = nil
local Hold = nil
local BuyRemote = nil
local Rows = {}
local BuyInFlight = {}
local BarButton = nil

-- The icon follows the PANEL, never the template.
--
-- RivetUI is re-cloned on respawn and its button comes back authored closed, so this is called on
-- every rebind as well as on every toggle - otherwise a menu left open across a death would show a
-- closed icon over an open panel.
local function SetButtonIcon(IsOpen)
	local Icon = BarButton and BarButton:FindFirstChild("Icon")
	if Icon then
		Icon.Image = IsOpen and (UpgradesConfig.BarIconOpen or "") or (UpgradesConfig.BarIconClosed or "")
	end
end

-- Cached rather than fetched per draw: PlayerDataClient.Get RETRIES for up to eighteen seconds when a
-- value is nil, and this key IS nil until the first purchase. Reading it while building rows would
-- freeze the menu - the same trap that broke plot expansion in v3.6.46.
local Levels = {}

local HoverScale = 1.06
local ButtonOptions = { IconRotation = false }

-- Plays either a NAMED sound from the SFX folder or a raw asset id.
--
-- Both, because the menu open/close sounds are shared SFX by name while the purchase sting is a bare
-- id with no SFX entry - and a lookup by name would silently find nothing for it.
local function PlayMenuSound(NameOrId, Volume)
	if not NameOrId or NameOrId == "" then
		return
	end

	local Sound

	if NameOrId:match("^rbxassetid://") or NameOrId:match("^%d+$") then
		Sound = Instance.new("Sound")
		Sound.SoundId = NameOrId:match("^%d+$") and ("rbxassetid://" .. NameOrId) or NameOrId
		Sound.Volume = tonumber(Volume) or 0.6
	else
		local Sfx = SoundService:FindFirstChild("SFX")
		local Template = Sfx and Sfx:FindFirstChild(NameOrId, true)
		if not Template or not Template:IsA("Sound") then
			return
		end
		-- Cloned rather than played on the template, so a second click cannot cut the first one short.
		Sound = Template:Clone()
		if Volume then
			Sound.Volume = Volume
		end
	end

	Sound.Parent = SoundService
	Sound:Play()
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 4))
end

local function GetLevel(UpgradeId)
	return UpgradesConfig.ClampLevel(UpgradeId, Levels[UpgradeId])
end

-- Trims the trailing zeros a float leaves behind, so a multiplier reads "1.15x" and "2x" rather than
-- "1.15x" and "2.0x", and a whole number like walk speed reads "18" rather than "18.0".
local function Format(Number)
	local Value = tonumber(Number) or 0
	if math.abs(Value - math.floor(Value)) < 0.0001 then
		return tostring(math.floor(Value))
	end
	return (string.format("%.2f", Value):gsub("0+$", ""):gsub("%.$", ""))
end

-- NOTE ON THE PRICE BUTTON: the number is TextScaled and RIGHT aligned in its own box, with the coin
-- placed just past that box's edge. That keeps the gap between them fixed whatever the price reads,
-- without needing AutomaticSize - which cannot coexist with TextScaled and left the text at the
-- engine's tiny fallback when the layout had not measured the row yet.
--
-- Nothing here sets TextSize. If the price looks wrong, it is the authored Cost box in Studio.

-- Centres the coin and price as ONE group, so the pair grows outward from the middle of the button
-- instead of sitting at fixed positions that only look centred for one particular price.
--
-- Measured from TextBounds rather than laid out with AutomaticSize. AutomaticSize cannot coexist with
-- TextScaled, and dropping TextScaled meant driving TextSize by hand - which kept losing the race with
-- layout and left the text tiny. TextBounds gives the ACTUAL rendered width with TextScaled left on,
-- so the sizes stay exactly as authored.
local function CentrePriceGroup(Row)
	local Button = Row:FindFirstChild("BuyButton", true)
	local CostLabel = Row:FindFirstChild("Cost", true)
	local Coin = Row:FindFirstChild("Coin", true)
	if not Button or not CostLabel then
		return
	end

	local Width = Button.AbsoluteSize.X
	if Width <= 0 then
		return
	end

	local TextWidth = CostLabel.TextBounds.X
	if TextWidth <= 0 then
		return
	end

	local ShowCoin = Coin ~= nil and Coin.Visible
	local CoinWidth = ShowCoin and Coin.AbsoluteSize.X or 0
	local Gap = ShowCoin and (Width * 0.03) or 0

	local Total = CoinWidth + Gap + TextWidth
	local Start = (Width - Total) / 2

	if ShowCoin then
		Coin.AnchorPoint = Vector2.new(0, 0.5)
		Coin.Position = UDim2.new(0, Start, 0.5, 0)
	end

	-- LEFT aligned and positioned, rather than centred in its own box: the glyphs then begin exactly
	-- where the maths puts them, whatever the box width happens to be.
	CostLabel.AnchorPoint = Vector2.new(0, 0.5)
	CostLabel.Position = UDim2.new(0, Start + CoinWidth + Gap, 0.5, 0)
	CostLabel.TextXAlignment = Enum.TextXAlignment.Left
end

-- Writes one row's text and button state. Called on build AND on every refresh, because a row is
-- reused - a row built at level 0 would keep quoting that price after a purchase.
-- What the player can actually spend, read from the same replicated wallet the top bar shows.
--
-- Returns nil rather than 0 when the wallet has not arrived yet: 0 would mean "can afford nothing"
-- and grey out every row for the first moments of the session, which looks broken rather than poor.
local function GetBalance()
	local Wallet = PlayerDataProxy.Get("Wallet")
	if type(Wallet) ~= "table" then
		return nil
	end

	local Currency = UpgradesConfig.Currency or "Cash"
	local Amount = tonumber(Wallet[Currency])
	return Amount
end

-- Greys a row's buy button when the upgrade is out of reach.
--
-- The BUTTON only, not the whole row: the title, the level and the "now > next" values are still worth
-- reading when you are saving up for something. Dimming those would hide the reason to save.
-- THE SAME GREY THE PROCESS BUTTON WEARS (v3.8.93). It used to be its own colour - 150,150,158 lerped
-- a quarter toward black - which was a third grey for the same meaning. DisabledGradient.For also
-- picks the right way round: these rows are authored at Rotation -90, so the plain sequence would have
-- rendered dark-on-top here and light-on-top everywhere else.
local AffordableGradient = nil

local function PaintAffordability(Row, Cost)
	local Button = Row:FindFirstChild("BuyButton", true)
	if not Button then
		return
	end

	local Balance = GetBalance()
	-- Maxed rows have no cost and are handled by the MAX label; an unknown balance is treated as
	-- affordable so nothing flickers grey while the wallet replicates in.
	local CanAfford = (Cost == nil) or (Balance == nil) or (Balance >= Cost)

	-- The authored gradient is captured once, the first time a row is painted, so the colour it is
	-- restored to is whatever Marc set in Studio rather than a value hardcoded here.
	local Gradient = Button:FindFirstChildOfClass("UIGradient")
	if Gradient and not AffordableGradient then
		AffordableGradient = Gradient.Color
	end

	if Gradient and AffordableGradient then
		Gradient.Color = CanAfford and AffordableGradient or DisabledGradient.For(Gradient)
	end

	-- The press is still allowed: the server is the authority on whether a purchase is possible, and it
	-- already answers a refusal with a message. Blocking the click here would replace that explanation
	-- with silence.
	Row:SetAttribute("CanAfford", CanAfford)
end

local function PaintRow(Row, UpgradeId)
	local Entry = UpgradesConfig.Upgrades[UpgradeId]
	if not Entry then
		return
	end

	local Level = GetLevel(UpgradeId)
	local Value = UpgradesConfig.GetValue(UpgradeId, Level)
	local Cost = UpgradesConfig.GetCost(UpgradeId, Level, LocalPlayer)
	local IsMaxed = Level >= (Entry.MaxLevel or 0)

	local Title = Row:FindFirstChild("Title", true)
	if Title then
		Title.Text = Entry.DisplayName or UpgradeId
	end

	local Desc = Row:FindFirstChild("Desc", true)
	if Desc then
		Desc.Text = Entry.Description or ""
	end

	-- Per-upgrade icon, from config rather than the template - the template only carries a placeholder
	-- so a row still reads correctly before art exists.
	local Icon = Row:FindFirstChild("Icon", true)
	if Icon and Entry.Icon and Entry.Icon ~= "" then
		Icon.Image = Entry.Icon
	end

	local LevelLabel = Row:FindFirstChild("Level", true)
	if LevelLabel then
		LevelLabel.Text = "Level " .. Level
	end

	-- "now > next", which is what makes the price feel worth paying. At max there is no next, so it
	-- shows the final value alone rather than an arrow pointing at nothing.
	local ValueLabel = Row:FindFirstChild("Value", true)
	if ValueLabel then
		local Suffix = Entry.Suffix or ""
		if IsMaxed then
			ValueLabel.Text = Format(Value) .. Suffix
		else
			ValueLabel.Text = string.format("%s%s > %s%s",
				Format(Value), Suffix, Format(UpgradesConfig.GetValue(UpgradeId, Level + 1)), Suffix)
		end
	end

	local CostLabel = Row:FindFirstChild("Cost", true)
	local Coin = Row:FindFirstChild("Coin", true)

	if CostLabel then
		-- MAX rather than a price, so the button never advertises something it cannot charge.
		CostLabel.Text = Cost and ValueFormatUtils.FormatCompactNumber(Cost)
			or (UpgradesConfig.MaxedLabel or "MAX")
	end

	-- The coin is hidden at max, since there is nothing to pay.
	if Coin then
		-- Set from config rather than left to the template, so the icon cannot drift from the currency
		-- actually being charged.
		if UpgradesConfig.CurrencyIcon and Coin.Image == "" then
			Coin.Image = UpgradesConfig.CurrencyIcon
		end
		Coin.Visible = Cost ~= nil
	end

	-- Re-centred after the text changes, since the group's width depends on it. TextBounds does not
	-- update until the next render, so the listener in BuildRows catches it again then.
	CentrePriceGroup(Row)

	PaintAffordability(Row, Cost)
end

-- Sizes the scroll canvas to the rows that actually exist.
--
-- The authored CanvasSize was 3.5x the frame height, inherited from AchievementsMenu where there are
-- far more cards - so with seven upgrades you could scroll a long way into empty space.
--
-- AutomaticCanvasSize cannot fix it here: it measures the ScrollingFrame's children, and Hold is
-- pinned at {1,1} so it never grows past the frame no matter how many rows are inside it. Measuring
-- the LAYOUT's content instead gives the real height.
local function FitCanvas()
	if not Hold then
		return
	end

	local Frame = Hold.Parent
	if not Frame or not Frame:IsA("ScrollingFrame") then
		return
	end

	local Layout = Hold:FindFirstChildOfClass("UIListLayout")
	if not Layout then
		return
	end

	local Height = Layout.AbsoluteContentSize.Y
	if Height <= 0 then
		return
	end

	-- The padding is added back because AbsoluteContentSize covers the items and the gaps between
	-- them, but not the frame's own top and bottom padding.
	local Padding = Hold:FindFirstChildOfClass("UIPadding")
	if Padding then
		Height += Padding.PaddingTop.Offset + Padding.PaddingBottom.Offset
		Height += (Padding.PaddingTop.Scale + Padding.PaddingBottom.Scale) * Frame.AbsoluteSize.Y
	end

	-- OFFSET, not scale: a scale canvas is measured against the frame, which is what let the authored
	-- 3.5 drift so far from the content.
	Frame.CanvasSize = UDim2.fromOffset(0, math.ceil(Height))
end

local function Refresh()
	for UpgradeId, Row in pairs(Rows) do
		if Row.Parent then
			PaintRow(Row, UpgradeId)
		end
	end
end

local function Buy(UpgradeId, Row)
	if BuyInFlight[UpgradeId] then
		return
	end
	BuyInFlight[UpgradeId] = true

	task.spawn(function()
		-- pcall'd because this is a RemoteFunction: a server-side error would otherwise raise on the
		-- client and leave the guard stuck on, making the row permanently unbuyable for the session.
		local Ok, Response = pcall(function()
			return BuyRemote:InvokeServer(UpgradeId)
		end)

		BuyInFlight[UpgradeId] = nil

		-- A REFUSAL IS TOLD TO THE PLAYER.
		--
		-- This used to return silently, which made a perfectly correct "no" - no cash, already maxed -
		-- indistinguishable from a broken button. Straight after a /reset-data, when the wallet is
		-- zeroed, every row looked dead.
		if not Ok or type(Response) ~= "table" or not Response.Ok then
			local Reason = (type(Response) == "table" and Response.Error) or "Default"
			local Messages = UpgradesConfig.FailMessages or {}
			local Text = Messages[Reason] or Messages.Default or "Could not upgrade"

			PlayMenuSound(UpgradesConfig.FailSoundName)
			pcall(function()
				ToastsService:SpawnNotification(
					Text,
					tonumber(UpgradesConfig.FailToastSeconds) or 2.5,
					UpgradesConfig.FailToastColor,
					LocalPlayer
				)
			end)
			return
		end

		-- Applied locally too rather than waiting for replication, so the row updates on the same frame
		-- the click lands. The replicated value arrives moments later and agrees.
		local Result = Response.Result
		if type(Result) == "table" and Result.Level then
			Levels[UpgradeId] = Result.Level
		end

		Refresh()

		PlayMenuSound(UpgradesConfig.BuySoundName, UpgradesConfig.BuySoundVolume)

		-- Burst from the BUY BUTTON rather than the whole row, so the stars come out of the thing that
		-- was actually pressed. This is on top of the Click that Buttonize already plays on press.
		local Button = Row:FindFirstChild("BuyButton", true) or Row
		pcall(MenuController.Sparkles, Button, UpgradesConfig.SparkleCount or 24)
	end)
end

local function BuildRows()
	if not Hold or not RowTemplate then
		return
	end

	for _, Id in ipairs(UpgradesConfig.GetOrderedIds()) do
		local Entry = UpgradesConfig.Upgrades[Id]
		local Row = RowTemplate:Clone()
		Row.Name = Id
		Row.LayoutOrder = tonumber(Entry.Order) or 0
		Row.Visible = true

		local Buy2 = Row:FindFirstChild("BuyButton", true)
		local Actual = Buy2 and Buy2:FindFirstChild("ActualButton")
		if Actual then
			MenuController.Buttonize(Actual, Buy2:FindFirstChildOfClass("UIScale") or Buy2, HoverScale, ButtonOptions)
			Actual.Activated:Connect(function()
				Buy(Id, Row)
			end)
		end

		Row.Parent = Hold
		Rows[Id] = Row
		PaintRow(Row, Id)

		-- Re-centred whenever the measurements change, and NOT disconnected.
		--
		-- TextBounds is 0 until the text has actually been rendered, so the centring inside PaintRow
		-- cannot succeed on the very first pass. Staying connected also keeps it right when the window
		-- is resized or the price gets longer.
		local CostLabel = Row:FindFirstChild("Cost", true)
		local Button = Row:FindFirstChild("BuyButton", true)
		if CostLabel then
			CostLabel:GetPropertyChangedSignal("TextBounds"):Connect(function()
				CentrePriceGroup(Row)
			end)
		end
		if Button then
			Button:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
				CentrePriceGroup(Row)
			end)
		end
	end
end

-- Binding the bar button, RE-RUNNABLY.
--
-- RivetUI has ResetOnSpawn = true, so PlayerGui destroys and re-clones that whole ScreenGui - and this
-- button with it - on every respawn. A connection made once at startup dies with the first death and
-- the button is inert for the rest of the session. Same trap and cure as InventoryController.
local BoundConnection = nil

local function BindBarButton()
	if not Menu then
		return
	end

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local RivetUI = PlayerGui:WaitForChild("RivetUI", 15)
	local GameBars = RivetUI and RivetUI:WaitForChild("GameBars", 10)
	local Bar = GameBars and GameBars:WaitForChild("BottomBar", 10)
	local Button = Bar and Bar:WaitForChild(UpgradesConfig.BarButtonName or "Upgrades", 10)
	local Actual = Button and Button:WaitForChild("ActualButton", 10)
	if not Actual then
		return
	end

	-- A rebind that yielded long enough for ANOTHER respawn would bind an already-replaced RivetUI,
	-- leaving the live one inert - the exact failure this function exists to prevent.
	if RivetUI.Parent ~= PlayerGui then
		return
	end

	if BoundConnection then
		BoundConnection:Disconnect()
	end

	BarButton = Button

	-- The fresh clone is authored closed, but the MENU is not reset on spawn and may still be open
	-- behind it.
	SetButtonIcon(Menu.Visible)

	MenuController.Buttonize(Actual, Button, HoverScale, ButtonOptions)

	BoundConnection = Actual.Activated:Connect(function()
		Menu.Visible = not Menu.Visible
		PlayMenuSound(Menu.Visible and "MenuPopUp" or "MenuCancel")

		-- The icon is NOT set here: the Visible watcher in Start does it, so it stays correct however
		-- the menu was opened or closed.

		-- The same burst the inventory button uses, from the shared helper.
		pcall(function()
			ButtonSparkle.Burst(Button, 3, 0.45)
		end)

		if Menu.Visible then
			Refresh()
		end
	end)
end

function UpgradesController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if UpgradesConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		BuyRemote = Communication:WaitForChild("GAME"):WaitForChild("Progression"):WaitForChild("BuyUpgrade")

		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		Menu = GameUI and GameUI:WaitForChild(UpgradesConfig.MenuName or "UpgradesMenu", 20)
		if not Menu then
			return
		end

		-- Authored visible so it can be styled in Studio; closed here on join.
		Menu.Visible = false

		Hold = Menu:FindFirstChild("Hold", true)
		RowTemplate = Hold and Hold:FindFirstChild("RowTemplate")
		if RowTemplate then
			RowTemplate.Visible = false
		end

		-- Any EXAMPLE_ rows left in Studio from styling the menu are placeholders, not real rows.
		if Hold then
			for _, Child in ipairs(Hold:GetChildren()) do
				if Child:IsA("GuiObject") and Child ~= RowTemplate then
					Child:Destroy()
				end
			end
		end

		local Close = Menu:FindFirstChild("Close")
		if Close then
			MenuController.Buttonize(Close, Close, HoverScale, ButtonOptions)
			Close.Activated:Connect(function()
				Menu.Visible = false
				PlayMenuSound("MenuCancel")
			end)
		end

		-- The icon follows the MENU rather than whoever closed it.
		--
		-- Updating it only where this controller opens and closes the panel left the open icon showing
		-- whenever something ELSE hid the frame - menu exclusivity closing it because another menu
		-- opened, or a respawn. Watching Visible means the icon cannot disagree with what is on screen.
		Menu:GetPropertyChangedSignal("Visible"):Connect(function()
			SetButtonIcon(Menu.Visible)
		end)

		-- Warmed off the main path, for the same reason the cache exists at all.
		task.spawn(function()
			local Ok, Value = pcall(function()
				return PlayerDataClient.Get(UpgradesConfig.StoreKey)
			end)
			if Ok and type(Value) == "table" then
				Levels = Value
				Refresh()
			end
		end)

		pcall(function()
			PlayerDataClient.BindToUpdate(UpgradesConfig.StoreKey):Connect(function(Value)
				Levels = type(Value) == "table" and Value or {}
				Refresh()
			end)
		end)

		-- REPAINT WHEN THE WALLET MOVES, not only when a level changes.
		--
		-- Greying a row out is a function of what the player can afford, and that changes constantly -
		-- every sale to the merchant, every gift. Without this a row stays grey while you stand there
		-- earning the money for it, and only comes back when something else happens to trigger a repaint.
		pcall(function()
			PlayerDataProxy.BindToUpdate("Wallet"):Connect(function()
				Refresh()
			end)
		end)

		BuildRows()
		BindBarButton()

		-- Refitted whenever the layout remeasures, so the canvas is right on the first open and stays
		-- right if the window is resized.
		local Layout = Hold and Hold:FindFirstChildOfClass("UIListLayout")
		if Layout then
			Layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(FitCanvas)
		end
		FitCanvas()

		-- Rebound whenever a fresh RivetUI appears, which is every respawn.
		PlayerGui.ChildAdded:Connect(function(Child)
			if Child.Name == "RivetUI" then
				task.defer(BindBarButton)
			end
		end)
	end)
end

return UpgradesController
