-- EarWiggle (v3.9.322, v3.9.323) - code-driven ear motion for the capybara's Pet animation.
-- Timber 2's animations have no ear keys (its pets had no ear joints), so while a Pet track plays this
-- moves the EarL/EarR joints itself: the ears splay out a little, sway gently, and every second or so
-- one of them flicks.
-- Pet tips the head back up to ~45 deg, which swings the back of the head (where the ears are) down
-- toward the body. So the ears lean FORWARD against 70% of the head's tilt, staying mostly upright.
-- Leaning them back (v3.9.322) pushed them into the body.
-- It writes Motor6D.C0, which the Animator never touches (the Animator owns Transform), so the two never
-- fight, and the ears still follow the head wherever the animation moves it.
-- Usage:  local Stop = EarWiggle.Attach(Model, PetTrack)  -- Stop() puts the ears back.
-- It follows the track's own fade (WeightCurrent), so Play(0.2)/Stop(0.2) blend the ears in and out too.
-- Run it where the animation is played. On the server every C0 change replicates, so a real pet system
-- should drive it from the client.

local RunService = game:GetService("RunService")

local EarWiggle = {}

-- The ear joints sit at the ear's middle height, so rotating there would spin the ear in place. Turn it
-- around its base instead (joint space: 0.27 down, 0.15 back to the ear's centre line).
local PIVOT = Vector3.new(0, -0.27, 0.15)
local COUNTER_TILT = 0.7 -- share of the head's back-tilt the ears lean forward against
local SPLAY = math.rad(10) -- and out to the sides
local SWAY = math.rad(4) -- slow sway on top
local FLICK = math.rad(24) -- a twitch forward and back
local FLICK_TIME = 0.22
local FLICK_GAP_MIN, FLICK_GAP_MAX = 0.7, 1.6

-- C0 from before any wiggle, shared so that two Attach calls on the same ears never bake an offset in.
local BaseC0 = setmetatable({}, { __mode = "k" })

function EarWiggle.Attach(Model, Track)
	local Ears = {}
	for _, Motor in ipairs(Model:GetDescendants()) do
		if Motor:IsA("Motor6D") and Motor.Part1 and (Motor.Part1.Name == "EarL" or Motor.Part1.Name == "EarR") then
			BaseC0[Motor] = BaseC0[Motor] or Motor.C0
			-- EarL sits on the -X side, where a positive turn about Z tips it outward.
			table.insert(Ears, { Motor = Motor, Side = Motor.Part1.Name == "EarL" and 1 or -1 })
		end
	end
	if #Ears == 0 or not Track then
		return function() end
	end
	-- The head joint, read for how far the animation has tipped the head back.
	local HeadMotor
	for _, Motor in ipairs(Model:GetDescendants()) do
		if Motor:IsA("Motor6D") and Motor.Part1 == Ears[1].Motor.Part0 then
			HeadMotor = Motor
		end
	end

	local Rng = Random.new()
	local Resting = true
	local Connection, DestroyingConnection

	local function Rest()
		for _, Ear in ipairs(Ears) do
			Ear.Motor.C0 = BaseC0[Ear.Motor]
			Ear.NextFlick = nil -- start a fresh flick timer next time the track plays
		end
		Resting = true
	end

	local function Stop()
		if Connection then
			Connection:Disconnect()
			Connection = nil
			DestroyingConnection:Disconnect()
			Rest()
		end
	end

	Connection = RunService.Heartbeat:Connect(function()
		if not Model.Parent then
			Stop()
			return
		end
		local Ok, Weight = pcall(function()
			return Track.WeightCurrent
		end)
		if not Ok then -- the track was destroyed
			Stop()
			return
		end
		if Weight <= 0.001 then
			if not Resting then
				Rest()
			end
			return
		end
		Resting = false

		local Now = os.clock()
		-- Positive = top of the head tipped back. Already blended by the track weights, so not scaled again.
		local HeadTilt = HeadMotor and (HeadMotor.Transform:ToEulerAnglesXYZ()) or 0
		for _, Ear in ipairs(Ears) do
			if not Ear.NextFlick then
				-- Staggered so both ears never twitch together on the first beat.
				Ear.NextFlick = Now + Rng:NextNumber(0.3, 1.2)
				Ear.FlickAt = -math.huge
			elseif Now >= Ear.NextFlick then
				Ear.FlickAt = Now
				Ear.NextFlick = Now + Rng:NextNumber(FLICK_GAP_MIN, FLICK_GAP_MAX)
			end
			local Flick = 0
			local U = (Now - Ear.FlickAt) / FLICK_TIME
			if U < 1 then
				Flick = -math.sin(U * math.pi * 2) * (1 - U) * FLICK -- forward first, then settles back
			end
			local Pitch = -COUNTER_TILT * HeadTilt + (math.sin(Now * math.pi + Ear.Side) * SWAY + Flick) * Weight
			local Roll = SPLAY * Ear.Side * Weight
			Ear.Motor.C0 = BaseC0[Ear.Motor]
				* CFrame.new(PIVOT)
				* CFrame.Angles(Pitch, 0, Roll)
				* CFrame.new(-PIVOT)
		end
	end)
	DestroyingConnection = Model.Destroying:Connect(Stop)

	return Stop
end

return EarWiggle
