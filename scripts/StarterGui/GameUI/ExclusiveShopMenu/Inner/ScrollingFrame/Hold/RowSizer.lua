-- Keeps the shop's rows proportional on any screen.
--
-- Every row in this canvas is authored in PIXELS - 212 for an offer, 340 for the lucky pack, 34 for a
-- section header, 137 per step on the lucky-pack track - while the panel around them is authored in
-- VIEWPORT SCALE. On a desktop that is fine. On a landscape phone the panel shrinks to about a third
-- and the rows do not, so one offer card ends up 97% of the visible scroll (measured, at a phone-sized
-- panel) with its artwork and its title spilling out past the panel edges. Reported by a tester: the
-- shop "does not scale on mobile, all the icons are just popping out and covering the whole screen".
--
-- ONE UIScale ON THE CANVAS CONTENT, rather than a list of corrected sizes. Every offset inside Hold -
-- the row heights, the track steps and their arrows, the list padding, the card gutters - is authored
-- against the same panel, so they all want the same correction, and a UIScale applies it to all of them
-- including whatever row is added next. The alternative was enumerating fifty-odd properties and
-- keeping that list in step with the artwork forever.
--
-- HOLD IS WIDENED BY 1/Scale to compensate. A UIScale shrinks the frame it sits on as well as that
-- frame's contents, and every row is {1, 0} wide, so without this the rows would stop short of the
-- canvas by exactly the scale factor.
--
-- The size is expressed as HOW MANY ROWS MUST FIT rather than as a design resolution, which is the same
-- reasoning as LayoutController's CellAspect grids - the cell keeps its SHAPE and a small screen simply
-- shows fewer of them. It says what the layout is actually for, and it needs no assumption about the
-- screen the art was drawn on. 2.66 is what the panel shows on a 1920x1080 screen as authored, so
-- nothing changes at or above that size and only smaller screens are corrected.
--
-- This menu has no LayoutConfig profile at all, which is why it needed its own sizer. If one is added
-- later, nothing here has to change: every number below is measured off the rendered panel.

local RowsVisible = 2.66

-- A floor, so a very small window gives small cards rather than unreadable ones. Past this the scroll
-- shows fewer rows instead of shrinking further.
local MinScale = 0.3

-- Real pixels kept clear between the cards and the scroll's edges / bar, at every scale. See Resize.
local EdgeGap = 2

local Hold = script.Parent
local Scroll = Hold.Parent

-- The standard offer row, and the yardstick for every other pixel in the canvas. Read rather than
-- written down here, so re-authoring the cards taller moves this with them.
local Reference = Hold:FindFirstChild("OfferTemplate")

local Scale = Hold:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
Scale.Name = "RowScale"
Scale.Parent = Hold

local function Resize()
	if not Reference or not Scroll:IsA("ScrollingFrame") then
		return
	end

	local Row = Reference.Size.Y.Offset
	local Visible = Scroll.AbsoluteSize.Y

	-- A zero measurement means the panel is not rendered yet, and writing from it would collapse the
	-- whole canvas to the floor scale.
	if Row < 1 or Visible < 1 then
		return
	end

	local Wanted = math.clamp(Visible / (Row * RowsVisible), MinScale, 1)
	Scale.Scale = Wanted
	-- THE SCROLLBAR IS RESERVED, in real pixels (v3.9.280) [Marc: "on mobile exclusive shop ... the
	-- right side of some menu panels are clipped a bit"]. The vertical bar is drawn OVER the canvas, and
	-- the only gap left for it was Hold's right padding - which sits inside this UIScale and so shrinks
	-- with it. MEASURED: on a phone-sized panel the rows draw at 0.5 and the rightmost card's border ran
	-- 5px under the 10px bar (0.5px even on PC). The offset is divided by Wanted because the UIScale
	-- multiplies it back, so the reserve is exactly one bar at every scale. VerticalScrollBarInset does
	-- not help here: Hold is sized off the canvas, which keeps the bar's width either way.
	--
	-- Plus EdgeGap real pixels on BOTH sides: Hold's own padding scales down with the rows, and on a
	-- 667x375 phone it left the card borders touching the bar (0.0px). Position is not scaled by the
	-- UIScale, so the left gap is the offset as written.
	local Bar = Scroll.ScrollBarThickness
	Hold.Position = UDim2.new(0, EdgeGap, Hold.Position.Y.Scale, Hold.Position.Y.Offset)
	Hold.Size = UDim2.new(1 / Wanted, -(Bar + EdgeGap * 2) / Wanted, Hold.Size.Y.Scale, Hold.Size.Y.Offset)
end

-- Driven off the SCROLL, never off Hold: Resize writes Hold's own size, so watching Hold would have it
-- measuring the thing it had just written. The scroll's own size is untouched by any of this.
Scroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(Resize)

-- And on VISIBILITY.
--
-- A hidden frame measures zero, so the sizer bails and the canvas keeps whatever was baked in at edit
-- time - a desktop pixel height on a phone. A hidden frame's AbsoluteSize never changes either, so the
-- resize signal alone would never recover. Every ancestor is watched: the menu and the panel body can
-- each hide this.
local function WatchVisibility(Object)
	while Object and Object ~= game do
		if Object:IsA("GuiObject") then
			Object:GetPropertyChangedSignal("Visible"):Connect(function()
				-- Deferred a frame: AbsoluteSize is still stale in the tick the frame is shown.
				task.defer(Resize)
			end)
		end
		Object = Object.Parent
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
