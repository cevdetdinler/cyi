-- DepositFlyEffect.luau
-- Material icons flying OUT of the player and INTO a point in the world.
--
-- The mirror of MaterialPopEffect, which flies icons from a node into the player. This is the same
-- idea reversed, for feeding a plot's deposit pad, and it is a separate module rather than a flag on
-- that one because the two differ in more than direction: this one has no arc-out phase, no amount
-- label, and lands on a fixed target instead of a moving character.
--
-- API:
--   DepositFlyEffect.Play(Destination: Vector3, Image: string, Count: number)

local Players = game:GetService("Players")
local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local DepositFlyEffect = {}

local LocalPlayer = Players.LocalPlayer

local ICON_SIZE = 1
local FLY_SECONDS = 0.18 -- quicker; the icon should snap into the pad rather than drift
local STAGGER_SECONDS = 0.035
local MAX_ICONS = 6
local SPREAD = 2

-- A straight line between two points reads as a slide. These give the flight some shape:
local ARC_STUDS = 3.5 -- how far the path bows out sideways and up, peaking mid-flight
local SPIN_DEGREES = 220 -- total rotation across the flight
local LAUNCH_SCALE = 1.35 -- pops to this size on leaving the player...
local LAND_SCALE = 0.45 -- ...then shrinks into the pad, so it reads as being absorbed

local function GetRootPart()
	local Character = LocalPlayer.Character
	return Character and Character:FindFirstChild("HumanoidRootPart")
end

local function PlayPop(SoundName, Anchor)
	if not SoundName or SoundName == "" or not Anchor then
		return
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(SoundName, true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Sound = Template:Clone()
	Sound.Parent = Anchor
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
	Sound:Play()
end

local function FlyOne(Destination, Image, Delay, SoundName)
	task.delay(Delay, function()
		local Root = GetRootPart()
		if not Root then
			return
		end

		local Part = Instance.new("Part")
		Part.Name = "_DepositIcon"
		Part.Size = Vector3.new(0.2, 0.2, 0.2)
		Part.Transparency = 1
		Part.Anchored = true
		Part.CanCollide = false
		Part.CanQuery = false
		Part.CanTouch = false
		Part.CastShadow = false
		Part.Locked = true

		-- Leaves from around the player's chest with a little scatter, so several at once read as a
		-- handful rather than one icon repeated.
		local Angle = math.random() * math.pi * 2
		local Start = Root.Position
			+ Vector3.new(math.cos(Angle) * SPREAD * math.random(), 1, math.sin(Angle) * SPREAD * math.random())

		Part.CFrame = CFrame.new(Start)

		local Billboard = Instance.new("BillboardGui")
		Billboard.Size = UDim2.fromScale(ICON_SIZE * LAUNCH_SCALE, ICON_SIZE * LAUNCH_SCALE)
		Billboard.AlwaysOnTop = true
		Billboard.LightInfluence = 0
		Billboard.Parent = Part

		local Icon = Instance.new("ImageLabel")
		Icon.BackgroundTransparency = 1
		Icon.Size = UDim2.fromScale(1, 1)
		Icon.ScaleType = Enum.ScaleType.Fit
		Icon.Image = Image
		Icon.Parent = Billboard

		Part.Parent = workspace

		-- A bow perpendicular to the flight, biased upward, so each icon takes its own curved path
		-- instead of every one tracking the same straight line.
		local Flat = (Destination - Start)
		local Sideways = Vector3.new(-Flat.Z, 0, Flat.X)
		if Sideways.Magnitude > 0.001 then
			Sideways = Sideways.Unit
		else
			Sideways = Vector3.new(1, 0, 0)
		end

		local Lean = (math.random() - 0.5) * 2
		local ArcDirection = (Sideways * Lean + Vector3.new(0, 1.4, 0)).Unit
		local Spin = (math.random() < 0.5 and -1 or 1) * SPIN_DEGREES

		local Elapsed = 0
		while Elapsed < FLY_SECONDS and Part.Parent do
			local Step = RunService.Heartbeat:Wait()
			Elapsed += Step
			local Alpha = math.clamp(Elapsed / FLY_SECONDS, 0, 1)

			-- Eased IN, so it hangs for a moment then accelerates into the pad: it reads as being
			-- pulled in rather than thrown.
			local Eased = Alpha * Alpha

			-- sin peaks at the halfway point and returns to zero, so the bow closes exactly on target
			local Arc = ArcDirection * (math.sin(Alpha * math.pi) * ARC_STUDS)
			Part.CFrame = CFrame.new(Start:Lerp(Destination, Eased) + Arc)

			-- Pops big on the way out and shrinks on the way in, which sells the pad swallowing it.
			local Scale = LAUNCH_SCALE + (LAND_SCALE - LAUNCH_SCALE) * Eased
			Billboard.Size = UDim2.fromScale(ICON_SIZE * Scale, ICON_SIZE * Scale)
			Icon.Rotation = Spin * Alpha
		end

		PlayPop(SoundName, Part)
		Debris:AddItem(Part, 0.4)
		Icon.Visible = false
	end)
end

-- How long a batch of icons will be in the air: the last one leaves after its stagger and then flies
-- for the full duration. Exposed so the pad's own effect can be held open for exactly that long
-- instead of guessing a number that drifts whenever these constants change.
function DepositFlyEffect.GetDuration(Count)
	local Total = math.clamp(math.floor(tonumber(Count) or 1), 1, MAX_ICONS)
	return ((Total - 1) * STAGGER_SECONDS) + FLY_SECONDS
end

function DepositFlyEffect.Play(Destination, Image, Count, SoundName)
	if typeof(Destination) ~= "Vector3" or typeof(Image) ~= "string" or Image == "" then
		return
	end

	-- Capped: a deposit tick can move several units, and one icon per unit would bury the screen.
	local Total = math.clamp(math.floor(tonumber(Count) or 1), 1, MAX_ICONS)

	for Index = 1, Total do
		FlyOne(Destination, Image, (Index - 1) * STAGGER_SECONDS, SoundName)
	end
end

return DepositFlyEffect
