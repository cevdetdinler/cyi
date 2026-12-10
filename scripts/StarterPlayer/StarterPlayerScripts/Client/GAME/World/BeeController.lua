-- BeeController.luau
-- Flies a bee around every Bee Hive.
--
-- Client-side and cosmetic, the same deal as the windmill: nothing replicates, and the server never
-- simulates a bee. Picks up hives on ANY plot rather than only the local player's, so a visitor sees
-- them too, and rescans as plots appear.
--
-- The rig is Motor6D + AnimationController, NOT a Humanoid, so none of the worker movement code
-- applies - no PathAgent, no Humanoid:MoveTo. The body is flown by assigning its CFrame each frame
-- and the Motor6Ds carry the rest of the model along.
--
-- API:
--   BeeController.Start()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BeeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BeeConfig"))

local BeeController = {}

local IsStarted = false
local Bees = {}
local ScanAccumulator = 0
local LocalFolder = nil
local TemplateWarned = false

local function AxisVector()
	local Axis = tostring(BeeConfig.WingAxis or "X"):upper()
	if Axis == "Y" then
		return Vector3.new(0, 1, 0)
	elseif Axis == "Z" then
		return Vector3.new(0, 0, 1)
	end
	return Vector3.new(1, 0, 0)
end

local function GetTemplate()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(BeeConfig.RigFolder or "Bee")
	local Template = Folder and Folder:FindFirstChild(BeeConfig.RigName or "Bee")

	if not Template and not TemplateWarned then
		TemplateWarned = true
		warn("BeeController: missing rig asset Assets.GAME." .. tostring(BeeConfig.RigFolder) .. "." .. tostring(BeeConfig.RigName))
	end

	return Template
end

local function EnsureFolder()
	if LocalFolder and LocalFolder.Parent then
		return LocalFolder
	end

	local Name = BeeConfig.LocalFolderName or "_LocalBees"
	local Existing = workspace:FindFirstChild(Name)
	if Existing then
		LocalFolder = Existing
		return LocalFolder
	end

	LocalFolder = Instance.new("Folder")
	LocalFolder.Name = Name
	LocalFolder.Parent = workspace
	return LocalFolder
end

-- A waypoint on a ring around the hive: random angle, random radius inside the band, random height.
-- The bee never plans a route to it, it just leans toward it, which is where the curve comes from.
local function PickTarget(HivePosition)
	local RadiusMin = tonumber(BeeConfig.OrbitRadiusMin) or 6
	local RadiusMax = tonumber(BeeConfig.OrbitRadiusMax) or 16
	local HeightMin = tonumber(BeeConfig.HeightMin) or 3
	local HeightMax = tonumber(BeeConfig.HeightMax) or 9

	local Angle = math.random() * math.pi * 2
	local Radius = RadiusMin + math.random() * math.max(0, RadiusMax - RadiusMin)
	local Height = HeightMin + math.random() * math.max(0, HeightMax - HeightMin)

	return HivePosition + Vector3.new(math.cos(Angle) * Radius, Height, math.sin(Angle) * Radius)
end

local function SpawnBee(Hive)
	local Template = GetTemplate()
	if not Template then
		return nil
	end

	local Model = Template:Clone()
	local Root = Model.PrimaryPart or Model:FindFirstChildWhichIsA("BasePart")
	if not Root then
		Model:Destroy()
		return nil
	end
	Model.PrimaryPart = Root
	Model.Name = "Bee"

	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			-- Non-collidable in every sense: it cannot block a player, cannot be raycast against by the
			-- chop/tool code, and cannot fire a Touched handler anywhere.
			Descendant.CanCollide = false
			Descendant.CanQuery = false
			Descendant.CanTouch = false
			Descendant.Massless = true
			-- ONLY the body is anchored. Anchoring the wings too would freeze them in place, since a
			-- Motor6D cannot move a part that physics is holding still.
			Descendant.Anchored = (Descendant == Root)
		end
	end

	local Names = BeeConfig.WingPartNames or {}
	local Motors = {}
	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("Motor6D") and Descendant.Part1 then
			for Index, WingName in ipairs(Names) do
				if Descendant.Part1.Name == WingName then
					Motors[#Motors + 1] = {
						Motor = Descendant,
						-- The rest pose, captured once. Composing onto the LIVE C0 each frame accumulates
						-- float error and the wings walk off the body - the same trap the windmill blades hit.
						BaseC0 = Descendant.C0,
						-- Mirrored, so the pair beats toward each other instead of rowing in parallel.
						Sign = (Index % 2 == 1) and 1 or -1,
					}
				end
			end
		end
	end

	-- An uploaded clip, once one exists, takes over the whole wing job and the Motor6Ds are left alone.
	local Animated = false
	local AnimationId = BeeConfig.AnimationId
	if type(AnimationId) == "string" and AnimationId ~= "" then
		local Controller = Model:FindFirstChildWhichIsA("AnimationController", true)
		local Animator = Controller and Controller:FindFirstChildWhichIsA("Animator")
		if Animator then
			local Animation = Instance.new("Animation")
			Animation.AnimationId = AnimationId
			Animation.Parent = Model
			local Ok, Track = pcall(function()
				return Animator:LoadAnimation(Animation)
			end)
			if Ok and Track then
				-- Forced, since nothing guarantees the clip's own Looped flag survived the import.
				Track.Looped = true
				Track:Play()
				Animated = true
			end
		end
	end

	local HivePosition = Hive:GetPivot().Position
	local Start = PickTarget(HivePosition)
	Root.CFrame = CFrame.new(Start)
	Model.Parent = EnsureFolder()

	return {
		Model = Model,
		Root = Root,
		Hive = Hive,
		Motors = Motors,
		Animated = Animated,
		Position = Start,
		Velocity = Vector3.zero,
		Target = PickTarget(HivePosition),
		Rotation = CFrame.identity,
		-- Staggered, so two hives in view do not bob and flap in lockstep.
		Clock = math.random() * 10,
	}
end

local function Scan()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	if not Plots then
		return
	end

	local HiveName = BeeConfig.HiveModelName or "Beehive"
	local Seen = {}

	for _, Descendant in ipairs(Plots:GetDescendants()) do
		if Descendant:IsA("Model") and Descendant.Name == HiveName then
			Seen[Descendant] = true
			if not Bees[Descendant] then
				Bees[Descendant] = SpawnBee(Descendant)
			end
		end
	end

	-- A hive that went away with its plot takes its bee with it, rather than being held as a dead
	-- reference flying around an empty patch of sky.
	for Hive, Bee in pairs(Bees) do
		if not Seen[Hive] then
			if Bee and Bee.Model then
				Bee.Model:Destroy()
			end
			Bees[Hive] = nil
		end
	end
end

local function StepBee(Bee, DeltaTime)
	if not Bee.Model.Parent or not Bee.Hive.Parent then
		return false
	end

	Bee.Clock += DeltaTime

	-- A hive does not move, so its position is re-read once a second rather than every frame (v3.9.472).
	Bee.HiveAge = (Bee.HiveAge or math.huge) + DeltaTime
	if Bee.HiveAge >= 1 or not Bee.HivePosition then
		Bee.HiveAge = 0
		Bee.HivePosition = Bee.Hive:GetPivot().Position
	end
	local HivePosition = Bee.HivePosition
	local Arrive = tonumber(BeeConfig.ArriveStuds) or 3
	if (Bee.Target - Bee.Position).Magnitude <= Arrive then
		Bee.Target = PickTarget(HivePosition)
	end

	local Delta = Bee.Target - Bee.Position
	local Desired = Vector3.zero
	if Delta.Magnitude > 0.001 then
		Desired = Delta.Unit * (tonumber(BeeConfig.Speed) or 11)
	end

	-- Heading chases the waypoint instead of snapping to it, so the bee arcs and overshoots slightly.
	local Response = math.clamp((tonumber(BeeConfig.TurnResponse) or 2.2) * DeltaTime, 0, 1)
	Bee.Velocity = Bee.Velocity:Lerp(Desired, Response)
	Bee.Position += Bee.Velocity * DeltaTime

	local Bob = math.sin(Bee.Clock * math.pi * 2 * (tonumber(BeeConfig.BobCyclesPerSecond) or 1.6))
		* (tonumber(BeeConfig.BobAmplitude) or 0.5)
	local Shown = Bee.Position + Vector3.new(0, Bob, 0)

	-- Yaw only. Aiming the full 3D velocity through CFrame.lookAt goes singular the moment the bee
	-- climbs straight up, and a NaN CFrame makes the whole model vanish.
	local Flat = Vector3.new(Bee.Velocity.X, 0, Bee.Velocity.Z)
	if Flat.Magnitude > 0.05 then
		local Yaw = CFrame.Angles(0, math.rad(tonumber(BeeConfig.FacingOffsetDegrees) or 0), 0)
		Bee.Rotation = (CFrame.lookAt(Vector3.zero, Flat.Unit) * Yaw).Rotation
	end

	Bee.Root.CFrame = CFrame.new(Shown) * Bee.Rotation

	if not Bee.Animated then
		local Axis = AxisVector()
		local Angle = math.sin(Bee.Clock * math.pi * 2 * (tonumber(BeeConfig.WingFlapsPerSecond) or 12))
			* math.rad(tonumber(BeeConfig.WingFlapDegrees) or 32)
		for _, Wing in ipairs(Bee.Motors) do
			Wing.Motor.C0 = Wing.BaseC0 * CFrame.fromAxisAngle(Axis, Angle * Wing.Sign)
		end
	end

	return true
end

function BeeController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if BeeConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local GameWorld = workspace:WaitForChild("GAME", 30)
		if not GameWorld then
			return
		end
		GameWorld:WaitForChild("Plots", 30)

		Scan()

		local RescanSeconds = tonumber(BeeConfig.RescanSeconds) or 5

		RunService.Heartbeat:Connect(function(DeltaTime)
			ScanAccumulator += DeltaTime
			if ScanAccumulator >= RescanSeconds then
				ScanAccumulator = 0
				Scan()
			end

			for Hive, Bee in pairs(Bees) do
				if Bee and not StepBee(Bee, DeltaTime) then
					if Bee.Model then
						Bee.Model:Destroy()
					end
					Bees[Hive] = nil
				end
			end
		end)
	end)
end

return BeeController
