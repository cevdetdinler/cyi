-- FishController.luau
-- Fish and schools of fish in the ocean, streamed around the player.
--
-- See Shared.CONFIG.World.FishConfig for the tuning and for where this came from (Timber 2's
-- UnderwaterRenderer).
--
-- API:
--   FishController.Start()
--   FishController.Count() -> number
--
-- SCHOOLING WITHOUT FLOCKING. One spawn in three is a LEADER that wanders freely; the rest of its
-- school are ordinary fish whose target is just the leader's position plus a fixed random offset. There
-- is no separation rule, no alignment rule and no cohesion rule, and it still reads as a shoal - because
-- a shoal really is "everyone goes where that one goes, roughly".
--
-- A FISH ONLY EXISTS WHERE THERE IS SEABED BELOW IT. Every spawn point and every wander target is
-- validated by a downward ray against Workspace.OceanFloor.
--
-- AND WHERE THERE IS NOTHING SOLID IN THE WAY  (v3.9.5). The seabed rule alone does NOT keep fish out
-- of the islands, which is what it used to claim here: the reef runs UNDERNEATH the land, so a point
-- inside an island passes the floor test and the fish swims into the rock. Every destination is now
-- also tested for open water around it, and the straight line to it for open water along it.
--
-- CLIENT-ONLY AND COSMETIC. Nothing replicates, nothing is authoritative, no two players see the same
-- fish. The container is created at runtime rather than authored precisely because none of it should
-- ever be saved into the place or sent to anyone else.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FishConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("FishConfig"))
-- Read through SettingsApplyController, not PlayerSettings: POTATO MODE forces UnderwaterDetail off
-- without writing it into the profile, and its BindToUpdate fires on the potato toggle too - which a
-- module that CACHES the value, as this one does, depends on.
local SettingsApplyController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))

-- THE UNDERWATER DETAIL SETTING (GAME v3.9.17).
--
-- Cached rather than read per call: the population check runs on a loop and GetSetting walks the
-- replicated profile table each time. Kept current by BindToUpdate, which fires only when the value
-- actually changes.
--
-- Defaults to FULL when the profile has not arrived yet - nil is "not loaded", not "turned off", and
-- treating it as off would give every player a thin sea for their first seconds.
local HighDetail = true

local function SyncDetail()
	HighDetail = SettingsApplyController.GetSetting("UnderwaterDetail") ~= false
end

SettingsApplyController.BindToUpdate("UnderwaterDetail"):Connect(SyncDetail)
SyncDetail()

local function MaxFish()
	if HighDetail then
		return tonumber(FishConfig.MaxFish) or 0
	end

	return tonumber(FishConfig.LowDetailMaxFish) or tonumber(FishConfig.MaxFish) or 0
end

local function SpawnRadius()
	if HighDetail then
		return tonumber(FishConfig.SpawnRadius) or 0
	end

	return tonumber(FishConfig.LowDetailSpawnRadius) or tonumber(FishConfig.SpawnRadius) or 0
end

local function DespawnRadius()
	if HighDetail then
		return tonumber(FishConfig.DespawnRadius) or math.huge
	end

	return tonumber(FishConfig.LowDetailDespawnRadius) or tonumber(FishConfig.DespawnRadius) or math.huge
end
-- Sea level lives with the boats because they were floating on it first. Reused rather than copied:
-- two sources for where the water is would be two places to change and one to forget.
local BoatConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BoatConfig"))

local FishController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Container = nil
local Templates = {}
local Live = {}
local SpawnCredit = 0
local AnimationWarned = false

local FloorParams = RaycastParams.new()
FloorParams.FilterType = Enum.RaycastFilterType.Include

-- LAND: everything in the world EXCEPT the seabed, the fish and the local character. RespectCanCollide
-- is what keeps the ocean planes and the coral out of these without a filter list anyone has to
-- remember to extend.
local LandOverlap = OverlapParams.new()
LandOverlap.FilterType = Enum.RaycastFilterType.Exclude
LandOverlap.RespectCanCollide = true
LandOverlap.MaxParts = 1

local LandRay = RaycastParams.new()
LandRay.FilterType = Enum.RaycastFilterType.Exclude
LandRay.RespectCanCollide = true

local Seabed = nil

local TAU = math.pi * 2

-- HOW A MODEL IS BUILT, resolved ONCE PER TEMPLATE at startup rather than per fish.
--
-- Every fish has come out of Blender in its own pose - Fish1 lies along +Z, the carp and the nibble fish
-- stand on their tails - so the model declares its Nose and Up in FishConfig.ModelAxes and everything
-- that needs to know is worked out from those two: which way to aim it, which joint is the tail, which
-- ones are side fins, and which axis the stroke sways about.
local Axis = {
	["+X"] = Vector3.new(1, 0, 0), ["-X"] = Vector3.new(-1, 0, 0),
	["+Y"] = Vector3.new(0, 1, 0), ["-Y"] = Vector3.new(0, -1, 0),
	["+Z"] = Vector3.new(0, 0, 1), ["-Z"] = Vector3.new(0, 0, -1),
}

local function AxesOf(Model)
	local Name = Model.Name
	-- The Roblox-standard pose, so a config with neither table still produces the v3.9.0 behaviour.
	local Nose, Up = Vector3.new(0, 0, 1), Vector3.new(0, 1, 0)

	local Fallback = FishConfig.DefaultAxes
	if type(Fallback) == "table" then
		Nose = Axis[Fallback.Nose] or Nose
		Up = Axis[Fallback.Up] or Up
	end

	local Listed = FishConfig.ModelAxes
	local Own = (type(Listed) == "table") and Listed[Name] or nil
	if type(Own) == "table" then
		local N, U = Axis[Own.Nose], Axis[Own.Up]
		-- TWO NAMES FOR THE SAME AXIS DESCRIBE NO ORIENTATION - "+Y" with "-Y" leaves the roll entirely
		-- undecided, and the cross product below would come out zero and build a CFrame that puts the
		-- fish somewhere nobody could account for. Said out loud, then ignored.
		if N and U and math.abs(N:Dot(U)) < 0.001 then
			Nose, Up = N, U
		else
			warn(string.format("FishController: FishConfig.ModelAxes[%q] is not a pair of perpendicular "
				.. "axes (Nose=%s, Up=%s) - falling back to DefaultAxes",
				Name, tostring(Own.Nose), tostring(Own.Up)))
		end
	end

	-- THE CONFIG DESCRIBES THE POSE YOU SEE; THE CODE DRIVES THE BASE PART, and on two of these three
	-- models those are not the same frame. Model:GetPivot() is what Studio's handles show and what a
	-- model sits in when you clear its rotation, but every hop writes PrimaryPart.CFrame and every
	-- Motor6D C0 below is measured in the Base part's axes. So the declared axes are carried across
	-- ONCE, here, and everything downstream is in Base space.
	--
	-- It is the whole difference between the two fish that stand on their tails: the nibble fish's Base
	-- is turned under it so that this comes out as the default and it was always right, and the carp's
	-- is turned the other way, which left it nose-to-the-rear and upside down.
	local Root = Model.PrimaryPart
	local ToPivot = Root.CFrame:ToObjectSpace(Model:GetPivot())
	Nose = ToPivot:VectorToWorldSpace(Nose)
	Up = ToPivot:VectorToWorldSpace(Up)

	-- The model's own right hand side, and then the frame that carries its nose onto -Z and its back
	-- onto +Y - which is exactly where CFrame.lookAt puts forward and up, so composing this onto a
	-- lookAt aims the fish by its NOSE. For a model built the Fish1 way it comes out as a half turn
	-- about Y, which is the constant v3.9.0 hardcoded.
	local Right = Up:Cross(Nose)
	local Fix = CFrame.fromMatrix(Vector3.zero, -Right, Up, -Nose):Inverse()

	return { Nose = Nose, Up = Up, Right = Right, Fix = Fix, ToPivot = ToPivot }
end

function FishController.Count()
	return #Live
end

local function Random(Low, High)
	return Low + math.random() * (High - Low)
end

local function FocusPosition()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	return Root and Root.Position or nil
end

-- The seabed's Y at an XZ, or nil if there is none there. Probed from sea level downward, so a ray can
-- never start inside the floor and miss it.
local function FloorY(X, Z, Sea)
	local Hit = workspace:Raycast(
		Vector3.new(X, Sea, Z),
		Vector3.new(0, -(tonumber(FishConfig.FloorProbeStuds) or 0), 0),
		FloorParams)
	return Hit and Hit.Position.Y or nil
end

-- The seabed and the fish are rebuilt or replaced as the session runs, so the ignore list is rebuilt
-- with them rather than captured once.
local function RefreshLandFilter()
	local Ignore = {}
	if Seabed then
		table.insert(Ignore, Seabed)
	end
	if Container then
		table.insert(Ignore, Container)
	end
	local Character = LocalPlayer.Character
	if Character then
		table.insert(Ignore, Character)
	end
	LandOverlap.FilterDescendantsInstances = Ignore
	LandRay.FilterDescendantsInstances = Ignore
end

-- IS THIS POINT IN OPEN WATER?
--
-- A SPHERE, NOT A RAY, and that is the whole reason this exists. A ray that STARTS inside a part does
-- not hit it - so the one case being tested for, "the fish is about to swim into the middle of an
-- island", is exactly the case a ray cannot see. The overlap query has no such blind spot.
local function ClearOfLand(Position)
	if FishConfig.AvoidLand == false then
		return true
	end
	local Radius = tonumber(FishConfig.LandClearanceStuds) or 0
	if Radius <= 0 then
		return true
	end
	return #workspace:GetPartBoundsInRadius(Position, Radius, LandOverlap) == 0
end

-- IS THE WAY THERE CLEAR?
--
-- Both ends of a hop can be perfectly good water with an island between them, and a hop is a straight
-- linear tween - so without this the fish still cuts the corner through the land.
local function PathClear(From, To)
	if FishConfig.AvoidLand == false then
		return true
	end
	local Delta = To - From
	if Delta.Magnitude < 0.05 then
		return true
	end
	return workspace:Raycast(From, Delta, LandRay) == nil
end

-- A point on a uniform disc around Origin.
--
-- SAMPLED IN POLAR RATHER THAN REJECTED. Timber 2 picks a point in a SQUARE and bails out of the whole
-- frame handler with a bare `return` when it lands outside the radius - which also skips everything
-- after it, so a rejected coral silently starves that frame's fish spawn too. Choosing the point
-- correctly means there is nothing to reject and that bug cannot be written.
local function PointNear(Origin, Radius)
	local Angle = math.random() * math.pi * 2
	-- sqrt, or the points bunch up in the middle.
	local Distance = math.sqrt(math.random()) * Radius
	return Origin.X + math.cos(Angle) * Distance, Origin.Z + math.sin(Angle) * Distance
end

local function PlayAnimation(Model)
	local Id = FishConfig.AnimationId
	if type(Id) ~= "string" or Id == "" then
		return
	end

	local Controller = Model:FindFirstChildOfClass("AnimationController")
	local Animator = Controller and Controller:FindFirstChildOfClass("Animator")
	if not Animator then
		return
	end

	local Animation = Instance.new("Animation")
	Animation.AnimationId = Id

	local Ok, Track = pcall(function()
		return Animator:LoadAnimation(Animation)
	end)
	if not Ok or not Track then
		return
	end

	Track.Looped = true
	Track:Play()
	-- A shoal that flaps in lockstep looks like one object. Timber 2's spread.
	Track:AdjustSpeed(Random(
		tonumber(FishConfig.AnimationSpeedMin) or 1,
		tonumber(FishConfig.AnimationSpeedMax) or 1))

	-- AN INACCESSIBLE ASSET DOES NOT THROW AND DOES NOT RETURN NIL. It hands back an ordinary track that
	-- stays at Length 0 forever - SwimConfig's hover pose learned this the hard way. Said ONCE, and only
	-- if it never arrives, because fish glide perfectly well without a tail.
	if not AnimationWarned then
		task.spawn(function()
			local Deadline = os.clock() + (tonumber(FishConfig.AnimationLoadTimeout) or 3)
			while os.clock() < Deadline do
				if Track.Length > 0 then
					return
				end
				task.wait(0.25)
			end
			if not AnimationWarned then
				AnimationWarned = true
				warn(string.format("FishController: animation %s never loaded (check this experience has "
					.. "access to the asset) - fish will glide without flapping", Id))
			end
		end)
	end
end

local function Destroy(Entry)
	Entry.Alive = false
	if Entry.Tween then
		Entry.Tween:Cancel()
		Entry.Tween = nil
	end
	if Entry.Model then
		Entry.Model:Destroy()
	end
end

-- Where a free-swimming fish goes next.
--
-- IT CARRIES ON ROUGHLY THE WAY IT WAS ALREADY GOING. The fish keeps a heading and each hop turns it by
-- at most TurnDegreesPerHop before swimming a good distance along it, so the path is long straight runs
-- with occasional lazy turns.
--
-- Timber 2 instead picks a fresh random point within reach every hop, which is as likely to be BEHIND
-- the fish as ahead of it. The result is a sea of fish jittering on the spot rather than swimming, and
-- it is the single biggest reason its shoals do not read as going anywhere.
--
-- FAILING IS HOW IT AVOIDS THINGS. If there is no seabed under the point ahead - the edge of the reef,
-- an island in the way - the next attempt turns HARD instead of nudging. That is the whole obstacle
-- avoidance, and for fish it is enough.
local function WanderTarget(Entry, Sea)
	local From = Entry.Root.Position
	local Clear = tonumber(FishConfig.FloorClearance) or 0
	local Surface = tonumber(FishConfig.SurfaceClearance) or 0
	local Nudge = math.rad(tonumber(FishConfig.TurnDegreesPerHop) or 0)
	local Avoid = math.rad(tonumber(FishConfig.AvoidTurnDegrees) or 0)
	local Drift = tonumber(FishConfig.DepthDriftStuds) or 0
	local Near = tonumber(FishConfig.HopMinStuds) or 1
	local Far = tonumber(FishConfig.HopMaxStuds) or 1

	for Attempt = 1, math.max(1, tonumber(FishConfig.WanderAttempts) or 1) do
		local Spread = (Attempt == 1) and Nudge or Avoid
		local Heading = (CFrame.fromAxisAngle(Vector3.yAxis, Random(-Spread, Spread)) * Entry.Heading).Unit
		local Distance = Random(Near, Far)

		local X = From.X + Heading.X * Distance
		local Z = From.Z + Heading.Z * Distance

		local Floor = FloorY(X, Z, Sea)
		if Floor then
			local Low, High = Floor + Clear, Sea - Surface
			if High > Low then
				-- Depth drifts gently off where it already is, rather than being redrawn from the whole
				-- column each hop. A fish that changes depth by twenty studs a hop is a yo-yo.
				local Candidate =
					Vector3.new(X, math.clamp(From.Y + Random(-Drift, Drift), Low, High), Z)
				-- Open water at the far end, and open water all the way there. Failing either is treated
				-- exactly like finding no seabed: the next attempt turns hard instead of nudging.
				if ClearOfLand(Candidate) and PathClear(From, Candidate) then
					Entry.Heading = Heading
					return Candidate
				end
			end
		end
	end

	-- Boxed in. Turn round, and let the next hop try from there.
	Entry.Heading = -Entry.Heading
	return nil
end

-- WHICH JOINT IS WHICH, worked out from where they sit rather than from their names, so a fish rigged
-- differently still swims. Tail = the joint furthest BACK. Side fins = anything mounted out on the
-- model's own left or right. Everything behind centre and above the spine is treated as a dorsal.
-- Head parts move with the body.
--
-- MEASURED ALONG THE MODEL'S OWN AXES, not along X/Y/Z (v3.9.7). The carp stands on its tail, so its
-- rearmost joint is the one lowest in Y, not the one lowest in Z - and asking for Z picked out a
-- pectoral fin, failed the "behind the middle" guard, and left the carp with no tail stroke at all.
local function Classify(Model, Base, Axes)
	local Joints = {}
	for _, D in ipairs(Model:GetDescendants()) do
		if D:IsA("Motor6D") and D.Part1 then
			table.insert(Joints, D)
		end
	end

	local Nose, Up, Right = Axes.Nose, Axes.Up, Axes.Right

	local Tail, Back = nil, math.huge
	for _, J in ipairs(Joints) do
		local Along = J.C0.Position:Dot(Nose)
		if Along < Back then
			Back, Tail = Along, J
		end
	end
	-- Only a joint actually behind the middle can be a tail; a fish with none just swims stiffly.
	if Tail and Back >= 0 then
		Tail = nil
	end

	-- The model's width across its own flanks, whichever world axis that happens to be.
	local Width = math.max(0.01, Base.Size:Dot(Right:Abs()))
	local Threshold = Width * (tonumber(FishConfig.SideFinWidthFraction) or 0.25)

	local Fins, Dorsal = {}, {}
	for _, J in ipairs(Joints) do
		if J ~= Tail then
			local At = J.C0.Position
			local Side = At:Dot(Right)
			if math.abs(Side) >= Threshold then
				table.insert(Fins, { Joint = J, Side = (Side >= 0) and 1 or -1 })
			elseif At:Dot(Nose) < 0 and At:Dot(Up) > 0 then
				table.insert(Dorsal, J)
			end
		end
	end

	return Tail, Dorsal, Fins
end

-- The swim stroke: one travelling wave, written to the joints' Transform every frame.
--
-- Transform COMPOSES ON TOP of the authored C0/C1, which is why nothing here needs to know where Marc
-- put the joints, why the rest pose is never disturbed, and why a real animation track would simply
-- overwrite it if one is ever made.
local function Animate(Entry, Clock)
	local Beat = Clock * TAU * (tonumber(FishConfig.SwimBeatsPerSecond) or 0) + Entry.Phase
	local Lag = TAU * (tonumber(FishConfig.BodyWavePhase) or 0)
	-- ABOUT THE MODEL'S OWN AXES (v3.9.7). A tail sways about the fish's UP - side to side - and a side
	-- fin flaps about its NOSE. For a model built the Fish1 way those are Y and Z and this is exactly
	-- what it was before; for a fish that stands on its tail they are not, and swaying about world Y
	-- would have nodded the carp's head up and down instead of waving its tail.
	local Up, Nose = Entry.Axes.Up, Entry.Axes.Nose

	if Entry.Tail then
		-- The loudest joint, and the one doing the driving.
		Entry.Tail.Transform = CFrame.fromAxisAngle(Up,
			math.sin(Beat) * math.rad(tonumber(FishConfig.TailSwayDegrees) or 0))
	end

	local DorsalAmp = math.rad(tonumber(FishConfig.DorsalSwayDegrees) or 0)
	for _, J in ipairs(Entry.Dorsal) do
		-- A smaller, later echo of the tail - the lag is what makes it one wave rather than two wobbles.
		J.Transform = CFrame.fromAxisAngle(Up, math.sin(Beat - Lag) * DorsalAmp)
	end

	local FinAmp = math.rad(tonumber(FishConfig.PectoralSwayDegrees) or 0)
	for _, Fin in ipairs(Entry.Fins) do
		-- Flapped about the long axis, and mirrored: the same local roll on a mirrored pair sends one up
		-- and the other down, so the side's sign is what makes them beat together.
		Fin.Joint.Transform = CFrame.fromAxisAngle(Nose, math.sin(Beat - Lag * 2) * FinAmp * Fin.Side)
	end
end

local function FollowTarget(Entry, Sea)
	local Leader = Entry.Leader
	if not (Leader and Leader.Alive and Leader.Root and Leader.Root.Parent) then
		return nil
	end

	local Wanted = Leader.Root.Position + Entry.Offset
	local Clear = tonumber(FishConfig.FloorClearance) or 0
	local Surface = tonumber(FishConfig.SurfaceClearance) or 0

	local Floor = FloorY(Wanted.X, Wanted.Z, Sea)
	local Low = Floor and (Floor + Clear) or (Sea - 100)
	local High = Sea - Surface
	if High < Low then
		High = Low
	end

	local Candidate = Vector3.new(Wanted.X, math.clamp(Wanted.Y, Low, High), Wanted.Z)
	if ClearOfLand(Candidate) and PathClear(Entry.Root.Position, Candidate) then
		return Candidate
	end

	-- THE OFFSET CAN PUT A FOLLOWER IN THE ROCK its leader is swimming past. The leader's own position
	-- is a point already known to be legal, so the school closes up for a hop rather than one fish
	-- taking a shortcut through the island. Only if even that is unreachable does it leave the school.
	local Home = Leader.Root.Position
	if ClearOfLand(Home) and PathClear(Entry.Root.Position, Home) then
		return Home
	end

	return nil
end

-- One fish's whole life: pick somewhere to be, turn toward it, swim there, repeat.
local function Swim(Entry)
	while Entry.Alive and Entry.Model.Parent and Entry.Root.Parent do
		local Sea = BoatConfig.GetSeaLevelY()
		local Target, Duration

		if Entry.Leader then
			Target = FollowTarget(Entry, Sea)
			if not Target then
				-- THE LEADER IS GONE, or is somewhere this fish cannot legally follow it to. Promoted
				-- to a free swimmer rather than destroyed, which is what Timber 2 does: a follower that
				-- vanishes the instant its leader is swept up is a fish popping out of existence in view.
				Entry.Leader = nil
				continue
			end
			Duration = tonumber(FishConfig.FollowSeconds) or 0.6
		else
			Target = WanderTarget(Entry, Sea)
			if not Target then
				-- Nowhere to go from here - over a gap in the seabed, most likely. Hold station a moment
				-- and try again. Timber 2 destroys the fish instead ("Give up, this is low priority"),
				-- which is cheaper and looks like a pop.
				task.wait(0.5)
				continue
			end
			local Speed = math.max(0.1, tonumber(FishConfig.SwimStudsPerSecond) or 1)
			Duration = (Target - Entry.Root.Position).Magnitude / Speed
		end

		local From = Entry.Root.Position
		local Delta = Target - From
		if Delta.Magnitude < 0.05 then
			task.wait(0.2)
			continue
		end

		-- FACING THE WAY IT IS GOING, and turning INTO the hop rather than snapping first. Timber 2 sets
		-- the heading instantly and then swims dead straight; tweening the whole CFrame instead lets the
		-- rotation happen over the swim, so a course change is an arc rather than a pivot. Same cost.
		--
		-- Axes.Fix is what aims the model BY ITS NOSE: lookAt points local -Z along the course, and no
		-- fish in the folder is built that way. Without it Fish1 swims tail-first (which it did until
		-- v3.9.0) and the carp swims belly-first with its nose out to the side (until v3.9.7).
		local Goal = CFrame.lookAt(Target, Target + Delta.Unit) * Entry.Axes.Fix
		local Tween = TweenService:Create(
			Entry.Root,
			TweenInfo.new(math.max(0.05, Duration), Enum.EasingStyle.Linear),
			{ CFrame = Goal })
		Tween:Play()
		Entry.Tween = Tween
		Tween.Completed:Wait()
		Entry.Tween = nil
	end
end

local function Spawn(Position, Template, Leader)
	local Model = Template.Model:Clone()
	local Axes = Template.Axes
	local Root = Model.PrimaryPart
	if not Root then
		Model:Destroy()
		return nil
	end

	-- ANCHORED, AND THIS IS NOT OPTIONAL. The model arrived unanchored; the fins hang off the root on
	-- Motor6Ds, so anchoring the root holds the whole rig kinematically and the tween below drives it.
	-- Left unanchored, every fish would fall to the seabed while the tween fought gravity for its CFrame.
	Root.Anchored = true

	Model.Parent = Container

	-- Starts pointed somewhere random and ALREADY HOLDING THAT as its heading, so its first hop carries
	-- on the way it is facing instead of spinning on the spot.
	local Angle = math.random() * TAU
	local Heading = Vector3.new(math.cos(Angle), 0, math.sin(Angle))
	-- PivotTo places the PIVOT and every hop after this places the PRIMARY PART, so the pivot offset
	-- has to go back on here or the fish spawns in one pose and snaps to another on its first hop.
	-- PivotTo rather than writing Root.CFrame because it carries the loose fin parts with it; they are
	-- unanchored and only follow the root once the rig is settled.
	Model:PivotTo(CFrame.lookAt(Position, Position + Heading) * Axes.Fix * Axes.ToPivot)

	PlayAnimation(Model)

	local Tail, Dorsal, Fins = Classify(Model, Root, Axes)

	local Entry = {
		Model = Model,
		Root = Root,
		Leader = Leader,
		Alive = true,
		Heading = Heading,
		Axes = Axes,
		Tail = Tail,
		Dorsal = Dorsal,
		Fins = Fins,
		-- Its own place in the beat, so a shoal of identical models never flaps in unison - the single
		-- thing that most makes a group of copies look like a group of copies.
		Phase = (FishConfig.PhaseRandomised ~= false) and (math.random() * TAU) or 0,
		Offset = Leader and Vector3.new(
			Random(-(tonumber(FishConfig.SchoolSpreadXZ) or 0), tonumber(FishConfig.SchoolSpreadXZ) or 0),
			Random(-(tonumber(FishConfig.SchoolSpreadDown) or 0), tonumber(FishConfig.SchoolSpreadUp) or 0),
			Random(-(tonumber(FishConfig.SchoolSpreadXZ) or 0), tonumber(FishConfig.SchoolSpreadXZ) or 0)
		) or nil,
	}

	table.insert(Live, Entry)
	task.spawn(Swim, Entry)
	return Entry
end

local function TrySpawn(Focus, Sea)
	if #Templates == 0 then
		return
	end

	local X, Z = PointNear(Focus, SpawnRadius())
	local Floor = FloorY(X, Z, Sea)
	if not Floor then
		-- No seabed here: open water over nothing, or inside an island. Not a fish's business.
		return
	end

	local Low = Floor + (tonumber(FishConfig.FloorClearance) or 0)
	local High = Sea - (tonumber(FishConfig.MinSpawnDepth) or 0)
	local Deep = Sea - (tonumber(FishConfig.MaxSpawnDepth) or 0)
	if Deep > Low then
		Low = Deep
	end
	if High <= Low then
		return
	end

	local Position = Vector3.new(X, Random(Low, High), Z)
	-- There is seabed under this point, which says nothing about whether an island is sitting on top of
	-- it. A school spawns on the leader's point too, so this one test covers all of them.
	if not ClearOfLand(Position) then
		return
	end
	-- A school all takes the same model, so a shoal is one species rather than a mixed bag.
	local Template = Templates[math.random(1, #Templates)]

	local Leader = Spawn(Position, Template, nil)
	if not Leader then
		return
	end

	local Chance = tonumber(FishConfig.SchoolChance) or 0
	if Chance >= 1 and math.random(1, math.floor(Chance)) == 1 then
		local Count = math.random(
			tonumber(FishConfig.SchoolMin) or 1,
			tonumber(FishConfig.SchoolMax) or 1)
		for _ = 1, Count do
			if #Live >= MaxFish() then
				break
			end
			Spawn(Position, Template, Leader)
		end
	end
end

local function Cull(Focus)
	-- Turning detail DOWN shrinks this, so the fish already out past the new edge are culled on the
	-- next pass rather than lingering until they happen to swim away.
	local Radius = DespawnRadius()
	for Index = #Live, 1, -1 do
		local Entry = Live[Index]
		local Gone = not (Entry.Model and Entry.Model.Parent and Entry.Root and Entry.Root.Parent)
		if Gone or not Focus or (Entry.Root.Position - Focus).Magnitude > Radius then
			Destroy(Entry)
			table.remove(Live, Index)
		end
	end
end

function FishController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if FishConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Floor = workspace:WaitForChild("OceanFloor", 30)
		if not Floor then
			warn("FishController: no Workspace.OceanFloor - fish have no seabed to live over, so none "
				.. "will spawn")
			return
		end
		FloorParams.FilterDescendantsInstances = { Floor }
		Seabed = Floor
		RefreshLandFilter()

		local Assets = ReplicatedStorage:WaitForChild("Assets"):WaitForChild("GAME")
		local Source = Assets:WaitForChild(FishConfig.SourceFolder or "Fishes", 30)
		if not Source then
			warn("FishController: no ReplicatedStorage.Assets.GAME." .. tostring(FishConfig.SourceFolder))
			return
		end

		-- THE FOLDER IS A STORE, NOT A ROSTER. Only models named in FishConfig.SpawnModels go in the sea,
		-- so putting a new one in the folder does not silently put it in the water too.
		local Allowed = nil
		if type(FishConfig.SpawnModels) == "table" and #FishConfig.SpawnModels > 0 then
			Allowed = {}
			for _, Name in ipairs(FishConfig.SpawnModels) do
				Allowed[Name] = true
			end
		end

		local Held, Seen = {}, {}
		for _, Child in ipairs(Source:GetChildren()) do
			if Child:IsA("Model") and Child.PrimaryPart then
				Seen[Child.Name] = true
				if Allowed and not Allowed[Child.Name] then
					table.insert(Held, Child.Name)
				else
					-- Axes resolved here, once, rather than per fish: it is a fact about the MODEL, and
					-- resolving it per spawn would also repeat any warning forty-five times a minute.
					table.insert(Templates, { Model = Child, Axes = AxesOf(Child) })
				end
			end
		end

		-- HELD-BACK MODELS ARE NO LONGER ANNOUNCED [Marc, v3.9.142: "remove the fish output in dev console
		-- as well"]. It printed on every join and holding a model back is a deliberate config choice, so
		-- the line was noise rather than news.
		--
		-- THE OPPOSITE MISTAKE IS STILL REPORTED, below: a name in SpawnModels that matches no model is a
		-- typo and cannot be intentional, so that one stays a warn.

		-- And the opposite mistake: a name in the list that matches nothing is a typo, not a preference.
		if Allowed then
			for _, Name in ipairs(FishConfig.SpawnModels) do
				if not Seen[Name] then
					warn(string.format("FishController: FishConfig.SpawnModels names %q, but %s has no such "
						.. "Model with a PrimaryPart", Name, Source:GetFullName()))
				end
			end
		end

		-- Same mistake, worse consequence: a misspelt name in ModelAxes is silently no correction at all,
		-- and the fish it was meant to fix goes on swimming sideways looking exactly like a bug in the
		-- code rather than a typo in the config.
		if type(FishConfig.ModelAxes) == "table" then
			for Name in pairs(FishConfig.ModelAxes) do
				if not Seen[Name] then
					warn(string.format("FishController: FishConfig.ModelAxes names %q, but %s has no such "
						.. "Model with a PrimaryPart - that fish is not being corrected",
						Name, Source:GetFullName()))
				end
			end
		end

		if #Templates == 0 then
			warn("FishController: nothing to spawn - " .. Source:GetFullName() .. " has no Models with a "
				.. "PrimaryPart that are listed in FishConfig.SpawnModels")
			return
		end

		Container = Instance.new("Folder")
		Container.Name = FishConfig.ContainerName or "_Fish"
		Container.Parent = workspace
		-- Fish must not read each other as land, or a school would refuse to close up.
		RefreshLandFilter()

		-- Everything goes when the character does, so a respawn on the other side of the world does not
		-- leave a shoal behind it. They would be culled on distance anyway; this is just immediate.
		LocalPlayer.CharacterAdded:Connect(function()
			Cull(nil)
			-- The old character is gone from the list and the new one has to go in, or a swimmer becomes
			-- an island that fish will not approach.
			RefreshLandFilter()
		end)

		task.spawn(function()
			while true do
				task.wait(math.max(0.1, tonumber(FishConfig.CullSeconds) or 2))
				local Ok, Err = pcall(Cull, FocusPosition())
				if not Ok then
					warn("FishController cull: " .. tostring(Err))
				end
			end
		end)

		-- Heartbeat rather than RenderStepped: none of this has to be settled before the frame is drawn,
		-- and the raycasts are better off after the physics step than in front of it.
		local SinceNearCheck = math.huge
		RunService.Heartbeat:Connect(function(DeltaTime)
			-- THE STROKE, before anything else - and deliberately not gated on the player having a
			-- character, so a shoal does not freeze mid-beat while somebody respawns.
			--
			-- ONLY FISH NEAR THE CAMERA (v3.9.472) [Marc: "get the client fps to 90fps+"]. Up to 45 fish
			-- live within 250 studs, and every joint of every one was written every frame - fins nobody can
			-- make out at that range. Which fish are near is re-checked four times a second (fish swim a
			-- few studs a second), and only those are animated; the swim itself is a tween and unaffected.
			local Clock = os.clock()
			SinceNearCheck += DeltaTime
			if SinceNearCheck >= 0.25 then
				SinceNearCheck = 0
				local Camera = workspace.CurrentCamera
				local Eye = Camera and Camera.CFrame.Position
				local Radius = tonumber(FishConfig.AnimateRadius) or 80
				for _, Entry in ipairs(Live) do
					Entry.Near = Eye ~= nil and Entry.Root ~= nil and (Entry.Root.Position - Eye).Magnitude <= Radius
				end
			end
			for _, Entry in ipairs(Live) do
				if Entry.Near and Entry.Alive and Entry.Root and Entry.Root.Parent then
					Animate(Entry, Clock)
				end
			end

			local Focus = FocusPosition()
			if not Focus then
				return
			end

			-- Spread over time rather than Timber 2's one-per-frame, so the sea fills at the same rate
			-- whatever the frame rate is.
			SpawnCredit += DeltaTime * (tonumber(FishConfig.SpawnsPerSecond) or 0)
			while SpawnCredit >= 1 do
				SpawnCredit -= 1
				if #Live >= MaxFish() then
					SpawnCredit = 0
					break
				end
				local Ok, Err = pcall(TrySpawn, Focus, BoatConfig.GetSeaLevelY())
				if not Ok then
					warn("FishController spawn: " .. tostring(Err))
					break
				end
			end
		end)
	end)
end

return FishController
