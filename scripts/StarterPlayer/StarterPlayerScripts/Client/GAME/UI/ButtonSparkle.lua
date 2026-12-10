-- ButtonSparkle.luau
-- The small star burst that comes off a bottom-bar button when it is pressed.
--
-- Lifted out of InventoryController so the achievements and upgrades buttons can use the SAME effect
-- rather than each growing its own near-copy that drifts.
--
-- Deliberately NOT MenuController.ShinyStars: that is a continuous loop that emits on an interval, so
-- every click would start another one that never stops.
--
-- API:
--   ButtonSparkle.Burst(Target, Count?, Scale?)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local ButtonSparkle = {}

function ButtonSparkle.Burst(Target, Count, Scale)
	if typeof(Target) ~= "Instance" or not Target:IsA("GuiObject") then
		return
	end

	-- The same folder UiEffects reads, so the star matches the rest of the game's sparkles.
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Rivet = Assets and Assets:FindFirstChild("RIVET")
	local Fx = Rivet and Rivet:FindFirstChild("FX")
	local Template = Fx and Fx:FindFirstChild("UI") and Fx.UI:FindFirstChild("Sparkle")
	if not Template then
		return
	end

	for _ = 1, (Count or 3) do
		local Star = Template:Clone()
		Star.Parent = Target
		Star.Size = UDim2.fromScale(Template.Size.X.Scale * (Scale or 0.5), Template.Size.Y.Scale * (Scale or 0.5))
		Star.Position = UDim2.fromScale(math.random(30, 70) / 100, math.random(35, 65) / 100)
		Star.Rotation = math.random(0, 360)
		Star.Visible = true
		Star.ZIndex = 20

		-- Outward and up, so they scatter from the button rather than all drifting the same way.
		local Drift = UDim2.fromScale((math.random(-25, 25) / 100), -(math.random(35, 60) / 100))

		TweenService:Create(Star, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = Star.Position + Drift,
			ImageTransparency = 1,
			Rotation = Star.Rotation + math.random(-90, 90),
		}):Play()

		Debris:AddItem(Star, 0.7)
	end
end

return ButtonSparkle
