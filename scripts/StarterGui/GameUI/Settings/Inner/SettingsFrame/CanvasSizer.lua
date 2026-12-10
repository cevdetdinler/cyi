-- CanvasSizer.luau
-- Makes the settings list scroll far enough to reach its last row, and no further, and gives the row
-- titles one shared text size. v3.9.31; canvas maths and titles v3.9.557.
--
-- THE ROWS ARE HAND-POSITIONED, NOT LAID OUT. Each sits at a Y position measured in units of Hold's
-- OWN height (0, 0.8, 1.6, 2.4, 3.2 and 4.0), and Hold's height comes from a width-dominant aspect
-- constraint. So the content is taller than the frame and nothing in the authoring knows by how much.
--
-- AutomaticCanvasSize CANNOT DO THIS. It measures children, and Hold is sized in SCALE on the axis
-- that would be automatic - the circular measurement that produced a canvas pinned to one window in
-- v3.9.16. So the canvas is computed from the measured rows instead.
--
-- MEASURED, NOT ASSUMED, because the answer changes with the panel's aspect: the phone profile makes
-- the panel nearer square, which changes how many row-heights fit on screen. A number worked out once
-- on a desktop would be wrong on a phone in exactly the direction that hides a row.
--
-- CANVAS SCALE IS A FRACTION OF THE SCROLLER'S PARENT, NOT OF THE SCROLLER (v3.9.557). Until then this
-- divided by the scroller's own height and Roblox multiplied the result back by Inner's, which is
-- 1 / 0.825 = 1.21x taller - so the list ran on past its last row into empty panel. Measured at
-- 1520x901: 551px of canvas for 435px of rows. That was the empty space in Alex's 1440p screenshot.
--
-- NO PIXELS (v3.9.557) [Marc: "paddings should be scale as well"]. The gap under the last row is Hold's
-- own bottom padding, read as the scale it is now authored in, so the list ends as far below its last
-- row as it starts above its first. The fixed 12px that used to be added is gone.
--
-- THE TITLES SHARE ONE TEXT SIZE (v3.9.557). Each Title is TextScaled in its own box, so "Music" filled
-- a full row's box at 38px while "Bulldoze Decorations" had to drop to 26px to fit half a row - nine
-- labels at six sizes. Each carries a UITextSizeConstraint named UniformText, and all of them are capped
-- at the size the tightest one fits at, so every title is as big as the longest one allows.
--
-- MEASURED ONLY WHILE THE LIST IS ON SCREEN. TextBounds is not kept up to date on a hidden GuiObject -
-- in Studio a hidden title read 4x1 - so the caps are worked out when the tab is shown, and again when
-- the panel changes size while it is up. Shown again at the same width, it keeps the caps it has.

local Frame = script.Parent
local Hold = Frame:WaitForChild("Hold")

-- A finger cannot drag a ScrollingFrame that is not Active, and a mouse wheel works either way - so
-- without this the list scrolls on desktop and is stuck on a phone. That was v3.9.14.
Frame.Active = true

-- The engine's own ceiling for a text size.
local MAX_TEXT_SIZE = 100

-- Hold's bottom padding in pixels, whichever way it is authored.
local function BottomPadding()
	local Padding = Hold:FindFirstChildOfClass("UIPadding")
	if not Padding then
		return 0
	end
	return (Padding.PaddingBottom.Scale * Hold.AbsoluteSize.Y) + Padding.PaddingBottom.Offset
end

local function Resize()
	local Parent = Frame.Parent
	local Reference = (Parent and Parent:IsA("GuiObject")) and Parent.AbsoluteSize.Y or 0
	local Window = Frame.AbsoluteSize.Y
	if Reference < 2 or Window < 2 then
		return
	end

	-- The lowest point any row reaches, in pixels, from the top of the canvas.
	local CanvasTop = Frame.AbsolutePosition.Y - Frame.CanvasPosition.Y
	local Lowest = 0
	for _, Row in ipairs(Hold:GetChildren()) do
		if Row:IsA("GuiObject") and Row.Visible then
			local Bottom = (Row.AbsolutePosition.Y - CanvasTop) + Row.AbsoluteSize.Y
			if Bottom > Lowest then
				Lowest = Bottom
			end
		end
	end

	if Lowest < 2 then
		return
	end
	Lowest += BottomPadding()

	-- Never shorter than the frame: a list that fits should not scroll.
	local Wanted = math.max(Lowest, Window)

	-- THE BAR IS HELD UP AT THE EDGE. It takes its width off the canvas (VerticalScrollBarInset), and the
	-- rows are sized from that width, so a list that only just overflows would fit once the bar
	-- appeared, lose it, widen, overflow again - and flicker. While the bar is up it stays up for as long
	-- as the rows would still overflow without it.
	local WindowWidth = Frame.AbsoluteWindowSize.X
	if WindowWidth > 1 and Frame.AbsoluteSize.X - WindowWidth > 0.5 and Lowest <= Window
		and Lowest * (Frame.AbsoluteSize.X / WindowWidth) > Window then
		Wanted = Window + 2
	end

	local Scale = Wanted / Reference
	local Current = Frame.CanvasSize
	-- Rewritten only when it moves by more than a pixel, or still carries anything but a Y scale.
	if math.abs(Current.Y.Scale - Scale) * Reference > 1
		or Current.Y.Offset ~= 0 or Current.X.Scale ~= 0 or Current.X.Offset ~= 0 then
		Frame.CanvasSize = UDim2.fromScale(0, Scale)
	end
end

local function TitleCaps()
	local Caps = {}
	for _, Row in ipairs(Hold:GetChildren()) do
		local Title = Row:IsA("GuiObject") and Row.Visible and Row:FindFirstChild("Title")
		local Cap = Title and Title:IsA("TextLabel") and Title:FindFirstChild("UniformText")
		if Cap and Cap:IsA("UITextSizeConstraint") then
			table.insert(Caps, { Label = Title, Cap = Cap })
		end
	end
	return Caps
end

-- Hidden anywhere up the chain means TextBounds is stale.
local function OnScreen()
	local Node = Frame
	while Node and Node:IsA("GuiObject") do
		if not Node.Visible then
			return false
		end
		Node = Node.Parent
	end
	local Gui = Frame:FindFirstAncestorOfClass("ScreenGui")
	return Gui ~= nil and Gui.Enabled
end

-- Hold's width when the caps were last measured. They hold for as long as the width does.
local MeasuredWidth = nil

local function EvenTitles()
	local Width = Hold.AbsoluteSize.X
	if Width < 2 or not OnScreen() then
		return
	end
	if MeasuredWidth and math.abs(MeasuredWidth - Width) < 0.5 then
		return
	end

	local Caps = TitleCaps()
	if #Caps == 0 then
		return
	end

	-- Uncapped first, so each title takes the size its own box allows...
	for _, Entry in ipairs(Caps) do
		Entry.Cap.MaxTextSize = MAX_TEXT_SIZE
	end
	-- ...which the engine only works out on the next frame.
	task.wait()
	if not OnScreen() then
		-- Hidden mid-measure: MeasuredWidth is left as it was, so the next showing measures again.
		return
	end

	local Smallest = math.huge
	for _, Entry in ipairs(Caps) do
		local Height = Entry.Label.TextBounds.Y
		if Entry.Label.Text ~= "" and Height >= 1 then
			Smallest = math.min(Smallest, Height)
		end
	end
	if Smallest == math.huge then
		return
	end

	-- Never under the floor LayoutController puts on MinTextSize, which a constraint would refuse anyway.
	for _, Entry in ipairs(Caps) do
		Entry.Cap.MaxTextSize = math.max(math.floor(Smallest), Entry.Cap.MinTextSize)
	end
	MeasuredWidth = Hold.AbsoluteSize.X
end

-- One measurement at a time; anything asked for during one runs once more after it.
local Evening = false
local EvenAgain = false

local function QueueEven()
	if Evening then
		EvenAgain = true
		return
	end

	Evening = true
	task.spawn(function()
		repeat
			EvenAgain = false
			EvenTitles()
		until not EvenAgain
		Evening = false
	end)
end

local function Refresh()
	Resize()
	QueueEven()
end

-- Re-run on anything that changes the measurement: the panel resizing (LayoutController's phone
-- profile does exactly this), Hold resizing - which the scroll bar appearing also does - and a row
-- being added or removed.
Frame:GetPropertyChangedSignal("AbsoluteSize"):Connect(Refresh)
Hold:GetPropertyChangedSignal("AbsoluteSize"):Connect(Refresh)
Hold.ChildAdded:Connect(function()
	task.defer(Refresh)
end)
Hold.ChildRemoved:Connect(function()
	task.defer(Refresh)
end)

-- And on being SHOWN, for the titles: this tab being picked, or the whole panel opening.
do
	local Node = Frame
	while Node and Node:IsA("GuiObject") do
		Node:GetPropertyChangedSignal("Visible"):Connect(QueueEven)
		Node = Node.Parent
	end
end

-- The first pass often runs before the panel has been laid out at all, so it is retried until the
-- measurement is real rather than trusted once.
task.spawn(function()
	for _ = 1, 40 do
		Resize()
		if Frame.AbsoluteSize.Y > 2 then
			break
		end
		task.wait(0.1)
	end
	QueueEven()
end)
