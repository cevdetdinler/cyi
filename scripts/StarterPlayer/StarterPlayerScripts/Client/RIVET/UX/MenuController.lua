-- MenuController.lua
-- Main client-side menu orchestrator for common RIVET UI behaviors.
--
-- API:
--   Start, OpenUI, CloseUI, ToggleUI, ButtonColor, Buttonize, ShakeOnHover
--   BindToInventoryHint, TryHintSync, Shine, Sparkles, ShinyStars
--   Confetti, WarpFOV, BezierTween, DrawAttention, StopAttention, NotifyButtonActivated
--
-- NOTES:
--   Expects a UI root named `RivetUI` or `Main`.
--   Buttonize and ButtonColor route through MenuButtonize for shared menu feedback.
--   Buttonize accepts MenuButtonize's optional icon rotation options table.
--   DrawAttention clones Assets.RIVET.FX.UI.Notification into a button frame, then pulses and
--   vibrates the button Icon ImageLabel, or the outer button frame when no Icon exists.
--   DrawAttention options: Sound/SoundId, Keybinds/KeyCodes, Interval, PulseScale, VibrateRotation.
--   DrawAttention returns a handle with Stop(); NotifyButtonActivated stops attention for custom activations.
--   Optional UI branches such as InventoryHint, LobbyUI, Invite, Effects, and Starterpack wire only when present.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local ContextActionService = game:GetService("ContextActionService")
local GamepadService = game:GetService("GamepadService")
local SocialService = game:GetService("SocialService")
local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Debris = game:GetService("Debris")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Communication = ReplicatedStorage:WaitForChild("Communication")

local InputService = require(script.Parent.Parent:WaitForChild("Input"):WaitForChild("InputService"))
local KeybindIconManager = require(script.Parent:WaitForChild("KeybindIconManager"))
local PurchaseController = require(script.Parent.Parent:WaitForChild("Commerce"):WaitForChild("PurchaseController"))
local PlayerDataClient = require(script.Parent.Parent:WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local MenuButtonize = require(script.Parent:WaitForChild("MenuButtonize"))
local UiEffects = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("UiEffects"))
local MarketInfo = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("MarketInfo"))

local MenuController = {
	CurrentUI = nil,
	HintSuppressed = false,
}

local IsStarted = false
local UiRoot = nil
local Menus = nil
local InventoryHint = nil
-- WEAK KEYS, AND THIS IS A MEMORY FIX [Marc, 1.13.41: "my ram usage seems to go up" / "it's mostly
-- untracked memory"].
--
-- These remember a menu's authored geometry so the open and close tweens can return to it. They are
-- keyed by the MenuFrame - and the menus live in RivetUI, which is ResetOnSpawn = true, so every one of
-- them is destroyed and re-cloned on EVERY RESPAWN. Held strongly, each death pinned another set of
-- dead frames and their whole subtree, for the life of the session.
--
-- THAT IS EXACTLY WHAT "UNTRACKED" MEANS. A destroyed Instance still referenced from Lua leaves the
-- engine's Instances bucket - it is not in the DataModel any more - but its memory cannot be freed,
-- because Lua still holds it. It stops being counted and does not go away.
--
-- NOTHING CHANGES FOR A LIVE MENU. A weak key is only collected once the instance is unreachable
-- EVERYWHERE, and a parented frame is reachable through the DataModel - so every lookup that matters
-- still finds its entry. The values are a UDim2 and never reference the key, so there is no ephemeron
-- to keep the pair alive either.
local OriginalMenuSizes = setmetatable({}, { __mode = "k" })
local OriginalMenuPositions = setmetatable({}, { __mode = "k" })
local ShiningTargets = {}
local AttentionStates = {}
local HintTarget = nil
local HintBuilder = nil
local DefaultAttentionSoundId = "rbxassetid://83758656175417"
local AttentionNotificationName = "RivetAttentionNotification"

local function ResolveUiRoot()
	return PlayerGui:FindFirstChild("RivetUI")
		or PlayerGui:FindFirstChild("Main")
		or PlayerGui:WaitForChild("RivetUI", 5)
		or PlayerGui:WaitForChild("Main", 5)
end

local function GetCamera()
	return workspace.CurrentCamera
end

local function PlaySound(Name)
	MenuButtonize.PlaySfx(Name)
end

local function PlayHoverSound()
	MenuButtonize.PlayHoverSound()
end

local function CreateConsoleKeybindImage(Parent)
	local Image = Instance.new("ImageLabel")
	Image.Name = "Keybind"
	Image.BackgroundTransparency = 1
	Image.AnchorPoint = Vector2.new(0.5, 0.5)
	Image.Position = UDim2.new(0.5, 0, 0.5, 0)
	Image.Size = UDim2.fromOffset(22, 22)
	Image.ZIndex = Parent.ZIndex + 1
	Image.Visible = false
	Image.Parent = Parent
	return Image
end

local function DisconnectAll(Connections)
	for _, Connection in ipairs(Connections) do
		if Connection and Connection.Connected then
			Connection:Disconnect()
		end
	end
	table.clear(Connections)
end

local function ResolveButtonFrame(Target)
	if typeof(Target) ~= "Instance" then
		return nil
	end
	if Target:IsA("GuiButton") then
		local Parent = Target.Parent
		if Parent and Parent:IsA("GuiObject") then
			return Parent
		end
	end
	if Target:IsA("GuiObject") then
		return Target
	end

	return nil
end

local function ResolveAttentionTarget(ButtonFrame)
	local Icon = ButtonFrame:FindFirstChild("Icon", true)
	if Icon and Icon:IsA("ImageLabel") then
		return Icon
	end

	return ButtonFrame
end

local function ResolveDetectButton(Target, ButtonFrame, Options)
	if typeof(Options) == "table" and typeof(Options.DetectButton) == "Instance" and Options.DetectButton:IsA("GuiButton") then
		return Options.DetectButton
	end
	if typeof(Target) == "Instance" and Target:IsA("GuiButton") then
		return Target
	end

	local ActualButton = ButtonFrame:FindFirstChild("ActualButton", true)
	if ActualButton and ActualButton:IsA("GuiButton") then
		return ActualButton
	end

	return ButtonFrame:FindFirstChildWhichIsA("GuiButton", true)
end

local function GetAttentionNotificationTemplate()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local RivetAssets = Assets and Assets:FindFirstChild("RIVET")
	local FxFolder = RivetAssets and RivetAssets:FindFirstChild("FX")
	local UiFolder = FxFolder and FxFolder:FindFirstChild("UI")
	local Template = UiFolder and UiFolder:FindFirstChild("Notification")
	if Template and Template:IsA("ImageLabel") then
		return Template
	end

	return nil
end

local function NormalizeSoundId(Value)
	if typeof(Value) == "number" then
		return "rbxassetid://" .. tostring(math.floor(Value))
	end
	if typeof(Value) ~= "string" then
		return nil
	end
	if string.find(Value, "rbxassetid://", 1, true) then
		return Value
	end
	if tonumber(Value) then
		return "rbxassetid://" .. Value
	end

	return Value
end

local function PlayAttentionSound(Options)
	local SoundSource = typeof(Options) == "table" and Options.Sound or nil
	local Sound = nil
	if typeof(SoundSource) == "Instance" and SoundSource:IsA("Sound") then
		Sound = SoundSource:Clone()
	else
		local SoundId = NormalizeSoundId(typeof(Options) == "table" and (Options.SoundId or Options.Sound) or nil)
			or DefaultAttentionSoundId
		Sound = Instance.new("Sound")
		Sound.SoundId = SoundId
	end

	Sound.Name = "RivetAttentionSound"
	Sound.Volume = typeof(Options) == "table" and (tonumber(Options.Volume) or tonumber(Options.SoundVolume)) or Sound.Volume
	Sound.Parent = SoundService
	Sound:Play()
	Debris:AddItem(Sound, tonumber(typeof(Options) == "table" and Options.SoundLifetime) or 3)
end

local function ResolveScaleObject(VisualTarget)
	local ScaleObject = VisualTarget:FindFirstChildOfClass("UIScale")
	if ScaleObject then
		return ScaleObject, false
	end

	ScaleObject = Instance.new("UIScale")
	ScaleObject.Name = "RivetAttentionScale"
	ScaleObject.Scale = 1
	ScaleObject.Parent = VisualTarget
	return ScaleObject, true
end

local function AddConnection(State, Connection)
	if Connection then
		table.insert(State.Connections, Connection)
	end
end

local function RemoveTween(State, Tween)
	for Index, ActiveTween in ipairs(State.Tweens) do
		if ActiveTween == Tween then
			table.remove(State.Tweens, Index)
			return
		end
	end
end

local function PlayAttentionTween(State, Target, TweenInfoObject, Goals)
	local Tween = TweenService:Create(Target, TweenInfoObject, Goals)
	table.insert(State.Tweens, Tween)
	local Connection = nil
	Connection = Tween.Completed:Connect(function()
		RemoveTween(State, Tween)
		if Connection then
			Connection:Disconnect()
		end
	end)
	Tween:Play()
	return Tween
end

local function IsAttentionKeybind(Input, Keybinds)
	if typeof(Keybinds) == "EnumItem" then
		return Input.KeyCode == Keybinds
	end
	if typeof(Keybinds) ~= "table" then
		return false
	end

	for _, Keybind in ipairs(Keybinds) do
		if Input.KeyCode == Keybind then
			return true
		end
	end

	return false
end

local function ResolveAttentionState(Target)
	local ButtonFrame = ResolveButtonFrame(Target)
	if ButtonFrame and AttentionStates[ButtonFrame] then
		return ButtonFrame, AttentionStates[ButtonFrame]
	end
	if typeof(Target) ~= "Instance" then
		return ButtonFrame, nil
	end

	local Ancestor = Target.Parent
	while Ancestor do
		if AttentionStates[Ancestor] then
			return Ancestor, AttentionStates[Ancestor]
		end
		Ancestor = Ancestor.Parent
	end

	return ButtonFrame, nil
end

local function StopAttention(Target)
	local ButtonFrame, State = ResolveAttentionState(Target)
	if not State then
		return false
	end

	State.Running = false
	AttentionStates[ButtonFrame] = nil
	DisconnectAll(State.Connections)

	for _, Tween in ipairs(State.Tweens) do
		Tween:Cancel()
	end
	table.clear(State.Tweens)

	if State.Notification and State.Notification.Parent then
		State.Notification:Destroy()
	end
	if State.VisualTarget and State.VisualTarget.Parent then
		State.VisualTarget.Rotation = State.OriginalRotation
	end
	if State.ScaleObject and State.ScaleObject.Parent then
		if State.CreatedScaleObject then
			State.ScaleObject:Destroy()
		else
			State.ScaleObject.Scale = State.OriginalScale
		end
	end

	return true
end

local function PulseAttentionTarget(State)
	if not State.Running or not State.ScaleObject or not State.ScaleObject.Parent then
		return
	end

	local PulseScale = tonumber(State.Options.PulseScale) or 1.15
	local OutTween = PlayAttentionTween(
		State,
		State.ScaleObject,
		TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Scale = State.OriginalScale * PulseScale }
	)
	OutTween.Completed:Wait()
	if not State.Running or not State.ScaleObject.Parent then
		return
	end

	task.wait(0.5)
	if not State.Running or not State.ScaleObject.Parent then
		return
	end

	local InTween = PlayAttentionTween(
		State,
		State.ScaleObject,
		TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Scale = State.OriginalScale }
	)
	InTween.Completed:Wait()
end

local function VibrateAttentionTarget(State)
	local VisualTarget = State.VisualTarget
	if not State.Running or not VisualTarget or not VisualTarget.Parent then
		return
	end

	local StartedAt = os.clock()
	local Duration = tonumber(State.Options.VibrateDuration) or 1
	local Amount = tonumber(State.Options.VibrateRotation) or 8
	while State.Running and VisualTarget.Parent and os.clock() - StartedAt < Duration do
		local Elapsed = os.clock() - StartedAt
		VisualTarget.Rotation = State.OriginalRotation + math.sin(Elapsed * math.pi * 20) * Amount
		RunService.RenderStepped:Wait()
	end
	if State.Running and VisualTarget.Parent then
		VisualTarget.Rotation = State.OriginalRotation
	end
end

local function RunAttentionLoop(State)
	task.spawn(function()
		while State.Running and State.ButtonFrame.Parent do
			local CycleStartedAt = os.clock()
			PlayAttentionSound(State.Options)
			task.spawn(VibrateAttentionTarget, State)
			PulseAttentionTarget(State)

			local Interval = tonumber(State.Options.Interval) or 5
			local Remaining = Interval - (os.clock() - CycleStartedAt)
			if Remaining > 0 then
				task.wait(Remaining)
			end
		end
		if State.Running then
			StopAttention(State.ButtonFrame)
		end
	end)
end

local function NormalizeAttentionOptions(Options)
	if typeof(Options) == "table" then
		return Options
	end
	if Options ~= nil then
		return {
			SoundId = Options,
		}
	end

	return {}
end

local function DrawAttention(Target, Options)
	local ButtonFrame = ResolveButtonFrame(Target)
	if not ButtonFrame then
		return nil
	end

	Options = NormalizeAttentionOptions(Options)
	StopAttention(ButtonFrame)

	local VisualTarget = ResolveAttentionTarget(ButtonFrame)
	local ScaleObject, CreatedScaleObject = ResolveScaleObject(VisualTarget)
	local ExistingNotification = ButtonFrame:FindFirstChild(AttentionNotificationName)
	if ExistingNotification then
		ExistingNotification:Destroy()
	end

	local NotificationTemplate = GetAttentionNotificationTemplate()
	local Notification = NotificationTemplate and NotificationTemplate:Clone() or nil
	if Notification then
		Notification.Name = AttentionNotificationName
		Notification.Visible = true
		Notification.ZIndex = math.max(Notification.ZIndex, ButtonFrame.ZIndex + 1, VisualTarget.ZIndex + 1)
		Notification.Parent = ButtonFrame
	end

	local State = {
		ButtonFrame = ButtonFrame,
		VisualTarget = VisualTarget,
		ScaleObject = ScaleObject,
		CreatedScaleObject = CreatedScaleObject,
		OriginalScale = ScaleObject.Scale,
		OriginalRotation = VisualTarget.Rotation,
		Notification = Notification,
		Options = Options,
		Connections = {},
		Tweens = {},
		Running = true,
	}
	AttentionStates[ButtonFrame] = State

	local DetectButton = ResolveDetectButton(Target, ButtonFrame, Options)
	if DetectButton then
		AddConnection(State, DetectButton.Activated:Connect(function()
			StopAttention(ButtonFrame)
		end))
		AddConnection(State, DetectButton.MouseButton1Click:Connect(function()
			StopAttention(ButtonFrame)
		end))
	end
	if Options.Keybinds or Options.KeyCodes then
		local Keybinds = Options.Keybinds or Options.KeyCodes
		AddConnection(State, UserInputService.InputBegan:Connect(function(Input)
			if IsAttentionKeybind(Input, Keybinds) then
				StopAttention(ButtonFrame)
			end
		end))
	end
	AddConnection(State, ButtonFrame.Destroying:Connect(function()
		StopAttention(ButtonFrame)
	end))
	if VisualTarget ~= ButtonFrame then
		AddConnection(State, VisualTarget.Destroying:Connect(function()
			StopAttention(ButtonFrame)
		end))
	end

	RunAttentionLoop(State)

	return {
		ButtonFrame = ButtonFrame,
		Target = VisualTarget,
		Notification = Notification,
		Stop = function()
			return StopAttention(ButtonFrame)
		end,
	}
end

local function Bezier(TimeAlpha, Point0, Point1, Point2)
	local Line1 = Point0:Lerp(Point1, TimeAlpha)
	local Line2 = Point1:Lerp(Point2, TimeAlpha)
	return Line1:Lerp(Line2, TimeAlpha)
end

local function SyncHintContent(Result)
	if not InventoryHint then
		return
	end

	local Hold = InventoryHint:FindFirstChild("Hold")
	local Background = InventoryHint:FindFirstChild("Background")
	if not Hold or not Background then
		return
	end

	for _, Child in ipairs(Hold:GetChildren()) do
		if Child:IsA("UIListLayout") or string.sub(Child.Name, 1, 8) == "Template" then
			continue
		end
		if Child.Visible == true then
			Child:Destroy()
		end
	end

	local Width = 0
	local CameraForScale = GetCamera()
	local Scale = 1
	if InputService.Platform == "Mobile" and CameraForScale then
		Scale = math.clamp(math.min(CameraForScale.ViewportSize.X, CameraForScale.ViewportSize.Y) / 800, 0.45, 0.75)
	end
	Hold.Size = UDim2.fromScale(0.95, 1)

	for Index, Data in ipairs(Result or {}) do
		local EntryType = Data.Type
		local Template = type(EntryType) == "string" and Hold:FindFirstChild("Template" .. EntryType) or nil
		if not Template then
			continue
		end

		local Element = Template:Clone()
		Element.Name = "Hint" .. EntryType .. "_" .. Index
		Element.Parent = Hold
		Element.LayoutOrder = Index
		Element.Visible = true

		if EntryType ~= "Line" and EntryType ~= "ImageValue" and EntryType ~= "Block" and EntryType ~= "ItemList" and EntryType ~= "GradientKeyValue" and EntryType ~= "AnimalEatValue" then
			Element.Text = Data.Text
			Width = math.max(Width, Element.TextBounds.X)
		end

		if EntryType == "Plain" then
			Element.TextColor3 = Data.Color or Color3.fromRGB(40, 40, 40)
			Element.TextScaled = false
			if Background:FindFirstChild("UIStroke") then
				Element.TextSize = math.floor(Background.UIStroke.Thickness * 8 * Scale)
			end
			Element.RichText = true
			Element.Size = UDim2.new(Element.Size.X.Scale, Element.Size.X.Offset, 0, Element.TextBounds.Y + 4)
			Width = math.max(Width, Element.TextBounds.X)
		elseif EntryType == "Outlined" then
			Element.TextColor3 = Data.Color or Color3.fromRGB(255, 255, 255)
			if Element:FindFirstChild("UIStroke") then
				Element.UIStroke.Color = Data.OutlineColor or Color3.fromRGB(29, 54, 62)
			end
			Element.Size = UDim2.new(Element.Size.X.Scale, Element.Size.X.Offset, 0, Element.TextBounds.Y + 4)
		elseif EntryType == "ImageValue" then
			Element.TextLabel.TextColor3 = Data.Color or Color3.fromRGB(255, 255, 255)
			if Element.TextLabel:FindFirstChild("UIStroke") then
				Element.TextLabel.UIStroke.Color = Data.OutlineColor or Color3.fromRGB(29, 54, 62)
			end
			Element.Icon.Image = Data.Icon or ""
			Element.TextLabel.Text = Data.Text
			local TextSize = Element.TextLabel.TextBounds.X
			Element.TextLabel.Size = UDim2.new(0, TextSize, 1, 0)
			Width = math.max(Width, TextSize)
		elseif EntryType == "Block" then
			local Frame = Element:FindFirstChild("Frame")
			if Frame then
				Frame.TextLabel.Text = Data.Text
				if Frame:FindFirstChild("UIGradient") then
					Frame.UIGradient.Color = Data.Gradient
				end
				if Data.TextColor then
					Frame.TextLabel.TextColor3 = Data.TextColor
				end
				if Data.OutlineColor then
					if Frame:FindFirstChild("UIStroke") then
						Frame.UIStroke.Color = Data.OutlineColor
					end
					local TextStroke = Frame.TextLabel:FindFirstChildWhichIsA("UIStroke")
					if TextStroke then
						TextStroke.Color = Data.OutlineColor
					end
				end
			end
		elseif EntryType == "Gradient" then
			if Element:FindFirstChild("UIGradient") then
				Element.UIGradient.Color = Data.Color
				Element.UIGradient.Rotation = Data.Rotation or 0
			end
			if Element:FindFirstChild("UIStroke") then
				Element.UIStroke.Color = Data.OutlineColor
			end
		elseif EntryType == "Line" then
			local Line = Element:FindFirstChild("Line")
			if Line then
				Width = math.max(Width, Line.AbsoluteSize.X)
			end
			if Data.LayoutOrder then
				Element.LayoutOrder = Data.LayoutOrder
			end
		elseif EntryType == "GradientKeyValue" then
			Element.Key.Text = Data.Key
			if Element.Key:FindFirstChild("UIGradient") then
				Element.Key.UIGradient.Color = Data.Color
			end
			if Element.Key:FindFirstChild("UIStroke") then
				Element.Key.UIStroke.Color = Data.OutlineColor
			end
			Element.Value.Text = Data.Value
			Element.LayoutOrder = Data.LayoutOrder
		elseif EntryType == "AnimalEatValue" then
			Element.Earnings.Text = Data.Value
			Element.LayoutOrder = Data.LayoutOrder
		end
	end

	task.wait()
	local Padding = math.floor(16 * Scale)
	local ContentHeight = Hold.UIListLayout.AbsoluteContentSize.Y
	local Camera = GetCamera()
	local FinalWidth = Width + Padding * 2
	local FinalHeight = ContentHeight + Padding * 2
	if Camera then
		FinalWidth = math.min(FinalWidth, Camera.ViewportSize.X * 0.85)
		FinalHeight = math.min(FinalHeight, Camera.ViewportSize.Y * 0.6)
	end
	Background.Size = UDim2.new(0, FinalWidth, 0, FinalHeight)
	Hold.Size = UDim2.new(0, FinalWidth - Padding * 2, 1, 0)
	Hold.Position = UDim2.new(0, Padding, 0, Padding)
end

local function SetupMenuCloseButton(MenuFrame)
	local CloseButton = MenuFrame:FindFirstChild("Close")
	if not CloseButton or not CloseButton:IsA("GuiButton") then
		return
	end

	MenuController.Buttonize(CloseButton, CloseButton)
	local KeybindImage = CreateConsoleKeybindImage(CloseButton)
	KeybindIconManager.BindImageToKeybind(KeybindImage, { Enum.KeyCode.ButtonB }, false)
	CloseButton.MouseButton1Click:Connect(function()
		MenuController.CloseUI(MenuFrame)
	end)
end

local function ProcessButton(Target)
	if typeof(Target) ~= "Instance" or Target:GetAttribute("ButtonProcessed") or not Target:IsA("Frame") then
		return
	end

	local Button = Target:FindFirstChild("ActualButton")
	if not Button or not Button:IsA("GuiButton") then
		return
	end

	local Icon = Target:FindFirstChild("Icon")
	Target:SetAttribute("ButtonProcessed", true)

	Button.MouseEnter:Connect(function()
		PlayHoverSound()
		local ScaleObject = Target:FindFirstChildOfClass("UIScale")
		if ScaleObject then
			TweenService:Create(ScaleObject, TweenInfo.new(0.1), { Scale = 1.1 }):Play()
		end
		if Icon then
			TweenService:Create(Icon, TweenInfo.new(0.1), { Rotation = math.random(1, 2) == 1 and -7 or 7 }):Play()
		end
	end)

	Button.MouseLeave:Connect(function()
		local ScaleObject = Target:FindFirstChildOfClass("UIScale")
		if ScaleObject then
			TweenService:Create(ScaleObject, TweenInfo.new(0.1), { Scale = 1 }):Play()
		end
		if Icon then
			TweenService:Create(Icon, TweenInfo.new(0.1), { Rotation = 0 }):Play()
		end
	end)

	Button.MouseButton1Down:Connect(function()
		local ScaleObject = Target:FindFirstChildOfClass("UIScale")
		if ScaleObject then
			TweenService:Create(ScaleObject, TweenInfo.new(0.1), { Scale = 0.9 }):Play()
		end
	end)

	Button.MouseButton1Up:Connect(function()
		local ScaleObject = Target:FindFirstChildOfClass("UIScale")
		if ScaleObject then
			TweenService:Create(ScaleObject, TweenInfo.new(0.1), { Scale = 1 }):Play()
		end
	end)

	local function Register()
		StopAttention(Target)
		PlaySound("Click")
		if Target.Name == "AutoRoll" then
			return
		end
		if MarketInfo.Products[Target.Name] then
			PurchaseController.PromptProduct(Target.Name)
			return
		end
		local Lock = Target:FindFirstChild("Lock")
		if Lock and Lock:IsA("GuiObject") and Lock.Visible == true then
			return
		end
		if Menus and Menus:FindFirstChild(Target.Name) then
			MenuController.ToggleUI(Target.Name)
		elseif Target.Name == "Invite" then
			SocialService:PromptGameInvite(LocalPlayer)
		elseif Target.Name == "SkipToFront" then
			PurchaseController.PromptProduct("SkipToFront")
		end
	end

	Button.MouseButton1Click:Connect(Register)

	if Target.Name == "Pets" then
		local BindImage = Target:FindFirstChild("Bind")
		if BindImage and (BindImage:IsA("ImageLabel") or BindImage:IsA("ImageButton")) then
			KeybindIconManager.BindImageToKeybind(BindImage, { Enum.KeyCode.DPadUp }, false)
		end
		ContextActionService:BindAction("ButtonPets", function(_, State)
			if State == Enum.UserInputState.Begin then
				Register()
			end
		end, false, Enum.KeyCode.DPadUp)
	elseif Target.Name == "Inventory" then
		local BindImage = Target:FindFirstChild("Bind")
		if BindImage and (BindImage:IsA("ImageLabel") or BindImage:IsA("ImageButton")) then
			KeybindIconManager.BindImageToKeybind(BindImage, { Enum.KeyCode.DPadDown }, false)
		end
		ContextActionService:BindAction("ButtonInventory", function(_, State)
			if State == Enum.UserInputState.Begin then
				Register()
			end
		end, false, Enum.KeyCode.DPadDown)
	end
end

function MenuController.BindToInventoryHint(Detect, BuildRows)
	if typeof(Detect) ~= "Instance" or not Detect:IsA("GuiObject") or type(BuildRows) ~= "function" then
		return {}
	end

	local Connections = {}
	Connections.MouseEnter = Detect.MouseEnter:Connect(function()
		HintBuilder = BuildRows
		HintTarget = Detect
		PlayHoverSound()
		SyncHintContent(BuildRows())
	end)
	Connections.MouseLeave = Detect.MouseLeave:Connect(function()
		if HintTarget == Detect then
			HintTarget = nil
			HintBuilder = nil
		end
	end)
	Connections.Destroying = Detect.Destroying:Connect(function()
		if HintTarget == Detect then
			HintTarget = nil
			HintBuilder = nil
		end
	end)
	return Connections
end

function MenuController.TryHintSync(Button)
	if Button == HintTarget and HintBuilder then
		SyncHintContent(HintBuilder())
	end
end

function MenuController.WarpFOV(FieldOfView, Time, Sustain)
	local Camera = GetCamera()
	if not Camera then
		return
	end

	local SustainTime = tonumber(Sustain) or 0
	TweenService:Create(Camera, TweenInfo.new(Time / 2, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut), { FieldOfView = FieldOfView }):Play()
	task.delay((Time / 2) + SustainTime, function()
		if math.round(Camera.FieldOfView) == math.round(FieldOfView) then
			TweenService:Create(Camera, TweenInfo.new(Time / 2, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut), { FieldOfView = 70 }):Play()
		end
	end)
end

function MenuController.ShakeOnHover(Detect, Object, Angle)
	if typeof(Detect) ~= "Instance" or typeof(Object) ~= "Instance" then
		return
	end
	local DefaultRotation = Object.Rotation
	Detect.MouseEnter:Connect(function()
		TweenService:Create(Object, TweenInfo.new(0.2), { Rotation = Angle }):Play()
	end)
	Detect.MouseLeave:Connect(function()
		TweenService:Create(Object, TweenInfo.new(0.2), { Rotation = DefaultRotation }):Play()
	end)
end

function MenuController.Buttonize(Detect, Object, Scale, Options)
	return MenuButtonize.Buttonize(Detect, Object, Scale, Options)
end

function MenuController.DrawAttention(Target, Options)
	return DrawAttention(Target, Options)
end

function MenuController.StopAttention(Target)
	return StopAttention(Target)
end

function MenuController.NotifyButtonActivated(Target)
	return StopAttention(Target)
end

function MenuController.CloseUI(MenuNameOrInstance, IsReacting)
	if not Menus then
		return
	end
	local MenuFrame = typeof(MenuNameOrInstance) == "string" and Menus:FindFirstChild(MenuNameOrInstance) or MenuNameOrInstance
	if typeof(MenuFrame) ~= "Instance" or not OriginalMenuPositions[MenuFrame] then
		return
	end
	if IsReacting ~= true then
		PlaySound("Slide_Out")
	end

	local DesiredPosition = OriginalMenuPositions[MenuFrame] + UDim2.new(0, 0, 1, 0)
	MenuFrame:TweenPosition(DesiredPosition, Enum.EasingDirection.Out, Enum.EasingStyle.Quad, 0.1, true)
	local Camera = GetCamera()
	if Camera then
		TweenService:Create(Camera, TweenInfo.new(0.1), { FieldOfView = 70 }):Play()
	end
	if Lighting:FindFirstChild("Blur") then
		TweenService:Create(Lighting.Blur, TweenInfo.new(0.1), { Size = 0 }):Play()
	end
	LocalPlayer.CameraMinZoomDistance = 0
	ContextActionService:UnbindAction("ConsoleUIClose")
	if GamepadService.GamepadCursorEnabled then
		GamepadService:DisableGamepadCursor()
	end
	MenuController.CurrentUI = nil
	task.delay(0.1, function()
		if MenuFrame.Position == DesiredPosition then
			MenuFrame.Visible = false
			MenuFrame.Position = OriginalMenuPositions[MenuFrame] - UDim2.new(0, 0, 1, 0)
		end
	end)
end

function MenuController.OpenUI(MenuNameOrInstance)
	if not Menus then
		return
	end
	local MenuFrame = typeof(MenuNameOrInstance) == "string" and Menus:FindFirstChild(MenuNameOrInstance) or MenuNameOrInstance
	if typeof(MenuFrame) ~= "Instance" or not OriginalMenuPositions[MenuFrame] then
		return
	end
	if UiRoot and UiRoot:IsA("ScreenGui") and UiRoot.Enabled ~= true then
		repeat task.wait() until UiRoot.Enabled == true
	end

	PlaySound("Slide_In")
	for _, OtherMenu in ipairs(Menus:GetChildren()) do
		if OtherMenu ~= MenuFrame and OtherMenu.Visible == true then
			MenuController.CloseUI(OtherMenu, true)
		end
	end

	if MenuFrame:FindFirstChild("Close") then
		ContextActionService:BindAction("ConsoleUIClose", function(_, State)
			if State == Enum.UserInputState.Begin then
				MenuController.CloseUI(MenuFrame)
			end
		end, false, Enum.KeyCode.ButtonB)
	end

	LocalPlayer.CameraMinZoomDistance = 1
	MenuFrame.Visible = true
	MenuFrame.Position = OriginalMenuPositions[MenuFrame]
	MenuFrame.Size = UDim2.fromScale(OriginalMenuSizes[MenuFrame].X.Scale, OriginalMenuSizes[MenuFrame].Y.Scale)
	MenuFrame:TweenPosition(OriginalMenuPositions[MenuFrame] + UDim2.fromScale(0, -0.05), Enum.EasingDirection.Out, Enum.EasingStyle.Quad, 0.05, true)
	local Camera = GetCamera()
	if MenuFrame:GetAttribute("NoBlur") ~= true then
		if Camera then
			TweenService:Create(Camera, TweenInfo.new(0.1), { FieldOfView = 75 }):Play()
		end
		if Lighting:FindFirstChild("Blur") then
			TweenService:Create(Lighting.Blur, TweenInfo.new(0.1), { Size = 10 }):Play()
		end
	end

	task.delay(0.05, function()
		if math.round(MenuFrame.Position.Y.Scale * 100) / 100 == math.round((OriginalMenuPositions[MenuFrame].Y.Scale - 0.05) * 100) / 100 then
			MenuFrame:TweenPosition(OriginalMenuPositions[MenuFrame], Enum.EasingDirection.Out, Enum.EasingStyle.Quad, 0.05, true)

			-- CURSOR ENABLED AFTER THE SLIDE, NOT DURING IT (RIVET 1.13.45). It used to be enabled here, before
			-- the final tween, while the frame was still 0.05 above its resting place - and for the tall menus
			-- (Merchant, Workers, Axe/Pickaxe upgrade) that is partly off-screen, so the engine refused it:
			-- "Cannot set GamepadService.EnableGamepadCursor on ... because it is outside the viewport", ~209
			-- times in the live error report, each one a console player left with no cursor in that menu.
			-- Enabled once the 0.05 tween has landed, and only if this menu is still the open one.
			if InputService.Platform == "Console" then
				task.delay(0.06, function()
					if MenuController.CurrentUI == MenuFrame and MenuFrame.Visible then
						pcall(function()
							GamepadService:EnableGamepadCursor(MenuFrame)
						end)
					end
				end)
			end
		end
	end)

	MenuController.CurrentUI = MenuFrame
end

function MenuController.ToggleUI(MenuNameOrInstance)
	local MenuFrame = typeof(MenuNameOrInstance) == "string" and Menus and Menus:FindFirstChild(MenuNameOrInstance) or MenuNameOrInstance
	if typeof(MenuFrame) ~= "Instance" then
		return
	end
	if MenuFrame.Visible == true then
		MenuController.CloseUI(MenuFrame)
	else
		MenuController.OpenUI(MenuFrame)
	end
end

function MenuController.ButtonColor(Button, State)
	return MenuButtonize.ButtonColor(Button, State)
end

function MenuController.Shine(TargetGui, ZIndex)
	if typeof(TargetGui) ~= "Instance" or not TargetGui:IsA("GuiObject") then
		return
	end
	ShiningTargets[TargetGui] = { ZIndex = ZIndex or TargetGui.ZIndex + 1 }
	UiEffects.QuickShine(TargetGui, ZIndex or TargetGui.ZIndex + 1)
end

function MenuController.Confetti(IsGems)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local VfxFolder = Assets and Assets:FindFirstChild("VFX")
	local Template = VfxFolder and (IsGems and VfxFolder:FindFirstChild("GemConfetti") or VfxFolder:FindFirstChild("Confetti"))
	if not Template then
		return
	end
	local Effect = Template:Clone()
	Effect.Parent = workspace
	local BindId = "confettiupdate_" .. tostring(math.random(1, 10 ^ 9))
	RunService:BindToRenderStep(BindId, Enum.RenderPriority.Camera.Value + 1, function()
		local Camera = GetCamera()
		if Camera then
			Effect.CFrame = Camera.CFrame
		end
	end)
	for _, Descendant in ipairs(Effect:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Descendant.Enabled = true
		end
	end
	task.delay(0.8, function()
		for _, Descendant in ipairs(Effect:GetDescendants()) do
			if Descendant:IsA("ParticleEmitter") then
				Descendant.Enabled = false
			end
		end
		task.delay(1, function()
			RunService:UnbindFromRenderStep(BindId)
			Effect:Destroy()
		end)
	end)
end

function MenuController.BezierTween(GuiObject, TweenInfoObject, Point0, Point1, Point2)
	local Value = Instance.new("NumberValue")
	TweenService:Create(Value, TweenInfoObject, { Value = 1 }):Play()
	local Connection = RunService.RenderStepped:Connect(function()
		GuiObject.Position = Bezier(Value.Value, Point0, Point1, Point2)
	end)
	task.delay(TweenInfoObject.Time, function()
		Connection:Disconnect()
		Value:Destroy()
		GuiObject.Position = Point2
	end)
end

function MenuController.ShinyStars(TargetGui, Rate, Scale, DependentGui)
	local Interval = tonumber(Rate) or 1
	task.spawn(function()
		while typeof(TargetGui) == "Instance" and TargetGui.Parent do
			task.wait(Interval)
			if DependentGui and DependentGui.Visible ~= true then
				continue
			end
			UiEffects.Sparkles(TargetGui)
		end
	end)
end

function MenuController.Sparkles(TargetGui, Count)
	if typeof(TargetGui) ~= "Instance" or not TargetGui:IsA("GuiObject") then
		return
	end
	for Index = 1, math.max(1, math.ceil((tonumber(Count) or 10) / 10)) do
		task.delay((Index - 1) * 0.05, function()
			if TargetGui.Parent then
				UiEffects.Sparkles(TargetGui)
			end
		end)
	end
end

function MenuController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	UiRoot = ResolveUiRoot()
	Menus = UiRoot and UiRoot:FindFirstChild("Menus")
	InventoryHint = UiRoot and UiRoot:FindFirstChild("InventoryHint")
	if not UiRoot then
		return
	end

	PurchaseController.Start()
	InputService.Start()

	for _, MenuFrame in ipairs(Menus and Menus:GetChildren() or {}) do
		if MenuFrame:IsA("GuiObject") then
			MenuFrame.Visible = false
			OriginalMenuPositions[MenuFrame] = MenuFrame.Position
			OriginalMenuSizes[MenuFrame] = MenuFrame.Size
			SetupMenuCloseButton(MenuFrame)
		end
	end

	pcall(function()
		PlayerGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor
	end)
	RunService.RenderStepped:Connect(function()
		pcall(function()
			PlayerGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor
		end)
		if InventoryHint and HintTarget and MenuController.HintSuppressed ~= true then
			local Camera = GetCamera()
			local Background = InventoryHint:FindFirstChild("Background")
			if Camera and Background then
				InventoryHint.Visible = true
				local Width = Background.AbsoluteSize.X
				local Height = Background.AbsoluteSize.Y
				local Margin = 6
				local PositionX = InputService.Position.X
				local PositionY = InputService.Position.Y
				if InputService.Platform == "Mobile" then
					PositionX = math.max(Margin, (Camera.ViewportSize.X - Width) / 2)
					PositionY = math.max(Margin, InputService.Position.Y - Height - 10)
					if PositionY < Margin then
						PositionY = math.min(InputService.Position.Y + 30, Camera.ViewportSize.Y - Height - Margin)
					end
				else
					if PositionY + Height > Camera.ViewportSize.Y then PositionY -= Height end
					if PositionX + Width > Camera.ViewportSize.X then PositionX -= Width end
				end
				InventoryHint.Position = UDim2.new(0, math.clamp(PositionX, Margin, math.max(Margin, Camera.ViewportSize.X - Width - Margin)), 0, math.clamp(PositionY, Margin, math.max(Margin, Camera.ViewportSize.Y - Height - Margin)))
			end
		elseif InventoryHint then
			InventoryHint.Visible = false
		end
	end)

	InputService.Released:Connect(function()
		HintTarget = nil
		HintBuilder = nil
	end)

	local LobbyUi = UiRoot:FindFirstChild("LobbyUI")
	local Buttons = LobbyUi and LobbyUi:FindFirstChild("Buttons")
	local Hold = Buttons and Buttons:FindFirstChild("Hold")
	for _, Target in ipairs(Hold and Hold:GetChildren() or {}) do
		if Target:IsA("Frame") and not string.find(Target.Name, "StarterPack") then
			ProcessButton(Target)
		end
	end

	local Invite = UiRoot:FindFirstChild("Invite")
	local InviteDetect = Invite and (Invite:FindFirstChildWhichIsA("GuiButton") or Invite:FindFirstChild("Button") or Invite)
	if InviteDetect and InviteDetect:IsA("GuiButton") then
		MenuController.Buttonize(InviteDetect, Invite:FindFirstChild("UIScale") or Invite, 1.1)
		if InviteDetect:FindFirstChild("UIGradient") and InviteDetect:FindFirstChild("UIStroke") then
			MenuController.ButtonColor(InviteDetect, 1)
		end
		InviteDetect.MouseButton1Click:Connect(function()
			SocialService:PromptGameInvite(LocalPlayer)
		end)
	end

	PurchaseController.Thanked:Connect(function()
		task.wait(1.5)
		local Effects = PlayerGui:FindFirstChild("Effects")
		local RushTemplate = Effects and Effects:FindFirstChild("Rush")
		local ArrowTemplate = Effects and Effects:FindFirstChild("Robux")
		if not RushTemplate or not ArrowTemplate then
			return
		end
		local Rush = RushTemplate:Clone()
		Rush.Name = "ActiveRush"
		Rush.Parent = Effects
		Rush.Visible = false
		Rush.ImageTransparency = 1
		Debris:AddItem(Rush, 10)
		task.spawn(function()
			for _ = 1, 35 do
				local Arrow = ArrowTemplate:Clone()
				Arrow.Visible = true
				Arrow.Parent = Effects
				local PositionX = math.random(-100, 100) / 100
				Arrow.Position = UDim2.fromScale(PositionX, 1.1)
				Arrow.ImageColor3 = Color3.fromRGB(255, 251, 201)
				Arrow:TweenPosition(UDim2.fromScale(PositionX, 0.65), Enum.EasingDirection.Out, Enum.EasingStyle.Linear, 1.1)
				task.delay(0.6, function()
					TweenService:Create(Arrow, TweenInfo.new(0.5), { ImageTransparency = 1 }):Play()
				end)
				Debris:AddItem(Arrow, 1.1)
				task.wait(0.1)
			end
		end)
		TweenService:Create(Rush, TweenInfo.new(0.7), { ImageTransparency = 0 }):Play()
		local Connection = RunService.RenderStepped:Connect(function()
			local Sine = 0.5 + math.sin(tick() * 5) / 2
			Rush.ImageColor3 = Color3.fromRGB(255, 194, 11):Lerp(Color3.fromRGB(255, 210, 119), Sine)
		end)
		Rush.Visible = true
		task.wait(3)
		TweenService:Create(Rush, TweenInfo.new(0.5), { ImageTransparency = 1 }):Play()
		task.wait(0.5)
		Connection:Disconnect()
	end)

	local StarterpackButton = UiRoot:FindFirstChild("Starterpack")
	local StarterpackMenu = Menus and Menus:FindFirstChild("Starterpack_Default")
	if StarterpackButton and StarterpackMenu then
		local PriceLabel = StarterpackButton:FindFirstChild("Price")
		local Sunburst = StarterpackButton:FindFirstChild("Sunburst")
		local Button = StarterpackButton:FindFirstChild("ActualButton")
		local Inner = StarterpackMenu:FindFirstChild("Inner")
		local MenuTimer = Inner and Inner:FindFirstChild("Timer")
		local BuyFrame = Inner and Inner:FindFirstChild("Buy")
		local BuyButton = BuyFrame and BuyFrame:FindFirstChild("ActualButton")
		local BuyLabel = BuyFrame and BuyFrame:FindFirstChild("TextLabel")
		StarterpackButton.Visible = false
		if BuyLabel and BuyLabel:IsA("TextLabel") then
			task.spawn(function()
				BuyLabel.Text = PurchaseController.FormatProductCost("Starterpack_Default")
			end)
		end
		if BuyButton and BuyFrame then
			MenuController.Buttonize(BuyButton, BuyFrame, 1.1)
			MenuController.ButtonColor(BuyFrame, 3)
			MenuController.Shine(BuyFrame)
			BuyButton.MouseButton1Click:Connect(function()
				PurchaseController.PromptProduct("Starterpack_Default")
			end)
		end
		if Button then
			MenuController.Buttonize(Button, StarterpackButton, 1.1)
			Button.MouseButton1Click:Connect(function()
				MenuController.OpenUI("Starterpack_Default")
			end)
		end
		if Sunburst then
			RunService.RenderStepped:Connect(function(DeltaTime)
				Sunburst.Rotation += DeltaTime * 50
			end)
		end
		RunService.Heartbeat:Connect(function()
			local Expiry = LocalPlayer:GetAttribute("StarterpackExpiry")
			local Remaining = type(Expiry) == "number" and math.max(0, math.ceil(Expiry - (workspace:GetAttribute("Time") or 0))) or -1
			if Remaining <= 0 then
				StarterpackButton.Visible = false
				if MenuController.CurrentUI == StarterpackMenu then
					MenuController.CloseUI(StarterpackMenu)
				end
				return
			end
			StarterpackButton.Visible = true
			local TimeString = string.format("%d:%02d", math.floor(Remaining / 60), Remaining % 60)
			if PriceLabel and PriceLabel:IsA("TextLabel") then PriceLabel.Text = TimeString end
			if MenuTimer and MenuTimer:IsA("TextLabel") then MenuTimer.Text = TimeString end
		end)
		PlayerDataClient.BindToUpdate("Starterpacks"):Connect(function(Packs)
			local State = type(Packs) == "table" and Packs["Starterpack_Default"] or nil
			if type(State) == "table" and State.Bought == true then
				StarterpackButton.Visible = false
				if MenuController.CurrentUI == StarterpackMenu then
					MenuController.CloseUI(StarterpackMenu)
				end
			end
		end)
	end

	task.spawn(function()
		while true do
			task.wait(2.5)
			for TargetGui, Data in pairs(ShiningTargets) do
				if typeof(TargetGui) ~= "Instance" or not TargetGui.Parent then
					ShiningTargets[TargetGui] = nil
				else
					UiEffects.QuickShine(TargetGui, Data.ZIndex)
				end
			end
		end
	end)

	local GameFolder = Communication:FindFirstChild("GAME")
	local UiFolder = GameFolder and GameFolder:FindFirstChild("UI")
	local OpenRemote = UiFolder and (UiFolder:FindFirstChild("Open") or UiFolder:FindFirstChild("OpenMenu"))
	if OpenRemote and OpenRemote:IsA("RemoteEvent") then
		OpenRemote.OnClientEvent:Connect(function(MenuName)
			MenuController.OpenUI(MenuName)
		end)
	end
end

return MenuController
