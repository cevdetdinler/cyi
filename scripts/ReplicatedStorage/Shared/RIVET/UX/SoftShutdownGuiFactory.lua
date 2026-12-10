-- SoftShutdownGuiFactory.lua
-- Creates the full-screen GUI used during soft shutdown teleports.
--
-- API:
--   CreateSoftShutdownGui() -> ScreenGui, BackgroundFrame

local function CreateTextLabel(Parent, Size, Position, Text, Font)
	local TextLabel = Instance.new("TextLabel")
	TextLabel.BackgroundTransparency = 1
	TextLabel.Size = Size
	TextLabel.Position = Position
	TextLabel.Text = Text
	TextLabel.ZIndex = 10
	TextLabel.Font = Font or Enum.Font.SourceSansBold
	TextLabel.TextScaled = true
	TextLabel.TextColor3 = Color3.new(1, 1, 1)
	TextLabel.TextStrokeColor3 = Color3.new(0, 0, 0)
	TextLabel.TextStrokeTransparency = 0
	TextLabel.Parent = Parent
	return TextLabel
end

return function()
	local ScreenGui = Instance.new("ScreenGui")
	ScreenGui.Name = "SoftShutdownGui"
	ScreenGui.DisplayOrder = 100

	local Background = Instance.new("Frame")
	Background.BackgroundColor3 = Color3.fromRGB(17, 17, 17)
	Background.Position = UDim2.new(-0.5, 0, -0.5, 0)
	Background.Size = UDim2.new(2, 0, 2, 0)
	Background.ZIndex = 10
	Background.Parent = ScreenGui

	local Icon = Instance.new("ImageLabel")
	Icon.ZIndex = 11
	Icon.Size = UDim2.fromScale(0.2, 0.2)
	Icon.AnchorPoint = Vector2.new(0.5, 0.5)
	Icon.Position = UDim2.fromScale(0.5, 0.35)
	Icon.BackgroundTransparency = 1
	Icon.Image = "rbxassetid://15248744163"
	Icon.Parent = Background

	Instance.new("UIAspectRatioConstraint", Icon)

	CreateTextLabel(Background, UDim2.new(0.5, 0, 0.1, 0), UDim2.new(0.25, 0, 0.4, 0), "We're restarting the servers")
	CreateTextLabel(Background, UDim2.new(0.5, 0, 0.05, 0), UDim2.new(0.25, 0, 0.5, 0), "Just a moment")
	CreateTextLabel(Background, UDim2.new(0.5, 0, 0.03, 0), UDim2.new(0.25, 0, 0.7, 0), "We'll put you right back in!")

	return ScreenGui, Background
end
