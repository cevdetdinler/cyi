-- ToastsService.lua
-- Long-lived client/server toast system for text popups, toast queueing, duplicate stacking,
-- remote-triggered notifications, and small toast effects.
--
-- API:
--   ToastsService.Start()
--   ToastsService.SpawnToast(Message, Duration?, Color?, Player?, EffectName?, Extra?)
--   ToastsService.SpawnNotification(Message, Duration?, Color?, Player?, EffectName?, Extra?)
--   ToastsService.RemoteEffect(EffectName, ...)

local ToastsService = {}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local UiEffects = require(script.Parent:WaitForChild("UiEffects"))

local IsClient = RunService:IsClient()
local Communication = ReplicatedStorage:WaitForChild("Communication")

local LocalPlayer = IsClient and Players.LocalPlayer or nil
local PlayerGui = LocalPlayer and LocalPlayer:WaitForChild("PlayerGui") or nil

local MaxVisibleToasts = 4
local MaxQueuedToasts = 50
local QueueDurationClampMax = 30
local ToastLifetime = 10
local SpawnDurationScale = 0.66
local EffectStartDelay = 0.12

local ToastQueue = {}
local ActiveToasts = {}
local IsStarted = false
local RenderConnection = nil

local function GetToastsCommunicationFolder()
	return Communication:WaitForChild("RIVET"):WaitForChild("Toasts")
end

local function GetSfxFolder()
	return SoundService:FindFirstChild("SFX")
		or SoundService:FindFirstChild("Sfx")
		or SoundService:FindFirstChild("sfx")
end

-- THE TOASTS HAVE THEIR OWN SCREENGUI (RIVET v1.13.46). RivetToasts (DisplayOrder 1) sits above every
-- DisplayOrder-0 screen, so a toast is never drawn UNDER a game's menus - a refusal toast raised from
-- inside a menu ("Not Enough Logs") used to be hidden by that very menu. It holds the same Toasts folder
-- that used to live in RivetUI, with RivetUI's own inset/safe-area settings.
--
-- RivetUI.Toasts is still accepted, so a place that has not moved the folder keeps working unchanged.
local TOAST_SCREEN_NAMES = { "RivetToasts", "RivetUI" }

local function GetNotificationHolder()
	if not PlayerGui then
		return nil
	end

	for _, ScreenName in ipairs(TOAST_SCREEN_NAMES) do
		local Screen = PlayerGui:FindFirstChild(ScreenName)
		local Toasts = Screen and Screen:FindFirstChild("Toasts")
		local Holder = Toasts and Toasts:FindFirstChild("NotificationHolder")
		if Holder then
			return Holder
		end
	end

	return nil
end

local function GetNotificationTemplate()
	local NotificationHolder = GetNotificationHolder()
	if not NotificationHolder then
		return nil, nil
	end

	local Template = NotificationHolder:FindFirstChild("Template")
	if not Template then
		return nil, nil
	end

	return NotificationHolder, Template
end

local function CountVisibleToasts(NotificationHolder)
	local Count = 0
	for _, Child in ipairs(NotificationHolder:GetChildren()) do
		if Child.Name == "Template" then
			continue
		end
		if not Child:IsA("GuiObject") then
			continue
		end
		Count += 1
	end
	return Count
end

local function RunEffect(EffectName, ...)
	UiEffects.Run(EffectName, ...)
end

local function FadeToastOut(ToastGui)
	local TextLabel = ToastGui:FindFirstChild("TextLabel")
	if TextLabel then
		TweenService:Create(TextLabel, TweenInfo.new(0.5, Enum.EasingStyle.Quad), {
			TextTransparency = 1,
		}):Play()

		local UiStroke = TextLabel:FindFirstChild("UIStroke")
		if UiStroke then
			TweenService:Create(UiStroke, TweenInfo.new(0.5, Enum.EasingStyle.Quad), {
				Transparency = 1,
			}):Play()
		end
	end

	local Icon = ToastGui:FindFirstChild("Icon")
	if Icon then
		TweenService:Create(Icon, TweenInfo.new(0.5, Enum.EasingStyle.Quad), {
			ImageTransparency = 1,
		}):Play()
	end

	local Sunburst = ToastGui:FindFirstChild("Sunburst")
	if Sunburst then
		TweenService:Create(Sunburst, TweenInfo.new(0.5, Enum.EasingStyle.Quad), {
			ImageTransparency = 1,
		}):Play()
	end

	task.delay(0.5, function()
		if ToastGui.Parent then
			ToastGui:Destroy()
		end
	end)
end

local function SpawnClientToast(Message, Duration, Color, _Player, EffectName, _Extra)
	Duration *= SpawnDurationScale

	local NotificationHolder, Template = GetNotificationTemplate()
	if not NotificationHolder or not Template then
		return
	end

	local ToastGui = Template:Clone()
	ToastGui.Parent = NotificationHolder
	ToastGui.Visible = true

	local TextLabel = ToastGui:FindFirstChild("TextLabel")
	if not TextLabel then
		ToastGui:Destroy()
		return
	end

	TextLabel.Text = Message
	TextLabel.TextColor3 = Color
	TextLabel.Rotation = math.random(1, 2) == 1 and -12 or 12

	local UiScale = ToastGui:FindFirstChild("UIScale")
	if UiScale then
		TweenService:Create(UiScale, TweenInfo.new(0.15, Enum.EasingStyle.Quad), {
			Scale = 1,
		}):Play()
	end

	TweenService:Create(TextLabel, TweenInfo.new(0.5, Enum.EasingStyle.Elastic), {
		Rotation = 0,
	}):Play()

	Debris:AddItem(ToastGui, ToastLifetime)

	ActiveToasts[ToastGui] = {
		Message = Message,
		StartTime = tick(),
		Duration = Duration,
		Count = 0,
	}

	if EffectName then
		task.delay(EffectStartDelay, function()
			if not ToastGui.Parent then
				return
			end
			RunEffect(EffectName, ToastGui)
		end)
	end
end

local function TryPlayNotificationSound()
	local SfxFolder = GetSfxFolder()
	-- Recursive so the Notification sound resolves wherever it lives under SFX (e.g. SFX.RIVET.UI).
	local NotificationTemplate = SfxFolder and SfxFolder:FindFirstChild("Notification", true)
	if not NotificationTemplate or not NotificationTemplate:IsA("Sound") then
		return
	end

	local NotificationSound = NotificationTemplate:Clone()
	NotificationSound.Parent = SoundService
	NotificationSound:Play()
	Debris:AddItem(NotificationSound, 1.5)
end

local function ProcessActiveToasts()
	for ToastGui, ToastData in pairs(ActiveToasts) do
		local EffectiveDuration = ToastData.Duration / math.clamp(#ToastQueue, 1, QueueDurationClampMax)
		if tick() - ToastData.StartTime < EffectiveDuration then
			continue
		end

		ActiveToasts[ToastGui] = nil
		FadeToastOut(ToastGui)
	end
end

local function ProcessQueue()
	if #ToastQueue == 0 then
		return
	end

	local NotificationHolder = GetNotificationHolder()
	if not NotificationHolder then
		return
	end

	if CountVisibleToasts(NotificationHolder) >= MaxVisibleToasts then
		return
	end

	local NextToast = ToastQueue[1]
	table.remove(ToastQueue, 1)
	SpawnClientToast(table.unpack(NextToast))
end

local function ConnectClientSignals()
	if RenderConnection then
		return
	end

	RenderConnection = RunService.RenderStepped:Connect(function()
		ProcessActiveToasts()
		ProcessQueue()
	end)

	local ToastsCommunicationFolder = GetToastsCommunicationFolder()
	local SpawnNotificationRemote = ToastsCommunicationFolder:WaitForChild("SpawnNotification")
	local LocalNotification = ToastsCommunicationFolder:FindFirstChild("LocalNotification")

	SpawnNotificationRemote.OnClientEvent:Connect(function(Message, Duration, Color, EffectName, Extra)
		ToastsService:SpawnNotification(Message, Duration, Color, Players.LocalPlayer, EffectName, Extra)
	end)

	if LocalNotification then
		LocalNotification.Event:Connect(function(Message, Duration, Color, EffectName, Extra)
			ToastsService:SpawnNotification(Message, Duration, Color, Players.LocalPlayer, EffectName, Extra)
		end)
	end
end

function ToastsService.Start()
	if IsStarted then
		return
	end

	IsStarted = true

	if not IsClient then
		return
	end

	ConnectClientSignals()
end

function ToastsService.RemoteEffect(EffectName, ...)
	RunEffect(EffectName, ...)
end

function ToastsService:SpawnToast(Message, Duration, Color, Player, EffectName, Extra)
	ToastsService.Start()

	local ToastDuration = Duration or 3
	local ToastColor = Color or Color3.fromRGB(255, 255, 255)

	if not IsClient then
		if not Player then
			return
		end

		local SpawnNotificationRemote = GetToastsCommunicationFolder():WaitForChild("SpawnNotification")
		SpawnNotificationRemote:FireClient(Player, Message, ToastDuration, ToastColor, EffectName, Extra)
		return
	end

	TryPlayNotificationSound()

	if #ToastQueue >= MaxQueuedToasts then
		warn("Notification queue exhausted")
		ToastQueue = {}
		return
	end

	local FoundPreExisting = false
	if not Extra then
		for ToastGui, ToastData in pairs(ActiveToasts) do
			local TextLabel = ToastGui:FindFirstChild("TextLabel")
			if not TextLabel then
				continue
			end
			if ToastData.Message ~= Message then
				continue
			end
			if TextLabel.TextColor3 ~= ToastColor then
				continue
			end

			ToastData.Count += 1
			TextLabel.Text = Message .. " (x" .. ToastData.Count .. ")"

			local UiScale = ToastGui:FindFirstChild("UIScale")
			if UiScale then
				UiScale.Scale = 0.8
				TweenService:Create(UiScale, TweenInfo.new(0.15, Enum.EasingStyle.Quad), {
					Scale = 1,
				}):Play()
			end

			ToastData.StartTime = tick()
			FoundPreExisting = true
		end
	end

	if FoundPreExisting then
		return
	end

	table.insert(ToastQueue, {
		Message,
		ToastDuration,
		ToastColor,
		Player,
		EffectName,
		Extra,
	})
end

function ToastsService:SpawnNotification(Message, Duration, Color, Player, EffectName, Extra)
	self:SpawnToast(Message, Duration, Color, Player, EffectName, Extra)
end

if IsClient then
	ToastsService.Start()
end

return ToastsService
