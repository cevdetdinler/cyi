-- TutorialUtils.luau
-- Where is this thing on the screen? Asked by the tutorial spotlight, answered for three different
-- kinds of target.
--
-- PORTED FROM nomnomnom (see C:\Users\madin\nomnomnom-tutorial-port). The billboard projection below
-- is the reason it was worth extracting at all: there is NO Roblox API that gives you a
-- BillboardGui's rectangle on screen, so it has to be rebuilt from the adornee's basis and the four
-- separate offset properties, each of which lives in a different space. Getting that wrong puts the
-- spotlight hole somewhere near the target rather than on it.
--
-- API:
--   TutorialUtils.GetRect(Target, Container) -> TopLeft: Vector2?, Size: Vector2?
--
-- Both are in CONTAINER-LOCAL pixels, so the caller can write them straight into UDim2.fromOffset.
-- Returns nil when the target cannot be seen - behind the camera, off screen, or not a thing with a
-- rectangle - and the caller is expected to hide the spotlight rather than draw it somewhere wrong.

local GuiService = game:GetService("GuiService")

local TutorialUtils = {}

-- Screen pixels -> container-local pixels.
--
-- The inset is only subtracted when the container actually applies it. A ScreenGui with
-- IgnoreGuiInset = true starts at the top of the physical screen, so subtracting the topbar height
-- would push every hole up by 36 pixels on desktop and more on a phone.
--
-- THIS BRANCHES ON THE LEGACY PROPERTY, and that is worth knowing before changing an overlay's insets.
-- ScreenInsets is the modern control - TutorialOverlay was moved to ScreenInsets.None in v3.9.167 so
-- it covers a phone's notch and home indicator, which DeviceSafeInsets left undimmed - and
-- IgnoreGuiInset still reads true alongside it, so this check is still correct today. If an overlay is
-- ever set back to CoreUISafeInsets while IgnoreGuiInset stays true, this would stop subtracting an
-- inset that IS being applied and every spotlight would sit 36px too low. Subtracting
-- Container.AbsolutePosition below is what makes the common cases self-correct regardless.
local function ToContainer(Point, Container)
	local Inset = Vector2.zero

	local Layer = Container:IsA("LayerCollector") and Container
		or Container:FindFirstAncestorWhichIsA("LayerCollector")

	if Layer and Layer.IgnoreGuiInset == false then
		local TopLeft = GuiService:GetGuiInset()
		Inset = Vector2.new(TopLeft.X, TopLeft.Y)
	end

	return (Point - Inset) - Container.AbsolutePosition
end

-- A BillboardGui's top-left corner in SCREEN pixels.
--
-- Four offsets, three spaces. StudsOffset and ExtentsOffset are in the ADORNEE'S space and have to be
-- rotated into the world; StudsOffsetWorldSpace and ExtentsOffsetWorldSpace are already world. And
-- ExtentsOffset is measured in units of the adornee's half-size rather than in studs, so it cannot be
-- added until those extents are known.
local function BillboardTopLeft(Billboard, Camera)
	local Adornee = Billboard.Adornee or Billboard.Parent
	if not Adornee then
		return nil
	end

	local WorldPosition, Basis
	local Extents = Vector3.zero

	if Adornee:IsA("Attachment") then
		WorldPosition = Adornee.WorldPosition
		local Part = Adornee.Parent
		if Part and Part:IsA("BasePart") then
			Basis = Part.CFrame
			Extents = Part.Size * 0.5
		else
			Basis = CFrame.new(WorldPosition)
		end
	elseif Adornee:IsA("BasePart") then
		WorldPosition = Adornee.Position
		Basis = Adornee.CFrame
		Extents = Adornee.Size * 0.5
	else
		return nil
	end

	local StudsLocal = Billboard.StudsOffset or Vector3.zero
	local StudsWorld = Billboard.StudsOffsetWorldSpace or Vector3.zero
	local ExtentsLocal = Billboard.ExtentsOffset or Vector3.zero
	local ExtentsWorld = Billboard.ExtentsOffsetWorldSpace or Vector3.zero

	local ScaledExtents = Vector3.new(
		Extents.X * ExtentsLocal.X,
		Extents.Y * ExtentsLocal.Y,
		Extents.Z * ExtentsLocal.Z
	)

	-- StudsOffset and ExtentsOffset are CAMERA-relative in the engine, not adornee-relative (v3.9.399). Applied
	-- in the adornee's basis, any billboard with a sideways StudsOffset - the Sawmill panel's is X 1.75 -
	-- put the spotlight in the wrong place, and turning the camera moved it further off [Marc: "moving your
	-- camera breaks it though"]. The *WorldSpace variants really are world-space and stay as they were.
	local CameraBasis = Camera.CFrame.Rotation
	WorldPosition += CameraBasis:VectorToWorldSpace(StudsLocal)
		+ StudsWorld
		+ CameraBasis:VectorToWorldSpace(ScaledExtents)
		+ ExtentsWorld

	local Projected, OnScreen = Camera:WorldToScreenPoint(WorldPosition)
	-- Z <= 0 is behind the camera, which WorldToScreenPoint still returns coordinates for.
	if not OnScreen or Projected.Z <= 0 then
		return nil
	end

	local Size = Billboard.AbsoluteSize
	local SizeOffset = Billboard.SizeOffset or Vector2.zero

	-- A billboard's origin is its CENTRE, and SizeOffset shifts it in units of its own size.
	return Vector2.new(Projected.X, Projected.Y)
		- (Size / 2)
		+ Vector2.new(Size.X * SizeOffset.X, Size.Y * SizeOffset.Y)
end

function TutorialUtils.GetRect(Target, Container)
	if typeof(Target) ~= "Instance" or typeof(Container) ~= "Instance" then
		return nil, nil
	end

	local Camera = workspace.CurrentCamera
	if not Camera then
		return nil, nil
	end

	-- A) the billboard itself: wrap the whole panel.
	if Target:IsA("BillboardGui") then
		local TopLeft = BillboardTopLeft(Target, Camera)
		if not TopLeft then
			return nil, nil
		end
		return ToContainer(TopLeft, Container), Target.AbsoluteSize
	end

	-- B) a button INSIDE a billboard. Its AbsolutePosition is billboard-local, so it has to be added
	-- to the billboard's screen corner rather than used directly.
	local Billboard = Target:FindFirstAncestorWhichIsA("BillboardGui")
	if Billboard and Target:IsA("GuiObject") then
		local TopLeft = BillboardTopLeft(Billboard, Camera)
		if not TopLeft then
			return nil, nil
		end
		return ToContainer(TopLeft + Target.AbsolutePosition, Container), Target.AbsoluteSize
	end

	-- C) ordinary screen UI.
	if Target:IsA("GuiObject") then
		-- Not yet laid out. Returning a zero rect would cut a hole in the corner of the screen.
		if Target.AbsoluteSize.X < 1 or Target.AbsoluteSize.Y < 1 then
			return nil, nil
		end
		return ToContainer(Target.AbsolutePosition, Container), Target.AbsoluteSize
	end

	return nil, nil
end

return TutorialUtils
