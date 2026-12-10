-- TouchButtonManager.lua
-- Owns the on-screen buttons Roblox generates for touch devices: styles them and lays them out.
--
-- API:
--   local TouchButtonManager = require(Client.RIVET.Input.TouchButtonManager)
--   TouchButtonManager.Start()
--   TouchButtonManager.Refresh()   -- re-run the layout by hand, e.g. after moving the jump button
--
-- NOTES:
--   Roblox creates one ImageButton under PlayerGui.ContextActionGui.ContextButtonFrame for every
--   ContextActionService:BindAction that passes CreateTouchButton = true, and stacks them in a
--   plain column that reads as a debug menu. This module hides the generated art, puts the
--   configured art on the button's ActionIcon child, and fans the buttons out in an arc around the
--   jump button - the one control a touch player's thumb is already near.
--
--   The point of it is that ONE call site serves every platform: bind an action with a keyboard key
--   and a gamepad key and CreateTouchButton = true, and PC gets the key, console gets the button,
--   and touch gets a laid-out on-screen button with no separate mobile UI to maintain.
--
--   Button labels come from ContextActionService:SetTitle(ActionName, Text) at the call site.
--   Button ORDER around the arc is the order Roblox parents them, which is the order the actions
--   were bound, so bind in the order you want them read.
--
--   Tuning lives in Shared.CONFIG.Core.TouchButtonConfig.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local TouchButtonConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("TouchButtonConfig"))

local LocalPlayer = Players.LocalPlayer

local TouchButtonManager = {}

local IsStarted = false
local ButtonFrame = nil
local LayoutQueued = false

-- Buttons whose art and label have already been set up. Roblox reuses button instances across
-- re-binds, and the press/release handlers must not be connected twice for the same button.
local StyledButtons = {}

local function GetJumpButton()
	local PlayerGui = LocalPlayer:FindFirstChild("PlayerGui")
	local TouchGui = PlayerGui and PlayerGui:FindFirstChild("TouchGui")
	local ControlFrame = TouchGui and TouchGui:FindFirstChild("TouchControlFrame")
	local JumpButton = ControlFrame and ControlFrame:FindFirstChild("JumpButton")

	if JumpButton and JumpButton:IsA("GuiObject") and JumpButton.AbsoluteSize.X > 0 then
		return JumpButton
	end

	return nil
end

-- Centre of the arc, in absolute screen pixels, and the width the buttons are sized against.
--
-- Falls back to a viewport-relative anchor when the jump button is missing: shift lock, a custom
-- control set, or a device where Roblox hides the jump control entirely. Without the fallback the
-- buttons would all pile onto the origin.
local function GetAnchorAndWidth()
	local JumpButton = GetJumpButton()
	if JumpButton then
		return JumpButton.AbsolutePosition + (JumpButton.AbsoluteSize / 2), JumpButton.AbsoluteSize.X
	end

	local Camera = Workspace.CurrentCamera
	local Viewport = Camera and Camera.ViewportSize or Vector2.new(1280, 720)
	local Anchor = Vector2.new(
		Viewport.X * TouchButtonConfig.FallbackAnchor.X,
		Viewport.Y * TouchButtonConfig.FallbackAnchor.Y
	)

	return Anchor, TouchButtonConfig.FallbackButtonPixels
end

local function StyleButton(Button)
	if StyledButtons[Button] then
		return
	end
	if not Button:IsA("ImageButton") then
		return
	end

	StyledButtons[Button] = true

	-- The button's own Image is Roblox's default ring. Hidden rather than replaced, because
	-- ActionIcon is the layer Roblox leaves free for developers and it sits above it.
	Button.ImageTransparency = 1
	Button.AnchorPoint = Vector2.new(0.5, 0.5)

	Button.Destroying:Connect(function()
		StyledButtons[Button] = nil
	end)

	-- ActionIcon and ActionTitle are parented a moment after the button itself, so this waits
	-- rather than reading them straight away.
	task.spawn(function()
		local ActionIcon = Button:WaitForChild("ActionIcon", 3)
		if ActionIcon and ActionIcon:IsA("ImageLabel") then
			ActionIcon.Image = TouchButtonConfig.IdleImage

			Button.MouseButton1Down:Connect(function()
				ActionIcon.Image = TouchButtonConfig.PressedImage
			end)
			Button.MouseButton1Up:Connect(function()
				ActionIcon.Image = TouchButtonConfig.IdleImage
			end)
		end

		local ActionTitle = Button:WaitForChild("ActionTitle", 3)
		if ActionTitle and ActionTitle:IsA("TextLabel") then
			ActionTitle.TextScaled = true
			ActionTitle.Font = TouchButtonConfig.LabelFont
			ActionTitle.BorderSizePixel = 0
			ActionTitle.AnchorPoint = Vector2.new(0.5, 0.5)
			ActionTitle.Position = UDim2.fromScale(0.5, 0.5)
			ActionTitle.Size = TouchButtonConfig.LabelSize
		end
	end)
end

local function Layout()
	if not ButtonFrame or not ButtonFrame.Parent then
		return
	end

	local Buttons = {}
	for _, Child in ipairs(ButtonFrame:GetChildren()) do
		if Child:IsA("ImageButton") then
			table.insert(Buttons, Child)
		end
	end

	if #Buttons == 0 then
		return
	end

	local Anchor, JumpWidth = GetAnchorAndWidth()

	-- Measured against the FRAME, not the screen. ContextButtonFrame is a child of a core ScreenGui
	-- whose own origin may be shifted by the top-bar inset, so absolute pixels would put the arc a
	-- inset's worth off on devices that have one.
	local Origin = Anchor - ButtonFrame.AbsolutePosition
	local Radius = JumpWidth * TouchButtonConfig.RadiusScale
	local ButtonSize = JumpWidth * TouchButtonConfig.ButtonScale

	for Index, Button in ipairs(Buttons) do
		StyleButton(Button)

		local Angle = math.rad(TouchButtonConfig.StartAngle + TouchButtonConfig.AngleStep * (Index - 1))

		-- Screen Y grows DOWNWARD, so cos is negated to make 0 degrees point straight up and
		-- negative angles sweep toward the upper left, away from the jump button.
		local OffsetX = math.sin(Angle) * Radius
		local OffsetY = -math.cos(Angle) * Radius

		Button.AnchorPoint = Vector2.new(0.5, 0.5)
		Button.Position = UDim2.fromOffset(Origin.X + OffsetX, Origin.Y + OffsetY)
		Button.Size = UDim2.fromOffset(ButtonSize, ButtonSize)
	end
end

-- Layout is deferred by a frame rather than run inline.
--
-- Roblox sizes the jump button AFTER the touch GUI first appears, so measuring immediately reads a
-- zero width and stacks every button on one point. Coalescing also means binding several actions in
-- the same frame lays out once instead of once per button.
local function QueueLayout()
	if LayoutQueued then
		return
	end

	LayoutQueued = true
	task.defer(function()
		RunService.RenderStepped:Wait()
		LayoutQueued = false
		Layout()
	end)
end

local function AttachToGui(Gui)
	if Gui.Name ~= "ContextActionGui" then
		return
	end

	local Frame = Gui:WaitForChild("ContextButtonFrame", 5)
	if not Frame then
		return
	end

	ButtonFrame = Frame

	-- Stretched to the full screen so button offsets are measured from a known origin instead of
	-- Roblox's own bottom-right column box, which moves as buttons are added and removed.
	Frame.Size = UDim2.fromScale(1, 1)
	Frame.Position = UDim2.new()

	Frame.ChildAdded:Connect(QueueLayout)
	Frame.ChildRemoved:Connect(QueueLayout)

	QueueLayout()
end

function TouchButtonManager.Start()
	if IsStarted then
		return
	end
	if TouchButtonConfig.Enabled == false then
		return
	end

	IsStarted = true

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

	-- The GUI may already exist if an action was bound before this ran, so existing children are
	-- checked as well as future ones.
	for _, Child in ipairs(PlayerGui:GetChildren()) do
		task.spawn(AttachToGui, Child)
	end

	PlayerGui.ChildAdded:Connect(function(Child)
		task.spawn(AttachToGui, Child)
	end)

	local Camera = Workspace.CurrentCamera
	if Camera then
		-- Rotating the device resizes the jump button, which moves the whole arc.
		Camera:GetPropertyChangedSignal("ViewportSize"):Connect(QueueLayout)
	end
end

function TouchButtonManager.Refresh()
	QueueLayout()
end

return TouchButtonManager
