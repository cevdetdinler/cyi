-- TouchButtonConfig.lua
-- Look and layout of the on-screen buttons Roblox generates for touch devices.
--
-- Roblox creates one ImageButton per ContextActionService:BindAction call that passes
-- CreateTouchButton = true, and by default stacks them in a plain column that reads as a debug
-- menu. Client.RIVET.Input.TouchButtonManager restyles them using the values below and fans them
-- out in an arc around the jump button, so a single BindAction call site serves keyboard, gamepad
-- and touch without a separate mobile UI.

local TouchButtonConfig = {}

-- Master switch. Off leaves Roblox's default column alone.
TouchButtonConfig.Enabled = true

-- ARC LAYOUT
--
-- Buttons are placed around the jump button, which is the one control a touch player's thumb is
-- already resting near. Angles are degrees from straight up; POSITIVE sweeps clockwise (to the
-- right), NEGATIVE sweeps counter-clockwise (to the left).
--
-- The jump button sits bottom-right, so the free screen space is up and to the left and the step is
-- negative. StartAngle is where the first button sits, so the arc occupies
-- StartAngle .. StartAngle + AngleStep * (Count - 1) - with these values, four buttons run from
-- straight up round to lower-left. Keep the span under about 180 or the last buttons wrap back
-- under the thumb; past five or six actions, widen RadiusScale rather than the span.
TouchButtonConfig.StartAngle = 0
TouchButtonConfig.AngleStep = -45

-- Distance from the jump button's centre, and the button's own size, both as a multiple of the
-- jump button's width. Relative rather than absolute so the arc tracks Roblox's own control
-- scaling across phone and tablet sizes.
TouchButtonConfig.RadiusScale = 1.2
TouchButtonConfig.ButtonScale = 0.77

-- Fallback anchor used when the jump button cannot be found - shift lock, a custom control set, or
-- a device where Roblox hides the jump control. Scale of the viewport.
TouchButtonConfig.FallbackAnchor = Vector2.new(0.85, 0.75)
TouchButtonConfig.FallbackButtonPixels = 70

-- BUTTON ART
--
-- The generated button's own Image is hidden and this art is put on its ActionIcon child, which is
-- the layer Roblox leaves free for developers.
TouchButtonConfig.IdleImage = "rbxassetid://15161750121"
TouchButtonConfig.PressedImage = "rbxassetid://15161797569"

-- LABEL
--
-- Text comes from ContextActionService:SetTitle(ActionName, Text) at the call site.
TouchButtonConfig.LabelFont = Enum.Font.FredokaOne
TouchButtonConfig.LabelSize = UDim2.fromScale(0.7, 0.7)

return TouchButtonConfig
