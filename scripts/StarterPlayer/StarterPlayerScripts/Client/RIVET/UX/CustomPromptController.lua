-- CustomPromptController.lua
-- Client controller for RIVET-styled ProximityPrompt billboards.
--
-- API:
--   CustomPromptController.Start(Config?)
--   CustomPromptController.Refresh()
--
-- Config:
--   TemplateGuiName = "RivetUI"
--   TemplateFolderName = "Billboards"
--   TemplateName = "Prompt"
--   CustomAttributeName = "RivetCustomPrompt"
--   ShouldShowPrompt = function(Prompt) -> boolean
--   GetActionText = function(Prompt) -> string?
--
-- Notes:
--   Prompts must use ProximityPrompt.Style.Custom and carry the custom attribute.
--   The template is expected at PlayerGui.RivetUI.Billboards.Prompt.
--   Prompt.Display is filled with the prompt action text.
--   Prompt.Background.TextButton is filled with the active input label.
--   Existing prompts are tracked and refreshed by range so startup order cannot
--   strand an already-shown custom prompt without a billboard.

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local LocalPlayer = Players.LocalPlayer

local CustomPromptController = {}

local DefaultConfig = {
	TemplateGuiName = "RivetUI",
	TemplateFolderName = "Billboards",
	TemplateName = "Prompt",
	CustomAttributeName = "RivetCustomPrompt",
}

local Started = false
local ActiveConfig = nil
local ActivePrompts = {}
local KnownPrompts = {}
local RefreshAccumulator = 0
local RefreshIntervalSeconds = 0.15

local function MergeConfig(Config)
	local MergedConfig = {}
	for Key, Value in pairs(DefaultConfig) do
		MergedConfig[Key] = Value
	end

	if type(Config) == "table" then
		for Key, Value in pairs(Config) do
			MergedConfig[Key] = Value
		end
	end

	return MergedConfig
end

local function DisconnectConnections(Connections)
	for _, Connection in ipairs(Connections) do
		if Connection and Connection.Disconnect then
			Connection:Disconnect()
		end
	end
	table.clear(Connections)
end

local function ResolveTemplate()
	local PlayerGui = LocalPlayer:FindFirstChild("PlayerGui")
	if not PlayerGui then
		return nil
	end

	local UiRoot = PlayerGui:FindFirstChild(ActiveConfig.TemplateGuiName)
	if not UiRoot then
		return nil
	end

	local TemplateFolder = UiRoot:FindFirstChild(ActiveConfig.TemplateFolderName)
	if not TemplateFolder then
		return nil
	end

	return TemplateFolder:FindFirstChild(ActiveConfig.TemplateName)
end

local function IsCustomPrompt(Prompt)
	return Prompt:GetAttribute(ActiveConfig.CustomAttributeName) == true
end

local function GetPromptWorldPosition(Prompt)
	local Parent = Prompt.Parent
	if not Parent then
		return nil
	end
	if Parent:IsA("Attachment") then
		return Parent.WorldPosition
	end
	if Parent:IsA("BasePart") then
		return Parent.Position
	end
	if Parent:IsA("Model") then
		return Parent:GetPivot().Position
	end

	return nil
end

local function GetCharacterPosition()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if Root and Root:IsA("BasePart") then
		return Root.Position
	end

	return nil
end

local function ShouldShowPrompt(Prompt)
	if not IsCustomPrompt(Prompt) then
		return false
	end
	if type(ActiveConfig.ShouldShowPrompt) == "function" then
		local Ok, Result = pcall(ActiveConfig.ShouldShowPrompt, Prompt)
		return Ok and Result == true
	end

	return true
end

local function ShouldRenderPrompt(Prompt)
	if not Prompt.Enabled or not Prompt:IsDescendantOf(Workspace) then
		return false
	end
	if not ShouldShowPrompt(Prompt) then
		return false
	end

	local CharacterPosition = GetCharacterPosition()
	local PromptPosition = GetPromptWorldPosition(Prompt)
	if not CharacterPosition or not PromptPosition then
		return false
	end

	return (CharacterPosition - PromptPosition).Magnitude <= Prompt.MaxActivationDistance
end

local function GetActionText(Prompt)
	if type(ActiveConfig.GetActionText) == "function" then
		local Ok, Result = pcall(ActiveConfig.GetActionText, Prompt)
		if Ok and type(Result) == "string" and Result ~= "" then
			return Result
		end
	end

	local AttributeText = Prompt:GetAttribute("ActionText")
	if type(AttributeText) == "string" and AttributeText ~= "" then
		return AttributeText
	end
	if Prompt.ActionText ~= "" then
		return Prompt.ActionText
	end

	return Prompt.ObjectText
end

local function GetKeyboardText(KeyCode)
	local Text = UserInputService:GetStringForKeyCode(KeyCode)
	if type(Text) == "string" and Text ~= "" then
		return string.upper(Text)
	end

	return string.upper(string.gsub(KeyCode.Name, "Keypad", ""))
end

local function GetInputText(Prompt, InputType)
	if InputType == Enum.ProximityPromptInputType.Touch then
		return "TAP"
	end
	if InputType == Enum.ProximityPromptInputType.Gamepad then
		return string.upper(string.gsub(Prompt.GamepadKeyCode.Name, "Button", ""))
	end

	return GetKeyboardText(Prompt.KeyboardKeyCode)
end

local function GetDefaultInputType()
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return Enum.ProximityPromptInputType.Touch
	end
	if UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled then
		return Enum.ProximityPromptInputType.Gamepad
	end

	return Enum.ProximityPromptInputType.Keyboard
end

local function SetText(Parent, Name, Text)
	local TextObject = Parent:FindFirstChild(Name, true)
	if TextObject and (TextObject:IsA("TextLabel") or TextObject:IsA("TextButton")) then
		TextObject.Text = Text
	end
end

local function GetPromptButton(Billboard)
	local Background = Billboard:FindFirstChild("Background", true)
	if not Background then
		return nil
	end

	local Button = Background:FindFirstChild("TextButton")
	if Button and Button:IsA("GuiButton") then
		return Button
	end

	return nil
end

local function SetProgressVisible(Billboard, IsVisible)
	local Progress = Billboard:FindFirstChild("Progress", true)
	if Progress and Progress:IsA("GuiObject") then
		Progress.Visible = IsVisible == true
	end
end

local function BindPromptButton(Prompt, Button, Connections)
	local IsHolding = false

	if Prompt.HoldDuration <= 0 then
		table.insert(Connections, Button.Activated:Connect(function()
			if not Prompt.Parent then
				return
			end

			Prompt:InputHoldBegin()
			task.defer(function()
				if Prompt.Parent then
					Prompt:InputHoldEnd()
				end
			end)
		end))
		return
	end

	local function BeginHold()
		if IsHolding or not Prompt.Parent then
			return
		end

		IsHolding = true
		Prompt:InputHoldBegin()
	end

	local function EndHold()
		if not IsHolding then
			return
		end

		IsHolding = false
		if Prompt.Parent then
			Prompt:InputHoldEnd()
		end
	end

	table.insert(Connections, Button.InputBegan:Connect(function(InputObject)
		if InputObject.UserInputType ~= Enum.UserInputType.MouseButton1
			and InputObject.UserInputType ~= Enum.UserInputType.Touch
		then
			return
		end

		BeginHold()
	end))

	table.insert(Connections, Button.InputEnded:Connect(function(InputObject)
		if InputObject.UserInputType ~= Enum.UserInputType.MouseButton1
			and InputObject.UserInputType ~= Enum.UserInputType.Touch
		then
			return
		end

		EndHold()
	end))

	table.insert(Connections, Button.MouseLeave:Connect(EndHold))
end

local function DestroyPrompt(Prompt)
	local Handle = ActivePrompts[Prompt]
	if not Handle then
		return
	end

	ActivePrompts[Prompt] = nil
	DisconnectConnections(Handle.Connections)
	if Handle.Billboard then
		Handle.Billboard:Destroy()
	end
end

local function RefreshPrompt(Prompt)
	local Handle = ActivePrompts[Prompt]
	if not Handle or not Handle.Billboard then
		return
	end
	if not ShouldRenderPrompt(Prompt) then
		DestroyPrompt(Prompt)
		return
	end

	SetText(Handle.Billboard, "Display", GetActionText(Prompt))
	local Button = GetPromptButton(Handle.Billboard)
	if Button then
		Button.Text = GetInputText(Prompt, Handle.InputType or GetDefaultInputType())
	end
	Handle.Billboard.Enabled = true
end

local function ShowPrompt(Prompt, InputType)
	KnownPrompts[Prompt] = true
	if ActivePrompts[Prompt] then
		ActivePrompts[Prompt].InputType = InputType or ActivePrompts[Prompt].InputType
		RefreshPrompt(Prompt)
		return
	end

	local Template = ResolveTemplate()
	if not Template then
		return
	end
	local PlayerGui = LocalPlayer:FindFirstChild("PlayerGui")
	if not PlayerGui then
		return
	end

	local Billboard = Template:Clone()
	Billboard.Name = "Active" .. Template.Name
	if Billboard:IsA("BillboardGui") then
		Billboard.Adornee = Prompt.Parent
		pcall(function()
			Billboard.Active = true
		end)
	end

	-- OPTIONAL SIZE (v3.9.349): a prompt carrying a RivetPromptScale number shows its billboard that much
	-- smaller or larger (the pet "Pet" prompt uses 0.7). The press animation reads its resting scale from the
	-- RestingScale attribute, so that is set to match.
	local PromptScale = Prompt:GetAttribute("RivetPromptScale")
	if type(PromptScale) == "number" and PromptScale > 0 then
		local Scale = Billboard:FindFirstChildOfClass("UIScale")
		if Scale then
			Scale.Scale *= PromptScale
			Billboard:SetAttribute("RestingScale", Scale.Scale)
		end
	end

	SetText(Billboard, "Display", GetActionText(Prompt))
	local Button = GetPromptButton(Billboard)
	if Button then
		Button.Text = GetInputText(Prompt, InputType or GetDefaultInputType())
		Button.Active = true
	end
	SetProgressVisible(Billboard, false)

	local Connections = {}
	if Button then
		BindPromptButton(Prompt, Button, Connections)
	end

	Billboard.Enabled = ShouldRenderPrompt(Prompt)
	Billboard.Parent = PlayerGui

	ActivePrompts[Prompt] = {
		Billboard = Billboard,
		Connections = Connections,
		InputType = InputType,
	}
end

local function TrackPrompt(InstanceObject)
	if InstanceObject:IsA("ProximityPrompt") then
		KnownPrompts[InstanceObject] = true
	end
end

local function UntrackPrompt(InstanceObject)
	if InstanceObject:IsA("ProximityPrompt") then
		KnownPrompts[InstanceObject] = nil
		DestroyPrompt(InstanceObject)
	end
end

local function RefreshKnownPrompts()
	for Prompt in pairs(KnownPrompts) do
		if not Prompt:IsDescendantOf(Workspace) then
			KnownPrompts[Prompt] = nil
			DestroyPrompt(Prompt)
		elseif IsCustomPrompt(Prompt) and ShouldRenderPrompt(Prompt) then
			ShowPrompt(Prompt, GetDefaultInputType())
		else
			DestroyPrompt(Prompt)
		end
	end
end

function CustomPromptController.Refresh()
	if not ActiveConfig then
		return
	end

	RefreshKnownPrompts()
end

-- Squashes a prompt's billboard on press.
--
-- Purely cosmetic, and applied to EVERY custom prompt rather than one caller's: a keypress
-- otherwise gives no feedback at all, which reads as the game having missed the input.
--
-- Down-then-back rather than a bounce, matching how the game's buttons behave.
local function PlayPressAnimation(Prompt)
	local Entry = ActivePrompts[Prompt]
	local Billboard = Entry and Entry.Billboard
	if not Billboard then
		return
	end

	local Scale = Billboard:FindFirstChildOfClass("UIScale")
	if not Scale then
		return
	end

	-- The RESTING scale is captured once, not read live - reading it mid-animation would
	-- compound the shrink on a rapid second press.
	local Resting = Billboard:GetAttribute("RestingScale")
	if not Resting then
		Resting = Scale.Scale
		Billboard:SetAttribute("RestingScale", Resting)
	end

	TweenService:Create(
		Scale,
		TweenInfo.new(0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Scale = Resting * 0.82 }
	):Play()

	task.delay(0.08, function()
		if Scale.Parent then
			TweenService:Create(
				Scale,
				TweenInfo.new(0.16, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
				{ Scale = Resting }
			):Play()
		end
	end)
end

function CustomPromptController.Start(Config)
	if Started then
		return
	end

	Started = true
	ActiveConfig = MergeConfig(Config)

	-- Cosmetic press feedback on every custom prompt. A keypress otherwise gives no response at all,
	-- which reads as the game having missed the input.
	ProximityPromptService.PromptTriggered:Connect(PlayPressAnimation)

	for _, Descendant in ipairs(Workspace:GetDescendants()) do
		TrackPrompt(Descendant)
	end

	Workspace.DescendantAdded:Connect(TrackPrompt)
	Workspace.DescendantRemoving:Connect(UntrackPrompt)
	RunService.Heartbeat:Connect(function(DeltaTime)
		RefreshAccumulator += DeltaTime
		if RefreshAccumulator < RefreshIntervalSeconds then
			return
		end

		RefreshAccumulator = 0
		RefreshKnownPrompts()
	end)

	ProximityPromptService.PromptShown:Connect(function(Prompt, InputType)
		if not IsCustomPrompt(Prompt) then
			return
		end

		ShowPrompt(Prompt, InputType)
	end)

	ProximityPromptService.PromptHidden:Connect(function(Prompt)
		DestroyPrompt(Prompt)
	end)
end

return CustomPromptController
