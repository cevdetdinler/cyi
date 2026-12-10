-- PathAgent.luau
-- One rig's pathfinding: SimplePath's interface, with a follower that does not brake at every corner.
--
-- WHY THIS IS NOT JUST SimplePath. The library that ships beside this (SimplePath, V3N0M_Z, MIT) has
-- the API this codebase wants - Run/Stop/Status, Reached/Blocked/Error events, automatic network
-- ownership - but it walks a route by issuing one Humanoid:MoveTo per waypoint and waiting on
-- MoveToFinished before the next. MoveTo ENDS BY STOPPING, so every waypoint is a full brake.
--
-- MEASURED on the golden farmer, 30s at 30Hz, same trace three times:
--   continuous follower (this)         8 full stops, 0.33 per walking second, mean trough 5.19 of 7
--   SimplePath, 8-stud waypoints      18 full stops, 0.71 per walking second, mean trough 3.43
--   SimplePath, corner-only waypoints 14 full stops, 0.53 per walking second, mean trough 2.97
-- The baseline's 8 stops are the real arrivals at the well and the tree; SimplePath's are those plus
-- every corner. Corner-only waypoints help but cannot close it, because the brake is in the design.
--
-- So this keeps SimplePath's SHAPE and borrows its StatusType/ErrorType vocabulary verbatim - callers
-- speak one language and the library stays vendored, unmodified and swappable - while owning the
-- movement itself.
--
-- API:
--   PathAgent.new(Model, AgentParameters, Options?) -> Agent?
--   Agent:GoTo(Position) -> boolean Started, string? Reason
--   Agent:MoveDirect(Position) -> boolean       (last few studs, only while idle)
--   Agent:Stop()
--   Agent:IsMoving() -> boolean
--   Agent:GetRemainingStuds() -> number?   (route left to walk, nil when not walking one)
--   Agent:SetVisualize(boolean)
--   Agent:Destroy()
--   Agent.Reached / Agent.WaypointReached / Agent.Blocked / Agent.Error   (RBXScriptSignals)
--   PathAgent.IsUnreachable(Reason) -> boolean
--
-- THINGS THAT WILL BITE WHOEVER TOUCHES THIS NEXT:
--
--   * GoTo returns false for two unrelated reasons. ComputationError/TargetUnreachable mean there is
--     no route; LimitReached only means it was called again inside TimeVariance. WorkerService turns
--     "cannot path there" into "cool this node down and take another", so folding the rate limit into
--     that answer would have workers abandoning reachable trees. Ask IsUnreachable, never the boolean.
--
--   * The look-ahead radius must stay WELL under the waypoint spacing. A radius near the spacing eats
--     several waypoints in one frame and re-targets every tick, which stutters worse than braking did.
--     Clamped in code rather than trusted from config, because that mistake has already shipped once.
--
--   * MoveTo gives up on its own after 8 seconds. With corner-only waypoints a single leg can be
--     longer than that at walking pace, so the current order is re-issued on ReissueSeconds. Re-issuing
--     the SAME point is free; the humanoid keeps walking without a hitch.
--
--   * Nothing else may call Humanoid:MoveTo on a rig that has an agent. Route MoveDirect through here.

local PathfindingService = game:GetService("PathfindingService")
local RunService = game:GetService("RunService")

-- Vocabulary only. The library is not driven from here, but sharing its status and error strings means
-- callers are written against one contract rather than two.
local SimplePath = require(script.Parent:WaitForChild("SimplePath"))

local PathAgent = {}
PathAgent.__index = PathAgent

PathAgent.StatusType = SimplePath.StatusType
PathAgent.ErrorType = SimplePath.ErrorType

local UNREACHABLE_ERRORS = {
	[SimplePath.ErrorType.ComputationError] = true,
	[SimplePath.ErrorType.TargetUnreachable] = true,
}

function PathAgent.IsUnreachable(Reason)
	return Reason ~= nil and UNREACHABLE_ERRORS[Reason] == true
end

-- The neon ball trail SimplePath draws, kept because it is genuinely the quickest way to see the shape
-- of a route that is going somewhere unexpected.
local VisualTemplate = Instance.new("Part")
VisualTemplate.Size = Vector3.new(0.3, 0.3, 0.3)
VisualTemplate.Anchored = true
VisualTemplate.CanCollide = false
VisualTemplate.CanQuery = false
VisualTemplate.CanTouch = false
VisualTemplate.Material = Enum.Material.Neon
VisualTemplate.Shape = Enum.PartType.Ball

-- Everything drawn goes in one folder, so a stray toggle can be cleaned up by deleting a single
-- instance rather than hunting loose parts out of the workspace.
local VISUAL_FOLDER_NAME = "PathAgentVisuals"
-- Flip this on the WORKSPACE to visualise every agent at once, live, with no restart:
--   workspace:SetAttribute("PathAgentVisualize", true)
-- Each agent redraws on its next route, so it takes effect within a second or two. Per-agent
-- SetVisualize still works and is OR'd with it.
local VISUAL_ATTRIBUTE = "PathAgentVisualize"

-- PER ISLAND (v3.9.210, Marc: "make the show path specific for an island"). The same attribute set on
-- any ANCESTOR of the rig - in practice the plot folder its Workers folder sits in - draws only that
-- island's rigs. Returns the flagged ancestor, whose name files the drawings so one island can be
-- cleared without touching the others.
local function FlaggedIsland(Model)
	local Current = Model and Model.Parent
	while Current and Current ~= workspace do
		if Current:GetAttribute(VISUAL_ATTRIBUTE) == true then
			return Current
		end
		Current = Current.Parent
	end
	return nil
end

-- workspace.PathAgentVisuals.<island name>, or .<"_All"> for the workspace-wide switch and per-agent
-- SetVisualize.
local function GetVisualFolder(SubName)
	local Folder = workspace:FindFirstChild(VISUAL_FOLDER_NAME)
	if not Folder then
		Folder = Instance.new("Folder")
		Folder.Name = VISUAL_FOLDER_NAME
		Folder.Parent = workspace
	end
	SubName = SubName or "_All"
	local Sub = Folder:FindFirstChild(SubName)
	if not Sub then
		Sub = Instance.new("Folder")
		Sub.Name = SubName
		Sub.Parent = Folder
	end
	return Sub
end

-- A stable colour per rig, so several routes on screen at once can be told apart and the same rig
-- keeps its colour between routes. Derived from the name rather than assigned in order, because
-- assignment order changes as rigs respawn.
local function ColourFor(Name)
	local Hash = 0
	for Index = 1, #Name do
		Hash = (Hash * 31 + string.byte(Name, Index)) % 360
	end
	return Color3.fromHSV(Hash / 360, 0.85, 1)
end

local function ClearVisuals(self)
	for _, Part in ipairs(self._visuals) do
		Part:Destroy()
	end
	table.clear(self._visuals)
end

local function DrawVisuals(self)
	ClearVisuals(self)

	local Island = FlaggedIsland(self._model)
	local Wanted = self.Visualize or workspace:GetAttribute(VISUAL_ATTRIBUTE) == true or Island ~= nil
	if not Wanted or not self._waypoints then
		return
	end

	local Folder = GetVisualFolder(Island and Island.Name or nil)
	local Colour = ColourFor(self._model.Name)

	-- BEFORE and AFTER together, when a shortcut trimmed the route: the route Roblox returned is drawn
	-- dim grey and low, the one actually being walked in the rig's colour above it. Seeing both at once
	-- is the only way to judge whether a shortcut was a good idea.
	if self._originalWaypoints then
		for Index = 2, #self._originalWaypoints do
			local P = self._originalWaypoints[Index - 1].Position + Vector3.new(0, 0.6, 0)
			local Q = self._originalWaypoints[Index].Position + Vector3.new(0, 0.6, 0)
			if (Q - P).Magnitude > 0.1 then
				local Leg = Instance.new("Part")
				Leg.Name = self._model.Name .. "_wasleg" .. tostring(Index)
				Leg.Anchored = true
				Leg.CanCollide = false
				Leg.CanQuery = false
				Leg.CanTouch = false
				Leg.Material = Enum.Material.Neon
				Leg.Color = Color3.fromRGB(150, 150, 150)
				Leg.Transparency = 0.6
				Leg.Size = Vector3.new(0.35, 0.35, (Q - P).Magnitude)
				Leg.CFrame = CFrame.lookAt((P + Q) / 2, Q)
				Leg.Parent = Folder
				table.insert(self._visuals, Leg)
			end
		end
	end

	for Index, Waypoint in ipairs(self._waypoints) do
		local Ball = VisualTemplate:Clone()
		Ball.Name = self._model.Name .. "_wp" .. tostring(Index)
		Ball.Size = Vector3.new(1.6, 1.6, 1.6)
		Ball.Position = Waypoint.Position + Vector3.new(0, 2, 0)
		-- The destination is green whatever the rig's colour is, so "where is it going" is readable at a
		-- glance even with five routes on screen.
		Ball.Color = (Index == #self._waypoints) and Color3.fromRGB(0, 255, 0) or Colour
		Ball.Parent = Folder
		table.insert(self._visuals, Ball)

		-- The LEG between waypoints, which is what actually shows the shape of a detour. Dots alone
		-- leave you guessing which order they join up in.
		if Index > 1 then
			local From = self._waypoints[Index - 1].Position + Vector3.new(0, 2, 0)
			local To = Waypoint.Position + Vector3.new(0, 2, 0)
			local Length = (To - From).Magnitude
			if Length > 0.1 then
				local Leg = Instance.new("Part")
				Leg.Name = self._model.Name .. "_leg" .. tostring(Index)
				Leg.Anchored = true
				Leg.CanCollide = false
				Leg.CanQuery = false
				Leg.CanTouch = false
				Leg.Material = Enum.Material.Neon
				Leg.Color = Colour
				Leg.Transparency = 0.35
				Leg.Size = Vector3.new(0.5, 0.5, Length)
				Leg.CFrame = CFrame.lookAt((From + To) / 2, To)
				Leg.Parent = Folder
				table.insert(self._visuals, Leg)
			end
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Shortcut pass  (OFF BY DEFAULT - see SHORTCUT_ATTRIBUTE)
-- ---------------------------------------------------------------------------------------------
--
-- WHY IT EXISTS. Roblox's ComputeAsync sometimes returns a route that is simply not the short way.
-- MEASURED on tile 1,5: a miner walked 213 studs to cover 63, and the excess was one out-and-back -
-- 35 studs east along the terrace, a shuffle, then 23 studs back the way it came. The two ends of that
-- excursion are 13 studs apart and the navmesh walks between them in 13 studs, 2 waypoints. So the
-- ground is fine and the detour is not forced; the pathfinder just chose it, and only in one direction
-- (downhill 213, uphill 159). Ruled out first: the terrace walls (all 13 off, no change), AgentRadius
-- (0.5 through 2 identical) and WaypointSpacing (4, 8, 16, math.huge all return the SAME route).
--
-- WHY IT IS GUARDED, AND WHY IT DEFAULTS OFF. Cutting a corner is exactly how a rig ends up in the
-- sea, which is the failure pathfinding was added to prevent in the first place (v1.4.2 - a straight
-- line between two owned tiles crosses open water when the plot is not a rectangle). A shortcut is
-- therefore only accepted if the ground under it is CONTINUOUS - sampled every SampleStuds, with no
-- step bigger than MaxStepStuds between neighbouring samples, so a gap or a cliff edge fails - AND
-- clear at body height. Anything less certain keeps the original waypoints.

local SHORTCUT_ATTRIBUTE = "PathAgentShortcut"

local SHORTCUT_DEFAULTS = {
	-- How finely the ground under a candidate shortcut is sampled. Finer costs raycasts; coarser can
	-- step over a gap narrower than the spacing, which is the one thing this must never do.
	SampleStuds = 2,
	-- The biggest height change tolerated between two neighbouring samples. Generous enough for the
	-- island's ramps, far tighter than a tile edge.
	MaxStepStuds = 2.5,
	-- How far the ground may stray from the straight line between the two waypoints being joined.
	--
	-- THIS IS THE CHECK THAT MAKES THE REST SAFE, and it was missing from the first version - which put
	-- a rig at y = -471 inside 90 seconds while the control run never left the island. Both waypoints
	-- sit on real walkable ground, so ground under a genuine straight line between them tracks that
	-- line closely. A tree canopy reads as "ground" well ABOVE it and a hole between tiles reads well
	-- below, and the step check alone waves both through: a canopy is continuous across its own width,
	-- so sample-to-sample never jumps.
	MaxDeviationStuds = 2.5,
	-- A surface has to be something you could stand on. A vertical tile side gives a normal with almost
	-- no Y, and without this a probe that clipped one counted it as floor.
	MinSurfaceNormalY = 0.5,
	-- How far above a sample the downward probe starts, and how far it reaches. A sample with no ground
	-- under it at all is a hole, and fails.
	ProbeUpStuds = 6,
	ProbeDownStuds = 14,
	-- Body height for the horizontal clearance check between neighbouring samples.
	BodyStuds = 3,
	-- How many waypoints ahead a shortcut may reach. Bounds the raycast cost per route.
	Lookahead = 8,
	-- A shortcut has to actually save something, or it is churn.
	MinSavingStuds = 6,
}

-- Rigs are not scenery. Other workers walk the same routes and are non-collidable with each other
-- anyway, so a body in the way must not veto a shortcut - only the world can.
local function IsRigPart(Instance)
	local Node = Instance
	while Node and Node ~= workspace do
		if Node:IsA("Model") and Node:FindFirstChildOfClass("Humanoid") then
			return true
		end
		Node = Node.Parent
	end
	return false
end

-- A raycast that ignores rigs and the debug drawings, retrying past anything it should not have hit.
local function WorldRaycast(Origin, Direction, Ignore)
	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Exclude
	Params.FilterDescendantsInstances = Ignore
	Params.IgnoreWater = true

	local Remaining = Direction
	local Start = Origin
	for _ = 1, 6 do
		local Hit = workspace:Raycast(Start, Remaining, Params)
		if not Hit then
			return nil
		end
		if not IsRigPart(Hit.Instance) then
			return Hit
		end
		-- Step just past the rig and keep going.
		local Travelled = (Hit.Position - Start).Magnitude + 0.2
		if Travelled >= Remaining.Magnitude then
			return nil
		end
		Start = Hit.Position + Remaining.Unit * 0.2
		Remaining = Remaining.Unit * (Remaining.Magnitude - Travelled)
	end
	return nil
end

-- Whether a rig could actually walk the straight line From -> To. Conservative on purpose: every
-- uncertain answer is a NO, because the cost of a wrong yes is a rig in the sea.
local function SegmentWalkable(From, To, Settings, Ignore)
	local Flat = Vector3.new(To.X - From.X, 0, To.Z - From.Z)
	local Span = Flat.Magnitude
	if Span < 0.1 then
		return true
	end

	local Steps = math.max(2, math.ceil(Span / Settings.SampleStuds))
	local PreviousGround = nil

	for Step = 0, Steps do
		local Alpha = Step / Steps
		local Point = From:Lerp(To, Alpha)

		local Hit = WorldRaycast(
			Point + Vector3.new(0, Settings.ProbeUpStuds, 0),
			Vector3.new(0, -(Settings.ProbeUpStuds + Settings.ProbeDownStuds), 0),
			Ignore)

		-- No ground under this sample: a hole, or the edge of the island. Refuse.
		if not Hit then
			return false
		end

		-- Not a floor. A near-vertical face is a wall or the side of a tile, not somewhere to walk.
		if Hit.Normal.Y < Settings.MinSurfaceNormalY then
			return false
		end

		local Ground = Hit.Position

		-- Too far off the line the two waypoints define. Catches the canopy overhead and the void below,
		-- neither of which the sample-to-sample step check can see.
		if math.abs(Ground.Y - Point.Y) > Settings.MaxDeviationStuds then
			return false
		end

		if PreviousGround then
			-- A step too big to walk up or down. This is what catches a cliff edge and a tile boundary.
			if math.abs(Ground.Y - PreviousGround.Y) > Settings.MaxStepStuds then
				return false
			end

			-- And something solid standing between the two samples at body height.
			local A = PreviousGround + Vector3.new(0, Settings.BodyStuds, 0)
			local B = Ground + Vector3.new(0, Settings.BodyStuds, 0)
			if (B - A).Magnitude > 0.05 and WorldRaycast(A, B - A, Ignore) then
				return false
			end
		end

		PreviousGround = Ground
	end

	return true
end

-- Greedy string-pull: from each kept waypoint, reach as far ahead as is provably walkable.
local function ShortcutRoute(Waypoints, Settings, Ignore)
	if #Waypoints < 3 then
		return Waypoints, 0
	end

	local Kept = { Waypoints[1] }
	local Index = 1

	while Index < #Waypoints do
		local Limit = math.min(#Waypoints, Index + Settings.Lookahead)
		local Jumped = nil

		-- Furthest first, so the biggest saving wins and the loop moves on quickly.
		for Candidate = Limit, Index + 2, -1 do
			local Walked = 0
			for Step = Index + 1, Candidate do
				Walked += (Waypoints[Step].Position - Waypoints[Step - 1].Position).Magnitude
			end
			local Direct = (Waypoints[Candidate].Position - Waypoints[Index].Position).Magnitude

			if Walked - Direct >= Settings.MinSavingStuds
				and SegmentWalkable(Waypoints[Index].Position, Waypoints[Candidate].Position, Settings, Ignore) then
				Jumped = Candidate
				break
			end
		end

		Index = Jumped or (Index + 1)
		table.insert(Kept, Waypoints[Index])
	end

	return Kept, #Waypoints - #Kept
end

function PathAgent.new(Model, AgentParameters, Options)
	if typeof(Model) ~= "Instance" or not Model:IsA("Model") or not Model.PrimaryPart then
		warn("PathAgent: agent must be a Model with a PrimaryPart - got " .. tostring(Model))
		return nil
	end

	local Humanoid = Model:FindFirstChildOfClass("Humanoid")
	if not Humanoid then
		warn("PathAgent: " .. Model.Name .. " has no Humanoid")
		return nil
	end

	Options = Options or {}

	local Spacing = tonumber(AgentParameters and AgentParameters.WaypointSpacing) or math.huge
	-- Half the spacing at most, and never more than a few studs whatever the spacing is: with
	-- corner-only waypoints the spacing is infinite and a proportional radius would be meaningless.
	local Advance = math.clamp(tonumber(Options.AdvanceStuds) or 4, 1, math.min(6, Spacing * 0.5))

	local self = setmetatable({
		_model = Model,
		_humanoid = Humanoid,
		_parameters = AgentParameters,
		_status = SimplePath.StatusType.Idle,
		_waypoints = nil,
		_index = 2,
		_ordered = nil,
		_path = nil,
		_connection = nil,
		_blockedConnection = nil,
		_visuals = {},
		_destroyed = false,

		_advance = Advance,
		_reissueSeconds = math.max(0.5, tonumber(Options.ReissueSeconds) or 2),
		_timeVariance = math.max(0, tonumber(Options.TimeVariance) or 0.07),
		-- Displacement-based, exactly like WorkerService's own check and for the same reason: a rig
		-- walking a long way round is not stuck, and a per-waypoint timer cannot tell the difference
		-- once legs are corner-to-corner.
		_stuckStuds = math.max(0.5, tonumber(Options.StuckStuds) or 2),
		_stuckSeconds = math.max(0.5, tonumber(Options.StuckSeconds) or 3),

		_lastRun = 0,
		_lastMove = 0,
		_progressPoint = nil,
		_progressClock = 0,

		-- OFF unless a caller opts in or the workspace attribute is set. Read per route rather than
		-- cached, so it can be flipped live alongside the visualiser.
		_shortcut = Options.Shortcut == true,
		_shortcutSettings = (function()
			local Merged = {}
			for Key, Value in pairs(SHORTCUT_DEFAULTS) do
				Merged[Key] = tonumber(Options[Key]) or Value
			end
			return Merged
		end)(),
		-- Kept only when a shortcut actually changed something, so the visualiser can draw the route
		-- Roblox returned against the one being walked.
		_originalWaypoints = nil,

		Visualize = false,
		LastReason = nil,
	}, PathAgent)

	self._events = {
		Reached = Instance.new("BindableEvent"),
		WaypointReached = Instance.new("BindableEvent"),
		Blocked = Instance.new("BindableEvent"),
		Error = Instance.new("BindableEvent"),
	}

	self.Reached = self._events.Reached.Event
	self.WaypointReached = self._events.WaypointReached.Event
	self.Blocked = self._events.Blocked.Event
	self.Error = self._events.Error.Event

	return self
end

local function Fail(self, Reason)
	self.LastReason = Reason
	-- DESTROYED MID-ROUTE (v3.9.360, live error "PathAgent:485: attempt to index nil with 'Error'"):
	-- GoTo yields in ComputeAsync, and a worker removed during that wait has its agent Destroyed -
	-- which nils _events - before the failure lands here. Nobody is listening to a destroyed agent.
	if self._destroyed or not self._events then
		return false, Reason
	end
	self._events.Error:Fire(Reason)
	return false, Reason
end

local function StopFollowing(self)
	if self._connection then
		self._connection:Disconnect()
		self._connection = nil
	end
	if self._blockedConnection then
		self._blockedConnection:Disconnect()
		self._blockedConnection = nil
	end
	if self._path then
		pcall(function()
			self._path:Destroy()
		end)
		self._path = nil
	end
	self._waypoints = nil
	self._ordered = nil
	self._status = SimplePath.StatusType.Idle
	ClearVisuals(self)
end

-- One step of the follower. The whole point of this module is in here: the next waypoint is ordered
-- while the rig is still moving toward the current one, so it steers through a corner instead of
-- arriving at it.
local function Step(self)
	if self._destroyed or not self._waypoints then
		return
	end

	local Root = self._model.PrimaryPart
	if not Root or not self._model.Parent or not self._humanoid.Parent then
		StopFollowing(self)
		return
	end

	local Now = os.clock()

	if self._index > #self._waypoints then
		local Final = self._waypoints[#self._waypoints]
		StopFollowing(self)
		self._events.Reached:Fire(self._model, Final)
		return
	end

	local Waypoint = self._waypoints[self._index]

	-- Ordered once per waypoint, then refreshed on ReissueSeconds so a leg longer than MoveTo's own
	-- 8 second give-up does not silently stop halfway.
	if self._ordered ~= self._index or (Now - self._lastMove) >= self._reissueSeconds then
		self._humanoid:MoveTo(Waypoint.Position)
		self._ordered = self._index
		self._lastMove = Now
	end

	-- Horizontal only: waypoints sit on the floor and a humanoid's root does not.
	local Flat = Vector3.new(
		Waypoint.Position.X - Root.Position.X, 0, Waypoint.Position.Z - Root.Position.Z)

	if Flat.Magnitude <= self._advance then
		-- ONE waypoint per step, never a sweep. Advancing several at once is what turns a smoothing
		-- pass into a jitter.
		self._events.WaypointReached:Fire(self._model, Waypoint, self._waypoints[self._index + 1])
		self._index += 1
		self._progressPoint = Root.Position
		self._progressClock = Now
		return
	end

	-- Stuck: moving less than StuckStuds in StuckSeconds. Reported rather than acted on - the caller
	-- knows whether the answer is a new route, a different target or a teleport home.
	local ProgressPoint = self._progressPoint or Root.Position
	if (Root.Position - ProgressPoint).Magnitude >= self._stuckStuds then
		self._progressPoint = Root.Position
		self._progressClock = Now
	elseif (Now - self._progressClock) >= self._stuckSeconds then
		StopFollowing(self)
		Fail(self, SimplePath.ErrorType.AgentStuck)
	end
end

function PathAgent:GoTo(Position)
	if self._destroyed then
		return false, nil
	end

	local Root = self._model.PrimaryPart
	if not Root or not self._model.Parent then
		return false, nil
	end

	local Now = os.clock()
	if (Now - self._lastRun) < self._timeVariance then
		-- NOT a dead end. See the note at the top: callers must not read this as unreachable.
		return Fail(self, SimplePath.ErrorType.LimitReached)
	end
	self._lastRun = Now

	StopFollowing(self)

	local Created, Path = pcall(function()
		return PathfindingService:CreatePath(self._parameters)
	end)
	if not Created or not Path then
		return Fail(self, SimplePath.ErrorType.ComputationError)
	end

	local Computed = pcall(function()
		Path:ComputeAsync(Root.Position, Position)
	end)

	-- Roblox's own answer, kept for diagnostics (v3.9.218): the ErrorType below folds every refusal into
	-- ComputationError, which hides whether the START (NoPath / ClosestOutOfRange) or the END
	-- (ClosestNoPath) was the problem. WorkerService prints it in its IDLE / RESET warnings.
	self.LastPathStatus = Computed and tostring(Path.Status):gsub("Enum%.PathStatus%.", "") or "ComputeAsyncErrored"

	-- Destroyed while ComputeAsync yielded (see Fail): drop the route rather than start walking a dead
	-- agent and leaving its Path and Blocked connection behind.
	if self._destroyed then
		pcall(function()
			Path:Destroy()
		end)
		return false, nil
	end

	if not Computed or Path.Status ~= Enum.PathStatus.Success then
		pcall(function()
			Path:Destroy()
		end)
		return Fail(self, SimplePath.ErrorType.ComputationError)
	end

	local Waypoints = Path:GetWaypoints()
	self._originalWaypoints = nil

	-- Trimmed AFTER Roblox has answered and BEFORE anything is walked, so a refused shortcut costs
	-- nothing but the raycasts and the rig walks the route it would have walked anyway.
	if #Waypoints >= 3 and (self._shortcut or workspace:GetAttribute(SHORTCUT_ATTRIBUTE) == true) then
		local Ignore = { self._model }
		local VisualFolder = workspace:FindFirstChild(VISUAL_FOLDER_NAME)
		if VisualFolder then
			table.insert(Ignore, VisualFolder)
		end

		local Ok, Trimmed, Removed = pcall(ShortcutRoute, Waypoints, self._shortcutSettings, Ignore)
		if Ok and Trimmed and Removed > 0 then
			self._originalWaypoints = Waypoints
			Waypoints = Trimmed
		end
	end

	if #Waypoints < 2 then
		pcall(function()
			Path:Destroy()
		end)
		-- Already standing there. Not an error worth a route, and not a failure worth a reason.
		return Fail(self, SimplePath.ErrorType.ComputationError)
	end

	-- The server drives this rig, so the server should own it. Roblox hands an unowned assembly to
	-- whichever player is nearest and that client then simulates it while the server also does - the
	-- two disagree constantly, which is its own stutter. Re-pinned per route because anything that
	-- re-forms the assembly (equipping a tool, a respawned part) reverts it to automatic.
	pcall(function()
		Root:SetNetworkOwner(nil)
	end)

	self._path = Path
	self._waypoints = Waypoints
	-- Waypoint 1 is where the rig already stands.
	self._index = 2
	self._ordered = nil
	self._lastMove = 0
	self._progressPoint = Root.Position
	self._progressClock = Now
	self._status = SimplePath.StatusType.Active
	self.LastReason = nil

	self._blockedConnection = Path.Blocked:Connect(function(BlockedIndex)
		-- GUARDED THE SAME WAY Step IS, and for a reason that is not obvious: DISCONNECTING IS NOT
		-- ENOUGH. Roblox signals are DEFERRED, so an invocation already queued this frame still runs
		-- after :Disconnect(). StopFollowing disconnects and then Destroy nils self._events, so a
		-- Blocked that fired in the same frame as a teardown lands here with _events gone and throws
		-- "attempt to index nil with 'Blocked'".
		--
		-- THAT WAS THE MOST COMMON SERVER ERROR IN THE GAME: 1,804 occurrences on the error report Marc
		-- pulled, first seen Sep 5, top of the list by count. Agents are torn down and rebuilt per route,
		-- so the window is hit constantly.
		--
		-- IT WAS ONLY EVER NOISE, and that is worth recording so nobody credits this with fixing a
		-- behaviour bug: NOTHING SUBSCRIBES TO Agent.Blocked. Swept the place - WorkerService,
		-- GoldFarmerService and everything else ignore it, the only other listener being SimplePath's own
		-- internal one. The throw happened inside a signal handler, where the scheduler swallows it, so
		-- no worker ever changed behaviour because of it. It filled the log and nothing more.
		if self._destroyed or not self._events then
			return
		end

		-- Reported, never jumped. Both rig types disable jumping on purpose: a jump at the plot edge
		-- is how one ends up in the sea, which is exactly what SimplePath's JUMP_WHEN_STUCK would do.
		if BlockedIndex >= self._index then
			self._events.Blocked:Fire(self._model, self._waypoints and self._waypoints[BlockedIndex])
		end
	end)

	DrawVisuals(self)

	self._connection = RunService.Heartbeat:Connect(function()
		Step(self)
	end)

	return true, nil
end

-- A plain MoveTo for the last few studs, GROUND-CHECKED BEFORE IT IS ISSUED (v3.9.70).
--
-- THE OLD COMMENT CLAIMED IT WAS "safe by definition: the path just proved that ground is standable",
-- and that is true of the use it was written for - finishing a route the follower has already walked.
-- It is FALSE of the use that actually shipped. GoldFarmerService calls this from inside its
-- `elseif PathAgent.IsUnreachable(Reason)` branch, which is precisely the case where no path proved
-- anything: the navmesh had just refused a route. So whenever a tree was refused and sat within
-- Reach * 2 (18 studs), the farmer blind-walked at it - and on an island of terraces that means
-- stepping off an edge instead of going round to the ramp. Falling failed the trip, three failed
-- trips triggered the rescue, and the rescue teleporting him back to the well is what read as
-- "spawning randomly". Marc reported both halves of that as one bug.
--
-- SegmentWalkable is the same conservative check the Shortcut pass uses, and it is conservative in
-- the right direction: a hole, a cliff-sized step, a wall at body height or a canopy overhead all
-- refuse, and every uncertain answer is a no. So a direct move is now only ever issued along ground
-- that was actually measured, which makes the 18 studs safe rather than hopeful.
--
-- RETURNS FALSE WHEN IT REFUSES, so a caller can treat it as the failure it is instead of assuming
-- the rig is on its way.
--
-- Still refused while a route is running, so it can never fight the follower for the same humanoid.
function PathAgent:MoveDirect(Position)
	if self._destroyed or self:IsMoving() or not self._humanoid.Parent then
		return false
	end

	local Root = self._model
		and (self._model.PrimaryPart or self._model:FindFirstChild("HumanoidRootPart"))

	-- No root to measure from is itself an uncertain answer, and those are refusals.
	if not Root then
		return false
	end

	local Ignore = { self._model }
	local VisualFolder = workspace:FindFirstChild(VISUAL_FOLDER_NAME)
	if VisualFolder then
		table.insert(Ignore, VisualFolder)
	end

	local Settings = self._shortcutSettings

	-- BOTH ENDS DROPPED TO THE GROUND FIRST, and this is not optional.
	--
	-- SegmentWalkable was written for PATH WAYPOINTS, which Roblox returns at ground level, and its
	-- MaxDeviationStuds check measures how far the ground strays from the line between the two points
	-- it is given. Handed a HumanoidRootPart instead - which floats about three studs up - every single
	-- sample reads three studs below the line and the whole segment is refused. Measured exactly that:
	-- two studs ahead on flat ground came back REFUSED until these two raycasts were added.
	local function GroundAt(Point)
		local Hit = WorldRaycast(
			Point + Vector3.new(0, Settings.ProbeUpStuds, 0),
			Vector3.new(0, -(Settings.ProbeUpStuds + Settings.ProbeDownStuds), 0),
			Ignore)
		return Hit and Hit.Position or nil
	end

	local FromGround = GroundAt(Root.Position)
	local ToGround = GroundAt(Position)

	-- Nothing under one of the ends is a hole or thin air, and uncertain answers are refusals.
	if not FromGround or not ToGround then
		return false
	end

	local Ok, Walkable = pcall(SegmentWalkable, FromGround, ToGround, Settings, Ignore)
	if not Ok or not Walkable then
		return false
	end

	self._humanoid:MoveTo(Position)
	return true
end

function PathAgent:Stop()
	if self._destroyed or self._status ~= SimplePath.StatusType.Active then
		return
	end
	StopFollowing(self)
end

function PathAgent:IsMoving()
	return not self._destroyed and self._status == SimplePath.StatusType.Active
end

-- How far is left: root to the next waypoint, then along the rest of the route. WorkerService sizes its
-- give-up timer from this (v3.9.275) rather than a flat clock that a far node could never beat.
function PathAgent:GetRemainingStuds()
	local Root = self._model and self._model.PrimaryPart
	if self._destroyed or not self._waypoints or not Root then
		return nil
	end

	local Total = 0
	local Previous = Root.Position
	for Index = math.max(2, self._index), #self._waypoints do
		local Point = self._waypoints[Index].Position
		Total += (Point - Previous).Magnitude
		Previous = Point
	end
	return Total
end

function PathAgent:SetVisualize(Enabled)
	if self._destroyed then
		return
	end
	self.Visualize = Enabled == true
	if self.Visualize then
		DrawVisuals(self)
	else
		ClearVisuals(self)
	end
end

function PathAgent:Destroy()
	if self._destroyed then
		return
	end
	StopFollowing(self)
	self._destroyed = true

	for _, Event in pairs(self._events) do
		Event:Destroy()
	end
	self._events = nil
end

return PathAgent
