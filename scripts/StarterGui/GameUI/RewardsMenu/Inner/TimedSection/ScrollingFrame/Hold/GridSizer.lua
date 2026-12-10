-- Keeps the buy cards proportional on any screen.
--
-- The cell height was a FIXED 200 px offset, which is fine on desktop and over half the screen on a
-- landscape phone. Height is now derived from the measured width, so a card is the same SHAPE
-- everywhere rather than the same number of pixels.
--
-- Width is measured off the CANVAS, not the hold: the scrollbar takes width off the canvas, and
-- sizing to the hold pushes the last column under the bar.

-- Square, because the tiles are gift boxes now rather than portrait cards.
local RatioHeightOverWidth = 1.0

-- How many rows must fit in the visible scroll.
--
-- Without this the cell is sized purely from WIDTH, and on a wide short panel a cell ends up taller
-- than the scroll itself - one row of very tall cards, on every device. Capping by height keeps the
-- grid readable and makes it obvious there is more to scroll to.
-- Three rows of four, so the whole twelve-gift track is on screen at once. That is the point of the
-- layout: you can see how far the next one is without scrolling.
local MinRowsVisible = 3

local Hold = script.Parent
local Grid = Hold:FindFirstChildOfClass("UIGridLayout")

local function Resize()
	if not Grid then
		return
	end

	local Scroll = Hold.Parent
	local Usable = Scroll:IsA("ScrollingFrame") and Scroll.AbsoluteCanvasSize.X or Hold.AbsoluteSize.X

	-- A zero measurement means the GUI is not rendered yet - writing from it collapses every cell.
	if Usable < 1 then
		return
	end

	local Padding = Hold:FindFirstChildOfClass("UIPadding")
	if Padding then
		Usable = Usable - Padding.PaddingLeft.Offset - Padding.PaddingRight.Offset
	end

	local PerRow = math.max(1, Grid.FillDirectionMaxCells)
	local GapX = (Grid.CellPadding.X.Scale * Usable) + Grid.CellPadding.X.Offset
	local CellWidth = math.floor((Usable - (GapX * (PerRow - 1)) - 2) / PerRow)
	if CellWidth < 1 then
		return
	end

	local CellHeight = math.floor(CellWidth * RatioHeightOverWidth)

	-- Capped so MinRowsVisible rows fit. The cell keeps its ASPECT by shrinking the width to match,
	-- rather than squashing into a different shape.
	local Scroll2 = Hold.Parent
	local VisibleHeight = Scroll2:IsA("ScrollingFrame") and Scroll2.AbsoluteSize.Y or 0
	if VisibleHeight > 1 then
		local GapY = (Grid.CellPadding.Y.Scale * VisibleHeight) + Grid.CellPadding.Y.Offset
		local MaxHeight = math.floor((VisibleHeight - (GapY * (MinRowsVisible - 1))) / MinRowsVisible)
		if CellHeight > MaxHeight then
			CellHeight = MaxHeight
			CellWidth = math.floor(CellHeight / RatioHeightOverWidth)
		end
	end

	Grid.CellSize = UDim2.new(0, CellWidth, 0, CellHeight)
end

Hold:GetPropertyChangedSignal("AbsoluteSize"):Connect(Resize)

-- Also on VISIBILITY.
--
-- A hidden frame measures zero, so the sizer bails and the cell keeps whatever was baked in at
-- edit time - a desktop pixel width on a phone, which is why only two fitted per row. A hidden
-- frame's AbsoluteSize never changes either, so the resize signal alone never recovers.
--
-- Every ancestor is watched: the menu, the section and the scroll can each hide this.
local function WatchVisibility(Instance2)
	while Instance2 and Instance2 ~= game do
		if Instance2:IsA("GuiObject") then
			Instance2:GetPropertyChangedSignal("Visible"):Connect(function()
				-- Deferred a frame: AbsoluteSize is still stale in the same tick the frame is shown.
				task.defer(Resize)
			end)
		end
		Instance2 = Instance2.Parent
	end
end
WatchVisibility(Hold)

-- And once the viewport is known, for the first open.
local Camera = workspace.CurrentCamera
if Camera then
	Camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
		task.defer(Resize)
	end)
end

Resize()
