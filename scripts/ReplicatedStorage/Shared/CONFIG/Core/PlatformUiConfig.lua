-- PlatformUiConfig.lua
-- Per-platform adjustments to the authored UI, applied by Client.RIVET.UX.PlatformUiScaler.
--
-- Everything here targets CONSOLE. The UI is authored in viewport scale, so it already adapts to
-- any resolution - what it does not adapt to is a TV six to ten feet away, which needs two things
-- the authored layout cannot express:
--
--   1. SIZE. Proportionally identical UI has a much smaller apparent size across a living room
--      than on a desk monitor, so console gets a modest bump.
--   2. OVERSCAN. Many TVs crop the outermost few percent of the picture. Anything anchored hard to
--      a screen edge can be cut off entirely, which is why edge-anchored frames are pulled inward.

local PlatformUiConfig = {}

-- Master switch. Off leaves every platform with the authored layout.
PlatformUiConfig.Enabled = true

-- Top-level frames of these ScreenGuis are adjusted. Anything not listed is left alone.
PlatformUiConfig.TargetScreenGuis = {
	"GameUI",
	"RivetUI",
}

-- SIZE
--
-- Multiplied into each top-level frame's UIScale on console and reverted to the authored value on
-- any other platform. Kept deliberately modest: menus are already 0.52 of the viewport, and a large
-- bump pushes the wider ones past the screen edge rather than making them easier to read.
PlatformUiConfig.ConsoleScale = 1.15

-- OVERSCAN
--
-- Each top-level frame's POSITION scale is clamped into [SafeInset, 1 - SafeInset] on console.
-- Centred frames - which is every menu - land inside that band already and are not touched at all;
-- only genuinely edge-anchored HUD pieces move. 0.04 is a little inside the 5% that TVs are
-- historically allowed to crop.
PlatformUiConfig.SafeInset = 0.04

-- GAMEPAD CURSOR
--
-- How a controller player interacts with a menu at all. Without it, console can OPEN the achievements
-- menu and then do nothing in it: there is no pointer to move and no selection to shift, so the
-- Claim buttons are unreachable. Driven by Client.GAME.UX.GamepadCursorController.
--
-- The cursor is Roblox's own virtual pointer, so every button already wired with .Activated or
-- .MouseButton1Click works through it with no per-button code. That is the reason this UI has no
-- selection navigation anywhere - no Selectable wiring, no NextSelectionUp - and adding some now
-- would be a step backwards rather than forwards.
PlatformUiConfig.GamepadCursor = {
	Enabled = true,

	-- Bind B to close the open menu while the cursor is up. Console players expect it, and without
	-- it the only way out is to steer the pointer onto the Close button.
	CloseWithB = true,

	-- FREE CURSOR: double-tap to summon the pointer with no menu open, so a controller player can
	-- reach anything on screen rather than only what a menu put there. Double-tap rather than a single
	-- press because this key is easy to catch by accident and a cursor appearing unasked steals the
	-- stick from the camera.
	--
	-- ButtonSelect is View on Xbox and Share/Create on PlayStation. It is the only face or shoulder
	-- control this game does not already use - see MenuKeys below for the full list.
	FreeCursorKey = Enum.KeyCode.ButtonSelect,
	DoubleTapSeconds = 0.4,
}

-- WORLD BUTTONS ON A CONTROLLER
--
-- The processor panels and the bee hive are driven by ClickDetector.MouseClick, which needs a mouse.
-- A console player has none, so those machines were completely inert on a pad - the panel drew, the
-- PROCESS button lit up, and pressing anything did nothing. Client.GAME.UX.ConsoleActivateController
-- binds a button to whichever registered detector is nearest and in range instead.
PlatformUiConfig.GamepadActivate = {
	Enabled = true,

	-- ButtonX is X on Xbox and SQUARE on PlayStation - one KeyCode, and the glyph tables carry the
	-- right art for each. It was ButtonA until v3.8.78; A is the JUMP button, and taking it near a
	-- machine meant a console player could not jump there.
	--
	-- IT IS THE SAME KEY EVERY PROXIMITY PROMPT IN THIS GAME USES - all 29 of them, workers, boat
	-- seats, the lighthouse - which is why ConsoleActivateController refuses to bind while any prompt
	-- is on screen. A machine's range is 24 studs and a worker prompt's is 4, so without that rule the
	-- machine would sit on top of the prompt and eat the press.
	Key = Enum.KeyCode.ButtonX,

	-- Nearest-target search. Cheap - a handful of registered parts - but there is no reason to run it
	-- every frame, and the range it is testing is tens of studs wide.
	PollSeconds = 0.15,
}

-- MENUS OPENED DIRECTLY BY A BUTTON, rather than by steering the cursor onto their bar icon.
--
-- KEPT HERE SO EVERY GAMEPAD BINDING IN THE GAME CAN BE READ IN ONE PLACE, which is the only way to
-- check a new one against the others before it collides. That is not hypothetical: the world-activate
-- key had to move off ButtonA because A is jump, and then off a collision with all 29 proximity
-- prompts. The full list as it stands:
--
--   ButtonX  activate the nearest machine, and every ProximityPrompt in the game
--   ButtonB  close the open menu
--   ButtonA  jump, and exit a boat seat
--   ButtonY  open the inventory        <- this table
--   DPadUp   open the rewards/gift menu <- this table
--   ButtonSelect  double-tap for the free cursor (GamepadCursor.FreeCursorKey)
--   R2 / L2  boat throttle
--   Thumbstick1  boat steering
--   L1 / R1  cycle the inventory's Items filters, ONLY while the inventory is open on Items
--            (InventoryFilterKeys below, v3.9.256)
--   X / Y    Buy 1 / Buy 3 eggs, ONLY while the egg menu is open - sunk, so X does not also fire a
--            prompt and Y does not open the inventory (EggBuyKeys below, v3.9.432). E / R on a keyboard.
--   DPadRight  open / close the decoration build catalog <- this table (v3.9.481)
--   R2, DPadLeft, DPadUp, Y, B, L1 / R1  the build catalog's keys, ONLY while it is open - sunk, so
--            DPadUp does not also open the rewards menu nor Y the inventory (DecorationKeys below).
--
-- DPadUp IS ALSO WHAT MenuController BINDS FOR A BAR BUTTON NAMED "Pets". That bind is inert in this
-- game - it only fires for a menu living in RivetUI.Menus, which holds nothing but RIVET's examples -
-- so there is no clash today. If a Pets button is ever added, these two want reconciling.
PlatformUiConfig.MenuKeys = {
	Inventory = Enum.KeyCode.ButtonY,
	Rewards = Enum.KeyCode.DPadUp,
	-- The one D-pad direction nothing else used (v3.9.481).
	Decorations = Enum.KeyCode.DPadRight,
}

-- THE BUILD CATALOG ON A CONTROLLER (v3.9.481) [Marc: "add mobile and console support"]. Bound only while the
-- catalog is open, ABOVE the menu keys and sunk. Before this, D-pad up opened the rewards menu instead of
-- undoing: RewardsToggle holds it through ContextActionService, and DecorationController's own key handler
-- skips anything ContextActionService has taken (it arrives "processed").
--   Place   R2 - place the piece in hand, or pick up the one aimed at
--   Rotate  D-pad left        Undo  D-pad up        PickUp  Y - PICK UP / CANCEL
--   Back    B - put the piece down; with nothing in hand, close the catalog
--   Previous / Next  L1 / R1 - the category tabs
PlatformUiConfig.DecorationKeys = {
	Place = Enum.KeyCode.ButtonR2,
	Rotate = Enum.KeyCode.DPadLeft,
	Undo = Enum.KeyCode.DPadUp,
	PickUp = Enum.KeyCode.ButtonY,
	Back = Enum.KeyCode.ButtonB,
	Previous = Enum.KeyCode.ButtonL1,
	Next = Enum.KeyCode.ButtonR1,
	-- Master Builder's toggles (v3.9.486). D-pad down is Timber 2's clipping button; L2 is free while building
	-- (only a boat uses it), and Y - Timber 2's grid button - is PICK UP here.
	Clip = Enum.KeyCode.DPadDown,
	Grid = Enum.KeyCode.ButtonL2,
	Priority = 3000, -- above the menu keys' 2000; DecorationController's in-mode binds sit one above this
}

-- THE SHOULDER BUTTONS STEP THROUGH THE INVENTORY'S ITEMS FILTERS (v3.9.256): All -> Items -> Food &
-- Seeds -> Fish -> Potions -> All, R1 forward and L1 back. Bound only while the inventory is open on the
-- Items tab, and SUNK while bound, so the same press does not also reach anything behind the menu.
PlatformUiConfig.InventoryFilterKeys = {
	Previous = Enum.KeyCode.ButtonL1,
	Next = Enum.KeyCode.ButtonR1,
}

-- EGG SHORTCUTS (v3.9.432) [Marc: "add the 1x and 3x shortcuts"]. While the egg menu is open: One presses
-- the Gem BUY 1 (or the free egg's HATCH), Three the Gem BUY 3. Never the Robux buttons. Each button wears
-- its key on a CONTROLLER only (KeybindIconManager - the X / Y glyph); nothing on PC or touch - E / R
-- still work there, unlabelled (v3.9.454, Marc: "hide PC player keybinds from the eggs").
-- GuardSeconds: ignored this long after the menu opens, because E is also the key that OPENS it - a player
-- tapping E at the egg would otherwise open the menu and buy in one go.
PlatformUiConfig.EggBuyKeys = {
	One = { Enum.KeyCode.E, Enum.KeyCode.ButtonX },
	Three = { Enum.KeyCode.R, Enum.KeyCode.ButtonY },
	GuardSeconds = 0.5,
}

return PlatformUiConfig
