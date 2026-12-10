-- DecorationMenuController.luau
-- The decoration CATALOG, its HUD button and the placement prompt.
--
-- BLOXBURG-STYLE CATALOG (v3.9.477) [Marc: "can you redo the decorations UI like bloxburg's building ...
-- keep the style like the rest of the game" -> "no no keep the building the same, just change the UI ... the
-- main UI where they build"]. Replaces the v3.9.461 shop menu. ONLY THE UI CHANGED: placing, picking up,
-- buying and the camera are exactly DecorationController's as before.
--
-- THE FLOW: the Decor button opens the catalog along the bottom of the screen and the HUD steps aside (all
-- of RivetUI; no gem counter since v3.9.480). A tab per category, and a card per decoration with its
-- picture, name and how many you have spare (no price since v3.9.480 - buying gets its own UI). Pressing a
-- card puts it in your hand to place. NOTHING IS BOUGHT HERE (v3.9.486) [Marc: "you should not be able to buy
-- decorations yet with the current UI ... completely remove that feature"]: with none spare the press is
-- refused and says so. The catalog stays up while you place, so you can switch pieces; PICK UP, UNDO, CLIP,
-- GRID sit in its footer, EXIT closes it.
--
-- v3.9.486 [Marc: "port over ... enable clipping and more advanced building" from Timber 2]:
--   CLIP / GRID   Master Builder's toggles (DecorationController). Locked - the padlock - without the pass;
--                 pressing one then opens the purchase. Keys: Y / U, D-pad down / L2.
--   A FRIEND'S ISLAND   opened while standing on an island whose owner lets you decorate, the catalog builds
--                 THERE with THEIR decorations: the title says whose island, the counts are theirs.
--   TOUCH SCREENS   placing, rotating, undoing and DONE are the touch buttons round the jump button
--                 (DecorationController), so the prompt keeps only its hint line there.
--
-- BUILT FROM THE GAME'S OWN UI, never drawn in code:
--   GameUI.BuildMode.Catalog   a copy of the worker ConfigurePanel: its title tab says BUILD, the placed count
--                              sits where the level was, a Tabs row of copies of its DONE button, the scrolling
--                              Hold, and a footer of PICK UP / UNDO / EXIT made from its own buttons.
--   Catalog.Templates          CardTemplate (a copy of the worker picker's OptionTemplate, with the spare
--                              count and the tick for the piece in hand) and TabTemplate.
--   GameUI.DecorationPrompt    ROTATE / UNDO / DONE (and PLACE on phones), now just above the catalog.
--   RivetUI.GameBars.SettingsBar.Decor   the HUD button.
--   GameUI.Settings...Hold.BulldozeDecorations   BULLDOZE, in the Settings menu only (v3.9.470).
-- Buttons go through RIVET's MenuController.Buttonize and key glyphs through KeybindIconManager.
--
-- CONSOLE AND MOBILE (v3.9.481) [Marc: "add mobile and console support"]:
--   Console  D-pad right opens and closes the catalog. While it is open the build keys are bound ABOVE the
--            menu keys and sunk (PlatformUiConfig.DecorationKeys): R2 place / pick up, D-pad left rotate,
--            D-pad up undo, Y pick up, B put down then close, L1 / R1 the tabs. The footer buttons and the
--            tab row wear their keys. The pointer is on the catalog while browsing, gone while a piece is
--            in hand (that aims at the middle of the screen), and the catalog sits inside the TV safe area.
--   Mobile   on a phone the catalog was held to the screen's HEIGHT by its 3.5 aspect - about 106 px tall
--            on a landscape phone, its tabs 14 px. It is taller there (MOBILE_CATALOG_SIZE), nudged left
--            of the jump button. Tap to aim, PLACE to place, as before.
--   Both     the placement prompt follows the catalog's top edge, whatever size it is.
--   The device comes from LayoutController.GetProfile() (Phone / Desktop / Console) - the same answer every
--   other menu's layout uses - not from the last input, which flips a touchscreen laptop on every tap.
--
-- ALL SCALE (v3.9.482) [Marc: "we use scale for these new UI right?" ... "and not offset"]. Sizes, positions,
-- corners and padding are scale; the prompt's position and the row's scroll length are written in scale too.
-- The gaps between cards are NOT list padding - in a scrolling row a scale padding is measured against the
-- canvas, which grows with the cards (measured: 0.02 inflated a 17px gap to 53px) - so each card is a SLOT
-- (CardTemplate, invisible, its shape from the row's height) holding the visible BODY with the margins.
-- Strokes are the one thing Roblox only takes in pixels; LayoutController rescales those to the screen.
--
-- API:
--   DecorationMenuController.Start()
--   DecorationMenuController.Open() / .Close()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local GamepadService = game:GetService("GamepadService")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DecorationConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DecorationConfig"))
local DecorationUtils = require(Shared:WaitForChild("GAME"):WaitForChild("World"):WaitForChild("DecorationUtils"))
local PlatformUiConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("PlatformUiConfig"))
local RivetClient = script.Parent.Parent.Parent:WaitForChild("RIVET")
local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local KeybindIconManager = require(RivetClient:WaitForChild("UX"):WaitForChild("KeybindIconManager"))
local InputService = require(RivetClient:WaitForChild("Input"):WaitForChild("InputService"))
local DecorationController = require(script.Parent:WaitForChild("DecorationController"))
local ButtonSparkle = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ButtonSparkle"))
local LayoutController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("LayoutController"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local LocalPlayer = Players.LocalPlayer

local DecorationMenuController = {}

local HOVER_SCALE = 1.06
local BUTTON_OPTIONS = { IconRotation = false }
local IsStarted = false
local IsOpen = false
local Root, Catalog, Hold, TabsRow, CardTemplate, TabTemplate, Prompt, PlacedLabel
local Category = nil
local Cards = {} -- [Id] = card
local TabButtons = {} -- [Category] = tab
local DefaultCatalogSize, DefaultCatalogPosition
local HeaderLabel = nil

local KEYS_ACTION = "DecorBuildGamepad"
-- Timber 2's toggle badges (its Tools script's Images table).
local STATE_IMAGES = {
	Cross = "rbxassetid://15548695990",
	Checkmark = "rbxassetid://15548697030",
	Lock = "rbxassetid://15548694998",
}
local TOGGLE_ACTION = "DecorBuildToggleGamepad"
-- A phone's catalog: taller, and its centre nudged left so its right edge clears the jump button. On an
-- 844 x 390 phone: 624 x 178 px (was 371 x 106), tabs 24 px (14), cards 81 px (48), right edge 700 with the
-- jump button from 749; 773 vs 837 on a 932 x 430 phone, 849 vs 854 on a 1024 x 768 tablet.
local MOBILE_CATALOG_SIZE = UDim2.fromScale(0.74, 0.6)
local MOBILE_CATALOG_X = 0.46
-- The prompt's gap above the catalog, as a share of the catalog's height (clears the BUILD title tab).
local PROMPT_GAP = 0.1

local function PlaySound(Name)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(Name, true)
	if Template and Template:IsA("Sound") then
		local Sound = Template:Clone()
		Sound.Parent = SoundService
		Sound:Play()
		Sound.Ended:Once(function()
			Sound:Destroy()
		end)
	end
end

local function Buttonize(Holder, Callback)
	local Actual = Holder and Holder:FindFirstChild("ActualButton")
	if not Actual then
		return
	end
	MenuController.Buttonize(Actual, Holder:FindFirstChildOfClass("UIScale") or Holder, HOVER_SCALE, BUTTON_OPTIONS)
	Actual.Activated:Connect(Callback)
end

-- A still 3D view of a decoration, filling the card's icon. The models have no 2D icons yet. A fence shows
-- a run - post, segment, post - since what you place is only the post.
local function Preview(Target, Id)
	local Model, Size = DecorationUtils.GetShowcase(Id)
	if not Model then
		return
	end
	Target.Image = ""
	local Viewport = Instance.new("ViewportFrame")
	Viewport.Name = "Preview"
	Viewport.BackgroundTransparency = 1
	Viewport.Size = UDim2.fromScale(1, 1)
	Viewport.Ambient = Color3.fromRGB(210, 210, 210)
	Viewport.LightColor = Color3.new(1, 1, 1)
	Viewport.LightDirection = Vector3.new(-1, -2, -1)
	Model:Clone().Parent = Viewport
	local Camera = Instance.new("Camera")
	Camera.FieldOfView = 35
	local Radius = math.max(Size.X, Size.Y, Size.Z)
	local Focus = Vector3.new(0, Size.Y / 2, 0)
	-- Framed tight so the piece fills its card (v3.9.480).
	Camera.CFrame = CFrame.lookAt(Focus + Vector3.new(0.9, 0.75, 1.4).Unit * Radius * 1.7, Focus)
	Camera.Parent = Viewport
	Viewport.CurrentCamera = Camera
	Viewport.Parent = Target
end

local function SetGamepadCursor()
	if InputService.Platform ~= "Console" then
		return
	end
	-- The pointer while browsing; none while a piece is in hand, which aims at the middle of the screen.
	-- EnableGamepadCursor(Frame) is refused while the frame is not fully on screen (GamepadCursorController
	-- v3.9.256), so the whole-screen pointer is the fallback: a pad is never left without one.
	if IsOpen and DecorationController.GetMode() == "None" then
		pcall(function()
			GamepadService:EnableGamepadCursor(Catalog)
		end)
		if not GamepadService.GamepadCursorEnabled then
			pcall(function()
				GamepadService:EnableGamepadCursor(nil)
			end)
		end
	elseif GamepadService.GamepadCursorEnabled then
		pcall(function()
			GamepadService:DisableGamepadCursor()
		end)
	end
end

-- The catalog's size and place for the platform (see the header), and the prompt kept on its top edge.
local function PlacePrompt()
	if not Prompt or not Catalog or not Prompt.Parent then
		return
	end
	local Area = Prompt.Parent.AbsoluteSize
	if Area.X < 1 or Area.Y < 1 then
		return
	end
	local Origin = Prompt.Parent.AbsolutePosition
	local Top = Catalog.AbsolutePosition.Y - Origin.Y - Catalog.AbsoluteSize.Y * PROMPT_GAP
	local Centre = Catalog.AbsolutePosition.X + Catalog.AbsoluteSize.X / 2 - Origin.X
	Prompt.Position = UDim2.fromScale(Centre / Area.X, Top / Area.Y)
end

-- BuildMode's own UIScale. On a controller RIVET's PlatformUiScaler sets it to ConsoleScale (1.15), and
-- BuildMode is a full-screen frame anchored TOP-LEFT, so the scale grows it right and DOWN: the catalog's
-- bottom landed at 1.10 of the screen and its footer was off a TV (v3.9.569 LIVE HOTFIX) [Marc: "you can't
-- see bottom of the decoration building ui on console"]. Positions below are divided by it, so the catalog
-- lands where it should and keeps the bigger console size. Watched, because the scaler and this both react
-- to the same platform change in no fixed order.
local WatchedRootScale = nil
local ApplyLayout

local function RootScale()
	local Scale = Root and Root:FindFirstChildOfClass("UIScale")
	if Scale and Scale ~= WatchedRootScale then
		WatchedRootScale = Scale
		Scale:GetPropertyChangedSignal("Scale"):Connect(function()
			if IsOpen then
				ApplyLayout()
			end
		end)
	end
	return Scale and Scale.Scale > 0 and Scale.Scale or 1
end

ApplyLayout = function()
	if not Catalog or not DefaultCatalogSize then
		return
	end
	local Profile = LayoutController.GetProfile()
	local X, Y
	if Profile == "Phone" then
		Catalog.Size = MOBILE_CATALOG_SIZE
		X, Y = MOBILE_CATALOG_X, DefaultCatalogPosition.Y.Scale
	elseif Profile == "Console" then
		Catalog.Size = DefaultCatalogSize
		X, Y = DefaultCatalogPosition.X.Scale, 1 - (PlatformUiConfig.SafeInset or 0.04)
	else
		Catalog.Size = DefaultCatalogSize
		X, Y = DefaultCatalogPosition.X.Scale, DefaultCatalogPosition.Y.Scale
	end
	local Scale = RootScale()
	if Scale > 1 then
		-- Scaled up = a controller: keep the bottom inside the TV safe area too.
		Y = math.min(Y, 1 - (PlatformUiConfig.SafeInset or 0.04))
	end
	Catalog.Position = UDim2.fromScale(X / Scale, Y / Scale)
	PlacePrompt()
end

local function Refresh()
	if not Catalog then
		return
	end
	local Owned = DecorationController.GetOwned()
	local Mode, CurrentId = DecorationController.GetMode()
	for Id, Card in pairs(Cards) do
		local Count = Owned[Id] or 0
		local Body = Card.Body
		Card.Visible = DecorationConfig.Items[Id].Category == Category
		-- Only the amount, always shown - greyed when there are none (v3.9.480; buying gets its own UI).
		Body.Owned.Text = "x" .. Count
		local Faded = Count > 0 and 0 or 0.45
		Body.Owned.TextTransparency = Faded
		-- THE NAME AND THE PICTURE FADE WITH IT (v3.9.537) [Marc: "make inventory items that you dont have any of
		-- a bit transparent ... just like the numbering do the same with the letters"], so a piece you have none
		-- of reads as unavailable at a glance. Same 0.45 as the count.
		local NameLabel = Body:FindFirstChild("Label")
		if NameLabel then
			NameLabel.TextTransparency = Faded
		end
		local Picture = Body:FindFirstChild("Icon")
		local View = Picture and Picture:FindFirstChild("Preview")
		if View then
			View.ImageTransparency = Faded
		end
		Body.Check.Visible = Mode == "Place" and CurrentId == Id
	end
	for Name, Tab in pairs(TabButtons) do
		local Selected = Name == Category
		-- The green comes from the button's gradient. The tab you are ON is the DARKER green - pressed in - and
		-- the others are the light green you can press (v3.9.494) [Marc: "if you're on it it should be darker if
		-- ur not light green"].
		Tab.BackgroundTransparency = 0
		Tab.BackgroundColor3 = Selected and Color3.fromRGB(120, 120, 120) or Color3.new(1, 1, 1)
		local Label = Tab:FindFirstChild("TextLabel")
		if Label then
			Label.TextTransparency = 0
		end
	end
	-- PICK UP is the pet panel's red trash can since v3.9.489 [Marc: "for the pick up yellow button turn that
	-- to a red trash can image like for the pet"]: while it is the tool in hand its outline turns white.
	local PickUp = Catalog.Footer:FindFirstChild("PickUpButton")
	local PickUpStroke = PickUp and PickUp:FindFirstChildOfClass("UIStroke")
	if PickUpStroke then
		PickUpStroke.Color = Mode == "PickUp" and Color3.new(1, 1, 1)
			or (PickUp:GetAttribute("IdleStroke") or PickUpStroke.Color)
	end
	if PlacedLabel then
		-- The island owner's limit, published by the server (1000, or 2000 with Master Builder - v3.9.576).
		local Cap = tonumber(DecorationController.GetTargetOwner():GetAttribute(DecorationConfig.MaxAttribute or "DecorMax"))
		PlacedLabel.Text = string.format("%d / %d", DecorationController.GetPlacedCount(), Cap or DecorationConfig.MaxPlaced)
	end
	-- WHOSE ISLAND (v3.9.486): BUILD on your own, the owner's name on a friend's.
	if HeaderLabel then
		local Owner = DecorationController.GetTargetOwner()
		HeaderLabel.Text = Owner == LocalPlayer and "BUILD" or (string.upper(Owner.DisplayName) .. "'S ISLAND")
	end
	-- MASTER BUILDER'S TOGGLES, Timber 2's icons (v3.9.497) [Marc: "take the icons from t2 and use them instead
	-- of the text"]: the button shows its icon, and the corner badge its state exactly as Timber 2's does - the
	-- padlock without the pass, else a checkmark when the toggle is on (clipping on / grid snapping off) and a
	-- cross when it is off.
	local Owns = DecorationController.OwnsMasterBuilder()
	local ClipOn, FineOn = DecorationController.GetToggles()
	for Name, On in pairs({ ClipButton = ClipOn, GridButton = FineOn }) do
		local Button = Catalog.Footer:FindFirstChild(Name)
		local State = Button and Button:FindFirstChild("State")
		if State then
			State.Visible = true
			State.Image = not Owns and STATE_IMAGES.Lock or (On and STATE_IMAGES.Checkmark or STATE_IMAGES.Cross)
		end
	end
end

-- A card pressed: in hand to place. With none spare it is refused - StartPlacing says why - and nothing is
-- bought (v3.9.486; see the header).
local function OnCard(Id)
	local Mode, CurrentId = DecorationController.GetMode()
	if Mode == "Place" and CurrentId == Id then
		-- The piece already in hand: pressing it again puts it down.
		DecorationController.Stop()
		PlaySound("MenuCancel")
		return
	end
	PlaySound(DecorationController.StartPlacing(Id) and "Click" or "MenuCancel")
end

-- The row's scroll length, from the layout itself. AutomaticCanvasSize measured only about half of a long
-- row (cards are sized off the Hold's height), which left the last Props unreachable.
--
-- Written in SCALE (v3.9.482). A canvas scale is measured against the row's PARENT, not the row - measured:
-- CanvasSize 2 gave twice the catalog's inner width - which is the row's own width over its Size scale.
local function FitCanvas()
	local Layout = Hold:FindFirstChildOfClass("UIListLayout")
	local Reference = Hold.AbsoluteSize.X / math.max(Hold.Size.X.Scale, 0.01)
	if not Layout or Reference < 1 then
		return
	end
	Hold.AutomaticCanvasSize = Enum.AutomaticSize.None
	Hold.CanvasSize = UDim2.fromScale(Layout.AbsoluteContentSize.X / Reference, 0)
end

local function SelectCategory(Name)
	Category = Name
	Hold.CanvasPosition = Vector2.zero
	PlaySound("Click")
	Refresh()
end

-- L1 / R1: the tab before or after, round the ends.
local function CycleCategory(Step)
	local Order = {}
	for _, Name in ipairs(DecorationConfig.Categories) do
		if TabButtons[Name] then
			table.insert(Order, Name)
		end
	end
	if #Order == 0 then
		return
	end
	local At = table.find(Order, Category) or 1
	SelectCategory(Order[(At - 1 + Step) % #Order + 1])
end

local function TogglePickUp()
	if DecorationController.GetMode() == "PickUp" then
		DecorationController.Stop()
		PlaySound("MenuCancel")
	else
		DecorationController.StartPickUp()
		PlaySound("Click")
	end
end

local function BuildCatalog()
	-- Only categories that hold something get a tab.
	local Used = {}
	for _, Entry in pairs(DecorationConfig.Items) do
		Used[Entry.Category] = true
	end
	for Order, Name in ipairs(DecorationConfig.Categories) do
		if Used[Name] then
			local Tab = TabTemplate:Clone()
			Tab.Name = Name
			Tab.LayoutOrder = Order
			Tab.Visible = true
			Tab.TextLabel.Text = string.upper(Name)
			Tab.Parent = TabsRow
			TabButtons[Name] = Tab
			Category = Category or Name
			Buttonize(Tab, function()
				SelectCategory(Name)
			end)
		end
	end
	for Order, Id in ipairs(DecorationConfig.GetOrder()) do
		local Entry = DecorationConfig.Items[Id]
		-- The slot is laid out in the row; everything seen and pressed is its Body.
		local Card = CardTemplate:Clone()
		local Body = Card.Body
		Card.Name = Id
		Card.LayoutOrder = Order
		Card.Visible = true
		Body.Label.Text = Entry.DisplayName
		Preview(Body.Icon, Id)
		Card.Parent = Hold
		Cards[Id] = Card
		Buttonize(Body, function()
			task.spawn(OnCard, Id)
		end)
	end
end

-- RivetUI (the HUD) steps aside while the catalog is up, as Bloxburg's does. Re-applied to a new RivetUI
-- arriving after a respawn.
local function SetHudHidden(Hidden)
	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local RivetUI = PlayerGui and PlayerGui:FindFirstChild("RivetUI")
	if RivetUI and RivetUI:IsA("ScreenGui") then
		RivetUI.Enabled = not Hidden
	end
end

-- The build keys on a controller, while the catalog is open (PlatformUiConfig.DecorationKeys). Every press
-- is SUNK, so D-pad up does not also open the rewards menu nor Y the inventory, and B does not reach the
-- gamepad cursor's own close.
local function OnBuildKey(_, State, Input)
	if State ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Sink
	end
	local Keys = PlatformUiConfig.DecorationKeys
	local Key = Input.KeyCode
	local Mode = DecorationController.GetMode()
	if Key == Keys.Place then
		if Mode ~= "None" then
			task.spawn(DecorationController.Confirm)
		end
	elseif Key == Keys.Rotate then
		if Mode == "Place" then
			DecorationController.Rotate()
		end
	elseif Key == Keys.Undo then
		task.spawn(DecorationController.Undo)
	elseif Key == Keys.PickUp then
		TogglePickUp()
	elseif Key == Keys.Back then
		-- Out one step at a time: the piece in hand first, then the catalog.
		if Mode ~= "None" then
			DecorationController.Stop()
			PlaySound("MenuCancel")
		else
			DecorationMenuController.Close()
		end
	elseif Key == Keys.Previous then
		CycleCategory(-1)
	elseif Key == Keys.Next then
		CycleCategory(1)
	elseif Key == Keys.Clip or Key == Enum.KeyCode.Y then
		-- While browsing; with a piece in hand DecorationController's own bind (one priority up) takes it.
		DecorationController.ToggleClip()
	elseif Key == Keys.Grid or Key == Enum.KeyCode.U then
		DecorationController.ToggleFine()
	end
	return Enum.ContextActionResult.Sink
end

local function BindBuildKeys(Bound)
	if ContextActionService:GetBoundActionInfo(KEYS_ACTION).priorityLevel then
		ContextActionService:UnbindAction(KEYS_ACTION)
	end
	if not Bound then
		return
	end
	local Keys = PlatformUiConfig.DecorationKeys
	ContextActionService:BindActionAtPriority(KEYS_ACTION, OnBuildKey, false, Keys.Priority or 3000,
		Keys.Place, Keys.Rotate, Keys.Undo, Keys.PickUp, Keys.Back, Keys.Previous, Keys.Next,
		Keys.Clip or Enum.KeyCode.DPadDown, Keys.Grid or Enum.KeyCode.ButtonL2, Enum.KeyCode.Y, Enum.KeyCode.U)
end

function DecorationMenuController.Open()
	if IsOpen or not Root then
		return
	end
	IsOpen = true
	-- Your island, or the friend's you are standing on if they let you decorate (v3.9.486).
	DecorationController.RefreshTarget()
	Root.Visible = true
	SetHudHidden(true)
	ApplyLayout()
	Refresh()
	BindBuildKeys(true)
	SetGamepadCursor()
	-- Laid out a frame later: the pointer is bound to the catalog once it is really on screen.
	task.defer(function()
		PlacePrompt()
		SetGamepadCursor()
	end)
	PlaySound("MenuPopUp")
end

function DecorationMenuController.Close()
	if not IsOpen then
		return
	end
	IsOpen = false
	DecorationController.Stop()
	BindBuildKeys(false)
	Root.Visible = false
	SetHudHidden(false)
	-- Not SetGamepadCursor: that only acts on Console, and a pointer left on by a pad that has since
	-- gone back to the mouse would stay up.
	if GamepadService.GamepadCursorEnabled then
		pcall(function()
			GamepadService:DisableGamepadCursor()
		end)
	end
	PlaySound("MenuCancel")
end

-- What the hint line says: the platform's own word for placing, or why this spot will not do.
local function PlaceVerb()
	if InputService.Platform == "Mobile" then
		return "Tap to move, then PLACE"
	elseif InputService.Platform == "Console" then
		return "to place"
	end
	return "Click to place"
end

-- Fences say what they do (v3.9.464): the first post is "a fence post"; once the next one would build a
-- panel, "joins the fence".
local function FenceVerb(Joins)
	if (Joins or 0) > 0 then
		return PlaceVerb() .. " - joins the fence"
	end
	return PlaceVerb() .. " a fence post"
end

local function IsFenceMode()
	local Mode, Id = DecorationController.GetMode()
	return Mode == "Place" and DecorationConfig.Items[Id] ~= nil and DecorationConfig.Items[Id].Fence ~= nil
end

-- Colour: Bad (red), Clipped (Master Builder's purple, lightened to read on the island) or plain white.
local function SetHint(Text, Bad, Clipped)
	local Hint = Prompt and Prompt:FindFirstChild("Hint")
	if Hint then
		Hint.Text = Text
		Hint.TextColor3 = Bad and Color3.fromRGB(255, 110, 110)
			or (Clipped and Color3.fromRGB(205, 160, 255))
			or Color3.new(1, 1, 1)
	end
	local PlaceHint = Prompt and Prompt:FindFirstChild("PlaceHint")
	if PlaceHint then
		PlaceHint.Visible = not Bad and DecorationController.GetMode() == "Place"
	end
end

local function BindPrompt()
	for Name, Keys in pairs({
		Rotate = { Enum.KeyCode.DPadLeft, Enum.KeyCode.R },
		Undo = { Enum.KeyCode.DPadUp, Enum.KeyCode.F },
		Done = { Enum.KeyCode.ButtonB, Enum.KeyCode.Q },
	}) do
		local Holder = Prompt:FindFirstChild(Name)
		local Keybind = Holder and Holder:FindFirstChild("Keybind")
		if Keybind and Keybind:IsA("ImageLabel") then
			KeybindIconManager.BindImageToKeybind(Keybind, Keys, false)
		end
	end
	local PlaceImage = Prompt:FindFirstChild("PlaceHint") and Prompt.PlaceHint:FindFirstChild("Keybind")
	if PlaceImage and PlaceImage:IsA("ImageLabel") then
		KeybindIconManager.BindImageToKeybind(PlaceImage, { Enum.KeyCode.ButtonR2 }, false)
	end

	Buttonize(Prompt:FindFirstChild("Place"), function()
		task.spawn(DecorationController.Confirm)
	end)
	Buttonize(Prompt:FindFirstChild("Rotate"), DecorationController.Rotate)
	Buttonize(Prompt:FindFirstChild("Undo"), function()
		task.spawn(DecorationController.Undo)
	end)
	Buttonize(Prompt:FindFirstChild("Done"), function()
		DecorationController.Stop()
		PlaySound("MenuCancel")
	end)

	DecorationController.ModeChanged.Event:Connect(function(Mode)
		Prompt.Visible = Mode ~= "None"
		-- Whichever buttons apply, spread evenly across the prompt: PLACE (phones only), ROTATE, UNDO, DONE
		-- while placing; DONE alone, centred, in pick-up mode.
		local Shown = {}
		-- NONE OF THEM, ANYWHERE (v3.9.488) [Marc: "ok copy timber 2 then"]. Timber 2 never shows a control twice:
		-- rotate / undo / done are the key billboard beside the ghost on PC and console and the touch buttons
		-- round the jump button on phones; UNDO, CLIP and GRID are the catalog's footer. The prompt keeps only
		-- its hint line.
		for _, Name in ipairs({ "Place", "Rotate", "Undo", "Done" }) do
			local Button = Prompt:FindFirstChild(Name)
			if Button then
				local Show = false
				Button.Visible = Show
				if Show then
					table.insert(Shown, Button)
				end
			end
		end
		local Width = #Shown >= 4 and 0.24 or 0.3
		for Index, Button in ipairs(Shown) do
			Button.Size = UDim2.fromScale(Width, Button.Size.Y.Scale)
			Button.Position = UDim2.fromScale((Index - 0.5) / #Shown, Button.Position.Y.Scale)
		end
		if Mode == "Place" then
			SetHint(IsFenceMode() and FenceVerb(0) or PlaceVerb(), false)
		elseif Mode == "PickUp" then
			SetHint(InputService.Platform == "Mobile" and "Tap a decoration to pick it up"
				or InputService.Platform == "Console" and "Aim at a decoration, R2 to pick it up"
				or "Click a decoration to pick it up", false)
		end
		Refresh()
		SetGamepadCursor()
	end)
	DecorationController.StatusChanged.Event:Connect(function(Ok, Reason, Joins, Clipped)
		local Verb = IsFenceMode() and FenceVerb(Joins) or PlaceVerb()
		if Ok and Clipped then
			Verb ..= " - clipping through"
		end
		SetHint(Ok and Verb or (Reason or "Cannot place here"), not Ok, Ok and Clipped)
	end)
end

-- BULLDOZE on a button: the first press arms it ("SURE?"), a second within ARM_SECONDS does it. Returns
-- the disarm, for when the menu it lives in closes.
local ARM_SECONDS = 3
local function BindBulldoze(Holder, Idle)
	local Label = Holder and Holder:FindFirstChild("TextLabel")
	local ArmedAt = nil
	local function Disarm()
		ArmedAt = nil
		if Label then
			Label.Text = Idle
		end
	end
	Buttonize(Holder, function()
		if ArmedAt and os.clock() - ArmedAt <= ARM_SECONDS then
			Disarm()
			local Result = DecorationController.Bulldoze()
			PlaySound(Result.Ok and "Upgrade_X" or "MenuCancel")
			Refresh()
			return
		end
		local Stamp = os.clock()
		ArmedAt = Stamp
		if Label then
			Label.Text = "Sure?"
		end
		task.delay(ARM_SECONDS, function()
			if ArmedAt == Stamp then
				Disarm()
			end
		end)
	end)
	return Disarm
end

-- RivetUI is rebuilt on every respawn, so the bar button is bound again each time - on the NEW RivetUI
-- arriving (PlayerGui.ChildAdded), not on CharacterAdded, which can fire while the old one is still
-- parented. Each button is bound once.
local BoundButtons = setmetatable({}, { __mode = "k" })

-- THE DECOR SHOP UNLOCKS THE CATALOG (v3.9.545) - DecorationConfig.ShopModelName on your own island's land.
local function ShopUnlocked()
	local Name = DecorationConfig.ShopModelName
	if not Name then
		return true
	end
	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	return Land ~= nil and Land:FindFirstChild(Name, true) ~= nil
end

-- The one way the button and the D-pad open or close the catalog. Opening waits Delay seconds, so the HUD
-- button's sparkle is seen before opening hides the HUD; a second press in that gap is ignored.
local OpenPending = false
local function Toggle(Delay)
	if IsOpen then
		DecorationMenuController.Close()
		return
	end
	if OpenPending then
		return
	end
	-- Your own island needs its shop; a friend's island you may decorate does not (RefreshTarget picks it).
	if DecorationController.RefreshTarget() == LocalPlayer and not ShopUnlocked() then
		pcall(function()
			ToastsService:SpawnNotification(DecorationConfig.LockedMessage or "Unlock the Decor Shop first!", 3,
				Color3.fromRGB(255, 75, 78))
		end)
		return
	end
	if not Delay or Delay <= 0 then
		DecorationMenuController.Open()
		return
	end
	OpenPending = true
	task.delay(Delay, function()
		OpenPending = false
		DecorationMenuController.Open()
	end)
end

local function BindHudButton()
	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local RivetUI = PlayerGui:WaitForChild("RivetUI", 15)
	local Bar = RivetUI and RivetUI:WaitForChild("GameBars", 10)
	Bar = Bar and Bar:WaitForChild("SettingsBar", 10)
	local Button = Bar and Bar:WaitForChild("Decor", 10)
	local Actual = Button and Button:WaitForChild("ActualButton", 10)
	if not Actual or RivetUI.Parent ~= PlayerGui or BoundButtons[Actual] then
		return
	end
	BoundButtons[Actual] = true
	MenuController.Buttonize(Actual, Button, HOVER_SCALE, BUTTON_OPTIONS)
	-- D-pad right's glyph, top left of the icon like the Inventory and Rewards buttons'; authored on the button
	-- in StarterGui, shown on a controller only by KeybindIconManager (v3.9.569 LIVE HOTFIX) [Marc: "the
	-- shortcut glpyh is also missing"].
	local Glyph = Button:FindFirstChild("KeybindGlyph")
	if Glyph and Glyph:IsA("ImageLabel") and PlatformUiConfig.MenuKeys.Decorations then
		KeybindIconManager.BindImageToKeybind(Glyph, { PlatformUiConfig.MenuKeys.Decorations }, false)
	end
	Actual.Activated:Connect(function()
		-- THE SPARKLE (v3.9.545): the lighthouse buttons' burst plus the bar buttons' stars. It used to fire as the
		-- catalog opened and hid the HUD in the same frame, so it was never seen.
		pcall(MenuController.Sparkles, Button, 10)
		pcall(ButtonSparkle.Burst, Button, 5, 0.5)
		Toggle(tonumber(DecorationConfig.OpenDelaySeconds) or 0.15)
	end)
end

function DecorationMenuController.Start()
	if IsStarted or DecorationConfig.Enabled == false then
		return
	end
	IsStarted = true

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		Root = GameUI and GameUI:WaitForChild("BuildMode", 20)
		Prompt = GameUI and GameUI:WaitForChild("DecorationPrompt", 20)
		if not Root or not Prompt then
			warn("[DecorationMenu] GameUI.BuildMode / DecorationPrompt missing")
			return
		end
		Root.Visible = false
		Prompt.Visible = false
		-- The v3.9.461 shop menu is retired; kept shut in case anything still points at it.
		local OldMenu = GameUI:FindFirstChild("DecorationMenu")
		if OldMenu then
			OldMenu.Visible = false
		end

		Catalog = Root:WaitForChild("Catalog")
		Hold = Catalog:WaitForChild("Hold")
		TabsRow = Catalog:WaitForChild("Tabs")
		PlacedLabel = Catalog:FindFirstChild("PlacedLabel")
		local Templates = Catalog:WaitForChild("Templates")
		CardTemplate = Templates:WaitForChild("CardTemplate")
		TabTemplate = Templates:WaitForChild("TabTemplate")
		BuildCatalog()
		local Layout = Hold:FindFirstChildOfClass("UIListLayout")
		if Layout then
			Layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(FitCanvas)
		end
		FitCanvas()

		local Footer = Catalog:WaitForChild("Footer")
		HeaderLabel = Catalog:FindFirstChild("Header")
		Buttonize(Footer:FindFirstChild("PickUpButton"), TogglePickUp)
		Buttonize(Footer:FindFirstChild("UndoButton"), function()
			task.spawn(DecorationController.Undo)
		end)
		Buttonize(Footer:FindFirstChild("ClipButton"), function()
			PlaySound(DecorationController.ToggleClip() and "Click" or "MenuCancel")
		end)
		Buttonize(Footer:FindFirstChild("GridButton"), function()
			PlaySound(DecorationController.ToggleFine() and "Click" or "MenuCancel")
		end)
		Buttonize(Footer:FindFirstChild("ExitButton"), DecorationMenuController.Close)

		-- Each key wears its glyph on a controller only; KeybindIconManager hides them everywhere else.
		local Keys = PlatformUiConfig.DecorationKeys
		for Name, Key in pairs({
			PickUpButton = Keys.PickUp,
			UndoButton = Keys.Undo,
			ClipButton = Keys.Clip,
			GridButton = Keys.Grid,
			ExitButton = Keys.Back,
		}) do
			local Holder = Footer:FindFirstChild(Name)
			local Image = Holder and Holder:FindFirstChild("Keybind")
			if Image and Image:IsA("ImageLabel") and Key then
				KeybindIconManager.BindImageToKeybind(Image, { Key }, false)
			end
		end
		for Name, Key in pairs({ PreviousKey = Keys.Previous, NextKey = Keys.Next }) do
			local Image = TabsRow:FindFirstChild(Name)
			if Image and Image:IsA("ImageLabel") then
				KeybindIconManager.BindImageToKeybind(Image, { Key }, false)
			end
		end

		DefaultCatalogSize, DefaultCatalogPosition = Catalog.Size, Catalog.Position
		Catalog:GetPropertyChangedSignal("AbsolutePosition"):Connect(PlacePrompt)
		Catalog:GetPropertyChangedSignal("AbsoluteSize"):Connect(PlacePrompt)
		InputService.PlatformChanged:Connect(function()
			if IsOpen then
				ApplyLayout()
				SetGamepadCursor()
			end
		end)
		-- A rotation or a resized window can change the profile (LayoutController reads the screen's short side).
		local function WatchViewport()
			local Camera = workspace.CurrentCamera
			if Camera then
				Camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
					if IsOpen then
						ApplyLayout()
					end
				end)
			end
		end
		WatchViewport()
		workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(WatchViewport)

		-- D-pad right opens and closes the catalog from anywhere, like Y the inventory.
		ContextActionService:BindAction(TOGGLE_ACTION, function(_, State)
			if State ~= Enum.UserInputState.Begin then
				return Enum.ContextActionResult.Pass
			end
			Toggle(0)
			return Enum.ContextActionResult.Sink
		end, false, PlatformUiConfig.MenuKeys.Decorations)

		-- BULLDOZE lives in the Settings menu's row only (v3.9.470).
		local Settings = GameUI:FindFirstChild("Settings")
		local Row = Settings and Settings:FindFirstChild("BulldozeDecorations", true)
		if Row then
			local DisarmRow = BindBulldoze(Row:FindFirstChild("Action"), "Bulldoze")
			Settings:GetPropertyChangedSignal("Visible"):Connect(DisarmRow)
		end

		-- The target island's inventory and placed count, its owner, and the toggles all repaint the catalog.
		for _, Event in ipairs({ DecorationController.OwnedChanged, DecorationController.TargetChanged,
			DecorationController.TogglesChanged }) do
			Event.Event:Connect(function()
				if IsOpen then
					Refresh()
				end
			end)
		end
		BindPrompt()
		Refresh()

		BindHudButton()
		PlayerGui.ChildAdded:Connect(function(Child)
			if Child.Name == "RivetUI" then
				-- A respawn while the catalog is up: the new HUD stays hidden behind it.
				if IsOpen and Child:IsA("ScreenGui") then
					Child.Enabled = false
				end
				task.defer(BindHudButton)
			end
		end)
	end)
end

return DecorationMenuController
