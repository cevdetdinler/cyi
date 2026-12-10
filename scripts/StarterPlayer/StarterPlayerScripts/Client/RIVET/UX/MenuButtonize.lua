-- MenuButtonize.lua
-- Shared client helper for RIVET menu button feedback.
--
-- API:
--   MenuButtonize.Buttonize(Detect, Object, Scale?, Options?)
--   MenuButtonize.Buttonize(Detect, Object, Options?)
--   MenuButtonize.ButtonColor(Button, State)
--   MenuButtonize.PlaySfx(Name)
--   MenuButtonize.PlayHoverSound()
--
-- Notes:
--   Detect is the GuiButton receiving input.
--   Object is the visual target to scale, either a GuiObject or a UIScale.
--   Options.Scale can replace the Scale argument when an options table is passed as arg 3.
--   If Object's visual container has a descendant GuiObject named "Icon", Buttonize
--   also rotates that icon on hover and restores it on hover end.
--   Icon rotation options:
--     nil -> default hover target Rotation -20.
--     { IconRotation = false } -> disables icon rotation.
--     { IconRotation = 12 } -> exact hover target Rotation 12.
--     { IconRotation = { Amount = 12, Direction = "Left" } } -> hover target Rotation -12.
--     { IconRotation = { Direction = "Random", Amount = 12 } } -> randomly chooses -12 or 12.
--     { IconRotation = { Min = -18, Max = 18 } } -> random hover target in that range.
--     { IconRotation = NumberRange.new(-18, 18) } -> random hover target in that range.
--   ButtonColor state matches the old MenuHandler/MenuButtonize state ids.

local GuiService = game:GetService("GuiService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local MenuButtonize = {}
local RandomGenerator = Random.new()
local DefaultIconRotation = -20
local DefaultIconRotationAmount = math.abs(DefaultIconRotation)

local States = {
	[1] = {
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(143, 236, 22)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(174, 254, 63)),
		}),
		Color3.fromRGB(25, 130, 2),
	},
	[2] = {
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(132, 132, 132)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(203, 203, 203)),
		}),
		Color3.fromRGB(84, 84, 84),
	},
	[3] = {
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 179, 0)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(245, 254, 69)),
		}),
		Color3.fromRGB(176, 72, 0),
	},
	[4] = {
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(172, 28, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(230, 134, 254)),
		}),
		Color3.fromRGB(122, 27, 189),
	},
	[5] = {
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(216, 57, 57)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(254, 55, 134)),
		}),
		Color3.fromRGB(156, 25, 45),
	},
	[6] = {
		ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(60, 161, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(75, 224, 254)),
		}),
		Color3.fromRGB(23, 92, 156),
	},
}

local function GetSfx(Name)
	local SfxFolder = SoundService:FindFirstChild("SFX")
	-- Recursive so sounds nested under SFX subfolders (SFX.RIVET.*, SFX.GAME.*) resolve by name.
	local Sound = SfxFolder and SfxFolder:FindFirstChild(Name, true)
	if Sound and Sound:IsA("Sound") then
		return Sound
	end

	return nil
end

local function ScaleSize(Size, Factor)
	return UDim2.new(
		Size.X.Scale * Factor,
		math.round(Size.X.Offset * Factor),
		Size.Y.Scale * Factor,
		math.round(Size.Y.Offset * Factor)
	)
end

local function GetButtonContainer(Object)
	if Object:IsA("UIScale") then
		return Object.Parent
	end

	return Object
end

local function GetHoverIcon(Container)
	local Icon = Container and Container:FindFirstChild("Icon", true)
	if Icon and Icon:IsA("GuiObject") then
		return Icon
	end

	return nil
end

local function GetNumber(Value)
	if typeof(Value) == "number" then
		return Value
	end
	if typeof(Value) == "string" then
		return tonumber(Value)
	end

	return nil
end

local function ResolveRotationDirection(Direction)
	if typeof(Direction) == "number" then
		if Direction < 0 then
			return -1
		end

		return 1
	end
	if typeof(Direction) ~= "string" then
		return -1
	end

	local DirectionText = string.lower(Direction)
	if DirectionText == "random" then
		if RandomGenerator:NextInteger(0, 1) == 0 then
			return -1
		end

		return 1
	end
	if DirectionText == "right" or DirectionText == "positive" or DirectionText == "clockwise" then
		return 1
	end
	if
		DirectionText == "left"
		or DirectionText == "negative"
		or DirectionText == "counterclockwise"
		or DirectionText == "counter-clockwise"
	then
		return -1
	end

	return -1
end

local function GetRangeBounds(Range)
	if typeof(Range) == "NumberRange" then
		return Range.Min, Range.Max
	end
	if typeof(Range) ~= "table" then
		return nil, nil
	end

	return GetNumber(Range.Min or Range[1]), GetNumber(Range.Max or Range[2])
end

local function GetRandomRotationInRange(Range)
	local Min, Max = GetRangeBounds(Range)
	if not Min or not Max then
		return nil
	end
	if Max < Min then
		Min, Max = Max, Min
	end

	return RandomGenerator:NextNumber(Min, Max)
end

local function ResolveIconRotationTarget(Options)
	if typeof(Options) == "table" and Options.IconRotation == false then
		return nil
	end
	if typeof(Options) ~= "table" or Options.IconRotation == nil then
		return DefaultIconRotation
	end

	local IconRotation = Options.IconRotation
	local ExactRotation = GetNumber(IconRotation)
	if ExactRotation then
		return ExactRotation
	end

	local RangeRotation = GetRandomRotationInRange(IconRotation)
	if RangeRotation then
		return RangeRotation
	end

	if typeof(IconRotation) ~= "table" then
		return DefaultIconRotation
	end

	RangeRotation = GetRandomRotationInRange(IconRotation.Range or IconRotation.RandomRange)
	if RangeRotation then
		return RangeRotation
	end

	ExactRotation = GetNumber(IconRotation.Rotation or IconRotation.Target)
	if ExactRotation then
		return ExactRotation
	end

	local Amount = math.abs(GetNumber(IconRotation.Amount) or DefaultIconRotationAmount)
	local Direction = ResolveRotationDirection(IconRotation.Direction)

	return Amount * Direction
end

local function NormalizeButtonizeOptions(Scale, Options)
	if typeof(Scale) == "table" then
		return tonumber(Scale.Scale) or 1.1, Scale
	end

	return tonumber(Scale) or 1.1, Options
end

local function TweenHoverIcon(Icon, Rotation)
	if not Icon or not Rotation then
		return
	end

	TweenService:Create(
		Icon,
		TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Rotation = Rotation }
	):Play()
end

function MenuButtonize.PlaySfx(Name)
	local Sound = GetSfx(Name)
	if Sound then
		Sound:Play()
	end
end

function MenuButtonize.PlayHoverSound()
	local HoverSound = GetSfx("Hover")
	if not HoverSound then
		return
	end

	local HoverClone = HoverSound:Clone()
	HoverClone.PlaybackSpeed = 0.7 + math.random() * 0.3
	HoverClone.Parent = HoverSound.Parent
	HoverClone:Play()
	HoverClone.Ended:Once(function()
		HoverClone:Destroy()
	end)
end

-- Wires a button's pressed image to the actual press, and back on release.
--
-- DOWN and UP, not Click. Click fires on RELEASE, so swapping there showed the pressed art for a
-- tenth of a second AFTER the press was over and never during the hold - which is the one moment it
-- exists for.
--
-- Restored on MouseLeave as well as MouseButton1Up, because holding and dragging off the button is a
-- deliberate way to cancel a click: Up never fires there, and without the Leave the button would sit
-- pressed forever.
--
-- Driven by a PressedImage ATTRIBUTE rather than a table of ids in here. This is framework code shared
-- by every game built on RIVET, so it should know buttons CAN have a pressed look without knowing
-- which images this game uses. Any button opts in by carrying the attribute.
local function WirePressedImage(Detect, Object)
	local Target = Object
	if Target and Target:IsA("UIScale") then
		Target = Target.Parent
	end
	if not Target or (not Target:IsA("ImageButton") and not Target:IsA("ImageLabel")) then
		Target = Detect
	end
	if not Target or (not Target:IsA("ImageButton") and not Target:IsA("ImageLabel")) then
		return
	end

	local Pressed = Target:GetAttribute("PressedImage")
	if type(Pressed) ~= "string" or Pressed == "" then
		return
	end

	local Normal = nil

	local function Release()
		if Normal and Target.Parent then
			Target.Image = Normal
			Normal = nil
		end
	end

	Detect.MouseButton1Down:Connect(function()
		if Normal then
			return
		end
		-- The CURRENT image is remembered rather than a stored default, so a button whose art is swapped
		-- at runtime still goes back to what it was actually showing.
		Normal = Target.Image
		Target.Image = Pressed
	end)

	Detect.MouseButton1Up:Connect(Release)
	Detect.MouseLeave:Connect(Release)

	-- Touch releases do not raise MouseButton1Up reliably, and a finger lifting off never fires
	-- MouseLeave at all.
	Detect.InputEnded:Connect(function(Input)
		if Input.UserInputType == Enum.UserInputType.Touch
			or Input.UserInputType == Enum.UserInputType.MouseButton1 then
			Release()
		end
	end)
end

-- HOLDS THE HIT AREA STILL WHILE THE BUTTON SQUASHES.
--
-- THE OBJECT BEING SCALED IS ALSO THE ONE TAKING THE INPUT. Every caller passes either the detect
-- itself or one of its ancestors, so shrinking the button on press drags its own hit area out from
-- under the cursor - and near an edge that loses an input every time. Which input it loses depends
-- only on when the squash happens, so no amount of retiming fixes it:
--
--   squash AFTER the click (what this did until v1.6.0) and the shrink outlives its own click by
--   300ms, so the NEXT press lands on a button that is not there. Measured on a 115px-wide button,
--   eight presses 3px inside its edge: 4 clicks. The same eight at the centre: 8.
--
--   squash DURING the hold instead and the press lands but the RELEASE does not, because the button
--   shrinks away between the two. Measured the same way: 8 presses, 4 releases, 4 clicks.
--
-- So the squash is not retimed, it is made harmless. A detect sitting INSIDE the thing being scaled
-- is grown by the inverse amount for exactly as long as the press lasts, which cancels the shrink on
-- both axes and leaves the visual squash completely untouched.
--
-- EXPRESSED AS A RATIO, NOT IN PIXELS. Pinning an absolute size would need the menu to have been
-- laid out already, and cards and cells are commonly built while their panel is still hidden, where
-- AbsoluteSize is zero - that would produce a button with no hit area at all.
--
-- IT MUST GROW ABOUT THE SAME CORNER THE SHRINK PIVOTS ON, which is the container's AnchorPoint. A
-- merchant Buy button is anchored bottom-left, so squashing it walks its TOP edge down; growing the
-- detect from its own top-left then leaves that strip uncovered and a press on it is still lost.
-- Measured before this was handled: 8/8 at the right edge but only 3/6 along the top. Borrowing the
-- container's anchor for the duration of the press lands the held rect exactly on the resting one on
-- both axes.
--
-- Returns nil unless the detect is a full-bleed child of the scaled object - the ActualButton
-- convention every caller here follows. A detect that is the scaled object itself has nothing left to
-- compensate against, and one that only covers part of its parent would be MOVED by the anchor swap
-- rather than held still. Both keep the old behaviour, which is why the squash stays gentle.
local function HitAreaHolder(Detect, Container, Factor)
	if not Container or Detect == Container or not Detect:IsDescendantOf(Container) then
		return nil
	end
	if Detect.Size ~= UDim2.fromScale(1, 1) then
		return nil
	end

	local RestSize = Detect.Size
	local RestAnchor = Detect.AnchorPoint
	local RestPosition = Detect.Position

	local HeldSize = UDim2.new(
		RestSize.X.Scale / Factor,
		RestSize.X.Offset / Factor,
		RestSize.Y.Scale / Factor,
		RestSize.Y.Offset / Factor
	)

	return function(IsPressed)
		if not Detect.Parent then
			return
		end

		if IsPressed then
			local Pivot = Container.AnchorPoint
			Detect.AnchorPoint = Pivot
			Detect.Position = UDim2.fromScale(Pivot.X, Pivot.Y)
			Detect.Size = HeldSize
			return
		end

		Detect.Size = RestSize
		Detect.AnchorPoint = RestAnchor
		Detect.Position = RestPosition
	end
end

-- HOW FAR THIS BUTTON CAN ACTUALLY GROW BEFORE SOMETHING CUTS IT OFF.
--
-- Every grid and list in a menu packs its cards flush to the container, so a hover grow has nowhere
-- to go: the card expands past the ScrollingFrame it lives in and the frame - which must clip, that
-- is what makes it scroll - slices the overhang off. Measured on a worker hire card: 137px grown to
-- 150.7 about its centre, putting it 1.9px below and 1.7px left of the clip, so the rounded corner
-- came out square. The same thing was happening on 201 buttons across the game, in RIVET's own game
-- bars as much as anywhere.
--
-- The room has to come from somewhere, and taking it from the layout would mean re-authoring the
-- padding of every menu and would still shift where the cards sit at rest. So the GROW is fitted to
-- the room instead: a card with space still pops the full amount, and one against an edge pops as far
-- as it can and stops flush rather than being cut.
--
-- ONLY A CLIPPING ANCESTOR COUNTS. A button growing past a parent that does NOT clip is not a bug -
-- it is the pop rising over its neighbours, which is the whole point of the effect. Only an ancestor
-- that would actually cut the pixels off has a say here.
--
-- GROWTH IS ABOUT THE CENTRE for a UIScale (measured: a 137px card at (394.5,449) became 150.7px at
-- (387.6,442.2) - half the gain on each side), and about the ANCHORPOINT for a Size tween, which is a
-- different split. The caller says which, because getting it wrong would fit the wrong edge.
--
-- Recomputed on every hover rather than cached at Buttonize time: menus are commonly built while
-- hidden, where AbsoluteSize is zero, and a card's size and position both change as its list is
-- rebuilt or scrolled. A zero-size or unclipped element simply gets the scale it asked for.
local function FitHoverScale(Container, Wanted, AnchorPivoted)
	if typeof(Container) ~= "Instance" or not Container:IsA("GuiObject") or Wanted <= 1 then
		return Wanted
	end

	local Clip = Container.Parent
	while Clip and Clip:IsA("GuiObject") and not Clip.ClipsDescendants do
		Clip = Clip.Parent
	end
	if not Clip or not Clip:IsA("GuiObject") then
		return Wanted
	end

	local Size = Container.AbsoluteSize
	local ClipSize = Clip.AbsoluteSize
	if Size.X < 1 or Size.Y < 1 or ClipSize.X < 1 or ClipSize.Y < 1 then
		return Wanted
	end

	local Position = Container.AbsolutePosition
	local ClipPosition = Clip.AbsolutePosition

	-- Share of the growth that travels out of each edge. A centred grow splits it evenly; a Size tween
	-- pushes it all away from whichever corner the AnchorPoint pins.
	local Anchor = AnchorPivoted and Container.AnchorPoint or Vector2.new(0.5, 0.5)

	local Sides = {
		{ Anchor.X, Position.X - ClipPosition.X, Size.X },
		{ 1 - Anchor.X, (ClipPosition.X + ClipSize.X) - (Position.X + Size.X), Size.X },
		{ Anchor.Y, Position.Y - ClipPosition.Y, Size.Y },
		{ 1 - Anchor.Y, (ClipPosition.Y + ClipSize.Y) - (Position.Y + Size.Y), Size.Y },
	}

	local Fitted = Wanted
	for _, Side in ipairs(Sides) do
		local Share, Room, Extent = Side[1], Side[2], Side[3]
		-- A side that receives none of the growth cannot be overrun by it, whatever its room.
		if Share > 0.001 then
			-- Already past the edge - scrolled half out of view - so there is nothing to give. Clamped at
			-- zero rather than allowed negative, which would ask for a scale below 1 and SHRINK the card.
			Fitted = math.min(Fitted, 1 + math.max(0, Room) / (Share * Extent))
		end
	end

	return math.clamp(Fitted, 1, Wanted)
end

-- Is the cursor genuinely within this button's rectangle?
--
-- MouseLeave fires whenever the element's geometry moves out from under a stationary pointer, which a
-- hover grow does by definition. The event alone cannot tell that from a real exit, so the bounds are
-- checked instead.
--
-- Touch input reports no mouse location, so a nil or zero position is treated as OUTSIDE - on a phone
-- there is no hover to preserve and holding the grow would be wrong.
local function IsCursorInside(Element)
	if typeof(Element) ~= "Instance" or not Element:IsA("GuiObject") then
		return false
	end

	local Ok, Location = pcall(function()
		return UserInputService:GetMouseLocation()
	end)

	if not Ok or typeof(Location) ~= "Vector2" then
		return false
	end

	local Position = Element.AbsolutePosition
	local Size = Element.AbsoluteSize
	if Size.X < 1 or Size.Y < 1 then
		return false
	end

	-- GetMouseLocation excludes the top inset that AbsolutePosition includes, so the offset is added
	-- back rather than the two being compared in different spaces.
	local Inset = GuiService:GetGuiInset()
	local X = Location.X + Inset.X
	local Y = Location.Y + Inset.Y

	return X >= Position.X and X <= Position.X + Size.X
		and Y >= Position.Y and Y <= Position.Y + Size.Y
end

function MenuButtonize.Buttonize(Detect, Object, Scale, Options)
	if typeof(Detect) ~= "Instance" or typeof(Object) ~= "Instance" then
		return
	end
	if not Detect:IsA("GuiButton") then
		return
	end
	if not Object:IsA("GuiObject") and not Object:IsA("UIScale") then
		return
	end

	local Container = GetButtonContainer(Object)
	local BackgroundGradient = Container and Container:FindFirstChild("BackgroundGradient")
	if BackgroundGradient and (BackgroundGradient:IsA("ImageLabel") or BackgroundGradient:IsA("ImageButton")) then
		BackgroundGradient.ScaleType = Enum.ScaleType.Tile
	end

	local HoverIcon = GetHoverIcon(Container)
	WirePressedImage(Detect, Object)
	local OriginalIconRotation = HoverIcon and HoverIcon.Rotation
	local TargetScale, ButtonizeOptions = NormalizeButtonizeOptions(Scale, Options)
	if Object:IsA("UIScale") then
		local OriginalScale = Object.Scale
		local IsHovering = false

		-- What this hover ACTUALLY grew to, which is not always what was asked for - see FitHoverScale.
		-- Held rather than recomputed because the release below has to return to the same figure the
		-- hover tweened to, and by then a press may have moved the card.
		local HoverScale = TargetScale

		Detect.MouseEnter:Connect(function()
			-- Already hovering, so nothing to do.
			--
			-- Growing an element UNDER the cursor changes its geometry, which can make Roblox fire
			-- MouseLeave and MouseEnter again - so the tween restarted from wherever it had got to
			-- and the cell jittered while the mouse sat still on it.
			--
			-- IsHovering was already being tracked here but never actually used to guard.
			if IsHovering then
				return
			end

			IsHovering = true
			-- A UIScale grows about the element's CENTRE, so the growth is split evenly across the edges.
			HoverScale = FitHoverScale(Container, TargetScale, false)
			MenuButtonize.PlayHoverSound()
			TweenHoverIcon(HoverIcon, ResolveIconRotationTarget(ButtonizeOptions))
			TweenService:Create(
				Object,
				TweenInfo.new(0.1, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ Scale = OriginalScale * HoverScale }
			):Play()
		end)

		Detect.MouseLeave:Connect(function()
			-- IGNORED IF THE CURSOR IS STILL INSIDE.
			--
			-- Growing an element under the cursor moves its edges, and Roblox answers that by firing
			-- MouseLeave even though the pointer has not moved. The guard on MouseEnter above stops the
			-- grow being restarted, but nothing stopped this from shrinking it straight back - so the
			-- pair ran in a loop: grow, spurious leave, shrink, real enter, grow. That is the flicker.
			--
			-- Checked against the button's own bounds rather than trusted, because the event itself
			-- cannot tell a real exit from a geometry change.
			if IsHovering and IsCursorInside(Detect) then
				return
			end

			IsHovering = false
			TweenHoverIcon(HoverIcon, OriginalIconRotation)
			TweenService:Create(
				Object,
				TweenInfo.new(0.1, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ Scale = OriginalScale }
			):Play()
		end)

		-- THE PRESS SQUASH IS HELD, NOT REPLAYED AFTERWARDS - down and up, not Click.
		--
		-- Click fires on RELEASE, so squashing there showed the press only once it was already over and
		-- never during the hold. That is the same mistake WirePressedImage above exists to avoid, made a
		-- second time in the geometry instead of the artwork.
		--
		-- AND IT BROKE SPAM CLICKING, which is what got reported. The object being scaled is the one
		-- taking the input - every caller passes either the detect itself or one of its ancestors - so
		-- shrinking it pulls its own hit area out from under the cursor. The squash then sat there for
		-- 300ms (tween down, task.wait, tween back), well past the click that started it, so on a button
		-- pressed near its edge the NEXT press arrived while it was still small and missed the button
		-- altogether. Measured on a 115px-wide button: eight presses 3px inside its edge produced four
		-- clicks, and the same eight at its centre produced eight.
		--
		-- Squashing only while the button is genuinely held cannot outlive its own click, so the next
		-- press always finds the button back where the player is pointing.
		local IsPressed = false
		local HoldHitArea = HitAreaHolder(Detect, Container, 0.9)

		local function Squash()
			if IsPressed then
				return
			end

			IsPressed = true
			if HoldHitArea then
				HoldHitArea(true)
			end
			TweenService:Create(
				Object,
				TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Scale = OriginalScale * 0.9 }
			):Play()
		end

		local function Unsquash()
			if not IsPressed then
				return
			end

			IsPressed = false
			if HoldHitArea then
				HoldHitArea(false)
			end
			if not Object.Parent then
				return
			end

			TweenService:Create(
				Object,
				TweenInfo.new(0.08, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ Scale = IsHovering and OriginalScale * HoverScale or OriginalScale }
			):Play()
		end

		Detect.MouseButton1Down:Connect(Squash)
		Detect.MouseButton1Up:Connect(Unsquash)
		-- Released on Leave and InputEnded as well, for the reasons WirePressedImage gives: holding and
		-- dragging off is a deliberate cancel and Up never fires there, and a touch release raises
		-- neither Up nor Leave reliably. Without these the button would sit squashed indefinitely.
		Detect.MouseLeave:Connect(Unsquash)
		Detect.InputEnded:Connect(function(Input)
			if Input.UserInputType == Enum.UserInputType.Touch
				or Input.UserInputType == Enum.UserInputType.MouseButton1 then
				Unsquash()
			end
		end)

		-- The sound stays on Click: it confirms a COMPLETED click, which a press that is dragged off and
		-- cancelled never becomes.
		Detect.MouseButton1Click:Connect(function()
			MenuButtonize.PlaySfx("Click")
		end)
		return
	end

	local OriginalSize = Object.Size
	local IsHovering = false

	-- Same as the UIScale branch above: what the hover actually grew to, held for the release.
	local HoverScale = TargetScale

	Detect.MouseEnter:Connect(function()
		-- Same guard as the UIScale branch above: a re-entered hover would restart the tween.
		if IsHovering then
			return
		end

		IsHovering = true
		-- ANCHOR PIVOTED here, unlike the UIScale branch: a Size tween grows away from the AnchorPoint
		-- rather than about the centre, so a card anchored top-left sends ALL of the growth right and
		-- down and none of it up or left.
		HoverScale = FitHoverScale(Container, TargetScale, true)
		MenuButtonize.PlayHoverSound()
		TweenHoverIcon(HoverIcon, ResolveIconRotationTarget(ButtonizeOptions))
		Object:TweenSize(ScaleSize(OriginalSize, HoverScale), Enum.EasingDirection.Out, Enum.EasingStyle.Back, 0.1, true)
	end)

	Detect.MouseLeave:Connect(function()
		-- Same guard as the UIScale branch: a hover grow moves the element's edges out from under a
		-- stationary cursor, and Roblox reports that as MouseLeave.
		if IsHovering and IsCursorInside(Detect) then
			return
		end

		IsHovering = false
		TweenHoverIcon(HoverIcon, OriginalIconRotation)
		Object:TweenSize(OriginalSize, Enum.EasingDirection.Out, Enum.EasingStyle.Back, 0.1, true)
	end)

	-- Same change as the UIScale branch above, and for the same reason - see the note there. This is
	-- the branch the reported case actually went through: a merchant Buy button, whose ActualButton is
	-- a full-size child of the frame being resized and so shrinks with it.
	local IsPressed = false
	local HoldHitArea = HitAreaHolder(Detect, Container, 0.9)

	local function Squash()
		if IsPressed then
			return
		end

		IsPressed = true
		if HoldHitArea then
			HoldHitArea(true)
		end
		Object:TweenSize(ScaleSize(OriginalSize, 0.9), Enum.EasingDirection.Out, Enum.EasingStyle.Quad, 0.08, true)
	end

	local function Unsquash()
		if not IsPressed then
			return
		end

		IsPressed = false
		if HoldHitArea then
			HoldHitArea(false)
		end
		if not Object.Parent then
			return
		end

		Object:TweenSize(
			IsHovering and ScaleSize(OriginalSize, HoverScale) or OriginalSize,
			Enum.EasingDirection.Out,
			Enum.EasingStyle.Back,
			0.08,
			true
		)
	end

	Detect.MouseButton1Down:Connect(Squash)
	Detect.MouseButton1Up:Connect(Unsquash)
	Detect.MouseLeave:Connect(Unsquash)
	Detect.InputEnded:Connect(function(Input)
		if Input.UserInputType == Enum.UserInputType.Touch
			or Input.UserInputType == Enum.UserInputType.MouseButton1 then
			Unsquash()
		end
	end)

	Detect.MouseButton1Click:Connect(function()
		MenuButtonize.PlaySfx("Click")
	end)
end

function MenuButtonize.ButtonColor(Button, State)
	if typeof(State) == "boolean" then
		State = State and 1 or 2
	end

	local Info = States[State]
	if typeof(Button) ~= "Instance" or not Info then
		return
	end

	local Gradient = Button:FindFirstChildWhichIsA("UIGradient")
	local Stroke = Button:FindFirstChildWhichIsA("UIStroke")
	if Gradient then
		Gradient.Color = Info[1]
	end
	if Stroke then
		Stroke.Color = Info[2]
	end
	if Button:GetAttribute("DontModifyText") == true then
		return
	end

	for _, Child in ipairs(Button:GetChildren()) do
		if not Child:IsA("TextLabel") and not Child:IsA("TextButton") then
			continue
		end

		Child.TextColor3 = Info[2]
		local TextStroke = Child:FindFirstChild("UIStroke")
		if TextStroke and TextStroke:IsA("UIStroke") then
			Child.TextColor3 = Color3.fromRGB(255, 255, 255)
			TextStroke.Color = Info[2]
		end
	end
end

return MenuButtonize
