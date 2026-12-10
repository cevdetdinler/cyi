-- PlaceableRocketController.luau
--
-- Draws the rockets a placeable fires. The barrel is the drill's twin: the SERVER does the damage on a
-- pulse exactly as the drill does, and this is only the shell you see crossing the gap.
--
-- EVERY VISUAL DETAIL COMES FROM PowerConfig.Powers.Rockets - the mesh, the arc, the flight time, the
-- Shoot and Explode clips, the blast. Nothing is re-authored here, so retuning that power retunes the
-- barrel with it and the two can never drift into looking like different weapons.
--
-- API:
--   PlaceableRocketController.Start()

local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PowerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PowerConfig"))

local PlaceableRocketController = {}

local IsStarted = false

-- The blast at the far end, built from the power's own explosion asset.
local function PlayExplosion(Entry, Position, SoundTemplate)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Entry.ExplosionFolder or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(Entry.ExplosionName or "SmallExplosion")
	if not Template then
		return
	end

	local Burst = Template:Clone()
	for _, Descendant in ipairs(Burst:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.Anchored = true
			Descendant.CanCollide = false
			Descendant.CanQuery = false
			Descendant.CanTouch = false
		end
	end

	if Burst:IsA("Model") then
		Burst:PivotTo(CFrame.new(Position))
	elseif Burst:IsA("BasePart") then
		Burst.CFrame = CFrame.new(Position)
	end

	local Longest = 0
	for _, Descendant in ipairs(Burst:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Descendant.Enabled = true
			Longest = math.max(Longest, Descendant.Lifetime.Max)
		end
	end

	Burst.Parent = workspace

	if SoundTemplate then
		local Sound = SoundTemplate:Clone()
		Sound.Parent = Burst
		-- Bounded like every other world sound. A barrel on someone else's island must not be heard at
		-- full volume from across the map.
		Sound.RollOffMode = Enum.RollOffMode.InverseTapered
		Sound.RollOffMinDistance = tonumber(Entry.SoundMinDistance) or 10
		Sound.RollOffMaxDistance = tonumber(Entry.SoundMaxDistance) or 80
		Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
		Sound:Play()
	end

	-- Emission stops before removal so the tail finishes rather than blinking out.
	task.delay(tonumber(Entry.ExplosionSeconds) or 0.3, function()
		for _, Descendant in ipairs(Burst:GetDescendants()) do
			if Descendant:IsA("ParticleEmitter") then
				Descendant.Enabled = false
			end
		end
		Debris:AddItem(Burst, Longest + 0.3)
	end)
end

-- One rocket, from the barrel to the node.
local function FireRocket(PowerName, Origin, Target, LaunchHeight)
	local Entry = PowerConfig.Powers[PowerName]
	if not Entry or typeof(Origin) ~= "Vector3" or typeof(Target) ~= "Vector3" then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Entry.AssetFolder or "ItemSpawns")
	local Template = Folder and Folder:FindFirstChild(Entry.AssetName or "Rocket")
	if not Template then
		return
	end

	local Rocket = Template:Clone()
	for _, Descendant in ipairs(Rocket:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.Anchored = true
			Descendant.CanCollide = false
			Descendant.CanQuery = false
			Descendant.CanTouch = false
		end
	end

	-- The Explode clip travels WITH the rocket and is handed to the burst on impact, so it cannot go
	-- missing if the asset is re-authored.
	local ExplodeTemplate = Rocket:FindFirstChild("Explode", true)
	if ExplodeTemplate then
		ExplodeTemplate = ExplodeTemplate:Clone()
	end

	local Start = Origin + Vector3.new(0, tonumber(LaunchHeight) or 3, 0)
	-- Launched already pointing along its arc, so it does not snap orientation on the first frame.
	local FirstAhead = Start:Lerp(Target, 0.05)
	Rocket:PivotTo(CFrame.lookAt(Start, FirstAhead + Vector3.new(0, 2, 0)) * CFrame.Angles(math.rad(-90), 0, 0))
	Rocket.Parent = workspace

	local Shoot = Rocket:FindFirstChild("Shoot", true)
	if Shoot and Shoot:IsA("Sound") then
		Shoot:Play()
	end

	local Flight = tonumber(Entry.FlightSeconds) or 0.9
	local Distance = (Target - Start).Magnitude
	-- Arc scales with distance, so a long shot lobs higher rather than every rocket humping the same
	-- fixed amount regardless of range.
	local Peak = Distance * (tonumber(Entry.ArcHeightRatio) or 0.35)

	task.spawn(function()
		local Elapsed = 0

		while Elapsed < Flight and Rocket.Parent do
			Elapsed += RunService.Heartbeat:Wait()

			local Alpha = math.min(1, Elapsed / Flight)
			local Flat = Start:Lerp(Target, Alpha)
			-- sin gives 0 at both ends and 1 at the middle, which is the arc.
			local Position = Flat + Vector3.new(0, math.sin(Alpha * math.pi) * Peak, 0)

			local AheadAlpha = math.min(1, Alpha + 0.05)
			local Ahead = Start:Lerp(Target, AheadAlpha)
				+ Vector3.new(0, math.sin(AheadAlpha * math.pi) * Peak, 0)

			if (Ahead - Position).Magnitude > 0.01 then
				-- Tipped 90 degrees so the model's own axis lines up with the flight: the mesh's nose
				-- points up in model space, and lookAt aims Z.
				Rocket:PivotTo(CFrame.lookAt(Position, Ahead) * CFrame.Angles(math.rad(-90), 0, 0))
			else
				Rocket:PivotTo(CFrame.new(Position))
			end
		end

		if Rocket.Parent then
			PlayExplosion(Entry, Target, ExplodeTemplate)
			Rocket:Destroy()
		end
	end)
end

function PlaceableRocketController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication", 20)
	local GameFolder = Communication and Communication:WaitForChild("GAME", 20)
	local Placeables = GameFolder and GameFolder:WaitForChild("Placeables", 20)
	local Remote = Placeables and Placeables:WaitForChild("RocketPulse", 20)
	if not Remote then
		warn("[PlaceableRocketController] no RocketPulse remote")
		return
	end

	-- Fired to EVERY client, like the drill's ground cracks: a visitor should see the barrel working
	-- rather than watching rocks vanish silently.
	Remote.OnClientEvent:Connect(function(PowerName, Origin, Target, LaunchHeight)
		FireRocket(PowerName, Origin, Target, LaunchHeight)
	end)
end

return PlaceableRocketController
