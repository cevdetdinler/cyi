-- DialogueController.luau
-- NPC dialogue: a box at the bottom of the screen with the NPC's name, typed-out text and choice
-- buttons. Conversations are data in Shared.CONFIG.Content.DialogueConfig.
--
-- STARTED BY ANY PROXIMITYPROMPT with a DialogueId attribute. ProximityPromptService fires for every
-- prompt in the game, so an NPC needs nothing but that attribute - no per-NPC code.
--
-- ACTIONS are what a choice can DO beyond moving to another line. Other controllers register their
-- own (EnchantShopController registers "OpenEnchantShop"); "Close" is built in. An action closes the
-- dialogue first, so a menu it opens is not fighting the box for the screen.
--
-- Client-only and purely presentational: an action that changes anything goes through that feature's
-- own server path, exactly as if its button had been pressed.
--
-- UI CONTRACT (StarterGui.GameUI.DialogueFrame), found by name anywhere under the frame:
--   Header                  the NPC's name
--   Text                    the line being said
--   Choices.ChoiceTemplate  cloned per choice; needs Label, ActualButton, UIScale, and optionally
--                           Number.Digit (the key badge - press 1, 2, 3... to pick)
--   Close                   optional; ends the conversation
--
-- API:
--   DialogueController.Start()
--   DialogueController.Open(ConversationId, Anchor?)   Anchor: the part it is tied to (walk away = close)
--   DialogueController.Close()
--   DialogueController.RegisterAction(Name, Callback)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ProximityPromptService = game:GetService("ProximityPromptService")
local SoundService = game:GetService("SoundService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")
local TweenService = game:GetService("TweenService")

local ClientRoot = script.Parent.Parent.Parent
local Shared = ReplicatedStorage:WaitForChild("Shared")
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local DialogueConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("DialogueConfig"))

local DialogueController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local Frame, Body, ChoiceHold, Template = nil, nil, nil, nil

local Actions = {}
local Conversation = nil
local Anchor = nil
-- Bumped on every line and every close, so a typewriter still running from an old line stops.
local LineToken = 0
local Typing = false
-- The choices currently offered, in order, so the number keys can pick them.
local CurrentChoices = {}
local NumberKeys = {
	[Enum.KeyCode.One] = 1, [Enum.KeyCode.Two] = 2, [Enum.KeyCode.Three] = 3,
	[Enum.KeyCode.Four] = 4, [Enum.KeyCode.Five] = 5, [Enum.KeyCode.Six] = 6,
	[Enum.KeyCode.KeypadOne] = 1, [Enum.KeyCode.KeypadTwo] = 2, [Enum.KeyCode.KeypadThree] = 3,
}

local function PlaySound(Name)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Found = Sfx and Sfx:FindFirstChild(Name, true)
	if not Found or not Found:IsA("Sound") then
		return
	end
	local Sound = Found:Clone()
	Sound.Parent = SoundService
	Sound:Play()
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
end

local function AnchorPosition()
	if not Anchor or not Anchor.Parent then
		return nil
	end
	if Anchor:IsA("BasePart") then
		return Anchor.Position
	end
	if Anchor:IsA("Attachment") then
		return Anchor.WorldPosition
	end
	if Anchor:IsA("Model") then
		return Anchor:GetPivot().Position
	end
	return nil
end

function DialogueController.RegisterAction(Name, Callback)
	if type(Name) == "string" and type(Callback) == "function" then
		Actions[Name] = Callback
	end
end

function DialogueController.Close()
	LineToken += 1
	Typing = false
	Conversation = nil
	Anchor = nil
	if Frame and Frame.Visible then
		Frame.Visible = false
		PlaySound("MenuCancel")
	end
end

local function ClearChoices()
	CurrentChoices = {}
	if not ChoiceHold then
		return
	end
	for _, Child in ipairs(ChoiceHold:GetChildren()) do
		if Child:IsA("GuiObject") and Child ~= Template then
			Child:Destroy()
		end
	end
end

local ShowNode -- forward declaration; choices call back into it

local function RunChoice(Choice)
	if Choice.Next then
		ShowNode(Choice.Next)
		return
	end

	local Name = Choice.Action or "Close"
	DialogueController.Close()
	if Name ~= "Close" then
		local Callback = Actions[Name]
		if Callback then
			task.spawn(Callback)
		else
			warn("[Dialogue] no action registered named " .. tostring(Name))
		end
	end
end

local function BuildChoices(Choices)
	ClearChoices()
	if not Template then
		return
	end
	if type(Choices) ~= "table" or #Choices == 0 then
		Choices = { { Text = "Okay", Action = "Close" } }
	end

	for Index, Choice in ipairs(Choices) do
		local Button = Template:Clone()
		Button.Name = "Choice" .. Index
		Button.LayoutOrder = Index
		Button.Visible = true
		local Label = Button:FindFirstChild("Label")
		if Label then
			Label.Text = Choice.Text or "..."
		end
		local Digit = Button:FindFirstChild("Digit", true)
		if Digit then
			Digit.Text = tostring(Index)
		end
		-- Optional colour. RIVET's ButtonColor; on this template it only tints the outline.
		if Choice.Style then
			MenuController.ButtonColor(Button, Choice.Style)
		end
		CurrentChoices[Index] = Choice

		-- Popped in one after another, so the choices read as arriving rather than blinking on.
		local Scale = Button:FindFirstChildOfClass("UIScale")
		if Scale then
			Scale.Scale = 0.6
			TweenService:Create(Scale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out, 0, false, (Index - 1) * 0.05), { Scale = 1 }):Play()
		end

		Button.Parent = ChoiceHold
		local Actual = Button:FindFirstChild("ActualButton")
		if Actual then
			MenuController.Buttonize(Actual, Scale or Button, 1.06, { IconRotation = false })
			Actual.Activated:Connect(function()
				RunChoice(Choice)
			end)
		end
	end
end

-- Types the line out, then shows its choices. Clicking the text while it types finishes it at once.
ShowNode = function(NodeId)
	local Node = Conversation and Conversation.Nodes and Conversation.Nodes[NodeId]
	if not Node or not Body then
		DialogueController.Close()
		return
	end

	LineToken += 1
	local Token = LineToken
	ClearChoices()

	Body.Text = Node.Text or ""
	Body.MaxVisibleGraphemes = 0
	Typing = true

	task.spawn(function()
		-- Driven by elapsed time rather than one character per wait, so it can type faster than the frame
		-- rate (several characters a frame) and runs at the same speed on every device.
		local Length = utf8.len(Body.Text) or #Body.Text
		local Step = math.max(0.001, tonumber(DialogueConfig.TypeSecondsPerChar) or 0.012)
		local Started = os.clock()
		while Token == LineToken and Typing do
			local Shown = math.floor((os.clock() - Started) / Step)
			if Shown >= Length then
				break
			end
			Body.MaxVisibleGraphemes = Shown
			RunService.RenderStepped:Wait()
		end
		if Token ~= LineToken then
			return
		end
		Typing = false
		Body.MaxVisibleGraphemes = -1
		BuildChoices(Node.Choices)
	end)
end

function DialogueController.Open(Id, NewAnchor)
	local Found = DialogueConfig.Get(Id)
	if not Found or not Frame then
		warn("[Dialogue] no conversation named " .. tostring(Id))
		return
	end
	Conversation = Found
	Anchor = NewAnchor

	local Header = Frame:FindFirstChild("Header", true)
	if Header then
		Header.Text = Found.Name or ""
	end

	if not Frame.Visible then
		Frame.Visible = true
		PlaySound("MenuPopUp")
		local Scale = Frame:FindFirstChildOfClass("UIScale")
		if Scale then
			Scale.Scale = 0.85
			TweenService:Create(Scale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
		end
	end

	ShowNode(Found.Start)
end

function DialogueController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	DialogueController.RegisterAction("Close", function() end)

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		Frame = GameUI and GameUI:WaitForChild("DialogueFrame", 20)
		if not Frame then
			return
		end
		Frame.Visible = false
		if not Frame:FindFirstChildOfClass("UIScale") then
			Instance.new("UIScale").Parent = Frame
		end

		Body = Frame:FindFirstChild("Text", true)
		ChoiceHold = Frame:FindFirstChild("Choices", true)
		Template = ChoiceHold and ChoiceHold:FindFirstChild("ChoiceTemplate")
		if not Body or not Template then
			warn("[Dialogue] DialogueFrame is missing Text or Choices.ChoiceTemplate")
			return
		end
		Template.Visible = false
		ClearChoices()

		-- Number keys pick a choice, matching the badge on each button. Ignored while typing into a
		-- text box (chat), and while the line is still typing out.
		UserInputService.InputBegan:Connect(function(Input, Processed)
			if Processed or not Frame.Visible or Typing then
				return
			end
			local Index = NumberKeys[Input.KeyCode]
			local Choice = Index and CurrentChoices[Index]
			if Choice then
				RunChoice(Choice)
			end
		end)

		-- Clicking the line skips the typing.
		local Skip = Instance.new("TextButton")
		Skip.Name = "SkipTyping"
		Skip.BackgroundTransparency = 1
		Skip.Text = ""
		Skip.Size = UDim2.fromScale(1, 1)
		Skip.ZIndex = Body.ZIndex + 1
		Skip.Parent = Body
		Skip.Activated:Connect(function()
			if Typing then
				Typing = false
			end
		end)

		local Close = Frame:FindFirstChild("Close")
		if Close then
			MenuController.Buttonize(Close, Close, 1.06, { IconRotation = false })
			Close.Activated:Connect(DialogueController.Close)
		end

		-- ANY prompt with a DialogueId opens its conversation.
		ProximityPromptService.PromptTriggered:Connect(function(Prompt, Player)
			if Player ~= LocalPlayer then
				return
			end
			local Id = Prompt:GetAttribute("DialogueId")
			if type(Id) == "string" and Id ~= "" then
				DialogueController.Open(Id, Prompt.Parent)
			end
		end)

		-- Walked away: the conversation ends, like the shops close.
		while true do
			task.wait(0.5)
			if Frame.Visible and Anchor then
				local Character = LocalPlayer.Character
				local Root = Character and Character:FindFirstChild("HumanoidRootPart")
				local Position = AnchorPosition()
				if not Position or (Root and (Root.Position - Position).Magnitude > (tonumber(DialogueConfig.MaxDistance) or 20)) then
					DialogueController.Close()
				end
			end
		end
	end)
end

return DialogueController
