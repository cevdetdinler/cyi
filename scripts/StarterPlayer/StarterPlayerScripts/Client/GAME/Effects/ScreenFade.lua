-- ScreenFade.luau
-- A full-screen colour wash: tweened up, held, tweened back down, with a callback at the peak.
--
-- NEVER SNAPPED. A hard cut to white is genuinely unpleasant to look at, which is the whole reason
-- the Mega Tree's kill flash is three seconds rather than a frame.
--
-- THE PEAK IS THE POINT. OnPeak fires at maximum opacity, which is where anything that must not be
-- SEEN happening happens: the Mega Tree is hidden there so it is never watched disappearing, and the
-- cutscene tears down its void there so the player never sees the sky 6000 studs up.
--
-- This was MegaTreeController.FlashScreen. It moved out when the cutscene needed the same wash twice
-- more - once to leave the void, once to arrive back - and three copies of one tween is how they end
-- up with three different durations.
--
-- API:
--   ScreenFade.Play(Options) -> number SecondsUntilPeak
--
-- Options:
--   InSeconds    time spent brightening        (default 1)
--   HoldSeconds  time held at full             (default 0.5)
--   OutSeconds   time spent clearing           (default 1.5)
--   Colour       Color3                        (default white)
--   OnPeak       function, called at full      (optional, pcall'd)
--   Name         ScreenGui name                (default "ScreenFade")

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local ScreenFade = {}

local LocalPlayer = Players.LocalPlayer

function ScreenFade.Play(Options)
	Options = type(Options) == "table" and Options or {}

	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not PlayerGui then
		return 0
	end

	local InSeconds = math.max(0.05, tonumber(Options.InSeconds) or 1)
	local HoldSeconds = math.max(0, tonumber(Options.HoldSeconds) or 0.5)
	local OutSeconds = math.max(0.05, tonumber(Options.OutSeconds) or 1.5)

	local Gui = Instance.new("ScreenGui")
	Gui.Name = tostring(Options.Name or "ScreenFade")
	-- Covers the top bar inset too, or the wash leaves a strip of world visible at the top.
	Gui.IgnoreGuiInset = true
	-- Survives a respawn. A fade that is cleaned up by the character dying would tear itself off
	-- mid-wash and show the world underneath.
	Gui.ResetOnSpawn = false
	Gui.DisplayOrder = 1000
	Gui.Parent = PlayerGui

	local Frame = Instance.new("Frame")
	Frame.Size = UDim2.fromScale(1, 1)
	Frame.BackgroundColor3 = typeof(Options.Colour) == "Color3" and Options.Colour or Color3.new(1, 1, 1)
	Frame.BackgroundTransparency = 1
	Frame.BorderSizePixel = 0
	Frame.Parent = Gui

	task.spawn(function()
		TweenService:Create(Frame, TweenInfo.new(InSeconds, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0,
		}):Play()
		task.wait(InSeconds)

		-- pcall'd: a caller throwing in here must still get its screen back.
		if Options.OnPeak then
			pcall(Options.OnPeak)
		end

		task.wait(HoldSeconds)

		TweenService:Create(Frame, TweenInfo.new(OutSeconds, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
			BackgroundTransparency = 1,
		}):Play()
		task.wait(OutSeconds + 0.1)

		Gui:Destroy()
	end)

	return InSeconds + HoldSeconds
end

return ScreenFade
