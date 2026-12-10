-- LayoutController.luau
-- Applies per-device layout overrides to menus.
--
-- TWO SEPARATE PASSES, and the difference matters:
--
--   MENU DELTAS run only for a profile that has entries in LayoutConfig.Menus - in practice Phone.
--   Desktop and Console have no entries, so the loop touches nothing and a PC player sees exactly
--   what was authored in Studio. Restyling a menu never needs mirroring into config.
--
--   PIXEL CORRECTIONS run on EVERY device, including desktop. Until v3.8.70 they did not: the
--   function returned on desktop before reaching them, so a 720p laptop, a 1440p monitor and a 4K
--   screen all displayed strokes, corners and padding at their raw authored pixel sizes while the
--   frames around them scaled. That is why the same UI read heavy on a small window and washed out
--   on a large one.
--
-- On a phone it also applies the properties LayoutConfig names, as deltas. Everything else stays as
-- authored, so a restyle carries to mobile for free.
--
-- The authored values are CAPTURED before the first override, so switching back - or resizing a
-- window across the breakpoint - restores rather than approximates.
--
-- STROKES ARE SCALED SEPARATELY, and it is worth knowing why, because the opposite was believed here
-- for a while. UIScale DOES scale UIStroke.Thickness - that was measured, not assumed. The problem is
-- that it scales everything ELSE too, and everything else is already fine: every frame is sized in
-- SCALE, so it shrinks with the viewport and the text inside it shrinks with it. Strokes and
-- UITextSizeConstraint floors are the only things in this UI measured in absolute pixels, so they
-- alone stay put while their frame shrinks, and they are the only things that need correcting.
-- Reaching for UIScale to fix them shrinks correct text as the price of fixing an incorrect stroke.
--
-- API:
--   LayoutController.Start()
--   LayoutController.GetProfile() -> "Phone" | "Desktop" | "Console"
--     Exported so other modules branch on the SAME answer rather than re-deriving it. HudPushController
--     uses it; anything else that needs the device should too.
--
-- Optional per-menu key, alongside the profiles rather than inside one:
--   Path          string   exact path from PlayerGui, e.g. "GameUI.Boat". Use it whenever the
--                          frame's name is not unique across PlayerGui, or the recursive
--                          name lookup may find the wrong instance.
--
-- Per-menu settings read from LayoutConfig.Menus[Name][Profile]:
--   AspectRatio   number   overwrites the menu's UIAspectRatioConstraint
--   SizeScale     number   Size = UDim2.fromScale(n, n) - SQUARE, only for square menus
--   SizeMultiply  number   multiplies each authored axis, preserving the menu's shape
--   (both are additionally multiplied by LayoutConfig.ProfileSizeMultiplier[Profile], the
--    whole-device size dial - change that rather than these when EVERYTHING is a little off)
--   Position      UDim2    explicit position, for pulling edge-anchored bars off the safe area
--   UiScale       number   finds or creates a UIScale child. Shrinks text and padding as well as
--                          strokes - prefer the global stroke pass unless a menu genuinely needs
--                          all of its contents smaller
--   Grids         table    { ["dot.path.to.Hold"] = cellsPerRow }, or
--                          { ["dot.path.to.Hold"] = { PerRow = n, CellAspect = width/height } }
--                          CellAspect holds the cell's SHAPE while the column count changes - see
--                          the block above the Grids loop for why a bare number is not enough when
--                          the authored cell height is in pixels
--   MinTouch      table    { "dot.path.to.Button", ... } - raises to MinTouchTargetPixels

local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LayoutConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("LayoutConfig"))

local LayoutController = {}

local IsStarted = false
local Authored = {}
local AppliedProfile = nil

local function Resolve(Root, Path)
	local Current = Root
	for Part in string.gmatch(Path, "[^%.]+") do
		if not Current then
			return nil
		end
		Current = Current:FindFirstChild(Part)
	end
	return Current
end

-- Remembers a property's authored value the FIRST time it is about to change.
--
-- Captured lazily rather than up front: a menu can be restyled between sessions, and snapshotting at
-- startup would freeze whatever happened to be there at that moment.
local function Remember(Instance2, Property, Value)
	Authored[Instance2] = Authored[Instance2] or {}
	if Authored[Instance2][Property] == nil then
		Authored[Instance2][Property] = Value
	end
end

-- Live sizers created by CellAspect grids. Held so crossing back to desktop stops them writing:
-- RestoreAll puts the authored CellSize back, and a sizer still listening would immediately
-- overwrite it on the next AbsoluteSize change.
local GridConnections = {}

local function DisconnectGridSizers()
	for _, Connection in ipairs(GridConnections) do
		Connection:Disconnect()
	end
	table.clear(GridConnections)
end

-- A HUD BAR THAT HudPushController HAS SLID OFF SCREEN (v3.9.386) carries its real home in the
-- "HudPushHome" attribute while it is away. Positions are read from and written to THAT, never to the
-- off-screen Position, so the two controllers cannot undo each other.
--
-- [Marc, phone: "the island helper menu and the settings menu spawns bottom right outside of the screen"]
-- The settings rail is MOVED to the top right on Phone. When a menu was already open as the phone layout
-- landed (the update log at join, or the re-apply 1s after a respawn), HudPushController had recorded the
-- desktop bottom-right spot as home; this controller then moved the bar, and closing the menu glided it
-- back to that stale home - at phone size, which hangs the two buttons off the bottom of the screen.
local HUD_HOME = "HudPushHome"

local function LivePosition(Frame)
	local Home = Frame:GetAttribute(HUD_HOME)
	if typeof(Home) == "UDim2" then
		return Home
	end
	return Frame.Position
end

local function SetHomePosition(Frame, Position)
	if typeof(Frame:GetAttribute(HUD_HOME)) == "UDim2" then
		-- Pushed: HudPushController sees the attribute change, adopts it, and keeps the bar off screen
		-- until the menu closes.
		Frame:SetAttribute(HUD_HOME, Position)
	else
		Frame.Position = Position
	end
end

local function RestoreAll()
	DisconnectGridSizers()

	for Instance2, Properties in pairs(Authored) do
		if Instance2.Parent then
			for Property, Value in pairs(Properties) do
				pcall(function()
					if Property == "Position" and Instance2:IsA("GuiObject") then
						SetHomePosition(Instance2, Value)
					else
						Instance2[Property] = Value
					end
				end)
			end
		end
	end
	table.clear(Authored)
end

-- How much to scale pixel-measured properties by, derived from the viewport rather than tuned per
-- device.
--
-- A frame sized in scale occupies the same FRACTION of any screen, so its pixel size is
-- proportional to the viewport. Scaling strokes, corners and padding by the same proportion keeps
-- the ratios the designer authored, at any resolution, with nothing to retune when a new device
-- appears.
--
-- IT SCALES UP AS WELL AS DOWN as of v3.8.70. It used to be clamped at 1 on the reasoning that a
-- large monitor should not get fatter borders than were authored - but the frames DO get bigger on
-- a large monitor, because they are sized in scale, so holding the border at its authored pixel
-- width is what made 1440p and 4K read as thin and washed out. Capped by MaxPixelScale, since the
-- relationship stops being linear at the top end.
local function PixelScale()
	local Camera = workspace.CurrentCamera
	local Height = Camera and Camera.ViewportSize.Y or 0
	local Reference = LayoutConfig.PixelReferenceHeight or 1080
	if Height <= 0 or Reference <= 0 then
		return 1
	end
	return math.min(Height / Reference, LayoutConfig.MaxPixelScale or 1.5)
end

-- STUD-SIZED BILLBOARDS BELONG TO BillboardStrokeController, which corrects them for DISTANCE and
-- applies this same viewport scale itself. Correcting them here as well would have two modules
-- multiplying one authored value, which is the 3.6.18 fault exactly.
--
-- Only stud-sized: a billboard sized in offset holds its pixel size at any distance, so it is an
-- ordinary bit of UI as far as this pass is concerned and is corrected here.
local function IsStudSizedBillboardChild(Descendant)
	local Billboard = Descendant:FindFirstAncestorWhichIsA("BillboardGui")
	return Billboard ~= nil and (Billboard.Size.Y.Scale > 0 or Billboard.Size.X.Scale > 0)
end

-- THE SAME AS Remember, EXCEPT THE CAPTURED VALUE SURVIVES A :Clone().
--
-- The pass corrects the authored templates on the assumption that a card cloned from one inherits
-- corrected values. That holds only while the clone is taken AFTER the template was corrected, and
-- only while the clone is never corrected again. Both halves fail in practice:
--
--   * A card cloned BEFORE the first pass carries raw authored pixels, and if it is parented after
--     that pass nothing ever walks it again. BoatMenu's Robux card does exactly this - it yields on
--     a price lookup between cloning and parenting - so its 4px stroke sits beside the 3.99px stroke
--     of the card next to it, which is the mismatch that found this.
--   * A card cloned AFTER a pass is already scaled, so remembering its LIVE value records the scaled
--     number as authored and the next pass scales it a second time. At desktop's 0.999 that is
--     invisible; at a phone's ~0.5 the clone lands at a QUARTER of its authored thickness.
--
-- An attribute settles both, because :Clone() copies attributes: the clone carries the number its
-- template was authored at, whenever it was taken and however many passes have run since.
--
-- Track = false (v3.9.484) leaves out the Authored mirror, for elements corrected one at a time as they
-- arrive (see QueueAddedCorrection). Many of those are transient - RIVET's button shine adds and drops a
-- UICorner every 2.5 s - and the mirror would hold each one until a full pass pruned it. Nothing is lost:
-- the stamp IS the authored value, and every full pass corrects from it whether or not RestoreAll put it
-- back first. Mirrored anyway when the stamp could not be written, since there is then nothing else.
local function RememberPixel(Object, Property, Live, Track)
	local Key = "LayoutAuthored_" .. Property

	local Stamped = Object:GetAttribute(Key)
	local IsStamped = Stamped ~= nil
	if Stamped == nil then
		Stamped = Live
		-- pcall, since an attribute refuses some value types a property accepts. Falling back to the
		-- in-memory table is the old behaviour, which is correct for anything never cloned.
		IsStamped = pcall(function()
			Object:SetAttribute(Key, Live)
		end)
	end

	-- Still mirrored into Authored so RestoreAll keeps working untouched.
	if Track ~= false or not IsStamped then
		Remember(Object, Property, Stamped)
	end
	return Stamped
end

-- Corrects the two things in this UI that are measured in absolute pixels and therefore do NOT
-- shrink with the screen: stroke thickness, and the text-size floors that stop a label scaling down.
--
-- ONE ELEMENT (v3.9.484), so the full pass and the per-arrival correction in Start share it rather than
-- keeping two copies of these rules. Returns which of the four it corrected, or nil when it was none of
-- them or needed nothing. Track is passed to RememberPixel.
local function CorrectOne(Descendant, Scale, MinStroke, MinText, MinCorner, Track)
	if Descendant:IsA("UIStroke") then
		if IsStudSizedBillboardChild(Descendant) then
			return nil
		end

		-- A STROKE IN SCALE already follows its frame - or, on text, its text size (v3.9.483: build
		-- catalog and rewards menu). Its Thickness is a FRACTION, so this pass must never touch it:
		-- max(0.02 x Scale, MinStroke) would write 1, a stroke as thick as the frame itself.
		if Descendant.StrokeSizingMode == Enum.StrokeSizingMode.ScaledSize then
			return nil
		end

		-- ALWAYS off the remembered value, never the live one. Apply() runs again on every
		-- respawn, and multiplying the current thickness each time would walk every stroke to
		-- zero over a session.
		local Base = RememberPixel(Descendant, "Thickness", Descendant.Thickness, Track)

		-- A floor, because a 2px stroke scaled to 0.9 does not read as a thinner border - it
		-- reads as a missing one, and several strokes here are the only thing separating a card
		-- from its background.
		Descendant.Thickness = math.max(Base * Scale, MinStroke)
		return "Stroke"

	elseif Descendant:IsA("UITextSizeConstraint") then
		-- Same class of bug as the strokes. A MinTextSize authored against a desktop window is a
		-- promise the label cannot keep on a phone: it refuses to scale below the floor, so it
		-- overflows its box instead. InventoryHint.Title is floored at 40px.
		local Base = RememberPixel(Descendant, "MinTextSize", Descendant.MinTextSize, Track)
		Descendant.MinTextSize = math.max(Base * Scale, MinText)
		return "Text"

	elseif Descendant:IsA("UICorner") then
		-- 257 of these across the two ScreenGuis, and nothing corrected them on any device before
		-- v3.8.70. A radius is the most visible of the four: a 12px corner on a menu that has
		-- doubled in pixel size at 4K reads as a square corner, and the same 12px on a phone reads
		-- as a pill.
		--
		-- A radius expressed in SCALE already follows its frame, so only the offset is touched.
		local Radius = Descendant.CornerRadius
		if Radius.Offset ~= 0 and not IsStudSizedBillboardChild(Descendant) then
			local Base = RememberPixel(Descendant, "CornerRadius", Radius, Track)
			Descendant.CornerRadius = UDim.new(Base.Scale, math.max(Base.Offset * Scale, MinCorner))
			return "Corner"
		end

	elseif Descendant:IsA("UIPadding") then
		-- Same class of bug, lower stakes: padding that reads right at 1080p eats a card on a
		-- phone and disappears at 4K. Each side is remembered separately so a padding authored
		-- part in scale and part in pixels keeps the scale half untouched.
		if not IsStudSizedBillboardChild(Descendant) then
			local Touched = false
			for _, Side in ipairs({ "PaddingTop", "PaddingBottom", "PaddingLeft", "PaddingRight" }) do
				local Value = Descendant[Side]
				if Value.Offset ~= 0 then
					local Base = RememberPixel(Descendant, Side, Value, Track)
					Descendant[Side] = UDim.new(Base.Scale, math.floor((Base.Offset * Scale) + 0.5))
					Touched = true
				end
			end
			if Touched then
				return "Padding"
			end
		end
	end

	return nil
end

-- The whole of one root. Returns the counts, so a caller can assert coverage rather than trust it.
local function ApplyPixelCorrections(Root, Scale, MinStroke, MinText, MinCorner)
	local Strokes, Texts, Corners, Paddings = 0, 0, 0, 0

	for _, Descendant in ipairs(Root:GetDescendants()) do
		local Corrected = CorrectOne(Descendant, Scale, MinStroke, MinText, MinCorner, true)
		if Corrected == "Stroke" then
			Strokes += 1
		elseif Corrected == "Text" then
			Texts += 1
		elseif Corrected == "Corner" then
			Corners += 1
		elseif Corrected == "Padding" then
			Paddings += 1
		end
	end

	return Strokes, Texts, Corners, Paddings
end

-- SizeFactor is LayoutConfig.ProfileSizeMultiplier for the active profile: a whole-device nudge that
-- multiplies the two SIZE settings and nothing else. Shape, position and touch minimums are
-- deliberately outside it - see the comment on the config value.
local function ApplyMenu(Menu, Settings, SizeFactor)
	if Settings.AspectRatio then
		local Constraint = Menu:FindFirstChildOfClass("UIAspectRatioConstraint")
		if Constraint then
			Remember(Constraint, "AspectRatio", Constraint.AspectRatio)
			Constraint.AspectRatio = Settings.AspectRatio
		end
	end

	if Settings.SizeScale then
		Remember(Menu, "Size", Menu.Size)
		local Wanted = Settings.SizeScale * SizeFactor
		Menu.Size = UDim2.fromScale(Wanted, Wanted)
	end

	-- SizeScale forces a square, which is right for the square menus that use it and wrong for
	-- anything else. A HUD bar at 0.32 x 0.126 has to keep its proportions, so this multiplies each
	-- authored axis instead of replacing both.
	if Settings.SizeMultiply then
		Remember(Menu, "Size", Menu.Size)
		local Base = Authored[Menu].Size
		local Factor = Settings.SizeMultiply * SizeFactor
		Menu.Size = UDim2.new(
			Base.X.Scale * Factor,
			Base.X.Offset * Factor,
			Base.Y.Scale * Factor,
			Base.Y.Offset * Factor
		)
	end

	if Settings.Position then
		-- The bar's HOME, not where HudPushController may have slid it (see SetHomePosition).
		Remember(Menu, "Position", LivePosition(Menu))
		SetHomePosition(Menu, Settings.Position)
	end

	if Settings.UiScale then
		local Scale = Menu:FindFirstChildOfClass("UIScale")
		if not Scale then
			Scale = Instance.new("UIScale")
			Scale.Parent = Menu
		end
		Remember(Scale, "Scale", Scale.Scale)
		Scale.Scale = Settings.UiScale
	end

	-- CHANGING THE COLUMN COUNT CHANGES THE CELL'S SHAPE, and for a cell whose height is authored in
	-- PIXELS there is nothing in the layout that puts the shape back.
	--
	-- The merchant's buy cards are the case that made this visible. Authored 0.31 wide by 200px tall,
	-- which MEASURES 198.7 x 200 on a 1528-wide desktop - square, and every child of the card is sized
	-- in scale of it, so square is what the artwork was drawn against. Dropping to 2 columns on a phone
	-- widens the cell to 0.49 of the scroller while the 200px height sits still: about 283 x 200 on a
	-- 1136-wide phone, and 350 x 200 on a wide window. The card stretches, the round item icon goes
	-- oval, and the two footer buttons splay out along the bottom. That is the "weird grid".
	--
	-- CellAspect fixes the SHAPE instead of the height: the height is recomputed from the measured cell
	-- width every time the container resizes, so the cell is the same shape on every device and a phone
	-- simply shows fewer rows of it. A grid without CellAspect keeps the old behaviour exactly.
	for Path, Entry in pairs(Settings.Grids or {}) do
		local PerRow = tonumber(Entry) or tonumber(type(Entry) == "table" and Entry.PerRow or nil) or 0
		local CellAspect = type(Entry) == "table" and tonumber(Entry.CellAspect) or nil

		local Hold = Resolve(Menu, Path)
		local Grid = Hold and Hold:FindFirstChildOfClass("UIGridLayout")
		if Grid and PerRow >= 1 then
			Remember(Grid, "FillDirectionMaxCells", Grid.FillDirectionMaxCells)
			Remember(Grid, "CellSize", Grid.CellSize)

			Grid.FillDirectionMaxCells = PerRow

			-- Width recomputed as a SCALE so the row count is right without depending on a sizer
			-- script having run. Height keeps its authored ratio.
			local GapScale = Grid.CellPadding.X.Scale
			local WidthScale = (1 - (GapScale * (PerRow - 1))) / PerRow

			if CellAspect and CellAspect > 0 then
				-- OFFSET height, not scale: a height scale is measured against the HOLD, and the hold
				-- grows with its own content here (AutomaticCanvasSize), so a scale height would feed
				-- back into itself. This is the same reason the sell grid was authored in pixels.
				local Scroll = Hold.Parent

				local function Resize()
					local Width = Hold.AbsoluteSize.X
					-- Zero means it has not rendered yet - in Edit mode, or before the first frame.
					-- Writing a height from it collapses every cell to a line. The AbsoluteSize
					-- connection below runs this again the moment there is something to measure.
					if Width < 1 then
						return
					end

					-- The scrollbar's width is RESERVED rather than measured. The hold is sized {1, 0}
					-- against the scroller, but the bar takes its thickness off the CANVAS - so filling
					-- the hold puts the last column's outer edge under the bar. MEASURED at 8px on the
					-- merchant's buy grid, which is where the right-hand card's Robux button was shaved.
					--
					-- Reading AbsoluteCanvasSize instead would be exact, and would also be a loop: the
					-- bar only exists while the content overflows, so a grid sitting near the overflow
					-- boundary would widen its cells when the bar vanished and narrow them when it came
					-- back, forever. A fixed reserve costs 8px of 661 and cannot oscillate.
					--
					-- TWICE the thickness when the grid is CENTRED, because centring splits the leftover
					-- width evenly: reserving one bar's worth gives half of it back to the right margin
					-- and leaves the row 4px under the bar anyway. Measured exactly that way first.
					local Usable = Width
					if Scroll and Scroll:IsA("ScrollingFrame") then
						local Centred = Grid.HorizontalAlignment == Enum.HorizontalAlignment.Center
						Usable = Width - (Scroll.ScrollBarThickness * (Centred and 2 or 1))
					end

					local GapPixels = (Grid.CellPadding.X.Scale * Width) + Grid.CellPadding.X.Offset
					local CellWidth = (Usable - (GapPixels * (PerRow - 1))) / PerRow
					if CellWidth < 1 then
						return
					end

					-- Width still goes back as a SCALE so the columns track the hold between
					-- measurements; only the height has to be pixels.
					--
					-- UNLESS THE GRID HOLDS ITS OWN SHAPE (v3.9.482): a UIAspectRatioConstraint under the
					-- grid, ScaleWithParentSize on Width, takes each cell's height from its width and
					-- ignores CellSize.Y entirely (measured), so no pixel height is written - the Rewards
					-- grids are authored that way, all in scale. FitWithinMaxSize constraints keep the
					-- pixel height: theirs is a real box, and a zero one collapses the cells to a point.
					local Shape = Grid:FindFirstChildOfClass("UIAspectRatioConstraint")
					local HoldsShape = Shape ~= nil
						and Shape.AspectType == Enum.AspectType.ScaleWithParentSize
						and Shape.DominantAxis == Enum.DominantAxis.Width
					local Wanted = HoldsShape and UDim2.fromScale(CellWidth / Width, 0)
						or UDim2.new(CellWidth / Width, 0, 0, math.floor((CellWidth / CellAspect) + 0.5))
					-- Guarded because writing the height changes the hold's own height, which fires
					-- AbsoluteSize again. Idempotent either way, but this stops the round trip.
					if Grid.CellSize ~= Wanted then
						Grid.CellSize = Wanted
					end
				end

				Resize()
				GridConnections[#GridConnections + 1] =
					Hold:GetPropertyChangedSignal("AbsoluteSize"):Connect(Resize)
			else
				local OldWidth = Grid.CellSize.X.Scale
				local Ratio = OldWidth > 0 and (Grid.CellSize.Y.Scale / OldWidth) or 0

				if Ratio > 0 then
					Grid.CellSize = UDim2.fromScale(WidthScale, WidthScale * Ratio)
				else
					Grid.CellSize = UDim2.new(WidthScale, 0, Grid.CellSize.Y.Scale, Grid.CellSize.Y.Offset)
				end
			end
		end
	end

	-- Touch targets, enforced as a MINIMUM rather than a fixed size: a button already big enough is
	-- left alone.
	for _, Path in ipairs(Settings.MinTouch or {}) do
		local Button = Resolve(Menu, Path)
		if Button and Button:IsA("GuiObject") then
			local Constraint = Button:FindFirstChildOfClass("UISizeConstraint")
			if not Constraint then
				Constraint = Instance.new("UISizeConstraint")
				Constraint.Parent = Button
			end
			Remember(Constraint, "MinSize", Constraint.MinSize)
			local Minimum = LayoutConfig.MinTouchTargetPixels or 44
			Constraint.MinSize = Vector2.new(Minimum, Minimum)
		end
	end
end

local function ResolveProfile()
	-- Testing override, first so it wins over everything. Must be nil in a published place.
	local Forced = LayoutConfig.ForceProfile
	if type(Forced) == "string" and Forced ~= "" then
		return Forced
	end

	-- A TV reports DisplaySize.Large, exactly like a monitor, so the ten-foot check has to come first
	-- or console would silently be handled as desktop.
	local Ok, IsTenFoot = pcall(function()
		return GuiService:IsTenFootInterface()
	end)
	if Ok and IsTenFoot then
		return "Console"
	end

	-- TOUCH-FIRST DEVICES (v3.9.297), detected the way the DevForum thread Marc linked does it
	-- (devforum.roblox.com/t/how-to-check-player-device/3344282): a touch screen and NO keyboard. That
	-- is a phone or a tablet; a touchscreen laptop, or an iPad with a keyboard attached, has a keyboard
	-- and is laid out as a desktop.
	--
	-- WHY DisplaySize ALONE WAS WRONG: it only ever said "Phone" for Small, and plenty of real phones -
	-- the larger ones especially - report Medium, which LayoutConfig.Profiles maps to Desktop. Those
	-- phones got the desktop layout: the settings and island-helper buttons where a PC has them
	-- (Marc: "the ui placements for settings and island helper is not 100% accurate on mobile").
	--
	-- PHONE OR TABLET is the SHORT SIDE of the screen in GUI units, which is orientation-proof: phones
	-- are ~360-430, the smallest iPad 744. A tablet keeps the desktop layout it was audited against
	-- (v3.9.282) - the DevForum snippet calls both "Mobile", which here would give an iPad the phone
	-- layout's enlarged buttons.
	--
	-- DELIBERATELY NOT re-decided on every input switch, as that snippet does with LastInputTypeChanged:
	-- that suits input PROMPTS, but a LAYOUT that follows the last input would flip a touchscreen laptop
	-- between phone and desktop every time it was tapped. Apply() re-runs this on resize, rotation and
	-- respawn, which is when the answer can actually change.
	local TouchFirst = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	local Camera = workspace.CurrentCamera
	local Viewport = Camera and Camera.ViewportSize or Vector2.zero
	local ShortSide = math.min(Viewport.X, Viewport.Y)
	local PhoneMax = tonumber(LayoutConfig.PhoneMaxShortSide) or 600

	-- A PHONE-SIZED TOUCH SCREEN IS A PHONE, KEYBOARD OR NOT (v3.9.385) [Marc: "the island helper menu and the
	-- settings menu spawns bottom right outside of the screen due to not detecting proper device" ... "this
	-- happens just on mobile" ... "cuz it thinks im on desktop"].
	--
	-- Some phones report KeyboardEnabled = true, so TouchFirst below was false for them and they fell
	-- through to DisplaySize - where larger phones say Medium, which maps to Desktop. Screen size settles
	-- it instead: no touchscreen laptop or keyboard iPad has a short side this small (smallest iPad 744),
	-- and a PC without a touch screen never reaches this line.
	if UserInputService.TouchEnabled and ShortSide > 0 and ShortSide <= PhoneMax then
		return "Phone"
	end

	if TouchFirst then
		-- A zero viewport (camera not ready yet) falls back to DisplaySize; Apply runs again on resize.
		if ShortSide > 0 then
			return ShortSide <= PhoneMax and "Phone" or (LayoutConfig.TabletProfile or "Desktop")
		end
	end

	local Profile = LayoutConfig.Profiles[GuiService.ViewportDisplaySize] or "Desktop"

	-- A PHONE HAS A TOUCH SCREEN (v3.9.199). ViewportDisplaySize is Small for any small viewport, and a
	-- PC can get there - a small or low-resolution window, or a high display-scaling setting - which
	-- handed Alex the whole phone layout on a desktop: the island-helper and settings buttons up in the
	-- top-right corner that SettingsBar's Phone entry moves them to. Small without a touch-first screen
	-- is a small desktop window, so it keeps the desktop layout. (Since v3.9.297 touch-first devices are
	-- decided above, so reaching here with Phone means a non-touch-first device with a small window.)
	--
	-- Studio's device emulator turns touch on, so phone testing there still reaches Phone; so does
	-- LayoutConfig.ForceProfile.
	if Profile == "Phone" and not TouchFirst then
		return "Desktop"
	end

	return Profile
end

-- What the detection saw, for /device (v3.9.297) - so a misplaced layout on a real phone can be read
-- off the phone itself instead of guessed at from Studio.
function LayoutController.Describe()
	local Camera = workspace.CurrentCamera
	local Viewport = Camera and Camera.ViewportSize or Vector2.zero
	local TenFoot = false
	pcall(function()
		TenFoot = GuiService:IsTenFootInterface()
	end)
	return string.format("Layout %s | touch %s, keyboard %s, gamepad %s, TV %s | screen %dx%d (short %d) | DisplaySize %s",
		ResolveProfile(),
		UserInputService.TouchEnabled and "yes" or "no",
		UserInputService.KeyboardEnabled and "yes" or "no",
		UserInputService.GamepadEnabled and "yes" or "no",
		TenFoot and "yes" or "no",
		Viewport.X, Viewport.Y, math.min(Viewport.X, Viewport.Y),
		GuiService.ViewportDisplaySize.Name)
end

-- The pixel pass, split out because it has to run on far more than a profile change.
--
-- Corrections are applied across whole ScreenGuis rather than per menu, because they are uniform
-- across the UI and there is nothing menu-specific to decide. That also covers every frame with no
-- entry in LayoutConfig.Menus at all, which is most of them.
--
-- Sweeping the authored TEMPLATES covers MOST runtime content: cards, cells and wallet rows are
-- cloned from templates that live inside these ScreenGuis, so a clone taken after a pass inherits
-- the corrected values.
--
-- IT IS NOT ENOUGH ON ITS OWN, which this comment used to claim it was. A card cloned BEFORE the
-- first pass and parented after it is never walked, and stands in its menu at raw authored pixels
-- for the rest of the session. The DescendantAdded watchers in Start cover that case - correcting
-- each element as it arrives rather than running this again (v3.9.484) - and RememberPixel stops a
-- clone being scaled a second time.
local function ApplyPixelPass()
	-- Drop references to UI elements that have been destroyed since the last pass.
	-- Authored holds UIStroke/UICorner/etc. instances for value restoration, but
	-- when menus close or the player respawns, those instances are destroyed and
	-- the references would otherwise stay in memory forever.
	for InstanceRef in pairs(Authored) do
		if not InstanceRef.Parent then
			Authored[InstanceRef] = nil
		end
	end

	local Player = Players.LocalPlayer
	local PlayerGui = Player and Player:FindFirstChild("PlayerGui")
	if not PlayerGui then
		return
	end

	local Scale = PixelScale()
	local MinStroke = LayoutConfig.MinStrokeThickness or 1
	local MinText = LayoutConfig.MinTextSizeFloorPixels or 8
	local MinCorner = LayoutConfig.MinCornerRadiusPixels or 2

	for _, Name in ipairs(LayoutConfig.StrokeRoots or {}) do
		local Root = PlayerGui:FindFirstChild(Name)
		if Root then
			ApplyPixelCorrections(Root, Scale, MinStroke, MinText, MinCorner)
		end
	end
end

-- The pass walks every descendant of both ScreenGuis, and a window being dragged fires ViewportSize
-- on more or less every frame, so it is coalesced rather than run per event.
local PixelPassQueued = false

local function QueuePixelPass()
	if PixelPassQueued then
		return
	end

	PixelPassQueued = true
	task.delay(0.1, function()
		PixelPassQueued = false
		ApplyPixelPass()
	end)
end

-- ELEMENTS THAT ARRIVE AFTER A PASS ARE CORRECTED ONE BY ONE (v3.9.484), not by walking the whole UI
-- again [Marc: "find why fps drops when you left click and left click to mine or chop"].
--
-- Every arrival used to queue a FULL pass: 9,720 descendants, 18.8 ms on a fast PC. RIVET's button shine
-- adds a UICorner to the Settings menu's Redeem button every 2.5 s - menu closed or not - so the whole UI
-- was re-walked every 2.5 s for the entire session, a dropped frame each time, and every menu that clones
-- cards paid the same again. Only what arrived needs correcting, and it is corrected from its stamp
-- exactly as the full pass would, so a clone of a corrected template still scales once and only once.
--
-- Still 0.1 s behind the first arrival, as the full pass was, so a value written just AFTER parenting
-- is the one that gets stamped, and a burst of clones costs a single resume.
local PendingAdded = {}
local AddedCorrectionQueued = false

local function QueueAddedCorrection(Root, Added)
	PendingAdded[Added] = Root
	if AddedCorrectionQueued then
		return
	end

	AddedCorrectionQueued = true
	task.delay(0.1, function()
		AddedCorrectionQueued = false
		local Batch = PendingAdded
		PendingAdded = {}

		local Scale = PixelScale()
		local MinStroke = LayoutConfig.MinStrokeThickness or 1
		local MinText = LayoutConfig.MinTextSizeFloorPixels or 8
		local MinCorner = LayoutConfig.MinCornerRadiusPixels or 2

		for Element, ElementRoot in pairs(Batch) do
			-- Gone again already, or moved out of the watched UI: the full pass would not touch it either.
			if Element:IsDescendantOf(ElementRoot) then
				CorrectOne(Element, Scale, MinStroke, MinText, MinCorner, false)
			end
		end
	end)
end

-- Menus whose FRAME did not exist when the deltas last ran, so they can be retried rather than lost.
--
-- THE MENU PASS IS ONE-SHOT, and that is the bug this exists for. It only runs when the profile
-- CHANGES, so the very first Apply is the only one most sessions ever get. Any menu not yet in
-- PlayerGui at that instant was skipped SILENTLY and kept its desktop geometry for the whole session -
-- which is what put the settings button and the helper bar in the wrong place on phones.
local PendingMenus = {}

-- One menu's phone deltas. Returns whether it resolved, and records it for retry when it did not.
local function ApplyMenuDelta(PlayerGui, Name, Menu, Profile, SizeFactor)
	local Settings = Menu[Profile]
	if not Settings then
		PendingMenus[Name] = nil
		return true
	end

	-- A BARE NAME IS A RECURSIVE SEARCH, AND NAMES ARE NOT UNIQUE. "Boat" is both the HUD frame and a
	-- card template inside BoatMenu, and FindFirstChild answers with whichever it reaches first - so
	-- the HUD entry could silently resize a template instead. An optional Path resolves from PlayerGui
	-- exactly, with no searching.
	local Target
	if Menu.Path then
		Target = Resolve(PlayerGui, Menu.Path)
	else
		Target = PlayerGui:FindFirstChild(Name, true)
	end

	if Target and Target:IsA("GuiObject") then
		ApplyMenu(Target, Settings, SizeFactor)
		PendingMenus[Name] = nil
		return true
	end

	PendingMenus[Name] = true
	return false
end

-- Re-tries only the menus that were missing, against the profile already applied. Cheap by
-- construction: once every menu has resolved the table is empty and this returns at the first line.
local function RetryPendingMenus()
	if not next(PendingMenus) or not AppliedProfile then
		return
	end

	local Player = Players.LocalPlayer
	local PlayerGui = Player and Player:FindFirstChild("PlayerGui")
	if not PlayerGui then
		return
	end

	local SizeFactor = tonumber((LayoutConfig.ProfileSizeMultiplier or {})[AppliedProfile]) or 1

	-- Clearing a key during pairs is defined behaviour in Lua; ApplyMenuDelta only ever clears or
	-- re-sets an existing one, never adds.
	for Name in pairs(PendingMenus) do
		local Menu = LayoutConfig.Menus[Name]
		if Menu then
			ApplyMenuDelta(PlayerGui, Name, Menu, AppliedProfile, SizeFactor)
		else
			PendingMenus[Name] = nil
		end
	end
end

local function Apply()
	local Profile = ResolveProfile()

	if Profile ~= AppliedProfile then
		AppliedProfile = Profile

		-- Anything previously overridden goes back first, so crossing the breakpoint in either
		-- direction lands on the authored values rather than stacking one profile on another.
		RestoreAll()

		local SizeFactor = tonumber((LayoutConfig.ProfileSizeMultiplier or {})[Profile]) or 1

		local Player = Players.LocalPlayer
		local PlayerGui = Player and Player:FindFirstChild("PlayerGui")
		if PlayerGui then
			-- NO EARLY RETURN FOR DESKTOP any more. Desktop and Console simply have no entries in
			-- LayoutConfig.Menus, so this loop writes nothing for them - which preserves the authored
			-- desktop look just as firmly as returning did, and means a profile that gains entries
			-- later starts working without a code change.
			for Name, Menu in pairs(LayoutConfig.Menus) do
				ApplyMenuDelta(PlayerGui, Name, Menu, Profile, SizeFactor)
			end
		end
	end

	-- EVERY DEVICE, every time. This is the half that used to be unreachable on desktop.
	ApplyPixelPass()
end

-- The active profile, resolved fresh rather than returning AppliedProfile, so a caller asking before
-- Start has run still gets the right answer instead of nil.
function LayoutController.GetProfile()
	return ResolveProfile()
end

function LayoutController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	-- /device (alias /layout, v3.9.297): what the layout detection saw, as a toast and in the F9
	-- console - for reading a phone's answer off the phone itself. Read-only, so it is open to every
	-- player; hidden from autocomplete so it does not clutter the chat list. The TextChatCommand is
	-- authored under TextChatService, like every other command.
	task.spawn(function()
		local TextChatService = game:GetService("TextChatService")
		local Command = TextChatService:WaitForChild("DeviceCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			return
		end
		Command.Triggered:Connect(function()
			local Text = LayoutController.Describe()
			print("[Layout] " .. Text)
			pcall(function()
				local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
				ToastsService:SpawnNotification(Text, 8)
			end)
		end)
	end)

	task.spawn(function()
		local Player = Players.LocalPlayer
		local PlayerGui = Player:WaitForChild("PlayerGui")

		-- WAITED FOR THE SCREENGUIS THEMSELVES, not a flat second.
		--
		-- A menu resolved before its ScreenGui exists is skipped silently, and StarterGui is copied into
		-- PlayerGui on spawn - so on a phone that takes twenty seconds to load its assets, one second was
		-- nowhere near it. The whole menu pass then ran against an empty PlayerGui, found nothing, and
		-- never ran again, because it only runs when the PROFILE changes. Every phone override in
		-- LayoutConfig.Menus was lost for the session, including the two explicit Position overrides -
		-- SettingsBar and PowerTimers - which is what Marc saw sitting in the wrong place.
		--
		-- Bounded, so a root that never arrives costs 20 seconds rather than the pass never running at
		-- all, and the retry below covers whatever is still missing after that.
		for _, Name in ipairs(LayoutConfig.StrokeRoots or {}) do
			PlayerGui:WaitForChild(Name, 20)
		end
		task.wait(0.25)
		Apply()

		GuiService:GetPropertyChangedSignal("ViewportDisplaySize"):Connect(Apply)

		-- A PASS IS A SNAPSHOT, AND MENUS BUILD THEIR CONTENT LONG AFTER IT RAN.
		--
		-- Rather than ask every menu that clones a card to remember to request a pass - which is the
		-- kind of promise that holds until the next menu is written - the roots report what arrived.
		--
		-- Filtered to the four classes this pass actually touches, so ordinary UI churn (a label
		-- retexted, a frame shown, a viewport model swapped) queues nothing at all. None of the four is
		-- created by the pass itself, so there is no feedback loop, and QueueAddedCorrection coalesces a
		-- burst of clones into a single resume 0.1s later that corrects only what arrived (v3.9.484).
		local function WatchRoot(Root)
			Root.DescendantAdded:Connect(function(Added)
				if
					Added:IsA("UIStroke")
					or Added:IsA("UITextSizeConstraint")
					or Added:IsA("UICorner")
					or Added:IsA("UIPadding")
				then
					QueueAddedCorrection(Root, Added)
				end
			end)
		end

		local StrokeRoots = LayoutConfig.StrokeRoots or {}
		for _, Name in ipairs(StrokeRoots) do
			local Root = PlayerGui:FindFirstChild(Name)
			if Root then
				WatchRoot(Root)
			end
		end

		-- ResetOnSpawn replaces a whole ScreenGui, so the watcher has to follow the replacement.
		--
		-- AND A ROOT THAT ARRIVES GETS A FULL PASS (v3.9.484). It comes in already filled, so nothing in
		-- it fires the watcher just connected. While every arrival queued a full pass, the next arrival
		-- anywhere swept such a root up by accident - a GameUI later than the 20 s wait above, say. Now
		-- that arrivals are corrected one by one, a root that turns up has to ask for its own.
		PlayerGui.ChildAdded:Connect(function(Child)
			if table.find(StrokeRoots, Child.Name) then
				WatchRoot(Child)
				QueuePixelPass()
			end
		end)

		-- LATE MENUS, for the same reason the pixel pass needed a watcher: the menu deltas run only on a
		-- profile change, so a frame that turns up afterwards - a ScreenGui still replicating, or a panel
		-- built at runtime - would keep its desktop geometry for the rest of the session with nothing
		-- said. Waiting for the roots above fixes the common case; this covers the rest.
		--
		-- FREE ONCE EVERYTHING HAS RESOLVED. PendingMenus is empty in the normal case, so this bails on
		-- its first condition and never reaches the debounce, let alone the retry.
		local RetryQueued = false
		PlayerGui.DescendantAdded:Connect(function(Added)
			if RetryQueued or not next(PendingMenus) or not Added:IsA("GuiObject") then
				return
			end

			RetryQueued = true
			task.delay(0.25, function()
				RetryQueued = false
				RetryPendingMenus()
			end)
		end)

		-- THE PIXEL PASS HAS TO FOLLOW PLAIN RESIZES TOO. Dragging a window from half-screen to full
		-- screen, or a console changing output resolution, usually does not cross a DisplaySize
		-- breakpoint - so ViewportDisplaySize never fires, while every stroke, corner and padding in
		-- the UI is now wrong for the new height.
		local CameraConnection = nil

		local function BindCamera()
			if CameraConnection then
				CameraConnection:Disconnect()
				CameraConnection = nil
			end

			local Camera = workspace.CurrentCamera
			if Camera then
				CameraConnection = Camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
					QueuePixelPass()
					-- The phone/tablet decision reads the screen's short side (v3.9.297), so a resize can
					-- change the PROFILE without crossing a DisplaySize breakpoint. Re-applied only when
					-- the answer actually differs; a plain resize stays a pixel pass.
					if AppliedProfile ~= nil and ResolveProfile() ~= AppliedProfile then
						Apply()
					end
				end)
			end
		end

		BindCamera()
		workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(BindCamera)

		-- A window resized across the breakpoint changes ViewportDisplaySize, but a respawn replaces
		-- the GUI without one - so it is reapplied there too.
		Player.CharacterAdded:Connect(function()
			task.wait(1)
			AppliedProfile = nil
			Apply()
		end)
	end)
end

return LayoutController
