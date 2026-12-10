-- ToastsTestClient.client.lua
-- Small local test panel for exercising ToastsService features during framework setup.
--
-- Controls:
--   Toast: sends a basic toast
--   Notification: uses the notification alias
--   Sparkles: sends a toast with Sparkles effect
--   QuickShine: sends a toast with QuickShine effect
--   Duplicate x3: tests active duplicate stacking
--   Queue x6: fills the queue to test pacing
--   Preview Sparkles / Preview Shine: runs RemoteEffect on the panel directly

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RIVET = Shared:WaitForChild("RIVET")
local UX = RIVET:WaitForChild("UX")
local ToastsService = require(UX:WaitForChild("ToastsService"))

local ScreenGuiName = "ToastsTestGui"

local function ParseNumber(Text, FallbackValue, MinimumValue, MaximumValue)
	local NumericValue = tonumber(Text)
	if not NumericValue then
		return FallbackValue
	end

	if MinimumValue ~= nil then
		NumericValue = math.max(MinimumValue, NumericValue)
	end
	if MaximumValue ~= nil then
		NumericValue = math.min(MaximumValue, NumericValue)
	end

	return NumericValue
end

local function GetMessage(MessageBox)
	local Message = MessageBox.Text
	if Message == "" then
		return "Toast test message"
	end
	return Message
end

local function GetDuration(DurationBox)
	return ParseNumber(DurationBox.Text, 3, 0.1, 60)
end

local function GetColor(RBox, GBox, BBox)
	local R = ParseNumber(RBox.Text, 255, 0, 255)
	local G = ParseNumber(GBox.Text, 255, 0, 255)
	local B = ParseNumber(BBox.Text, 255, 0, 255)
	return Color3.fromRGB(R, G, B)
end

local function CreateCorner(Parent, RadiusOffset)
	local UICorner = Instance.new("UICorner")
	UICorner.CornerRadius = UDim.new(0, RadiusOffset)
	UICorner.Parent = Parent
	return UICorner
end

local function CreateStroke(Parent, Transparency)
	local UIStroke = Instance.new("UIStroke")
	UIStroke.Transparency = Transparency or 0
	UIStroke.Color = Color3.fromRGB(255, 255, 255)
	UIStroke.Parent = Parent
	return UIStroke
end

local function CreateLabel(Parent, Text, Size, Position, TextSize, Transparency)
	local TextLabel = Instance.new("TextLabel")
	TextLabel.Name = "Label"
	TextLabel.Parent = Parent
	TextLabel.BackgroundTransparency = 1
	TextLabel.Size = Size
	TextLabel.Position = Position
	TextLabel.Font = Enum.Font.GothamMedium
	TextLabel.Text = Text
	TextLabel.TextXAlignment = Enum.TextXAlignment.Left
	TextLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	TextLabel.TextSize = TextSize
	TextLabel.TextTransparency = Transparency or 0
	return TextLabel
end

local function CreateTextBox(Parent, Name, PlaceholderText, Size, Position, DefaultText)
	local TextBox = Instance.new("TextBox")
	TextBox.Name = Name
	TextBox.Parent = Parent
	TextBox.Size = Size
	TextBox.Position = Position
	TextBox.BackgroundColor3 = Color3.fromRGB(25, 30, 42)
	TextBox.BorderSizePixel = 0
	TextBox.Font = Enum.Font.Gotham
	TextBox.PlaceholderText = PlaceholderText
	TextBox.PlaceholderColor3 = Color3.fromRGB(150, 159, 180)
	TextBox.Text = DefaultText or ""
	TextBox.TextColor3 = Color3.fromRGB(255, 255, 255)
	TextBox.TextSize = 14
	TextBox.ClearTextOnFocus = false
	CreateCorner(TextBox, 8)
	CreateStroke(TextBox, 0.6)
	return TextBox
end

local function CreateButton(Parent, Name, Text, Size, Position, BackgroundColor)
	local TextButton = Instance.new("TextButton")
	TextButton.Name = Name
	TextButton.Parent = Parent
	TextButton.Size = Size
	TextButton.Position = Position
	TextButton.BackgroundColor3 = BackgroundColor
	TextButton.BorderSizePixel = 0
	TextButton.AutoButtonColor = true
	TextButton.Font = Enum.Font.GothamBold
	TextButton.Text = Text
	TextButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	TextButton.TextSize = 14
	CreateCorner(TextButton, 8)
	CreateStroke(TextButton, 0.72)
	return TextButton
end

local ExistingGui = PlayerGui:FindFirstChild(ScreenGuiName)
if ExistingGui then
	ExistingGui:Destroy()
end

ToastsService.Start()

local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = ScreenGuiName
ScreenGui.ResetOnSpawn = false
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
ScreenGui.Parent = PlayerGui

local RootFrame = Instance.new("Frame")
RootFrame.Name = "Root"
RootFrame.Parent = ScreenGui
RootFrame.AnchorPoint = Vector2.new(0, 0.5)
RootFrame.Position = UDim2.new(0, 20, 0.5, 0)
RootFrame.Size = UDim2.fromOffset(300, 384)
RootFrame.BackgroundColor3 = Color3.fromRGB(13, 18, 28)
RootFrame.BorderSizePixel = 0
CreateCorner(RootFrame, 14)
CreateStroke(RootFrame, 0.55)

local Header = Instance.new("Frame")
Header.Name = "Header"
Header.Parent = RootFrame
Header.Size = UDim2.new(1, 0, 0, 44)
Header.BackgroundColor3 = Color3.fromRGB(24, 32, 49)
Header.BorderSizePixel = 0
CreateCorner(Header, 14)

local HeaderMask = Instance.new("Frame")
HeaderMask.Name = "HeaderMask"
HeaderMask.Parent = Header
HeaderMask.Position = UDim2.new(0, 0, 1, -14)
HeaderMask.Size = UDim2.new(1, 0, 0, 14)
HeaderMask.BackgroundColor3 = Header.BackgroundColor3
HeaderMask.BorderSizePixel = 0

CreateLabel(Header, "Toasts Test", UDim2.new(1, -56, 1, 0), UDim2.fromOffset(14, 0), 16)

local CloseButton = CreateButton(
	Header,
	"CloseButton",
	"X",
	UDim2.fromOffset(30, 30),
	UDim2.new(1, -38, 0.5, -15),
	Color3.fromRGB(113, 39, 39)
)

local DragHint = CreateLabel(
	RootFrame,
	"Quick local panel for exercising toast behavior.",
	UDim2.new(1, -24, 0, 18),
	UDim2.fromOffset(12, 52),
	12,
	0.25
)

local MessageBox = CreateTextBox(
	RootFrame,
	"MessageBox",
	"Toast message",
	UDim2.new(1, -24, 0, 36),
	UDim2.fromOffset(12, 78),
	"Framework toast test"
)

CreateLabel(RootFrame, "Duration", UDim2.fromOffset(74, 18), UDim2.fromOffset(12, 122), 12, 0.2)
CreateLabel(RootFrame, "R", UDim2.fromOffset(18, 18), UDim2.fromOffset(112, 122), 12, 0.2)
CreateLabel(RootFrame, "G", UDim2.fromOffset(18, 18), UDim2.fromOffset(174, 122), 12, 0.2)
CreateLabel(RootFrame, "B", UDim2.fromOffset(18, 18), UDim2.fromOffset(236, 122), 12, 0.2)

local DurationBox = CreateTextBox(
	RootFrame,
	"DurationBox",
	"3",
	UDim2.fromOffset(86, 34),
	UDim2.fromOffset(12, 142),
	"3"
)

local RBox = CreateTextBox(
	RootFrame,
	"RBox",
	"255",
	UDim2.fromOffset(50, 34),
	UDim2.fromOffset(112, 142),
	"255"
)

local GBox = CreateTextBox(
	RootFrame,
	"GBox",
	"255",
	UDim2.fromOffset(50, 34),
	UDim2.fromOffset(174, 142),
	"255"
)

local BBox = CreateTextBox(
	RootFrame,
	"BBox",
	"255",
	UDim2.fromOffset(50, 34),
	UDim2.fromOffset(236, 142),
	"255"
)

local PreviewCard = Instance.new("Frame")
PreviewCard.Name = "PreviewCard"
PreviewCard.Parent = RootFrame
PreviewCard.Position = UDim2.fromOffset(12, 190)
PreviewCard.Size = UDim2.new(1, -24, 0, 54)
PreviewCard.BackgroundColor3 = Color3.fromRGB(26, 35, 54)
PreviewCard.BorderSizePixel = 0
CreateCorner(PreviewCard, 10)
CreateStroke(PreviewCard, 0.65)

CreateLabel(PreviewCard, "Effect Preview Surface", UDim2.new(1, -20, 0, 20), UDim2.fromOffset(10, 8), 13)
CreateLabel(PreviewCard, "Use the preview buttons to test RemoteEffect directly.", UDim2.new(1, -20, 0, 16), UDim2.fromOffset(10, 28), 11, 0.28)

local BasicButton = CreateButton(
	RootFrame,
	"BasicButton",
	"Toast",
	UDim2.fromOffset(86, 34),
	UDim2.fromOffset(12, 258),
	Color3.fromRGB(49, 93, 154)
)

local NotificationButton = CreateButton(
	RootFrame,
	"NotificationButton",
	"Notification",
	UDim2.fromOffset(94, 34),
	UDim2.fromOffset(106, 258),
	Color3.fromRGB(70, 117, 81)
)

local DuplicateButton = CreateButton(
	RootFrame,
	"DuplicateButton",
	"Duplicate x3",
	UDim2.fromOffset(94, 34),
	UDim2.fromOffset(206, 258),
	Color3.fromRGB(138, 86, 40)
)

local SparklesButton = CreateButton(
	RootFrame,
	"SparklesButton",
	"Sparkles",
	UDim2.fromOffset(86, 34),
	UDim2.fromOffset(12, 300),
	Color3.fromRGB(127, 73, 148)
)

local ShineButton = CreateButton(
	RootFrame,
	"ShineButton",
	"QuickShine",
	UDim2.fromOffset(94, 34),
	UDim2.fromOffset(106, 300),
	Color3.fromRGB(36, 129, 135)
)

local QueueButton = CreateButton(
	RootFrame,
	"QueueButton",
	"Queue x6",
	UDim2.fromOffset(94, 34),
	UDim2.fromOffset(206, 300),
	Color3.fromRGB(98, 63, 149)
)

local PreviewSparklesButton = CreateButton(
	RootFrame,
	"PreviewSparklesButton",
	"Preview Sparkles",
	UDim2.fromOffset(132, 30),
	UDim2.fromOffset(12, 340),
	Color3.fromRGB(91, 61, 132)
)

local PreviewShineButton = CreateButton(
	RootFrame,
	"PreviewShineButton",
	"Preview Shine",
	UDim2.fromOffset(132, 30),
	UDim2.fromOffset(156, 340),
	Color3.fromRGB(39, 113, 121)
)

local IsDragging = false
local DragStartPosition = nil
local DragStartInputPosition = nil

local function UpdateDrag(InputObject)
	if not IsDragging then
		return
	end
	if not DragStartPosition or not DragStartInputPosition then
		return
	end

	local Delta = InputObject.Position - DragStartInputPosition
	RootFrame.Position = UDim2.new(
		DragStartPosition.X.Scale,
		DragStartPosition.X.Offset + Delta.X,
		DragStartPosition.Y.Scale,
		DragStartPosition.Y.Offset + Delta.Y
	)
end

Header.InputBegan:Connect(function(InputObject)
	if InputObject.UserInputType ~= Enum.UserInputType.MouseButton1 then
		return
	end

	IsDragging = true
	DragStartPosition = RootFrame.Position
	DragStartInputPosition = InputObject.Position

	InputObject.Changed:Connect(function()
		if InputObject.UserInputState == Enum.UserInputState.End then
			IsDragging = false
		end
	end)
end)

Header.InputChanged:Connect(function(InputObject)
	if InputObject.UserInputType ~= Enum.UserInputType.MouseMovement then
		return
	end
	UpdateDrag(InputObject)
end)

UserInputService.InputChanged:Connect(function(InputObject)
	if InputObject.UserInputType ~= Enum.UserInputType.MouseMovement then
		return
	end
	UpdateDrag(InputObject)
end)

local function SendToast(EffectName, UseNotificationAlias)
	local Message = GetMessage(MessageBox)
	local Duration = GetDuration(DurationBox)
	local Color = GetColor(RBox, GBox, BBox)

	if UseNotificationAlias then
		ToastsService:SpawnNotification(Message, Duration, Color, LocalPlayer, EffectName)
		return
	end

	ToastsService:SpawnToast(Message, Duration, Color, LocalPlayer, EffectName)
end

BasicButton.MouseButton1Click:Connect(function()
	SendToast(nil, false)
end)

NotificationButton.MouseButton1Click:Connect(function()
	SendToast(nil, true)
end)

SparklesButton.MouseButton1Click:Connect(function()
	SendToast("Sparkles", false)
end)

ShineButton.MouseButton1Click:Connect(function()
	SendToast("QuickShine", false)
end)

DuplicateButton.MouseButton1Click:Connect(function()
	local Message = GetMessage(MessageBox)
	local Duration = GetDuration(DurationBox)
	local Color = GetColor(RBox, GBox, BBox)

	for _ = 1, 3 do
		ToastsService:SpawnToast(Message, Duration, Color, LocalPlayer)
	end
end)

QueueButton.MouseButton1Click:Connect(function()
	local BaseMessage = GetMessage(MessageBox)
	local Duration = GetDuration(DurationBox)
	local Color = GetColor(RBox, GBox, BBox)

	for Index = 1, 6 do
		ToastsService:SpawnToast(BaseMessage .. " #" .. Index, Duration, Color, LocalPlayer)
	end
end)

PreviewSparklesButton.MouseButton1Click:Connect(function()
	ToastsService.RemoteEffect("Sparkles", PreviewCard)
end)

PreviewShineButton.MouseButton1Click:Connect(function()
	ToastsService.RemoteEffect("QuickShine", PreviewCard, 20)
end)

CloseButton.MouseButton1Click:Connect(function()
	ScreenGui:Destroy()
end)
