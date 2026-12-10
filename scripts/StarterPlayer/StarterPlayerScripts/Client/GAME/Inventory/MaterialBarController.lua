-- MaterialBarController.luau
-- Drives the gathered-material AND currency readouts in RIVET's WalletBar.
--
-- Materials are INVENTORY items (Shared.CONFIG.Content.ItemCatalog), not Wallet currencies, so RIVET's
-- TopBarController cannot show them - that controller only reads the Wallet profile key. This is the
-- GAME-side counterpart, reading the same replicated inventory the rest of the game uses.
--
-- IT ALSO OWNS THE CASH ROW, which RIVET cannot currently fill. TopBarController resolves its labels
-- with a NON-recursive ClampingFrame:FindFirstChild("Cash"), but this game's bar nests each label
-- inside its icon row as ClampingFrame.CashHold.Cash, so that lookup returns nil and the Cash text was
-- never updated - it just kept whatever placeholder the UI was authored with. Rather than patch RIVET
-- (framework code, and other games may rely on the flat layout), the row is driven here through the
-- same <Name>Hold.<Name> contract the material rows already use. TopBarController still owns the
-- bar's VISIBILITY and is otherwise untouched; its Cash write is a silent no-op.
--
-- UNLOCK GATING
--   A row marked RequiresUnlock stays hidden until its item appears in the replicated
--   "MaterialsUnlocked" profile key, which the server writes the first time the player obtains it.
--   Starting materials and currencies are shown unconditionally.
--
-- UI CONTRACT:
--   RivetUI.GameBars.WalletBar.ClampingFrame.<Name>Hold.<Name>  (TextLabel)
--   Rows are cloned from CashHold, so they inherit the row sizing, font and stroke automatically.
--   A missing row is skipped silently rather than erroring, so the bar can be re-authored freely.
--
-- COLLAPSE
--   The bar shows at most CollapsedMaterialCount materials until the player expands it, on EVERY
--   device - this is a shape decision, not a mobile one, so it deliberately does not go through
--   LayoutConfig. The same plus glyph is rotated 45 degrees to read as a close when expanded, which
--   is why there is one asset rather than two.
--
--   THE TOGGLE IS DOCKED, NOT SCROLLED. It began as an ordinary grid cell inside MaterialScroll,
--   which laid it out for free but meant a scrolling list could carry it off screen - and it is the
--   control that gets the player back OUT of the expanded state, so losing it is the one thing that
--   must not happen. It now lives on ClampingFrame in its own row directly under the scroller, sized
--   and columned from the SAME UIGridLayout numbers the materials use, so it still lines up with the
--   column above it at any viewport. See ApplyTogglePlacement.
--
--   ROW VISIBILITY HAS EXACTLY ONE OWNER, and it is this module. An earlier attempt put collapse in
--   its own controller, which then fought Apply() below - every inventory update reasserted unlock
--   visibility and un-collapsed the bar. Rank is computed over UNLOCKED rows in TrackedItems order,
--   so the four shown are the four the grid would draw first.
--
-- TOUCH PASSTHROUGH
--   The bar sits over the thumbstick, and the problem was never the overlap - it was that the region
--   CONSUMED the touch. MaterialScroll is a ScrollingFrame, so a thumb drag scrolled the resource
--   list instead of walking, and CashHold is an ImageButton that swallowed the tap that started it.
--   Nothing is bound to either, so both are made inert at bind time.
--
--   DO NOT "FIX" THIS BAR BY SWITCHING ScrollingEnabled BACK ON. The scroller was already there and
--   turning it off IS the joystick fix: on touch the topmost GuiObject under the finger claims the
--   drag, so a live scroller over the lower-left claims it before the thumbstick ever sees it, and
--   no property gives you scroll-and-passthrough. Scrolling is therefore allowed only when the bar
--   is EXPANDED - a deliberate "I am reading my wallet" moment rather than a moment spent walking -
--   AND only when the content genuinely overflows its frame. With today's eight materials it never
--   overflows, so in practice nothing scrolls and the collapsed bar is inert exactly as before.
--
--   These are RUNTIME writes to RIVET-authored instances - no RIVET script and no authored instance
--   is edited - and they are re-applied on every respawn along with the rows.
--
-- GEOMETRY
--   THE BAR IS SIZED IN UNITS OF SCREEN WIDTH BUT BOUNDED BY SCREEN HEIGHT, and that single fact was
--   the whole mobile bug. WalletBar is square by UIAspectRatioConstraint with DominantAxis = Width
--   and Size.X = 0.0782, ClampingFrame is 4.2 of the bar's height, and MaterialScroll is anchored at
--   the TOP and overhangs its parent's bottom by 22%. So the list stands 0.328 * ViewportX tall -
--   0.79 of the screen at 16:9, but 0.98 at 20:9 and past the bottom edge on a phone, which is where
--   the expand toggle went missing. A fixed multiplier fixes one aspect ratio and breaks the next,
--   so ClampingFrame's height is CLAMPED from the live viewport instead (MaxListHeightScale).
--
--   THE LIST ALSO GROWS UPWARD now: the scroller is bottom-anchored and the grid bottom-aligned, so
--   the BOTTOM EDGE holds still and the block extends up into the empty band above rather than down
--   into the thumbstick corner. Measured: expanding from 4 materials to 8 leaves the toggle on
--   exactly the same pixel and pushes the materials up two rows. The toggle not moving is the
--   property that matters - it is the tap target, and the finger that opened the list is still over
--   it. That is why growth direction is fixed here and not in LayoutConfig: it is not a phone
--   behaviour, and an ultrawide desktop overflows too.
--
--   BOTTOM ALIGNMENT IS ONLY SAFE WHILE THE CONTENT FITS. AutomaticCanvasSize measures the canvas
--   DOWNWARD from the scroller's top edge, but VerticalAlignment = Bottom lays the block out from the
--   bottom edge UPWARD - so the moment the content is taller than the frame, the first rows are placed
--   at NEGATIVE canvas coordinates. They are clipped, and CanvasPosition cannot go below zero, so no
--   amount of scrolling reaches them: they are simply gone. Measured at 12 cells - LogsHold sat at
--   y 155.9..214.2 against a window starting at 214.2, and scrolling only pushed it further away.
--   That is why the alignment is now CHOSEN from the content height (ApplyListAlignment): Bottom while
--   it fits, which is what makes the list grow upward, and Top the moment it overflows, at which point
--   the block already fills the frame top to bottom so there is no upward growth left to preserve and
--   the overflow becomes scrollable in the ordinary direction.
--
--   THE CASH CHIP RIDES ON TOP OF THE LIST. It is authored top-anchored at a FIXED height (clamp
--   scale 0.02 -> 0.19), which was fine while the list only grew downward. Growing upward drove the
--   content top to -0.176 and straight through it. So the chip is no longer positioned by hand: it
--   is placed relative to the TOP OF THE LAID-OUT CONTENT every time that content changes, which
--   keeps it clear at any row count and puts it back to roughly its authored height when collapsed.
--   Driven off UIGridLayout.AbsoluteContentSize rather than a cell count, so it reacts to any cause
--   of the list changing size - expand, collapse, or a material unlocking.
--
--   ONE OWNER PER INSTANCE. LayoutController owns WalletBar.Size (its phone SizeMultiply); this
--   module owns everything INSIDE ClampingFrame. The clamp reads WalletBar.AbsoluteSize live, so it
--   already carries whatever LayoutController applied and the two never have to agree on a number.
--
-- API:
--   MaterialBarController.Start()
--   MaterialBarController.SetExpanded(Expanded: boolean)
--   MaterialBarController.IsExpanded(): boolean
--
-- RESPAWN
--   RivetUI has ResetOnSpawn = true, so the bar is destroyed and re-cloned every time the player
--   dies. The rows bound here point at the OLD labels after that and silently stop updating, which
--   left Cash, Logs and Planks frozen on whatever they read at the moment of death. Bindings are
--   therefore re-run whenever a fresh RivetUI appears, matching how RIVET's own TopBarController
--   rebinds its wallet bar.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local InventoryClient = require(RivetClient:WaitForChild("Inventory"):WaitForChild("InventoryClient"))
local PlayerDataClient = require(RivetClient:WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local InventoryHintController = require(script.Parent:WaitForChild("InventoryHintController"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
-- Pickup effects (the gem drop) hold part of a currency back until their icons land. See BindCurrency.
local CurrencyDisplayHold = require(script.Parent:WaitForChild("CurrencyDisplayHold"))

local MaterialBarController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

-- How many materials the bar shows before the player expands it. Four is two full grid rows, which
-- leaves the collapsed bar clear of the touch thumbstick underneath it.
local CollapsedMaterialCount = 4

local ToggleName = "ExpandToggle"
local ToggleImageId = "rbxassetid://90078210546989"

-- Held back from the material icons beside it: the toggle is chrome, not a resource, and at full
-- opacity it read as another thing the player owns.
local ToggleImageTransparency = 0.3

-- THE TOGGLE IS NOT IN THE SCROLLER. It is docked to ClampingFrame in its own row directly below
-- MaterialScroll, so that scrolling the material list cannot carry the button off screen with it -
-- it is the control that gets you back out of the expanded state, so it has to stay reachable.
--
-- It still reads as a grid cell: its size and column are computed from the SAME UIGridLayout numbers
-- the materials use, so it lines up with the column above it exactly. Giving it a dedicated row also
-- removes the awkward case where an ODD material count would have put it beside the last material;
-- at 4 and at 8 materials - the only counts the real game reaches - it already had its own row, so
-- this changes nothing visible today.
local ToggleColumn = 1

-- The fully expanded list may never occupy more than this share of screen HEIGHT. See GEOMETRY.
local MaxListHeightScale = 0.52

-- ClampingFrame as RIVET authored it. The clamp only ever shrinks from here, so on a screen where
-- the authored height already fits this module is a no-op and the bar looks exactly as designed.
local AuthoredClampWidth = 1.3
local AuthoredClampHeight = 4.2

-- Where the scroller's BOTTOM sits, in ClampingFrame scale. Matches the bottom the collapsed rows
-- occupied when the list was top-anchored (0.2269 + 3 rows of 0.2 * 0.9962), so flipping the growth
-- direction leaves the collapsed bar where players already expect to find it.
local ScrollBottomScale = 0.82

-- Restored when a scrollbar is genuinely warranted; 0 the rest of the time.
local AuthoredScrollBarThickness = 4

-- Breathing room between the cash chip's bottom and the top row of materials, in ClampingFrame
-- scale. Roughly reproduces the authored gap, so a collapsed bar looks untouched.
local CashGapScale = 0.03

-- Module-level, so the choice survives the respawn that destroys RivetUI and rebinds everything.
local Expanded = false

-- Held so they can be dropped before rebinding. Without this every respawn would stack another set
-- of listeners on the same signals, all writing to labels that no longer exist.
local Connections = {}

-- Every bound row's Apply, so toggling can re-run them all without re-resolving the bar. Cleared and
-- refilled by BindAll for the same reason Connections is.
local RowAppliers = {}

-- Rows to mirror into the bar. Each needs a matching "<Name>Hold" row in the WalletBar.
local TrackedItems = {
	{ Name = "Logs", RequiresUnlock = false },
	{ Name = "Planks", RequiresUnlock = true },
	{ Name = "Stone", RequiresUnlock = true },
	{ Name = "Coal", RequiresUnlock = true },
	{ Name = "Bamboo", RequiresUnlock = true },
	{ Name = "Brick", RequiresUnlock = true },
	{ Name = "IronOre", RequiresUnlock = true },
	{ Name = "IronBar", RequiresUnlock = true },
	-- Mystical Forest's material. Needs a MushroomHold row in the WalletBar to match, or it is granted
	-- and simply never shown - which reads exactly like chopping giving you nothing.
	{ Name = "Mushroom", RequiresUnlock = true },
	{ Name = "Sandstone", RequiresUnlock = true },
	{ Name = "Cactus", RequiresUnlock = true },
	{ Name = "Glass", RequiresUnlock = true },
	-- v3.9.248. These three were granted but never listed here, so they never showed on the bar. Each has
	-- its <Name>Hold row in the WalletBar (cloned from GlassHold).
	{ Name = "Rope", RequiresUnlock = true },
	{ Name = "BirchLogs", RequiresUnlock = true },
	{ Name = "BirchPlanks", RequiresUnlock = true },
	{ Name = "CopperOre", RequiresUnlock = true }, -- v3.9.250, row CopperOreHold
	{ Name = "CopperBar", RequiresUnlock = true }, -- v3.9.251, row CopperBarHold
	{ Name = "AcaciaLogs", RequiresUnlock = true }, -- v3.9.518, row AcaciaLogsHold
	{ Name = "GoldOre", RequiresUnlock = true }, -- v3.9.519, row GoldOreHold
	{ Name = "AcaciaPlanks", RequiresUnlock = true }, -- v3.9.528, row AcaciaPlanksHold
}

-- Wallet currencies, read from the "Wallet" profile key rather than the inventory.
local TrackedCurrencies = {
	{ Name = "Cash", Prefix = "$" },
	-- v3.9.221. Earned from selling fish (not wired yet). Wallet.Gems already existed as a RIVET default
	-- currency, so only the row is new. GemsHold was cloned from CashHold.
	{ Name = "Gems" },
}

-- The currency chips, stacked upward from the top of the material list: the FIRST entry sits nearest
-- the list, each later one above it. So Gems reads directly under Cash.
local ChipStack = { "GemsHold", "CashHold" }

-- Gap between two stacked chips, in ClampingFrame scale.
local ChipGapScale = 0.01

-- Finds a material's row AND its label.
--
-- Rows used to sit directly under ClampingFrame. The materials now live in a two-column
-- MaterialScroll beneath the cash, so this checks the scroller too - Cash is still a direct child, so
-- both shapes have to work. Returns Row, Label the way callers expect.
local function ResolveClampingFrame()
	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local RivetUI = PlayerGui:WaitForChild("RivetUI", 15)
	local GameBars = RivetUI and RivetUI:WaitForChild("GameBars", 10)
	local WalletBar = GameBars and GameBars:WaitForChild("WalletBar", 10)
	return WalletBar and WalletBar:FindFirstChild("ClampingFrame") or nil
end

local function FindRow(ItemName)
	local ClampingFrame = ResolveClampingFrame()
	if not ClampingFrame then
		return nil, nil
	end

	local Row = ClampingFrame:FindFirstChild(ItemName .. "Hold")
	if not Row then
		local Scroll = ClampingFrame:FindFirstChild("MaterialScroll")
		Row = Scroll and Scroll:FindFirstChild(ItemName .. "Hold") or nil
	end

	local Label = Row and Row:FindFirstChild(ItemName)
	if Row and Label and Label:IsA("TextLabel") then
		-- Bound here rather than in a separate pass, so a row that exists is a row with a hint.
		-- Binding twice is harmless: the list is keyed by the cell instance.
		-- Cash is a currency, not a material, so it gets no hint. Skipped by asking the
		-- CATALOG rather than naming Cash here: anything without a catalog entry is not a
		-- material either, so a future currency needs no change.
		if ItemCatalog.Items[ItemName] then
			InventoryHintController.BindMaterial(Row, ItemName)
		end
		return Row, Label
	end

	return nil, nil
end

local function FormatAmount(Amount)
	local Numeric = math.floor(math.max(0, tonumber(Amount) or 0))
	-- Compact, so a six-figure stack still fits a cell: 1.2k, 1.5m.
	return ValueFormatUtils.FormatCompactNumber(Numeric)
end

local function IsUnlocked(ItemName)
	local Unlocked = PlayerDataClient.Get("MaterialsUnlocked")
	if typeof(Unlocked) ~= "table" then
		return false
	end

	return table.find(Unlocked, ItemName) ~= nil
end

local function IsOwned(Entry)
	return (not Entry.RequiresUnlock) or IsUnlocked(Entry.Name)
end

local function OwnedCount()
	local Count = 0
	for _, Entry in ipairs(TrackedItems) do
		if IsOwned(Entry) then
			Count += 1
		end
	end
	return Count
end

-- A row shows if the player has it AND it is among the first CollapsedMaterialCount they have.
-- Rank is counted over owned rows only, so a locked material never holds a slot open.
local function ShouldShowRow(Entry)
	if not IsOwned(Entry) then
		return false
	end
	if Expanded then
		return true
	end

	local Rank = 0
	for _, Other in ipairs(TrackedItems) do
		if IsOwned(Other) then
			Rank += 1
			if Other.Name == Entry.Name then
				return Rank <= CollapsedMaterialCount
			end
		end
	end

	return false
end

-- One grid row - cell plus the padding under it - as a fraction of the SCROLLER's height. Used both
-- to raise the scroller off the toggle's row and to place the toggle in it, so the two can never
-- disagree about how tall a row is.
local function RowHeightScale(Scroll, Grid)
	return (Grid.CellSize.Y.Scale + Grid.CellPadding.Y.Scale) * Scroll.Size.Y.Scale
end

-- Shrinks ClampingFrame until the full list fits MaxListHeightScale of the screen. See GEOMETRY.
--
-- Derived from the viewport rather than tuned per device, so it is correct at any aspect ratio
-- instead of at one assumed phone. Never grows past the authored height, so a screen with room to
-- spare keeps RIVET's proportions untouched.
local function ApplyHeightClamp(ClampingFrame)
	local Bar = ClampingFrame.Parent
	local Camera = workspace.CurrentCamera
	if not Bar or not Camera then
		return
	end

	-- The bar's own size, which already includes LayoutController's phone SizeMultiply. Zero while
	-- the freshly cloned GUI has not laid out yet, in which case the deferred pass catches it.
	local BarSide = Bar.AbsoluteSize.Y
	if BarSide <= 0 then
		return
	end

	local Fits = (MaxListHeightScale * Camera.ViewportSize.Y) / BarSide
	ClampingFrame.Size = UDim2.fromScale(AuthoredClampWidth, math.min(AuthoredClampHeight, Fits))
end

-- Flips the list to open UPWARD. Bottom-anchoring the scroller and bottom-aligning the grid pins the
-- BOTTOM of the block, so revealing cells extends it upward. The toggle is docked outside the
-- scroller entirely and therefore never moves; the materials above it are what shift.
--
-- Only the ANCHORING lives here. Which way the grid aligns INSIDE the scroller depends on the row
-- count, so it belongs to ApplyListAlignment and is re-decided on every content change.
--
-- The scroller is pinned rather than resized on purpose: UIGridLayout's CellSize is in SCALE against
-- the container's AbsoluteSize, so shrinking the scroller would shrink the cells with it.
local function ApplyGrowthDirection(ClampingFrame)
	local Scroll = ClampingFrame:FindFirstChild("MaterialScroll")
	if not Scroll then
		return
	end

	local Grid = Scroll:FindFirstChildOfClass("UIGridLayout")

	Scroll.AnchorPoint = Vector2.new(0.5, 1)

	-- Raised by exactly one row to leave the toggle its own slot underneath. The scroller is MOVED,
	-- never resized - its height sets the cell size, so shrinking it would shrink every material with
	-- it. Materials therefore land on exactly the slots they occupied when the toggle was still a
	-- grid cell taking the bottom one.
	local RowHeight = Grid and RowHeightScale(Scroll, Grid) or 0
	Scroll.Position = UDim2.fromScale(Scroll.Position.X.Scale, ScrollBottomScale - RowHeight)
end

-- Picks the grid's vertical alignment from how tall the content actually is. See GEOMETRY.
--
-- Bottom is what makes the list open upward, and it is correct for every row count that FITS. It is
-- actively destructive once the content overflows: the rows above the frame land at negative canvas
-- coordinates, CanvasPosition clamps at zero, and the materials the player could see while collapsed
-- become unreachable. Top costs nothing at that point - an overflowing block fills the frame either
-- way - and it puts the first rows back at the top of a canvas that scrolls normally.
--
-- Cannot loop with the AbsoluteContentSize listener that drives it: alignment moves the content, it
-- does not resize it, so the value being watched is unchanged by the write.
local function ApplyListAlignment(ClampingFrame)
	local Scroll = ClampingFrame:FindFirstChild("MaterialScroll")
	local Grid = Scroll and Scroll:FindFirstChildOfClass("UIGridLayout")
	if not Grid then
		return
	end

	-- Against the frame's own height rather than the canvas: AutomaticCanvasSize derived the canvas
	-- FROM the content, so comparing those two would only ever agree with itself.
	local Overflows = Grid.AbsoluteContentSize.Y > Scroll.AbsoluteSize.Y + 1
	Grid.VerticalAlignment = Overflows and Enum.VerticalAlignment.Top or Enum.VerticalAlignment.Bottom

	if Overflows then
		-- Start at the top of the list, which is where the rows the player already had are. Safe to
		-- do on every content change because content size does not change while scrolling, so this
		-- can never yank the canvas out from under a drag in progress.
		Scroll.CanvasPosition = Vector2.new(Scroll.CanvasPosition.X, 0)
	end
end

-- Docks the toggle into the row below the scroller. Computed from the grid's own CellSize/CellPadding
-- so the button matches the cells above it at any viewport, and written in ClampingFrame scale so it
-- survives the height clamp resizing the frame underneath it.
local function ApplyTogglePlacement(ClampingFrame)
	local Toggle = ClampingFrame:FindFirstChild(ToggleName)
	local Scroll = ClampingFrame:FindFirstChild("MaterialScroll")
	if not Toggle or not Scroll then
		return
	end

	local Grid = Scroll:FindFirstChildOfClass("UIGridLayout")
	local ClampSize = ClampingFrame.AbsoluteSize
	if not Grid or ClampSize.X <= 0 or ClampSize.Y <= 0 then
		return
	end

	local ScrollSize = Scroll.AbsoluteSize
	local CellW = Grid.CellSize.X.Scale * ScrollSize.X
	local CellH = Grid.CellSize.Y.Scale * ScrollSize.Y
	local PadX = Grid.CellPadding.X.Scale * ScrollSize.X
	local PadY = Grid.CellPadding.Y.Scale * ScrollSize.Y

	-- The grid centres its columns, so the left edge of column 1 is found from the content width
	-- rather than from the scroller's own left edge.
	local ContentW = (2 * CellW) + PadX
	local ColumnLeft = Scroll.AbsolutePosition.X + ((ScrollSize.X - ContentW) / 2)
		+ ((ToggleColumn - 1) * (CellW + PadX))

	-- Directly under the scroller's new bottom edge, one padding gap down: the slot the scroller was
	-- raised out of.
	local RowTop = Scroll.AbsolutePosition.Y + ScrollSize.Y + PadY

	Toggle.AnchorPoint = Vector2.new(0, 0)
	Toggle.Size = UDim2.fromScale(CellW / ClampSize.X, CellH / ClampSize.Y)
	Toggle.Position = UDim2.fromScale(
		(ColumnLeft - ClampingFrame.AbsolutePosition.X) / ClampSize.X,
		(RowTop - ClampingFrame.AbsolutePosition.Y) / ClampSize.Y
	)
end

-- Keeps the cash chip above the material list instead of at its authored fixed height. See GEOMETRY.
--
-- Everything here is read from ABSOLUTE geometry and written back as ClampingFrame scale, so it is
-- correct whatever the clamp did to the frame's height. It reads nothing it writes, so repeating it
-- cannot drift the chip - which matters, because it runs on every content change.
local function ApplyCashPosition(ClampingFrame)
	local Scroll = ClampingFrame:FindFirstChild("MaterialScroll")
	if not Scroll then
		return
	end

	local Grid = Scroll:FindFirstChildOfClass("UIGridLayout")
	local ClampHeight = ClampingFrame.AbsoluteSize.Y
	if not Grid or ClampHeight <= 0 then
		return
	end

	-- The laid-out content, not the frame: the frame is always five rows tall, but the content is
	-- however many rows are actually visible, and that is what the chip has to clear.
	local ContentHeight = Grid.AbsoluteContentSize.Y
	if ContentHeight <= 0 then
		return
	end

	local ContentTop = (Scroll.AbsolutePosition.Y + Scroll.AbsoluteSize.Y) - ContentHeight

	-- Never above the scroller's own top. Once the content overflows, the rows above that line are
	-- CLIPPED rather than drawn, so following the content any further would walk the chip off the
	-- top of the screen chasing cells nobody can see.
	ContentTop = math.max(ContentTop, Scroll.AbsolutePosition.Y)

	local BottomScale = ((ContentTop - ClampingFrame.AbsolutePosition.Y) / ClampHeight) - CashGapScale

	-- Each chip is anchored to its own BOTTOM so the gaps are what stay constant, rather than a chip's
	-- height leaking into the spacing. X is left exactly as RIVET authored it. With Gems added (v3.9.221)
	-- this stacks every chip in ChipStack upward rather than placing Cash alone.
	for _, ChipName in ipairs(ChipStack) do
		local Chip = ClampingFrame:FindFirstChild(ChipName)
		if Chip and Chip.Visible then
			Chip.AnchorPoint = Vector2.new(Chip.AnchorPoint.X, 1)
			Chip.Position = UDim2.fromScale(Chip.Position.X.Scale, BottomScale)
			BottomScale -= Chip.Size.Y.Scale + ChipGapScale
		end
	end
end

local function ApplyBarGeometry(ClampingFrame)
	ApplyHeightClamp(ClampingFrame)
	ApplyGrowthDirection(ClampingFrame)
	ApplyListAlignment(ClampingFrame)
	ApplyTogglePlacement(ClampingFrame)
	ApplyCashPosition(ClampingFrame)
end

-- Stops the bar eating touches meant for the thumbstick underneath it. See TOUCH PASSTHROUGH above.
local function ApplyBarInput()
	local ClampingFrame = ResolveClampingFrame()
	if not ClampingFrame then
		return
	end

	local Scroll = ClampingFrame:FindFirstChild("MaterialScroll")
	if Scroll and Scroll:IsA("ScrollingFrame") then
		-- Both conditions matter. Expanded alone would hand the thumbstick away to a bar that has
		-- nothing to scroll; overflow alone would do it while the player is walking.
		local Overflows = Scroll.AbsoluteCanvasSize.Y > Scroll.AbsoluteSize.Y + 1
		local Live = Expanded and Overflows

		Scroll.ScrollingEnabled = Live
		Scroll.Active = Live
		Scroll.Selectable = Live
		Scroll.ScrollBarThickness = Live and AuthoredScrollBarThickness or 0
	end

	for _, ChipName in ipairs(ChipStack) do
		local Chip = ClampingFrame:FindFirstChild(ChipName)
		if Chip and Chip:IsA("GuiButton") then
			-- Nothing is bound to them; they are buttons only because the material rows were cloned from
			-- CashHold. Never conditional: unlike the scroller there is no state in which they take a tap.
			Chip.Active = false
			Chip.Selectable = false
			Chip.AutoButtonColor = false
		end
	end
end

-- Reflects the current state onto the toggle. Hidden outright when there is nothing to expand to, so
-- a save with four materials or fewer shows a clean bar and no button that would reveal nothing.
--
-- THIS IS WHY A NEW SAVE HAS NO PLUS. It is not a missing button - it appears the moment a fifth
-- material unlocks. Confirmed as the wanted behaviour in 3.6.19 after being briefly loosened.
local function ApplyToggleState()
	local ClampingFrame = ResolveClampingFrame()
	local Toggle = ClampingFrame and ClampingFrame:FindFirstChild(ToggleName)
	if not Toggle then
		return
	end

	Toggle.Visible = OwnedCount() > CollapsedMaterialCount

	local Glyph = Toggle:FindFirstChild("Glyph")
	if Glyph then
		-- One asset, two meanings: a plus turned 45 degrees is a close.
		Glyph.Rotation = Expanded and 45 or 0
	end
end

local function RefreshRows()
	for _, Apply in ipairs(RowAppliers) do
		pcall(Apply)
	end
	ApplyToggleState()

	-- Twice on purpose. The immediate pass settles the bar to the safe (inert) state right away; the
	-- deferred one re-reads AbsoluteCanvasSize after the grid has actually re-laid out, which is the
	-- only point at which the overflow test means anything.
	ApplyBarInput()
	task.defer(ApplyBarInput)

	-- Same reason: the chip has to be placed against the list's NEW height, not the one it had
	-- before these appliers ran. The AbsoluteContentSize listener in BindAll covers the cases that
	-- do not come through here at all, such as a material unlocking.
	task.defer(function()
		local ClampingFrame = ResolveClampingFrame()
		if ClampingFrame then
			-- Alignment first: it decides where the content sits, and the chip is placed against it.
			ApplyListAlignment(ClampingFrame)
			ApplyCashPosition(ClampingFrame)
		end
	end)
end

function MaterialBarController.IsExpanded()
	return Expanded
end

function MaterialBarController.SetExpanded(Value)
	Expanded = (Value == true)
	RefreshRows()
end

-- Creates the toggle cell if this bar has not got one yet. Parented into MaterialScroll rather than
-- positioned by hand: the UIGridLayout then sizes and places it exactly like a resource, including
-- when the number of visible resources changes underneath it.
local function EnsureToggle(ClampingFrame)
	-- A toggle left inside the scroller by an earlier build of this module would scroll away, which
	-- is the exact thing this placement exists to prevent. Cleared rather than reparented so there is
	-- only ever one definition of how the button is built.
	local Scroll = ClampingFrame:FindFirstChild("MaterialScroll")
	local Stale = Scroll and Scroll:FindFirstChild(ToggleName)
	if Stale then
		Stale:Destroy()
	end

	local Existing = ClampingFrame:FindFirstChild(ToggleName)
	if Existing then
		return Existing
	end

	local Toggle = Instance.new("ImageButton")
	Toggle.Name = ToggleName
	Toggle.BackgroundTransparency = 1
	Toggle.Image = ""
	Toggle.AutoButtonColor = false
	-- Above the scroller, so an overflowing list scrolls BEHIND the button rather than over it.
	Toggle.ZIndex = 5
	Toggle.Visible = false

	-- Mirrors a resource cell's Icon exactly, so the plus sits on the same baseline as the icons
	-- beside it instead of floating in the middle of its cell.
	local Glyph = Instance.new("ImageLabel")
	Glyph.Name = "Glyph"
	Glyph.BackgroundTransparency = 1
	Glyph.Image = ToggleImageId
	Glyph.ImageTransparency = ToggleImageTransparency
	Glyph.ScaleType = Enum.ScaleType.Fit
	Glyph.AnchorPoint = Vector2.new(0.5, 0.5)
	Glyph.Size = UDim2.fromScale(1, 0.82)
	Glyph.Position = UDim2.fromScale(0.5, 0.42)
	Glyph.ZIndex = 3
	Glyph.Parent = Toggle

	Toggle.Activated:Connect(function()
		MaterialBarController.SetExpanded(not Expanded)
	end)

	Toggle.Parent = ClampingFrame
	return Toggle
end

local function BindItem(Entry)
	local Row, Label = FindRow(Entry.Name)
	if not Row then
		return
	end

	local function Apply()
		if not Label.Parent then
			return
		end

		-- SourceItem lets a row read a DIFFERENT item's count than its own name. Nothing uses it now that
		-- the Hotdog test fillers are gone - it survives because it costs one `or` and is exactly what a
		-- row showing a combined or aliased stack would need.
		Label.Text = FormatAmount(InventoryClient.GetAmount(Entry.SourceItem or Entry.Name))
		Row.Visible = ShouldShowRow(Entry)
	end

	RowAppliers[#RowAppliers + 1] = Apply
	Apply()

	-- Unlocking a material can change how many rows are hidden, so the toggle has to re-evaluate
	-- alongside them rather than only when tapped.
	pcall(function()
		Connections[#Connections + 1] = PlayerDataClient.BindToUpdate("MaterialsUnlocked"):Connect(ApplyToggleState)
	end)

	-- Per-item binding where available, with the whole-inventory signal as a backstop so the row still
	-- refreshes if an item arrives through a path that does not fire the per-item update.
	pcall(function()
		Connections[#Connections + 1] = InventoryClient.BindToUpdate(Entry.Name):Connect(Apply)
	end)
	pcall(function()
		Connections[#Connections + 1] = InventoryClient.BindToInventoryUpdate():Connect(Apply)
	end)
	pcall(function()
		Connections[#Connections + 1] = PlayerDataClient.BindToUpdate("MaterialsUnlocked"):Connect(Apply)
	end)
end

local function BindCurrency(Entry)
	local Row, Label = FindRow(Entry.Name)
	if not Row then
		return
	end

	local function Apply()
		if not Label.Parent then
			return
		end

		-- Read the whole Wallet table rather than a per-currency key: Wallet is a single replicated
		-- key, so this is what actually changes when the balance moves.
		local Wallet = PlayerDataClient.Get("Wallet")
		local Amount = (typeof(Wallet) == "table") and Wallet[Entry.Name] or 0
		-- Minus whatever a pickup is still flying in, so the number goes up as it lands.
		Amount = math.max(0, (tonumber(Amount) or 0) - CurrencyDisplayHold.Get(Entry.Name))
		Label.Text = (Entry.Prefix or "") .. FormatAmount(Amount)
		Row.Visible = true
	end

	Apply()

	pcall(function()
		Connections[#Connections + 1] = PlayerDataClient.BindToUpdate("Wallet"):Connect(Apply)
	end)
	pcall(function()
		Connections[#Connections + 1] = CurrencyDisplayHold.Changed:Connect(function(Currency)
			if Currency == Entry.Name then
				Apply()
			end
		end)
	end)
end

-- Re-runnable: drops the previous bindings, then binds every row against the CURRENT bar.
local function BindAll()
	for _, Connection in ipairs(Connections) do
		pcall(function()
			Connection:Disconnect()
		end)
	end
	table.clear(Connections)
	table.clear(RowAppliers)

	-- A respawn should never leave a live scroller sitting over the thumbstick, and the player who
	-- just died was not reading their wallet. Collapsing here bounds the worst case to one death.
	Expanded = false

	-- Before the rows, so the first Apply already lays out against a grid that contains the toggle.
	local ClampingFrame = ResolveClampingFrame()
	if ClampingFrame then
		ApplyBarGeometry(ClampingFrame)

		-- AbsoluteSize reads 0 on a GUI cloned this frame, so the clamp gets a second chance once the
		-- layout has run. Cheap, and idempotent when the first pass already succeeded.
		task.defer(function()
			local Current = ResolveClampingFrame()
			if Current then
				ApplyBarGeometry(Current)
			end
		end)

		EnsureToggle(ClampingFrame)

		local Scroll = ClampingFrame:FindFirstChild("MaterialScroll")
		if Scroll then
			-- The one signal that fires for EVERY cause of the list changing size - expanding,
			-- collapsing, a material unlocking, the clamp resizing the frame - so the chip does not
			-- need a hook on each of them separately.
			pcall(function()
				local Grid = Scroll:FindFirstChildOfClass("UIGridLayout")
				Connections[#Connections + 1] = Grid:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
					local Current = ResolveClampingFrame()
					if Current then
						ApplyListAlignment(Current)
						ApplyCashPosition(Current)
					end
				end)

				-- The toggle is placed off the scroller's absolute geometry, so it has to be re-placed
				-- when that geometry moves rather than only when the bar is rebound.
				Connections[#Connections + 1] = Scroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
					local Current = ResolveClampingFrame()
					if Current then
						ApplyTogglePlacement(Current)
					end
				end)
			end)
		end
	end

	-- A rotated phone or a resized window changes the aspect the clamp was derived from, so it has
	-- to be re-derived rather than left stale. In Connections so the next BindAll drops it.
	pcall(function()
		local Camera = workspace.CurrentCamera
		Connections[#Connections + 1] = Camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			local Current = ResolveClampingFrame()
			if Current then
				ApplyBarGeometry(Current)
			end
		end)
	end)

	for _, Entry in ipairs(TrackedItems) do
		BindItem(Entry)
	end

	for _, Entry in ipairs(TrackedCurrencies) do
		BindCurrency(Entry)
	end

	ApplyToggleState()
	ApplyBarInput()
	task.defer(ApplyBarInput)
end

function MaterialBarController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		InventoryClient.Start()
		PlayerDataClient.Start()

		BindAll()

		-- Rebind when RivetUI is re-cloned after a respawn. task.defer so the new GUI's children have
		-- finished replicating before any row is resolved out of it.
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		PlayerGui.ChildAdded:Connect(function(Child)
			if Child.Name == "RivetUI" then
				task.defer(BindAll)
			end
		end)
	end)
end

return MaterialBarController
