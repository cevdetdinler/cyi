-- Keeps the sell grid's cells square.
--
-- The cell WIDTH is a scale of the hold, so its height has to be recomputed from the measured width
-- rather than set as a scale of its own - a height scale is relative to the hold, not the cell, so
-- the two drift apart the moment the container resizes. That is exactly what happened when the
-- scroll was wrapped in SellSection.
--
-- Offset, not scale: an offset height cannot feed back into the hold's own size.

-- How many rows must fit in the visible scroll.
--
-- Without this the cell is sized purely from WIDTH, and on a wide short panel a cell ends up taller
-- than the scroll itself - one row of very tall cards, on every device. Capping by height keeps the
-- grid readable and makes it obvious there is more to scroll to.
-- One row, so a card keeps its natural size and you scroll for more. Two rows on a panel
-- this wide and short shrinks the cells to the point of being unreadable.
local MinRowsVisible = 1

-- Square cells.
local RatioHeightOverWidth = 1

local Hold = script.Parent
local Grid = Hold:FindFirstChildOfClass("UIGridLayout")

local function Resquare()
	if not Grid then
		return
	end

	-- A zero measurement means the GUI is not rendered yet - in Edit mode, or before the first
	-- frame. Writing a height from it collapses every cell to a line, which is exactly what
	-- happened. Bail rather than write.
	local Width = Hold.AbsoluteSize.X
	if Width < 1 then
		return
	end

	-- Measured against the CANVAS, not the hold: the scrollbar takes width off the canvas, and
	-- sizing to the hold pushes the last column under the bar.
	local Scroll = Hold.Parent
	local Usable = Scroll:IsA("ScrollingFrame") and Scroll.AbsoluteCanvasSize.X or Width
	if Usable < 1 then
		Usable = Width
	end

	-- Padding is subtracted too: it exists to give the UIStroke room, and ignoring it puts the
	-- outline back under the scroll's edge.
	local Padding = Hold:FindFirstChildOfClass("UIPadding")
	if Padding then
		Usable = Usable - Padding.PaddingLeft.Offset - Padding.PaddingRight.Offset
	end

	local PerRow = math.max(1, Grid.FillDirectionMaxCells)
	local PadX = (Grid.CellPadding.X.Scale * Usable) + Grid.CellPadding.X.Offset
	local CellWidth = math.floor((Usable - (PadX * (PerRow - 1)) - 4) / PerRow)
	if CellWidth <= 0 then
		return
	end

	
end

Hold:GetPropertyChangedSignal("AbsoluteSize"):Connect(Resquare)
Resquare()
