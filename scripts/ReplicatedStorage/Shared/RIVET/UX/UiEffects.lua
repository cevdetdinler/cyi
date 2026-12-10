-- UiEffects.lua
-- Reusable UI effect helpers for framework and game-facing UX modules.
--
-- API:
--   UiEffects.Has(EffectName) -> boolean
--   UiEffects.Run(EffectName, ...) -> boolean
--   UiEffects.Sparkles(TargetGui)
--   UiEffects.QuickShine(TargetGui, ZIndex?)

local UiEffects = {}

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local function GetUiFxFolder()
	return ReplicatedStorage:WaitForChild("Assets"):WaitForChild("RIVET"):WaitForChild("FX"):WaitForChild("UI")
end

local function IsGuiObject(TargetGui)
	return typeof(TargetGui) == "Instance" and TargetGui:IsA("GuiObject")
end

local function Bezier(Alpha, Point0, Point1, Point2)
	local Lerp1 = Point0:Lerp(Point1, Alpha)
	local Lerp2 = Point1:Lerp(Point2, Alpha)
	return Lerp1:Lerp(Lerp2, Alpha)
end

local function BezierTween(GuiObject, TweenInfoObject, Point0, Point1, Point2)
	local AlphaValue = Instance.new("NumberValue")
	AlphaValue.Value = 0

	TweenService:Create(AlphaValue, TweenInfoObject, {
		Value = 1,
	}):Play()

	local Connection
	Connection = RunService.RenderStepped:Connect(function()
		GuiObject.Position = Bezier(AlphaValue.Value, Point0, Point1, Point2)
	end)

	task.delay(TweenInfoObject.Time, function()
		if Connection then
			Connection:Disconnect()
		end
		AlphaValue:Destroy()
		GuiObject.Position = Point2
	end)
end

function UiEffects.Sparkles(TargetGui)
	if not IsGuiObject(TargetGui) then
		return
	end

	local SparkleTemplate = GetUiFxFolder():WaitForChild("Sparkle")

	for _ = 1, 10 do
		local Sparkle = SparkleTemplate:Clone()
		Sparkle.Parent = TargetGui
		Sparkle.Position = UDim2.fromScale(math.random(4, 6) / 10, math.random(2, 8) / 10)
		Sparkle.Rotation = math.random(0, 360)
		Sparkle.Visible = true
		Sparkle.ZIndex = 12

		local TargetPosition
		if Sparkle.Position.X.Scale < 0.5 then
			TargetPosition = Sparkle.Position - UDim2.fromScale(0.2, 0.1)
		else
			TargetPosition = Sparkle.Position + UDim2.fromScale(0.2, -0.1)
		end

		local MidPosition = Sparkle.Position:Lerp(TargetPosition, 0.5) + UDim2.fromScale(0, -0.6)

		BezierTween(
			Sparkle,
			TweenInfo.new(1, Enum.EasingStyle.Quad),
			Sparkle.Position,
			MidPosition,
			TargetPosition
		)

		TweenService:Create(Sparkle, TweenInfo.new(1), {
			ImageTransparency = 1,
		}):Play()

		Debris:AddItem(Sparkle, 1)
	end
end

function UiEffects.QuickShine(TargetGui, ZIndex)
	if not IsGuiObject(TargetGui) then
		return
	end

	local Shine = GetUiFxFolder():WaitForChild("Shine"):Clone()
	Shine.Parent = TargetGui
	Shine.ZIndex = ZIndex or (TargetGui.ZIndex + 1)

	local SourceCorner = TargetGui:FindFirstChild("UICorner")
	local ShineCorner = Shine:FindFirstChild("UICorner")
	if SourceCorner and ShineCorner then
		ShineCorner.CornerRadius = SourceCorner.CornerRadius
	end

	local AbsoluteSize = Shine.Parent.AbsoluteSize
	local Height = math.max(AbsoluteSize.Y, 1)
	local Ratio = AbsoluteSize.X / Height
	local UiGradient = Shine:FindFirstChild("UIGradient")
	if not UiGradient then
		Shine:Destroy()
		return
	end

	TweenService:Create(UiGradient, TweenInfo.new(0.35, Enum.EasingStyle.Linear), {
		Offset = Vector2.new(0, 6 * Ratio),
	}):Play()

	Debris:AddItem(Shine, 0.35)
end

local EffectRunners = {
	Sparkles = UiEffects.Sparkles,
	QuickShine = UiEffects.QuickShine,
}

function UiEffects.Has(EffectName)
	return typeof(EffectName) == "string" and EffectRunners[EffectName] ~= nil
end

function UiEffects.Run(EffectName, ...)
	local EffectRunner = EffectRunners[EffectName]
	if not EffectRunner then
		return false
	end

	EffectRunner(...)
	return true
end

return UiEffects
