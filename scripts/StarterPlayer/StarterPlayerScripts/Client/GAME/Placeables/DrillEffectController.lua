-- DrillEffectController.luau
-- Plays the ground-crack VFX when a drill pulses.
--
-- Copied from PowerController.DropQuakeBurst, which is the proven way to spawn the Earthquake asset:
-- client-side, raycasted onto the ground, with ScaleTo and a timed cleanup.
--
-- My previous attempt did it SERVER-SIDE, which spawned the raw asset with all its emitters and no
-- raycast - which is why it looked like floating orbs rather than cracks.
--
-- API:
--   DrillEffectController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlaceableConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlaceableConfig"))

local DrillEffectController = {}
local IsStarted = false
local LocalPlayer = Players.LocalPlayer

local function DropCracks(Origin)
	local Entry = PlaceableConfig.Items.Drill
	if not Entry then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Entry.EffectFolder or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(Entry.EffectName or "Earthquake")
	if not Template then
		return
	end

	local Count = math.max(1, math.floor(tonumber(Entry.EffectCount) or 2))
	local Spread = tonumber(Entry.EffectSpreadStuds) or 7
	local Life = tonumber(Entry.EffectLifeSeconds) or 1.6

	for _ = 1, Count do
		local Plane = Template:Clone()

		for _, D in ipairs(Plane:GetDescendants()) do
			if D:IsA("BasePart") then
				D.Anchored = true
				D.CanCollide = false
				D.CanQuery = false
				D.CanTouch = false
			end
		end
		if Plane:IsA("BasePart") then
			Plane.Anchored = true
			Plane.CanCollide = false
			Plane.CanQuery = false
			Plane.CanTouch = false
		end

		local Angle = math.random() * math.pi * 2
		local Distance = Spread * math.random()
		local Position = Origin + Vector3.new(math.cos(Angle) * Distance, 0, math.sin(Angle) * Distance)

		-- Raycasted onto the GROUND, the same way the earthquake power does it.
		-- The DRILL MODEL is excluded too, or the ray lands on its own base plate and the cracks
		-- float on top of the drill rather than on the ground beneath it.
		local Character = LocalPlayer.Character
		local Ignore = { Character, Plane }

		-- Every model named "Drill" in workspace: there could be several placed at once.
		for _, D in ipairs(workspace:GetDescendants()) do
			if D:IsA("Model") and D.Name == "Drill" then
				Ignore[#Ignore + 1] = D
			end
		end

		local Params = RaycastParams.new()
		Params.FilterType = Enum.RaycastFilterType.Exclude
		Params.FilterDescendantsInstances = Ignore
		local Hit = workspace:Raycast(Position + Vector3.new(0, 5, 0), Vector3.new(0, -40, 0), Params)
		local GroundY = Hit and Hit.Position.Y or (Origin.Y)

		Plane:PivotTo(CFrame.new(Position.X, GroundY + 0.1, Position.Z))

		pcall(function()
			Plane:ScaleTo(Plane:GetScale() * (tonumber(Entry.EffectScale) or 0.8))
		end)

		-- ALL emitters on, the same as DropQuakeBurst. The base has the ground cracks, the Top has
		-- the debris burst - both together are the earthquake look.
		local Longest = 0
		for _, D in ipairs(Plane:GetDescendants()) do
			if D:IsA("ParticleEmitter") then
				D.Enabled = true
				Longest = math.max(Longest, D.Lifetime.Max)
			elseif D:IsA("Sound") then
				D:Destroy()
			end
		end

		Plane.Parent = workspace

		task.delay(Life, function()
			for _, D in ipairs(Plane:GetDescendants()) do
				if D:IsA("ParticleEmitter") then
					D.Enabled = false
				end
			end
			Debris:AddItem(Plane, Longest + 0.3)
		end)
	end
end

function DrillEffectController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Placeables = Communication:WaitForChild("GAME"):WaitForChild("Placeables")
		local Pulse = Placeables:WaitForChild("DrillPulse")

		Pulse.OnClientEvent:Connect(DropCracks)
	end)
end

return DrillEffectController
