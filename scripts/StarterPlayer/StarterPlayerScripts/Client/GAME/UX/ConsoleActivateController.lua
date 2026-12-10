-- ConsoleActivateController.luau
-- Lets a controller press the world buttons that are driven by ClickDetectors.
--
-- WHY THIS EXISTS. The processor panels and the bee hive are pressed through
-- ClickDetector.MouseClick, which requires a mouse. A console player does not have one, so those
-- machines were completely inert on a pad: the panel drew, the PROCESS button lit up, and nothing
-- responded to any input. The gamepad cursor does not help - it is a UI pointer and does not reach
-- ClickDetectors in the 3D world.
--
-- ONE BIND FOR ALL OF THEM, which is the reason this is a registry rather than a few lines in each
-- controller. Two controllers each binding the same key would fight over it, and the winner would be
-- whichever happened to bind last. Here every activatable registers itself, and the NEAREST one in
-- range gets the button.
--
-- RANGE COMES FROM THE DETECTOR, live. That gives ownership filtering for free: both controllers
-- already zero MaxActivationDistance on machines belonging to other players, so a foreign machine
-- reports no range and can never become the target.
--
-- API:
--   ConsoleActivateController.Start()
--   ConsoleActivateController.Register(Key, Detector, Activate)
--   ConsoleActivateController.Unregister(Key)
--   ConsoleActivateController.GetTarget() -> BasePart?   -- what the button would press right now
--   ConsoleActivateController.AttachGlyph(Parent) -> Frame   -- the "press this" hint on a panel
--
-- Config: PlatformUiConfig.GamepadActivate - Enabled, Key, PollSeconds.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlatformUiConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("PlatformUiConfig"))
local InputService = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("Input"):WaitForChild("InputService"))
local KeybindIconManager = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("KeybindIconManager"))

local ACTION_NAME = "GameWorldActivateGamepad"

local LocalPlayer = Players.LocalPlayer

local ConsoleActivateController = {}

local IsStarted = false
local IsBound = false
local Target = nil
local Targets = {}
local Accumulator = 0

-- Prompts currently on screen. A set rather than a count, because PromptHidden can arrive for a
-- prompt that was never shown and a counter would go negative.
local ShownPrompts = {}

function ConsoleActivateController.GetTarget()
	return Target and Target.Detector and Target.Detector.Parent or nil
end

local function Settings()
	return PlatformUiConfig.GamepadActivate or {}
end

function ConsoleActivateController.Register(Key, Detector, Activate)
	if type(Key) ~= "string" or typeof(Detector) ~= "Instance" or type(Activate) ~= "function" then
		return
	end

	Targets[Key] = { Detector = Detector, Activate = Activate }
end

function ConsoleActivateController.Unregister(Key)
	local Entry = Targets[Key]
	Targets[Key] = nil

	if Target == Entry then
		Target = nil
	end
end

local function Unbind()
	if not IsBound then
		return
	end

	IsBound = false
	Target = nil
	ContextActionService:UnbindAction(ACTION_NAME)
end

-- The registered activatable whose part is closest to the player AND within its own range.
--
-- Nearest rather than first: machines sit side by side on a plot and several are usually in range at
-- once, so "whichever the table iterates first" would press an arbitrary one.
local function FindNearest(Origin)
	local Best, BestDistance = nil, math.huge

	for Key, Entry in pairs(Targets) do
		local Detector = Entry.Detector
		local Part = Detector.Parent

		-- Swept here rather than needing every caller to unregister on destroy.
		if not Detector.Parent or not Part or not Part:IsA("BasePart") then
			Targets[Key] = nil
			continue
		end

		local Range = Detector.MaxActivationDistance
		if Range > 0 then
			local Distance = (Part.Position - Origin).Magnitude
			if Distance <= Range and Distance < BestDistance then
				Best, BestDistance = Entry, Distance
			end
		end
	end

	return Best
end

local function Step(DeltaTime)
	Accumulator += DeltaTime
	if Accumulator < (tonumber(Settings().PollSeconds) or 0.15) then
		return
	end
	Accumulator = 0

	if InputService.Platform ~= "Console" then
		Unbind()
		return
	end

	-- PROMPTS WIN, ALWAYS. Every ProximityPrompt in this game is bound to the same button, and this
	-- bind SINKS it - so a machine whose 24-stud range swallows a worker's 4-stud prompt would make
	-- that worker unusable while you stood there.
	--
	-- Driven off PromptShown/PromptHidden rather than by measuring distances: a prompt being SHOWN is
	-- already Roblox's own answer to "is this in range and actionable", and it costs two events
	-- instead of a scan over every prompt in the world.
	if next(ShownPrompts) ~= nil then
		Unbind()
		return
	end

	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		Unbind()
		return
	end

	local Nearest = FindNearest(Root.Position)
	Target = Nearest

	if not Nearest then
		Unbind()
		return
	end

	if IsBound then
		return
	end

	IsBound = true

	-- SINKS the press so a single button cannot both run a machine and do whatever else is listening
	-- for it. Bound only while a machine is in range and no prompt is up, which is what keeps that
	-- sink from swallowing anything else.
	ContextActionService:BindAction(ACTION_NAME, function(_, State)
		if State ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Sink
		end

		-- Re-read at press time, not captured at bind time. The player can walk from one machine to
		-- the next without the bind ever dropping, and pressing should run the one they are stood at.
		local Current = Target
		if Current and Current.Detector and Current.Detector.Parent then
			Current.Activate()
		end

		return Enum.ContextActionResult.Sink
	end, false, Settings().Key or Enum.KeyCode.ButtonA)
end

-- The "press this" hint, built beside a panel's action button.
--
-- BUILT AT RUNTIME rather than authored into each panel template, for the same reason MenuController
-- builds the menu close glyph: there are eight machine panels plus the hive, they are cloned per
-- tile, and a new machine added later would silently ship without one. This way every panel that
-- calls it gets the hint, and there is nothing to keep in sync.
--
-- THE KEY COMES FROM CONFIG, so the glyph can never disagree with what is actually bound. Changing
-- GamepadActivate.Key changes the art with it.
--
-- Returns a HOLDER frame the caller owns. Ownership and platform then hold separate Visible flags:
-- the caller hides the holder on another player's machine, KeybindIconManager hides the image inside
-- it off-console, and neither overwrites the other. The same split the placement prompt uses.
function ConsoleActivateController.AttachGlyph(Parent)
	if typeof(Parent) ~= "Instance" or not Parent:IsA("GuiObject") then
		return nil
	end

	local Existing = Parent:FindFirstChild("KeybindHolder")
	if Existing then
		return Existing
	end

	local Holder = Instance.new("Frame")
	Holder.Name = "KeybindHolder"
	Holder.BackgroundTransparency = 1
	Holder.BorderSizePixel = 0
	Holder.AnchorPoint = Vector2.new(0.5, 0.5)
	-- Just outside the button's right edge, so it reads as a label ON the button without covering the
	-- word inside it.
	Holder.Position = UDim2.fromScale(1.12, 0.5)
	Holder.Size = UDim2.fromScale(1, 0.95)
	Holder.ZIndex = Parent.ZIndex + 1

	-- Squared off the HEIGHT. A UIAspectRatioConstraint defaults to DominantAxis Width and AspectType
	-- FitWithinMaxSize, so a square resolved against this frame's much greater width then clamped by
	-- its height is how the placement glyph first rendered at a fifth of its intended size.
	local Ratio = Instance.new("UIAspectRatioConstraint")
	Ratio.AspectRatio = 1
	Ratio.AspectType = Enum.AspectType.FitWithinMaxSize
	Ratio.DominantAxis = Enum.DominantAxis.Height
	Ratio.Parent = Holder

	local Image = Instance.new("ImageLabel")
	Image.Name = "Keybind"
	Image.BackgroundTransparency = 1
	Image.BorderSizePixel = 0
	Image.AnchorPoint = Vector2.new(0.5, 0.5)
	Image.Position = UDim2.fromScale(0.5, 0.5)
	Image.Size = UDim2.fromScale(1, 1)
	Image.ScaleType = Enum.ScaleType.Fit
	Image.Visible = false
	Image.ZIndex = Holder.ZIndex + 1
	Image.Parent = Holder

	Holder.Parent = Parent

	KeybindIconManager.BindImageToKeybind(Image, { Settings().Key or Enum.KeyCode.ButtonX }, false)
	return Holder
end

function ConsoleActivateController.Start()
	if IsStarted then
		return
	end
	if Settings().Enabled == false then
		return
	end

	IsStarted = true
	InputService.Start()

	ProximityPromptService.PromptShown:Connect(function(Prompt)
		ShownPrompts[Prompt] = true
	end)
	ProximityPromptService.PromptHidden:Connect(function(Prompt)
		ShownPrompts[Prompt] = nil
	end)

	RunService.Heartbeat:Connect(Step)

	-- The bind belongs to a character that no longer exists after a respawn, and the registered
	-- detectors are re-registered by their own controllers when the plot rebinds.
	LocalPlayer.CharacterAdded:Connect(Unbind)
end

return ConsoleActivateController
