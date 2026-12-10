-- GridSquarer.luau
-- Keeps the inventory grid's cells square at any screen size.
--
-- WHY A SCRIPT IS NEEDED
--   A UIGridLayout reserves each row from CellSize, and CellSize cannot mix a scale width with a
--   matching height - scale Y is measured against the CANVAS, and the canvas grows with the content,
--   so cell height feeds back into itself and the cells come out squashed.
--
--   Setting the height in PIXELS from the measured cell width breaks that loop. It has to be redone
--   when the frame resizes, which is what this watches for.

local Scroll = script.Parent.Inner.ScrollingFrame
local Hold = Scroll:WaitForChild("Hold")
local Grid = Hold:WaitForChild("UIGridLayout")

local function Square()
	local Width = Scroll.AbsoluteSize.X
	if Width <= 0 then
		return
	end

	-- The width the grid will actually give a cell, after its own horizontal padding.
	local CellWidth = (Width * Grid.CellSize.X.Scale) + Grid.CellSize.X.Offset
	if CellWidth <= 0 then
		return
	end

	local Rounded = math.floor(CellWidth + 0.5)
	if Grid.CellSize.Y.Offset ~= Rounded or Grid.CellSize.Y.Scale ~= 0 then
		Grid.CellSize = UDim2.new(Grid.CellSize.X.Scale, Grid.CellSize.X.Offset, 0, Rounded)
	end

	-- Vertical padding matched to horizontal, so the gaps look even rather than the rows sitting
	-- closer together than the columns.
	local Gap = math.floor((Width * Grid.CellPadding.X.Scale) + Grid.CellPadding.X.Offset + 0.5)
	if Grid.CellPadding.Y.Offset ~= Gap or Grid.CellPadding.Y.Scale ~= 0 then
		Grid.CellPadding = UDim2.new(Grid.CellPadding.X.Scale, Grid.CellPadding.X.Offset, 0, Gap)
	end
end

Scroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(Square)
Square()
