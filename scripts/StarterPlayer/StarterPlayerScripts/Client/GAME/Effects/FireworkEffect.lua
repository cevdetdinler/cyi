-- FireworkEffect.luau
-- One firework, launched from a point in the world.
--
-- Lifted out of PlotExpansionController so the merchant can use it too. The asset is built to RISE and
-- then burst - it carries a Trail across its A1/A2 attachments and its own Fly and Explode sounds - so
-- it is flown up and detonated at the apex rather than popped where it stands.
--
-- Every timing is passed IN rather than read from one system's config, so plot expansion and the
-- merchant can each tune their own without one inheriting the other's numbers.
--
-- API:
--   FireworkEffect.Play(Origin: Vector3, Options: {
--       AssetFolder, AssetName, StartHeight, LaunchStuds, LaunchSeconds, BurstSeconds, FlySeconds,
--       Count, SpreadStuds, StaggerSeconds, HeightVariance
--   })

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
-- Shared, not client RIVET. Matches how ItemSpawnController and PowerController resolve it.
-- Burst effects have to ask for themselves - Emit fires even when Enabled is false - and they ask
-- HERE rather than PlayerSettings, because POTATO MODE forces Particles off without writing it.
local SettingsApplyController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))

local FireworkEffect = {}

-- One rocket. FireworkEffect.Play below fires however many are asked for.
local function LaunchOne(Origin, Options)
	Options = Options or {}

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Options.AssetFolder or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(Options.AssetName or "Firework")
	if not Template or not Template:IsA("BasePart") then
		return
	end

	local Rocket = Template:Clone()
	Rocket.Name = "_Firework"
	Rocket.Anchored = true
	Rocket.CanCollide = false
	Rocket.CanQuery = false
	Rocket.CanTouch = false
	Rocket.CastShadow = false
	Rocket.Locked = true
	Rocket.Transparency = 1

	local Emitters = {}
	local LongestLifetime = 0
	for _, Descendant in ipairs(Rocket:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Emitters[#Emitters + 1] = Descendant
			-- Off during the climb; the Trail draws the streak. Turning these on now would burst it at
			-- ground level.
			Descendant.Enabled = false
			LongestLifetime = math.max(LongestLifetime, Descendant.Lifetime.Max)
		end
	end

	local Start = Origin + Vector3.new(0, tonumber(Options.StartHeight) or 1, 0)
	local Apex = Start + Vector3.new(0, tonumber(Options.LaunchStuds) or 9, 0)
	Rocket.CFrame = CFrame.new(Start)
	Rocket.Parent = workspace

	local Fly = Rocket:FindFirstChild("Fly")
	if Fly and Fly:IsA("Sound") then
		Fly:Play()

		-- Cut short rather than left to run its full length; the clip is far longer than the climb and
		-- would still be whistling after the burst.
		local FlySeconds = tonumber(Options.FlySeconds) or 0.5
		task.delay(FlySeconds, function()
			if Fly.Parent then
				Fly:Stop()
			end
		end)
	end

	local LaunchSeconds = tonumber(Options.LaunchSeconds) or 0.45
	local BurstSeconds = tonumber(Options.BurstSeconds) or 0.25

	task.spawn(function()
		local Elapsed = 0
		while Elapsed < LaunchSeconds and Rocket.Parent do
			local Delta = RunService.Heartbeat:Wait()
			Elapsed += Delta
			local Alpha = math.clamp(Elapsed / LaunchSeconds, 0, 1)
			-- Eased out, so it decelerates into the apex rather than stopping dead.
			Rocket.CFrame = CFrame.new(Start:Lerp(Apex, 1 - (1 - Alpha) ^ 2))
		end

		if not Rocket.Parent then
			return
		end

		local Explode = Rocket:FindFirstChild("Explode")
		if Explode and Explode:IsA("Sound") then
			Explode:Play()
		end

		local Trail = Rocket:FindFirstChildOfClass("Trail")
		if Trail then
			-- Cut the streak at the apex, or it keeps drawing to a rocket that is no longer moving.
			Trail.Enabled = false
		end

		for _, Emitter in ipairs(Emitters) do
			if Emitter.Parent then
				Emitter.Enabled = true
			end
		end

		task.delay(BurstSeconds, function()
			for _, Emitter in ipairs(Emitters) do
				if Emitter.Parent then
					Emitter.Enabled = false
				end
			end
		end)
	end)

	-- Outlives the whole sequence plus the longest particle, so nothing is cut mid-flight.
	Debris:AddItem(Rocket, LaunchSeconds + BurstSeconds + LongestLifetime + 0.5)
end

-- Fires Count rockets around Origin.
--
-- Several launched from the same point at the same instant read as ONE firework drawn thicker, so
-- the extras are scattered horizontally, staggered in time, and given slightly different climb
-- heights and durations. That variation is what makes it look like a handful going off rather than
-- the same rocket copied.
function FireworkEffect.Play(Origin, Options)
	if typeof(Origin) ~= "Vector3" then
		return
	end

	-- The Particles setting (GAME v3.9.17). A firework is decoration on top of an event the player is
	-- already being told about by a banner and a sound, so a player who has turned particles off loses
	-- nothing they need. Checked here rather than in LaunchOne so a Count of eight costs one lookup.
	--
	-- Compared against false, not falsy: nil means the profile has not replicated yet, and that should
	-- behave as it did before this setting existed.
	if SettingsApplyController.GetSetting("Particles") == false then
		return
	end

	Options = Options or {}

	local Count = math.max(1, math.floor(tonumber(Options.Count) or 1))
	local Spread = tonumber(Options.SpreadStuds) or 0
	local Stagger = tonumber(Options.StaggerSeconds) or 0.1
	local Variance = tonumber(Options.HeightVariance) or 0.25

	for Index = 1, Count do
		-- The first goes exactly where it was asked to, so the main burst still lands dead centre and
		-- a single-rocket call behaves exactly as before. Only the extras scatter.
		local Point = Origin
		if Index > 1 and Spread > 0 then
			local Angle = math.random() * math.pi * 2
			local Distance = Spread * (0.4 + math.random() * 0.6)
			Point = Origin + Vector3.new(math.cos(Angle) * Distance, 0, math.sin(Angle) * Distance)
		end

		local Copy = {}
		for Key, Value in pairs(Options) do
			Copy[Key] = Value
		end

		if Index > 1 then
			-- Different height and climb time, so the extras do not all burst in unison.
			local Scale = 1 + ((math.random() - 0.5) * 2 * Variance)
			Copy.LaunchStuds = (tonumber(Options.LaunchStuds) or 9) * Scale
			Copy.LaunchSeconds = (tonumber(Options.LaunchSeconds) or 0.45) * Scale
		end

		if Index == 1 then
			LaunchOne(Point, Copy)
		else
			task.delay(Stagger * (Index - 1), LaunchOne, Point, Copy)
		end
	end
end

return FireworkEffect
