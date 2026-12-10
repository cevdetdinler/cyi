-- GamepadCursorController.luau
-- Gives a controller player a pointer while a menu is open, and B to close it.
--
-- WHY THIS EXISTS. Console could open the achievements menu and then do NOTHING in it - no cursor,
-- no selection, no bound actions. Measured with a menu open: GamepadCursorEnabled false,
-- GuiService.SelectedObject nil, and every ContextActionService bind belonging to Roblox rather than
-- to this game. The Claim buttons were simply unreachable on a pad.
--
-- The cause was that the ONLY EnableGamepadCursor call in the place sits inside
-- MenuController.OpenUI, and this game's menus never call it - they live in GameUI and their
-- controllers write Visible directly. The console support ported from Timber 2 landed on a code path
-- this game does not use. Timber 2 worked because all of its menus did go through its OpenUI.
--
-- THE CURSOR IS ROBLOX'S OWN VIRTUAL POINTER, which is what makes this small: every button already
-- wired with .Activated or .MouseButton1Click works through it with no per-button code. There is
-- deliberately no selection navigation in this UI - no Selectable wiring, no NextSelectionUp - and
-- this is the alternative to building it.
--
-- API:
--   GamepadCursorController.Start()
--   GamepadCursorController.IsShowing() -> boolean
--
-- Config: PlatformUiConfig.GamepadCursor - Enabled, CloseWithB.

local ContextActionService = game:GetService("ContextActionService")
local GamepadService = game:GetService("GamepadService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlatformUiConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("PlatformUiConfig"))
local MenuState = require(script.Parent:WaitForChild("MenuState"))
local InputService = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("Input"):WaitForChild("InputService"))
local KeybindIconManager = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("KeybindIconManager"))

local CLOSE_ACTION = "GameMenuCloseGamepad"
local FREE_CURSOR_ACTION = "GameFreeCursorGamepad"

local GamepadCursorController = {}

local IsStarted = false
local IsShowing = false

-- The player has asked for the pointer with no menu open. Held separately from IsShowing because a
-- menu opening and closing on top of it must not take it away again.
local FreeCursor = false
local LastFreeTap = 0

function GamepadCursorController.IsShowing()
	return IsShowing
end

local function Settings()
	return PlatformUiConfig.GamepadCursor or {}
end

local function IsConsole()
	return InputService.Platform == "Console"
end

-- Forward-declared: BindBackButton calls it to dismiss the free cursor, and is defined above it.
local Sync

local function Hide()
	if ContextActionService:GetBoundActionInfo(CLOSE_ACTION) then
		ContextActionService:UnbindAction(CLOSE_ACTION)
	end

	if not IsShowing then
		return
	end
	IsShowing = false

	-- Asked rather than assumed: something else may have turned it off already, and disabling a
	-- cursor that is not on logs a warning.
	if GamepadService.GamepadCursorEnabled then
		GamepadService:DisableGamepadCursor()
	end
end

-- THE CLOSE BUTTON *BECOMES* THE B GLYPH ON A PAD, rather than wearing one as a badge.
--
-- A console player is not clicking that X - the button is what B does, so on a pad it should look
-- like B and nothing else. On a mouse it stays the authored X.
--
-- THE MANAGER CANNOT BE BOUND TO THE CLOSE BUTTON DIRECTLY, which is the whole reason for the
-- resolver below. BindImageToKeybind sets Visible as well as Image, and it hides an image it has no
-- art for - so binding the Close itself would make the close button VANISH on PC, where ButtonB has
-- no keyboard glyph.
--
-- So a zero-sized ImageLabel is bound instead and used purely as a lookup: the manager fills in its
-- Image and toggles its Visible exactly as it would for a real glyph, and the Close button mirrors
-- that. This borrows the manager's whole platform decision - including the Xbox-versus-PlayStation
-- check - without duplicating any of it here, and without RIVET needing a new accessor.
local AuthoredCloseArt = {}

local function BindCloseArt(Menu)
	local Close = Menu:FindFirstChild("Close")
	if not Close or not (Close:IsA("ImageButton") or Close:IsA("ImageLabel")) then
		return
	end
	if Close:FindFirstChild("KeybindResolver") then
		return
	end

	-- Captured before anything is swapped in, so the X can always be put back exactly.
	if AuthoredCloseArt[Close] == nil then
		AuthoredCloseArt[Close] = Close.Image
	end

	local Resolver = Instance.new("ImageLabel")
	Resolver.Name = "KeybindResolver"
	Resolver.BackgroundTransparency = 1
	Resolver.BorderSizePixel = 0
	-- Draws nothing at all. It exists to be written to, not to be seen.
	Resolver.Size = UDim2.fromOffset(0, 0)
	Resolver.ImageTransparency = 1
	Resolver.Visible = false
	Resolver.Parent = Close

	local function Mirror()
		if not Close.Parent then
			return
		end

		local Wanted = AuthoredCloseArt[Close]
		if Resolver.Visible and Resolver.Image ~= "" then
			Wanted = Resolver.Image
		end

		if Close.Image ~= Wanted then
			Close.Image = Wanted
		end
	end

	-- BOTH signals. Visible flips on a platform change, but Image also changes on its own when a
	-- player swaps an Xbox pad for a PlayStation one without ever leaving "Console".
	Resolver:GetPropertyChangedSignal("Visible"):Connect(Mirror)
	Resolver:GetPropertyChangedSignal("Image"):Connect(Mirror)
	Close.Destroying:Connect(function()
		AuthoredCloseArt[Close] = nil
	end)

	KeybindIconManager.BindImageToKeybind(Resolver, { Enum.KeyCode.ButtonB }, false)
	Mirror()
end

local function BindBackButton()
	if Settings().CloseWithB == false then
		return
	end

	-- B BACKS OUT OF WHATEVER IS UP. With a menu open that means closing it; with only the free
	-- cursor up it means dismissing the cursor. One key, one meaning - the player is not asked to
	-- remember which state they are in.
	--
	-- Visible = false is how this game closes a menu - MenuExclusivity closes rivals exactly that way
	-- - so B does the same thing rather than reaching for a Close button that not every menu has.
	ContextActionService:BindAction(CLOSE_ACTION, function(_, State)
		if State ~= Enum.UserInputState.Begin then
			return
		end

		local Current = MenuState.GetOpenMenu()
		if Current and Current.Parent then
			Current.Visible = false
			return
		end

		FreeCursor = false
		Sync()
	end, false, Enum.KeyCode.ButtonB)
end

-- Whether a frame is on screen and laid out - what EnableGamepadCursor(Frame) demands. Measured against
-- the viewport with the top-bar inset allowed for, since AbsolutePosition is taken below it.
local function OnScreen(Frame)
	local Camera = workspace.CurrentCamera
	if not (Camera and Frame and Frame.Parent and Frame.Visible) then
		return false
	end
	local Size, Pos = Frame.AbsoluteSize, Frame.AbsolutePosition
	if Size.X < 1 or Size.Y < 1 then
		return false
	end
	local Inset = game:GetService("GuiService"):GetGuiInset()
	local View = Camera.ViewportSize
	return Pos.X >= -1 and Pos.Y + Inset.Y >= -1
		and Pos.X + Size.X <= View.X + 1 and Pos.Y + Inset.Y + Size.Y <= View.Y + 1
end

-- Bumped on every Show, so a fallback left over from an earlier menu cannot act on a later one.
local ShowToken = 0

local function Show(Menu)
	IsShowing = true
	ShowToken += 1
	local Token = ShowToken

	-- NEVER LEAVE A PAD WITHOUT A POINTER (v3.9.256). EnableGamepadCursor(Menu) is REFUSED - with only a
	-- warning, "Cannot set GamepadService.EnableGamepadCursor ... outside the viewport" (~209 live rows:
	-- Merchant, Workers, Axe/Pickaxe upgrade) - when the frame is not fully on screen at that instant,
	-- and the player was then left in the menu with NO cursor. (RIVET 1.13.45 fixed the same call in
	-- MenuController.OpenUI, but this game's menus never go through OpenUI - this is the call they hit.)
	--
	-- So: bind to the menu only once it is on screen, giving it a few frames to settle; if it still is
	-- not, or the bind did not take, fall back to a WHOLE-SCREEN pointer. Less tidy than one corralled to
	-- the menu, but the player can always act - and the warning stops, since the refused call is no
	-- longer made.
	if Menu then
		task.spawn(function()
			local Deadline = os.clock() + 0.5
			while not OnScreen(Menu) and os.clock() < Deadline do
				task.wait()
				if Token ~= ShowToken or not IsShowing then
					return
				end
			end

			if OnScreen(Menu) then
				pcall(function()
					GamepadService:EnableGamepadCursor(Menu)
				end)
			end
			if Token == ShowToken and IsShowing and not GamepadService.GamepadCursorEnabled then
				pcall(function()
					GamepadService:EnableGamepadCursor(nil)
				end)
			end
		end)
		BindBackButton()
		return
	end

	-- Bound to the MENU where there is one, so the pointer starts on the thing that just opened
	-- rather than wherever it was left. Re-called on a switch between menus for the same reason.
	--
	-- With NO menu - the free cursor - it is bound to nothing, which is what lets the pointer reach
	-- the whole screen instead of being corralled into one frame.
	--
	-- PASS THE NIL, DO NOT DROP THE ARGUMENT. EnableGamepadCursor(nil) is accepted and means "the
	-- whole screen"; EnableGamepadCursor() with no argument at all throws "Argument 1 missing or
	-- nil". Tested both. A refactor that tidies away the seemingly redundant parameter breaks the
	-- free cursor and nothing else.
	GamepadService:EnableGamepadCursor(Menu)
	BindBackButton()
end

function Sync()
	if Settings().Enabled == false then
		return
	end

	local Menu = MenuState.GetOpenMenu()

	-- ATTACHED REGARDLESS OF PLATFORM, unlike the cursor itself. KeybindIconManager hides the image
	-- off-console anyway, so building it on every device costs one hidden ImageLabel per menu and
	-- means the hint exists the instant a controller is picked up - rather than only appearing after
	-- the player closes and reopens the menu they are already looking at.
	if Menu then
		BindCloseArt(Menu)
	end

	if not IsConsole() then
		-- A mouse player has a real pointer, so a leftover free-cursor request is meaningless and
		-- would otherwise still be waiting the next time they picked a controller up.
		FreeCursor = false
		Hide()
		return
	end

	-- A MENU WINS OVER THE FREE CURSOR, because binding the pointer to the menu is what puts it on
	-- the thing that just opened. The free request survives underneath, so dismissing the menu hands
	-- the loose pointer back rather than taking it away.
	if Menu then
		Show(Menu)
		return
	end

	if FreeCursor then
		Show(nil)
		return
	end

	Hide()
end

-- DOUBLE-TAP, not a single press. This key is easy to catch by accident, and a cursor appearing
-- unasked takes the stick away from the camera mid-game.
local function HandleFreeCursorTap()
	if not IsConsole() then
		return
	end

	local Now = os.clock()
	local Window = tonumber(Settings().DoubleTapSeconds) or 0.4

	if (Now - LastFreeTap) <= Window then
		-- Reset rather than left in place, so a third tap starts a fresh pair instead of toggling
		-- again off the second one.
		LastFreeTap = 0
		FreeCursor = not FreeCursor
		Sync()
		return
	end

	LastFreeTap = Now
end

function GamepadCursorController.Start()
	if IsStarted then
		return
	end
	if Settings().Enabled == false then
		return
	end

	IsStarted = true
	InputService.Start()
	MenuState.Start()

	MenuState.Changed:Connect(Sync)

	local FreeKey = Settings().FreeCursorKey
	if FreeKey then
		-- Bound for the whole session rather than only while something is open: the point of it is to
		-- summon a pointer when there is nothing on screen to summon one from.
		ContextActionService:BindAction(FREE_CURSOR_ACTION, function(_, State)
			if State == Enum.UserInputState.Begin then
				HandleFreeCursorTap()
			end
		end, false, FreeKey)
	end

	-- ALSO ON PLATFORM CHANGE, not only on menu change. A player who puts the controller down
	-- mid-menu should lose the pointer, and one who picks it up mid-menu should gain it - without
	-- this, either state persists until the menu is closed and reopened.
	InputService.PlatformChanged:Connect(Sync)

	Sync()
end

return GamepadCursorController
