-- GoldFarmerService.luau
-- The Golden Farmer: fills his bucket at the well, walks to a tree, gilds it, and walks back.
--
-- The return trip is deliberate rather than incidental. He could gild continuously from a standing
-- start, but then he is a spawner with legs; the walk back to the well is what makes the plot feel
-- worked rather than processed.
--
-- Gold lives as an IsGold attribute on the node, so the server owns it, every player sees the same
-- trees, and ResourceNodeService can read it when deciding a drop.
--
-- API:
--   GoldFarmerService.Start()

local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")
local PhysicsService = game:GetService("PhysicsService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local GameFolder = script:FindFirstAncestor("GAME")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local GoldFarmerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("GoldFarmerConfig"))
-- For the COLLISION GROUP NAMES only. Those are shared with the workers and there must be exactly one
-- spelling of each - see the note in Start.
local WorkerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("WorkerConfig"))
local ResourceNodeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))
local PathAgent = require(Shared:WaitForChild("GAME"):WaitForChild("Workers"):WaitForChild("PathAgent"))

local GoldFarmerService = {}

local IsStarted = false
local Farmers = {}

local function GetPlotFolders(Player)
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(Player.Name)
	return Plot, Plot and Plot:FindFirstChild("Land")
end

local function GetWell(Player)
	local _, Land = GetPlotFolders(Player)
	local Tile = Land and Land:FindFirstChild(GoldFarmerConfig.WellCoords)
	return Tile and Tile:FindFirstChild(GoldFarmerConfig.WellModelName)
end

-- Open ground beside the well, ON the ground, for spawning him and for rescuing him (v3.9.33).
--
-- BOTH CALLERS USED TO OFFSET FROM THE WELL'S PIVOT, and the pivot is its BOUNDING BOX CENTRE. The
-- well model is 10.4 studs tall, so its centre sits about 5 studs above the ground it stands on, and
-- "pivot + 4 studs up" therefore dropped him NINE STUDS IN THE AIR - measured, not estimated.
--
-- That is what wedged him, and the loop it made was self-sustaining: PathfindingService has no
-- walkable start point for a rig in mid-air, so ComputeAsync answered NoPath, so every trip failed,
-- so NoteTrip called the rescue, which put him back in exactly the same mid-air spot. Measured over
-- 40 seconds live, his X and Z never changed by a fraction of a stud while his Y sawtoothed between
-- 3.1 and 6.5 - the rescue firing over and over, re-dropping him before he could even land.
--
-- THE HEIGHT WAS THE WHOLE BUG, but the direction was the next one waiting: a fixed +Z world offset
-- is meaningless on an island that is rotated per player (this one sits at 120 degrees), so which
-- side of the well it picked was luck. The ring below asks the ground instead.
--
-- OUTWARD FROM WHERE HE ALREADY IS FIRST, then alternating around the ring, so a rescue nudges him
-- clear rather than flinging him to the far side of the well.
local function WellStandPosition(Well, Rig, From)
	local Pivot, Size = Well:GetBoundingBox()
	local Standoff = math.max(Size.X, Size.Z) / 2
		+ (tonumber(GoldFarmerConfig.WellStandoffPadding) or 3.5)

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Exclude
	-- His own rig, or the ray meets his head on the way down and "grounds" him where he already is.
	Params.FilterDescendantsInstances = { Rig }
	Params.IgnoreWater = true
	-- The same rule the buy pads settled on: every grass and foliage part here is CanCollide = false,
	-- and a ray that treats them as ground stands him on a bush.
	Params.RespectCanCollide = true

	local Facing = From and Vector3.new(From.X - Pivot.X, 0, From.Z - Pivot.Z) or Vector3.zero
	local Base = Facing.Magnitude > 0.5 and math.atan2(Facing.Z, Facing.X) or 0

	for Step = 0, 7 do
		local Angle = Base + math.rad(((Step + 1) // 2) * 45 * (Step % 2 == 0 and 1 or -1))
		local X = Pivot.X + math.cos(Angle) * Standoff
		local Z = Pivot.Z + math.sin(Angle) * Standoff

		-- Cast from above the well itself, so its roof is never the thing found.
		local Hit = workspace:Raycast(
			Vector3.new(X, Pivot.Y + (Size.Y / 2) + 20, Z),
			Vector3.new(0, -300, 0),
			Params
		)

		if Hit then
			-- Clearance enough to settle, not enough to fall. A rig's root rides about 3 studs above
			-- its feet, so this is "standing", not "dropped".
			return Vector3.new(X, Hit.Position.Y
				+ (tonumber(GoldFarmerConfig.WellStandClearance) or 3.5), Z)
		end
	end

	-- No ground anywhere around the well. Nothing sane is left to pick, and the pivot at least keeps
	-- him near the plot rather than wherever he was wedged.
	return nil
end

-- The nearest tree that is not already gold.
--
-- Nearest rather than random, so he works outward from the well instead of criss-crossing the plot -
-- which looks purposeful and keeps his trips short.
-- State is optional so the search can be reasoned about on its own, but the cooldown table is the
-- whole point of passing it: NEAREST-ONLY is a trap when the nearest thing cannot be reached.
--
-- MEASURED on the authored island once most trees were gilded: 6 eligible trees, the nearest 59.9
-- studs away and NoPath at stock pathfinding parameters, 3 of the other 5 perfectly reachable. He
-- picked the unreachable one, spent the full 25s walk timeout failing to path to it, returned, and
-- UpgradesService, resolved LAZILY: it pulls in InventoryService, which reaches back across the GAME
-- folder, so requiring it at load time risks a cycle.
local CachedUpgradesService = nil

local function GetUpgradesService()
	if CachedUpgradesService == nil then
		local GameFolder = script:FindFirstAncestor("GAME")
		local Progression = GameFolder and GameFolder:FindFirstChild("Progression")
		local Module = Progression and Progression:FindFirstChild("UpgradesService")
		CachedUpgradesService = Module and require(Module) or false
	end

	return CachedUpgradesService or nil
end

-- picked the same one again - standing at the well playing the walk animation indefinitely while three
-- reachable trees waited. Cooling a refused tree is what lets the search move past it.
-- How many of this player's nodes are currently gilded.
--
-- Nothing counted these before the Max Gold Trees upgrade existed, so gold was UNCAPPED - the farmer
-- gilded every tree it could reach. Introducing a cap is a real change to how it behaves, not just
-- exposing a number that was already there.
local function CountGoldTrees(Land)
	local Count = 0
	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("Model") and Descendant:GetAttribute("IsGold") then
			Count += 1
		end
	end
	return Count
end

-- The same count, BROKEN DOWN BY CATEGORY, plus which categories have anything left to gild.
--
-- Both halves are needed together: the counts drive the per-category caps, and the availability drives
-- the spillover - a share belonging to a category with no nodes has to be handed to one that has some,
-- or a player with no stone yet would be capped below their upgrade.
local function SurveyGold(Land)
	local Gilded, Available = {}, {}

	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("Model") then
			local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Descendant)
			local Entry = NodeName and ResourceNodeUtils.GetEntry(NodeName)
			local Category = Entry and Entry.Category

			if Category and GoldFarmerConfig.GildCategories[Category] then
				if Descendant:GetAttribute("IsGold") then
					Gilded[Category] = (Gilded[Category] or 0) + 1
					Available[Category] = true
				elseif ResourceNodeUtils.IsLiveNodeInstance(Descendant) then
					Available[Category] = true
				end
			end
		end
	end

	return Gilded, Available
end

local function FindTree(Player, From, State)
	local _, Land = GetPlotFolders(Player)
	if not Land then
		return nil
	end

	-- At the cap the farmer simply finds nothing to do and idles, which is the same path it already
	-- takes when every tree is gilded - so no new behaviour is needed for the limit itself.
	local Upgrades = GetUpgradesService()
	local Limit = Upgrades and tonumber(Upgrades.GetValue(Player, "MaxGoldTrees")) or nil
	if Limit and CountGoldTrees(Land) >= Limit then
		return nil
	end

	-- PER-CATEGORY CAPS, and which categories he should prefer this trip.
	--
	-- Two rules, in order:
	--   a category at its own cap is out, even if the overall total has room;
	--   a category he has just done SwitchAfterInARow of is deprioritised, so he moves on.
	--
	-- The streak rule is a PREFERENCE, not a ban: if nothing else is available he carries on with the
	-- same category rather than standing idle next to a plot full of ungilded trees.
	local Gilded, Available = SurveyGold(Land)
	local Caps = GoldFarmerConfig.GetCategoryCaps(Limit or math.huge, Available)

	local Streak = State and State.GildStreak
	local StreakCategory = State and State.GildStreakCategory
	local SwitchAfter = math.max(1, tonumber(GoldFarmerConfig.SwitchAfterInARow) or 3)
	local Deprioritised = (Streak and StreakCategory and Streak >= SwitchAfter) and StreakCategory or nil

	local function HasRoom(Category)
		local Cap = Caps[Category]
		if Cap == nil then
			return false
		end
		return (Gilded[Category] or 0) < Cap
	end

	-- Is there anything at all outside the streak category? Worked out first, so the search below can
	-- decide whether the deprioritisation is affordable.
	local HasAlternative = false
	for Category in pairs(Caps) do
		if Category ~= Deprioritised and HasRoom(Category) and Available[Category] then
			HasAlternative = true
			break
		end
	end

	local Best, BestDistance = nil, math.huge
	local Radius = tonumber(GoldFarmerConfig.SearchRadius) or 200
	local Unreachable = State and State.Unreachable
	local Now = os.clock()

	for _, Descendant in ipairs(Land:GetDescendants()) do
		-- RAINBOW NODES ARE OFF LIMITS.
		--
		-- Gilding one would replace a 5x tree with a 2x one, so the farmer would be quietly destroying
		-- value on the islands of the players who paid for the gamepass. Skipped here rather than
		-- handled at paint time so he never even walks to one.
		if Descendant:IsA("Model") and not Descendant:GetAttribute("IsGold")
			and not Descendant:GetAttribute("IsRainbow")
			and (not Unreachable or (Unreachable[Descendant] or 0) <= Now) then
			local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Descendant)
			if NodeName and ResourceNodeUtils.IsInteractive(NodeName)
				and ResourceNodeUtils.IsLiveNodeInstance(Descendant) then
				-- WHICH CATEGORIES CAN BE GILDED, from config rather than hardcoded here.
				--
				-- And only a WHOLE node. A half-chopped tree has already lost its canopy, so the gold
				-- would land on a stump-in-progress and the sparkles would have nowhere to sit.
				local Entry = ResourceNodeUtils.GetEntry(NodeName)
				local State = tonumber(Descendant:GetAttribute("ResourceState")) or 0
				local Category = Entry and Entry.Category
				local Allowed = Category and HasRoom(Category)

				-- Skipped only while there is somewhere else to go.
				if Allowed and Category == Deprioritised and HasAlternative then
					Allowed = false
				end

				if Allowed and State <= 0 then
					local Ok, Position = pcall(function()
						return Descendant:GetPivot().Position
					end)
					if Ok then
						local Distance = (Position - From).Magnitude
						if Distance < BestDistance and Distance <= Radius then
							Best, BestDistance = Descendant, Distance
						end
					end
				end
			end
		end
	end

	return Best
end

-- WALK TARGETS ON THE GROUND (v3.9.475) [Marc: "why the movement of the gold farmer is laggy and always
-- respawns and the walking animation bugs out when stationary"].
--
-- Both targets were built from a BOUNDING-BOX CENTRE - the well's and each node's - and a centre floats:
-- the well's sits 5.1 studs above the ground it stands on, a tree's 4 to 16. PathfindingService only
-- snaps a destination that is close to the floor. MEASURED from the spot he was stuck in, the same ring
-- point beside the well routes at 0, 1, 2 and 3 studs up and answers NoPath from 4 up - so whenever the
-- trip home started on the wrong side of the well every attempt was refused, he stood still with his
-- legs going, three refusals made three failed trips, and the rescue teleported him to the well. That
-- was the "respawn". v3.9.33 fixed exactly this height for the SPAWN and the RESCUE (WellStandPosition);
-- the everyday walk target kept the old centre.
--
-- Down onto whatever is solid under the point, ignoring him and the model itself (a tree's own canopy is
-- not ground). Believed only within a few studs of the model's base, so a neighbour's roof or canopy can
-- never become the destination; failing that, the base itself, which is where the model meets the floor.
local function OnGround(Point, Model, Rig)
	local Pivot, Size = Model:GetBoundingBox()
	local Base = Pivot.Position.Y - Size.Y / 2

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Exclude
	Params.FilterDescendantsInstances = Rig and { Rig, Model } or { Model }
	Params.IgnoreWater = true
	Params.RespectCanCollide = true

	local Hit = workspace:Raycast(
		Vector3.new(Point.X, Base + Size.Y + 5, Point.Z),
		Vector3.new(0, -(Size.Y + 30), 0),
		Params
	)
	if Hit and Hit.Normal.Y > 0.5 and math.abs(Hit.Position.Y - Base) <= 4 then
		return Vector3.new(Point.X, Hit.Position.Y, Point.Z)
	end
	return Vector3.new(Point.X, Base, Point.Z)
end

-- The spot to stand in to water a node: BESIDE it, never its own centre (v3.9.33).
--
-- WalkTo used to be handed the node's PIVOT, and for a tree that is close enough to the trunk's base
-- to be walkable. FOR A ROCK IT IS INSIDE SOLID STONE, and PathfindingService will not route to a
-- point with no walkable ground under it, so every stone trip answered NoPath.
--
-- MEASURED over the 40 nearest ungilded nodes on the authored island:
--   Wood   26 of 28 reachable at the pivot   <- why this was invisible until stone was added
--   Stone   2 of 12 reachable at the pivot
--   Either, at a standoff beside it: 40 of 40, and 60 of 60 over a wider sample
--
-- Same shape as the well standoff below, and for the same reason it was written there: approached
-- from the side he is ALREADY on, so he stops short of the node rather than walking through it.
local function NodeApproachPosition(Node, From, Rig)
	local Pivot, Size = Node:GetBoundingBox()
	local Standoff = math.max(Size.X, Size.Z) / 2
		+ (tonumber(GoldFarmerConfig.NodeStandoffPadding) or 2)

	local Approach = Vector3.new(From.X - Pivot.Position.X, 0, From.Z - Pivot.Position.Z)
	if Approach.Magnitude < 0.5 then
		Approach = Vector3.new(0, 0, 1)
	end

	-- On the floor, not at the node's middle height (v3.9.475) - see OnGround.
	return OnGround(Pivot.Position + (Approach.Unit * Standoff), Node, Rig)
end

local function PlayAnimation(State, Name)
	local Track = State.Tracks and State.Tracks[Name]
	if not Track or State.Playing == Name then
		return
	end

	for TrackName, Other in pairs(State.Tracks) do
		if TrackName ~= Name and Other.IsPlaying then
			Other:Stop(0.15)
		end
	end

	Track:Play(0.15)
	State.Playing = Name
end

-- Walks there and reports whether he arrived.
--
-- PATHFINDING, not a straight MoveTo. I originally used MoveTo on the grounds that the plot is flat
-- and open - it is not: it has edges, water and gaps between tiles, and MoveTo happily walked him
-- straight off a cliff because it has no idea the ground ends.
--
-- AgentCanJump is false so he never launches himself at a gap, and the path is recomputed on failure
-- rather than trusted once: tiles unlock and nodes come and go while he is walking.
--
-- ROUTE FOLLOWING IS SimplePath's JOB NOW (Shared.GAME.Workers.PathAgent). This used to own a
-- hand-written waypoint follower; the library walks the route and this only decides WHERE to go, when
-- to give up, and when he has arrived.
--
-- ARRIVAL IS STILL DECIDED HERE, by flat distance, and deliberately not by SimplePath's Reached event.
-- Reached means "stood on the final waypoint"; what this cares about is being within ReachStuds of the
-- well or the tree, which is a looser and earlier answer. Waiting for Reached would walk him into the
-- trunk he is about to water.
--
-- ReachOverride (v3.9.34) lets the WELL trip ask for a smaller number than a tree trip. 9 studs is
-- right for a tree - it stops him walking into the trunk - and far too generous for the well, where
-- it let him call himself arrived without ever getting near it. See WellReachStuds.
local function WalkTo(State, Position, Timeout, ReachOverride)
	local Root = State.Root
	local Agent = State.Agent
	if not State.Humanoid or not Root then
		return false
	end

	local Deadline = os.clock() + (Timeout or 25)
	local Reach = tonumber(ReachOverride) or tonumber(GoldFarmerConfig.ReachStuds) or 9
	-- Floor on how often a new route may be asked for. SimplePath rate-limits Run internally on its own
	-- TIME_VARIANCE and answers LimitReached, so hammering it every frame would burn the call and get
	-- nothing; this keeps the retries meaningful.
	local RetrySeconds = math.max(0.1, tonumber(GoldFarmerConfig.RepathSeconds) or 0.5)

	local function Arrived()
		local Flat = Vector3.new(Position.X - Root.Position.X, 0, Position.Z - Root.Position.Z)
		return Flat.Magnitude <= Reach
	end

	if not Agent then
		-- No agent means PathAgent refused this rig at spawn. Standing still beats walking blind: a
		-- straight MoveTo across this island is what used to put him in the sea.
		return false
	end

	local NextAttempt = 0
	-- WALKING BUT NOT MOVING - detector 1 of the two described in GoldFarmerConfig. Measured from the
	-- last point he made real ground on rather than from the start of the trip, so a long route keeps
	-- resetting it and only an actual halt lets it run out.
	local StuckStuds = math.max(0.5, tonumber(GoldFarmerConfig.StuckProgressStuds) or 2)
	local StuckSeconds = math.max(1, tonumber(GoldFarmerConfig.StuckSeconds) or 6)
	local ProgressAt = Root.Position
	local ProgressClock = os.clock()

	-- Consecutive refusals. A destination the navmesh has no route to will refuse every time, so
	-- burning the whole 25s deadline on it only delays finding that out - and the caller has other
	-- trees it could be walking to in the meantime.
	local Refusals = 0
	local MaxRefusals = math.max(1, math.floor(tonumber(GoldFarmerConfig.UnreachableAttempts) or 3))

	-- THE LEGS FOLLOW THE BODY (v3.9.475). Walk used to be started BEFORE this was called and left on
	-- whatever happened, so every pause in a trip - the route being computed, a refusal, the retries before
	-- a trip was written off - was spent standing still with the legs going. MEASURED: 38 of 95 samples
	-- with Walk playing had him stationary. Now it is read off his actual speed, with a gap between the two
	-- thresholds so it cannot flicker at the changeover.
	local Walking = false
	local function Animate()
		local Velocity = Root.AssemblyLinearVelocity
		local Speed = Vector3.new(Velocity.X, 0, Velocity.Z).Magnitude
		if Walking then
			Walking = Speed > 0.6
		else
			Walking = Speed > 1.5
		end
		PlayAnimation(State, Walking and GoldFarmerConfig.Animations.Walk or GoldFarmerConfig.Animations.Idle)
	end

	while os.clock() < Deadline do
		if not State.Alive or not Root.Parent then
			Agent:Stop()
			return false
		end

		if Arrived() then
			Agent:Stop()
			-- HE FINISHES THE STEP before the caller pours or rests (v3.9.475). Arrival is called up to
			-- ReachStuds out, and stopping the route does not stop the humanoid - it carries on to the last
			-- waypoint it was ordered to, and was measured sliding with the splash or idle already playing.
			-- Waited out here with the legs still going, for at most a second.
			local SettleBy = os.clock() + 1
			repeat
				Animate()
				RunService.Heartbeat:Wait()
			until not Walking or os.clock() >= SettleBy or not Root.Parent
			return true
		end

		-- Only when he is NOT already walking a route. Asking while one is running would throw away a
		-- perfectly good path and recompute it, which is both the expensive half of pathfinding and the
		-- reason a rig hitches at every recompute.
		if not Agent:IsMoving() and os.clock() >= NextAttempt then
			NextAttempt = os.clock() + RetrySeconds
			local Started, Reason = Agent:GoTo(Position)

			-- Unreachable is NOT fatal here, unlike for a worker: tiles unlock and nodes come and go
			-- while he walks, so the destination can become reachable during the same trip. He keeps
			-- retrying until the deadline rather than giving up on the first refusal.
			if Started then
				Refusals = 0
			elseif PathAgent.IsUnreachable(Reason) then
				-- THE CLOSE-RANGE FALLBACK, and it is only a fallback now (v3.9.70).
				--
				-- This used to issue MoveDirect unconditionally inside Reach * 2 and assume it worked.
				-- MoveDirect was a bare Humanoid:MoveTo whose safety argument was "the path just proved
				-- this ground is standable" - which is exactly what has NOT happened here: we are in this
				-- branch because the navmesh refused a route. So a tree on the terrace below, 18 studs
				-- away, got a blind straight walk over the edge instead of a route round to the ramp.
				--
				-- MoveDirect now measures the ground first and RETURNS FALSE when it will not do, so a
				-- refusal is counted like any other and he moves on to a tree he can actually reach
				-- rather than walking into the sea and being rescued.
				local Flat = Vector3.new(
					Position.X - Root.Position.X, 0, Position.Z - Root.Position.Z)
				local Walked = Flat.Magnitude <= Reach * 2 and Agent:MoveDirect(Position)

				if not Walked then
					Refusals += 1
					if Refusals >= MaxRefusals then
						Agent:Stop()
						return false
					end
				end
			end
		end

		if (Root.Position - ProgressAt).Magnitude >= StuckStuds then
			ProgressAt = Root.Position
			ProgressClock = os.clock()
		elseif os.clock() - ProgressClock >= StuckSeconds then
			Agent:Stop()
			return false
		end

		Animate()
		RunService.Heartbeat:Wait()
	end

	Agent:Stop()
	return false
end

-- Puts him back at the well if he ends up somewhere he cannot walk out of.
--
-- Pathfinding should stop him leaving the island, but a rig that DOES get out - shoved by a player,
-- caught by a spawning tile - is stuck forever with no error to find. A worker standing in the sea
-- looks broken and silently stops working.
-- Back to open ground beside the well: the one recovery both stuck detectors and KeepOnPlot share.
--
-- The well rather than "the nearest walkable point", because the nearest walkable point is exactly
-- what a wedged rig cannot work out - the navmesh answers NoPath from where he is standing, which is
-- how he got into this state. The well is somewhere he is known to be able to path from, since he
-- spawns there.
local function ReturnToWell(Player, State)
	local Well = GetWell(Player)
	local Root = State.Root
	if not Well or not Root or not Root.Parent then
		return false
	end

	-- The route dies with the teleport. A live SimplePath is still walking waypoints measured from
	-- where he WAS, so leaving it running marches him straight back to the spot he was rescued from;
	-- the next WalkTo builds a fresh one from where he now stands.
	if State.Agent then
		State.Agent:Stop()
	end

	Root.AssemblyLinearVelocity = Vector3.zero
	-- Falls back to the old behaviour only if the ring finds no ground at all, which would mean the
	-- well is standing on nothing.
	State.Rig:PivotTo(CFrame.new(
		WellStandPosition(Well, State.Rig, Root.Position)
			or (Well:GetPivot().Position + Vector3.new(0, 4, 6))
	))
	State.FailedTrips = 0
	-- A tree he could not reach from a spot he was stuck in tells you nothing about whether he can
	-- reach it from the well, and holding those cooldowns would send him idle for the next 45 seconds
	-- having just been given a working start.
	table.clear(State.Unreachable)
	return true
end

local function KeepOnPlot(Player, State)
	local Root = State.Root
	if not Root or not Root.Parent then
		return false
	end

	local Well = GetWell(Player)
	if not Well then
		return false
	end

	local WellPosition = Well:GetPivot().Position

	-- Below the island, or a long way from the well he is supposed to be working around.
	local TooLow = Root.Position.Y < (WellPosition.Y - 25)
	local TooFar = (Vector3.new(Root.Position.X, 0, Root.Position.Z)
		- Vector3.new(WellPosition.X, 0, WellPosition.Z)).Magnitude > ((tonumber(GoldFarmerConfig.SearchRadius) or 200) + 60)

	if not TooLow and not TooFar then
		return false
	end

	return ReturnToWell(Player, State)
end

-- One failed trip is ordinary - a tree behind a locked tile, a node felled while he walked. Several in
-- a row is not: it means the refusal is coming from where he is STANDING rather than from where he is
-- trying to go, which is the shape of every wedge.
--
-- MEASURED: PathfindingService returns NoPath for any route computed from inside a trunk, so a farmer
-- who ends up in one is refused instantly on every attempt - too fast for WalkTo's progress timer to
-- ever see, since he is not walking at all.
local function NoteTrip(Player, State, Arrived)
	if Arrived then
		State.FailedTrips = 0
		return
	end

	State.FailedTrips = (State.FailedTrips or 0) + 1
	if State.FailedTrips >= math.max(1, math.floor(tonumber(GoldFarmerConfig.FailedTripsBeforeReset) or 3)) then
		ReturnToWell(Player, State)
	end
end

-- Writes the bucket count onto his overhead.
--
-- Set on the SERVER: the rig is server-created and replicates, so the label reaches every
-- client without a remote. One fewer moving part than pushing it.
--
-- FULL (v3.9.403) [Marc: "add like a new state for gold farmer to show it can't turn any more resources
-- gold where it has the 3/3 text label"]: at the island's MaxGoldTrees cap the label reads
-- GoldFarmerConfig.FullText in FullGradient instead of the bucket count, and goes back to the count (and
-- its authored gradient, remembered the first time) the moment there is room again.
local function SetOverhead(State, Remaining, Full)
	local Gui = State.Rig and State.Rig:FindFirstChild(GoldFarmerConfig.OverheadGuiName or "CountBBG", true)
	local Label = Gui and Gui:FindFirstChild(GoldFarmerConfig.OverheadLabelName or "TextLabel", true)
	if Label and Label:IsA("TextLabel") then
		local Gradient = Label:FindFirstChildOfClass("UIGradient")
		if Gradient and not State.AuthoredGradient then
			State.AuthoredGradient = Gradient.Color
		end
		if Full then
			Label.Text = GoldFarmerConfig.FullText or "MAX LIMIT"
			if Gradient and GoldFarmerConfig.FullGradient then
				Gradient.Color = GoldFarmerConfig.FullGradient
			end
		else
			Label.Text = tostring(Remaining) .. " / " .. tostring(tonumber(GoldFarmerConfig.TreesPerBucket) or 3)
			if Gradient and State.AuthoredGradient then
				Gradient.Color = State.AuthoredGradient
			end
		end
	end
end

-- The splash, heard at the tree rather than across the island.
--
-- Parented to the tree's own PART, not the model: a Sound on a Model plays globally with no
-- falloff at all, which is the trap the minecart hit in 2.2.8.
local function PlaySplashSound(Tree)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(GoldFarmerConfig.SplashSoundName or "", true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Host = Tree.PrimaryPart or Tree:FindFirstChildWhichIsA("BasePart", true)
	if not Host then
		return
	end

	local Sound = Template:Clone()
	Sound.Volume = tonumber(GoldFarmerConfig.SplashSoundVolume) or 0.5
	Sound.RollOffMode = Enum.RollOffMode.InverseTapered
	Sound.RollOffMinDistance = tonumber(GoldFarmerConfig.SplashSoundMinDistance) or 8
	Sound.RollOffMaxDistance = tonumber(GoldFarmerConfig.SplashSoundMaxDistance) or 45
	Sound.Parent = Host
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
	Sound:Play()
end

-- Is this island at its MaxGoldTrees cap? The same test FindTree and the gild itself apply.
local function AtGoldCap(Player)
	local _, LandFolder = GetPlotFolders(Player)
	local Upgrades = GetUpgradesService()
	local Cap = Upgrades and tonumber(Upgrades.GetValue(Player, "MaxGoldTrees")) or nil
	return LandFolder ~= nil and Cap ~= nil and CountGoldTrees(LandFolder) >= Cap
end

local function RunFarmer(Player, State)
	while State.Alive and Player.Parent do
		-- Checked each cycle: cheaper than a heartbeat watcher, and a stuck farmer is only ever
		-- stuck between trips anyway.
		KeepOnPlot(Player, State)

		local Well = GetWell(Player)
		if not Well then
			task.wait(GoldFarmerConfig.IdleRetrySeconds or 3)
			continue
		end

		-- Beside the well, on the side he is APPROACHING FROM.
		--
		-- A fixed +Z standoff put the target on the far side as often as not, so he walked straight
		-- through the well to reach it - which is what wedged him against the stonework.
		local WellPivot, WellSize = Well:GetBoundingBox()
		local Standoff = math.max(WellSize.X, WellSize.Z) / 2 + 3.5

		local Approach = Vector3.new(
			State.Root.Position.X - WellPivot.Position.X, 0, State.Root.Position.Z - WellPivot.Position.Z)
		if Approach.Magnitude < 0.5 then
			Approach = Vector3.new(0, 0, 1)
		end

		-- On the floor beside it (v3.9.475): the bounding-box centre is 5 studs up, and from some sides
		-- PathfindingService refused every route to it. See OnGround.
		local WellPosition = OnGround(WellPivot.Position + (Approach.Unit * Standoff), Well, State.Rig)

		-- Back to the well first, bucket empty. Skipped when he is already stood there, so the walk
		-- animation does not restart on the spot every cycle.
		--
		-- MEASURED AGAINST THE STANDOFF RING, and the tolerance is the whole bug Marc reported as "the
		-- farmer just refills without going to the well" (v3.9.34).
		--
		-- WellPosition sits on a ring of radius Standoff around the well and always in HIS direction, so
		-- this distance is not "how far to the well" - it is |distanceFromWell - Standoff|, his radial
		-- distance from that ring. Comparing it against the 9-stud tree reach therefore accepted him
		-- anywhere within Standoff + 9 = 16.6 studs of the well centre, and the stonework itself only
		-- reaches 4.1. Measured over 75 seconds of ordinary work he NEVER came closer than 12.4 studs
		-- and spent 0% of his time inside 10 - he had no reason to close the gap, so every refill
		-- happened out in the open. 11 refills observed, 11 of them away from the well.
		--
		-- NOT A TIGHT APPROACH, deliberately. He settles 7.81 studs out against a ring at 7.60 - 0.21
		-- studs of error, measured three times out of three - so WellReachStuds of 3 is over ten times
		-- his actual error. It is loose enough never to strand him and tight enough that he is beside
		-- the well rather than a few paces short of it.
		local WellReach = tonumber(GoldFarmerConfig.WellReachStuds) or 3
		local Flat = Vector3.new(
			WellPosition.X - State.Root.Position.X, 0, WellPosition.Z - State.Root.Position.Z)

		local AtWell = Flat.Magnitude <= WellReach
		if not AtWell then
			-- No Walk here any more: WalkTo plays it while he is actually moving (v3.9.475).
			-- COUNTED, where the answer used to be discarded. Failing to reach the WELL is the clearest
			-- signal of all that the problem is where he is standing: the well is open ground in the
			-- middle of the plot and he walks to it every single cycle.
			AtWell = WalkTo(State, WellPosition, 25, WellReach)
			NoteTrip(Player, State, AtWell)
		end

		-- THE BUCKET IS FILLED AT THE WELL OR NOT AT ALL. The refill used to run whatever the walk
		-- answered - the return value went to NoteTrip and was then dropped - so a trip that timed out
		-- or was refused still topped him up wherever he happened to be standing. That is the other
		-- half of what Marc saw, and it was the far one: refills measured 35 studs out.
		--
		-- Looping rather than refilling cannot strand him: NoteTrip is already counting these, and on
		-- the third the rescue puts him exactly on this same ring, where the check above passes.
		if not AtWell then
			PlayAnimation(State, GoldFarmerConfig.Animations.Idle)
			task.wait(GoldFarmerConfig.IdleRetrySeconds or 3)
			continue
		end

		PlayAnimation(State, GoldFarmerConfig.Animations.Idle)
		task.wait(GoldFarmerConfig.RefillSeconds or 1.6)

		if not State.Alive then
			break
		end

		-- One bucket, three trees.
		--
		-- The count is what the overhead shows, so the walk back reads as running dry rather than an
		-- arbitrary pause - and it makes a full bucket worth watching.
		local PerBucket = math.max(1, math.floor(tonumber(GoldFarmerConfig.TreesPerBucket) or 3))
		local Remaining = PerBucket
		-- At the cap the full state survives the refill, or it would flicker back to 3 / 3 every trip.
		SetOverhead(State, Remaining, AtGoldCap(Player))

		while Remaining > 0 and State.Alive and Player.Parent do
			local Tree = FindTree(Player, State.Root.Position, State)
			if not Tree then
				-- Nothing left to gild. He keeps whatever is in the bucket rather than tipping it out,
				-- so he can start again the moment a tree regrows.
				SetOverhead(State, Remaining, AtGoldCap(Player))
				PlayAnimation(State, GoldFarmerConfig.Animations.Idle)
				task.wait(GoldFarmerConfig.IdleRetrySeconds or 3)
				break
			end

			-- Beside it, not into it. Arrival is flat distance to whatever WalkTo is given, so aiming at
			-- the standoff also stops him short of the trunk instead of inside it.
			--
			-- Still inside the pcall that used to read the pivot: this reads the node's bounding box, so
			-- it throws on a node felled between FindTree and here in exactly the same way.
			local Ok, TreeTarget = pcall(NodeApproachPosition, Tree, State.Root.Position, State.Rig)
			if not Ok then
				break
			end

			local Arrived = WalkTo(State, TreeTarget, 25)

			-- Could not get there. Cooled rather than blacklisted: the island changes shape as tiles are
			-- bought, so a tree that is walled off now may be walkable in a minute.
			if not Arrived then
				State.Unreachable[Tree] = os.clock()
					+ (tonumber(GoldFarmerConfig.UnreachableCooldownSeconds) or 45)
			end

			-- After the cooldown, not before: a reset clears the whole table, and cooling a tree he was
			-- never able to attempt from a spot he was stuck in would outlive the rescue.
			NoteTrip(Player, State, Arrived)

			-- Re-checked on arrival: the walk takes seconds, and it may have been felled or gilded by
			-- then.
			local ArrivalState = tonumber(Tree:GetAttribute("ResourceState")) or 0
			if Arrived and Tree.Parent and not Tree:GetAttribute("IsGold")
			and not Tree:GetAttribute("IsRainbow")
				and ArrivalState <= 0
				and ResourceNodeUtils.IsLiveNodeInstance(Tree) then
				PlayAnimation(State, GoldFarmerConfig.Animations.Splash)
				PlaySplashSound(Tree)

				-- The gold lands with the POUR, partway through the animation, rather than at the end
				-- of it. Waiting the full splash first put a second and a half between the sound and
				-- the tree turning, so the two read as unrelated.
				local Total = tonumber(GoldFarmerConfig.SplashSeconds) or 1.4
				local GildAt = math.clamp(tonumber(GoldFarmerConfig.SplashGildAt) or 0.55, 0, Total)
				task.wait(GildAt)

				if Tree.Parent and ResourceNodeUtils.IsLiveNodeInstance(Tree) then
					-- Cap re-checked ON ARRIVAL, not just when the target was chosen.
					--
					-- The walk takes seconds, and FindTree measured the count before it started. Nothing
					-- else gilds today so this cannot currently be exceeded, but the limit belongs next to
					-- the write rather than several seconds upstream of it.
					local _, LandFolder = GetPlotFolders(Player)
					local Upgrades = GetUpgradesService()
					local Cap = Upgrades and tonumber(Upgrades.GetValue(Player, "MaxGoldTrees")) or nil

					if LandFolder and Cap and CountGoldTrees(LandFolder) >= Cap then
						-- Bucket untouched: no water was spent, so he can try again when one is felled.
						break
					end

					Tree:SetAttribute("IsGold", true)

					-- THE STREAK, recorded at the moment a gild actually lands rather than when one is
					-- chosen - a walk that is abandoned partway should not count toward switching him off
					-- a category he never finished working.
					local GildedName = ResourceNodeUtils.GetNodeNameFromInstance(Tree)
					local GildedEntry = GildedName and ResourceNodeUtils.GetEntry(GildedName)
					local GildedCategory = GildedEntry and GildedEntry.Category

					if GildedCategory then
						if State.GildStreakCategory == GildedCategory then
							State.GildStreak = (State.GildStreak or 0) + 1
						else
							State.GildStreakCategory = GildedCategory
							State.GildStreak = 1
						end
					end

					-- Only a SUCCESSFUL gilding costs water. A wasted walk to a tree someone felled
					-- should not empty the bucket.
					Remaining -= 1
					SetOverhead(State, Remaining)
				end

				-- The remainder of the animation, so he finishes the motion rather than snapping
				-- straight into a walk the instant the gold lands.
				task.wait(math.max(0, Total - GildAt))
			end
		end
	end
end

local function SpawnFarmer(Player)
	if Farmers[Player] then
		return
	end

	local Well = GetWell(Player)
	if not Well then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(GoldFarmerConfig.RigFolder or "Workers")
	local Template = Folder and Folder:FindFirstChild(GoldFarmerConfig.RigName)
	if not Template then
		warn("GoldFarmerService: no rig named " .. tostring(GoldFarmerConfig.RigName))
		return
	end

	local Rig = Template:Clone()
	Rig.Name = "GoldFarmer_" .. Player.Name

	local Humanoid = Rig:FindFirstChildOfClass("Humanoid")
	local Root = Rig:FindFirstChild("HumanoidRootPart")
	if not Humanoid or not Root then
		Rig:Destroy()
		return
	end

	-- The same states the other workers disable. A farmer on his back never gets up, and his loop
	-- would stall silently with no error to find.
	for _, StateType in ipairs({
		Enum.HumanoidStateType.FallingDown,
		Enum.HumanoidStateType.Ragdoll,
		Enum.HumanoidStateType.PlatformStanding,
		Enum.HumanoidStateType.Jumping,
	}) do
		pcall(function()
			Humanoid:SetStateEnabled(StateType, false)
		end)
	end
	Humanoid.JumpPower = 0
	Humanoid.WalkSpeed = tonumber(GoldFarmerConfig.WalkSpeed) or 11

	-- Same helper as the rescue, and for the same reason: this spawned him 8 studs in the air, which
	-- is a NoPath start point, so a farmer could be born into the wedge rather than walking into it.
	Rig:PivotTo(CFrame.new(
		WellStandPosition(Well, Rig, nil)
			or (Well:GetPivot().Position + Vector3.new(0, 3, 4))
	))

	-- PARENTED INTO THE OWNER'S PLOT, NOT THE WORKSPACE ROOT (v3.9.61).
	--
	-- WorkerCullController only ever walks workspace.GAME.Plots.<Player>, so a farmer sitting at the
	-- workspace root was invisible to it and therefore NEVER culled - drawn for every player in the
	-- server at any distance, while their hired crew correctly disappeared past the NPC Simulation
	-- Radius. Marc reported exactly that shape: other people's workers missing, their gold farmer
	-- present. Measured before the fix: GoldFarmer_<Player>.Parent was Workspace and its parts sat at
	-- LocalTransparencyModifier 0 from any distance.
	--
	-- Under the plot he obeys the same one rule as every other rig, and he is destroyed with the folder
	-- when the player leaves. Nothing looks him up by parent - the service holds him in Farmers[Player]
	-- and his only RaycastParams filter is Exclude { Rig } - so the move is safe.
	--
	-- Falls back to the workspace root so a missing plot can never leave him unparented and invisible.
	local Plot = GetPlotFolders(Player)
	Rig.Parent = Plot or workspace

	-- The Bucket is a Tool sitting loose in the model. An unequipped Tool never welds to the hand, so
	-- it hung in place and the Hold animation had nothing to hold.
	-- The bucket is a Tool in Assets.GAME.Tools rather than something the rig carries, so the rig
	-- stays a plain worker and the tool can be swapped without touching him.
	local ToolsFolder = GameAssets and GameAssets:FindFirstChild("Tools")
	local BucketTemplate = ToolsFolder and ToolsFolder:FindFirstChild(GoldFarmerConfig.BucketToolName or "Bucket")
	if BucketTemplate then
		local Bucket = BucketTemplate:Clone()
		Bucket.Parent = Rig
		pcall(function()
			Humanoid:EquipTool(Bucket)
		end)
	end

	-- Ownership pinned to the SERVER.
	--
	-- Roblox hands an unowned assembly to whichever player is nearest, and that client then simulates
	-- him while the server is also driving him - the two disagree constantly, which is the stutter.
	-- The server moves him, so the server should own him.
	--
	-- SET AFTER THE BUCKET, not before. Equipping a Tool welds its Handle into the character and
	-- re-forms the assembly, and a re-formed assembly goes back to automatic ownership - so pinning it
	-- first, as this did, was undone a few lines later and he was being simulated by whichever client
	-- stood nearest for his whole life.
	--
	-- Only needed for the window BEFORE his first route: SimplePath re-pins on every Run, so anything
	-- that re-forms the assembly later is corrected the next time he sets off.
	pcall(function()
		Root:SetNetworkOwner(nil)
	end)

	-- Players walk THROUGH him, via a COLLISION GROUP rather than CanCollide.
	--
	-- CanCollide does not hold: an R15 Humanoid re-enables collision on its own torso parts, so a
	-- one-time pass at spawn gets overridden and the player can still be body-blocked. A collision
	-- group is a property of the PAIR and the Humanoid cannot undo it.
	--
	-- He keeps colliding with the ground, so his walking is unaffected.
	for _, Descendant in ipairs(Rig:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.CollisionGroup = GoldFarmerConfig.CollisionGroup or "GoldFarmer"
		end
	end

	local Animator = Humanoid:FindFirstChildOfClass("Animator") or Instance.new("Animator", Humanoid)
	local Tracks = {}
	local AnimFolder = Rig:FindFirstChild("Animations")
	if AnimFolder then
		for _, Animation in ipairs(AnimFolder:GetChildren()) do
			if Animation:IsA("Animation") then
				local Ok, Track = pcall(function()
					return Animator:LoadAnimation(Animation)
				end)
				if Ok then
					Tracks[Animation.Name] = Track
					-- Idle and Walk loop; Splash is a one-shot and looping it would leave him pouring
					-- forever.
					Track.Looped = Animation.Name ~= GoldFarmerConfig.Animations.Splash
				end
			end
		end
	end

	-- A dead farmer never comes back on his own: the Humanoid dismantles the rig, so the loop keeps
	-- running against a body that no longer exists. Retiring him lets the join handler build a fresh
	-- one rather than leaving the plot without a farmer for the session.
	Humanoid.Died:Connect(function()
		local Existing = Farmers[Player]
		if Existing then
			Existing.Alive = false
			-- Read off the record rather than closed over, so a farmer replaced during the 2s delay
			-- never has its successor's agent torn down.
			if Existing.Agent then
				Existing.Agent:Destroy()
				Existing.Agent = nil
			end
		end
		task.delay(2, function()
			if Rig and Rig.Parent then
				Rig:Destroy()
			end
			Farmers[Player] = nil
			if Player.Parent then
				SpawnFarmer(Player)
			end
		end)
	end)

	-- One agent for his whole life, not one per trip: SimplePath holds a MoveToFinished connection and
	-- a route, and rebuilding that per walk would leak connections onto the same humanoid.
	--
	-- AgentCanJump false and JumpWhenStuck false are the same rule said twice, to the two things that
	-- can make him jump. A jump at the plot edge is exactly how he ended up in the sea, and SimplePath
	-- jumps on stuck AND on Blocked unless told not to.
	local Agent = PathAgent.new(Rig, {
		AgentRadius = tonumber(GoldFarmerConfig.AgentRadius) or 2,
		AgentHeight = tonumber(GoldFarmerConfig.AgentHeight) or 5,
		AgentCanJump = false,
		AgentCanClimb = false,
		-- math.huge is a legitimate value here and must survive: it asks for CORNER-ONLY waypoints,
		-- which is the whole defence against SimplePath braking at every one. math.max would keep it,
		-- but tonumber(math.huge) is inf and a stray clamp elsewhere would quietly cap it.
		WaypointSpacing = tonumber(GoldFarmerConfig.WaypointSpacing) or math.huge,
		-- Prices the DangerZone modifiers authored in the world; see GoldFarmerConfig.Costs.
		Costs = GoldFarmerConfig.Costs,
	}, {
		JumpWhenStuck = false,
		Shortcut = GoldFarmerConfig.Shortcut == true,
	})

	local State = {
		Rig = Rig,
		Humanoid = Humanoid,
		Root = Root,
		Tracks = Tracks,
		Agent = Agent,
		-- Tree -> os.clock() it may be tried again. Held per farmer rather than module-wide, so one
		-- player's blocked-off corner never hides a tree from anybody else.
		Unreachable = {},
		-- Trips in a row that ended without arriving; see NoteTrip.
		FailedTrips = 0,
		Alive = true,
	}
	Farmers[Player] = State

	task.spawn(function()
		RunFarmer(Player, State)
	end)
end

local function RemoveFarmer(Player)
	local State = Farmers[Player]
	if not State then
		return
	end
	State.Alive = false
	-- Before the rig goes: the agent holds a MoveToFinished connection to a humanoid that is about to
	-- stop existing.
	if State.Agent then
		State.Agent:Destroy()
		State.Agent = nil
	end
	if State.Rig and State.Rig.Parent then
		State.Rig:Destroy()
	end
	Farmers[Player] = nil
end

function GoldFarmerService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	-- Registered once at startup, wrapped because registering an existing group errors and a second
	-- server run must not take the service down.
	-- TWO groups, not one.
	--
	-- Making GoldFarmer non-collidable with Default put him through the ISLAND as well as through
	-- players - the ground is in Default - so he fell out of the world, died, and the Humanoid
	-- dismantled its own rig. Players get their own group instead, and he stays solid against
	-- everything else.
	--
	-- THE PLAYER GROUP NAME COMES FROM WorkerConfig AND MUST NOT BE SPELT HERE.
	--
	-- This used to hardcode "PlayerCharacter" while WorkerService tagged the same character parts
	-- "PlayerCharacters" from config - two services, two spellings, one character. Both connect
	-- CharacterAdded and this one starts second, so THIS tag won and every player ended up in a group
	-- the worker rule had never heard of. Measured: all 18 character parts in "PlayerCharacter";
	-- Workers vs "PlayerCharacters" false (the rule that existed), Workers vs "PlayerCharacter" TRUE
	-- (the group the player was actually in). So players walked into workers, and the only clue was a
	-- missing letter.
	local CharacterGroup = (WorkerConfig.CollisionGroups or {}).PlayerCharacters or "PlayerCharacters"
	local FarmerGroup = GoldFarmerConfig.CollisionGroup or "GoldFarmer"
	-- Trees, rocks, lamps - everything WorkerService already tags as walk-through scenery. Named from
	-- the same config for the same reason the character group is: two spellings of one group is a bug
	-- with no error message.
	local SceneryGroup = (WorkerConfig.CollisionGroups or {}).PassableScenery or "WorkerPassableScenery"
	-- The hired rigs. Named from WorkerConfig for the same reason as the other two - see the note below
	-- about the single missing letter.
	local WorkerGroup = (WorkerConfig.CollisionGroups or {}).Workers or "Workers"

	for _, GroupName in ipairs({ FarmerGroup, CharacterGroup, SceneryGroup, WorkerGroup }) do
		pcall(function()
			PhysicsService:RegisterCollisionGroup(GroupName)
		end)
	end
	pcall(function()
		PhysicsService:CollisionGroupSetCollidable(FarmerGroup, CharacterGroup, false)

		-- HE WALKS THROUGH RESOURCES, exactly as a worker does.
		--
		-- He stops ReachStuds from a tree's CENTRE and then stands there pouring, so the trunk he is
		-- watering is the one thing guaranteed to be inside his own radius - and a tree standing close
		-- to another leaves a gap between them that the navmesh calls walkable and a humanoid cannot fit
		-- through. Same wedge the workers had in v1.8.5, same fix.
		--
		-- The PARTS are tagged into the group by WorkerService (it owns that pass for the whole island),
		-- so this only opens the pair. If WorkerConfig.CollisionGroups.Enabled is off, nothing is tagged
		-- and he goes back to bumping into trunks along with the workers.
		PhysicsService:CollisionGroupSetCollidable(SceneryGroup, FarmerGroup, false)

		-- AND HE PASSES THROUGH THE WORKERS, which he did not: the two rig types were solid to each
		-- other, so a worker heading for a tree and the farmer heading for the same corner of the plot
		-- barged one another off course.
		--
		-- WorkerService has made the workers non-collidable with THEMSELVES since 1.8.5, for exactly this
		-- reason, and with player characters - but the farmer arrived later as his own group and nothing
		-- ever opened that pair. Every other combination on the island was already open: he passes
		-- through players, they pass through each other, and both pass through the scenery. This was the
		-- one left.
		--
		-- Set HERE rather than in WorkerService.EnsureCollisionGroups, which runs on every worker spawn
		-- and would be the tidier home, because the farmer's group name belongs to GoldFarmerConfig and
		-- this service owns it. EnsureCollisionGroups does not touch any GoldFarmer pair, so it cannot
		-- undo this on the next spawn.
		PhysicsService:CollisionGroupSetCollidable(WorkerGroup, FarmerGroup, false)
	end)

	if GoldFarmerConfig.Enabled == false then
		return
	end

	-- WATCHES FOR THE WELL, rather than polling for a minute and giving up.
	--
	-- This used to try once a second sixty times and then stop. That is fine for a player who already
	-- owns the well tile when they join, and wrong for everyone else: expand onto 0,3 more than a minute
	-- into the session and nothing was left looking, so the farmer never arrived until a rejoin.
	--
	-- The poll is kept, but only to find the LAND folder - that really does arrive within a minute of
	-- joining, because PlotService builds it on spawn. Once it exists the well is waited for by event,
	-- for as long as the player is here.
	local function Setup(Player)
		task.spawn(function()
			local Land
			for _ = 1, 60 do
				if GetWell(Player) then
					SpawnFarmer(Player)
					return
				end

				local _, Found = GetPlotFolders(Player)
				if Found then
					Land = Found
					break
				end

				task.wait(1)
			end

			if not Land then
				warn("GoldFarmerService: no Land folder for " .. Player.Name .. ", farmer not scheduled")
				return
			end

			-- DescendantAdded, not ChildAdded: the tile is parented first and the Well model arrives
			-- inside it afterwards, so watching only the folder's direct children fires too early.
			local Connection
			Connection = Land.DescendantAdded:Connect(function()
				if Farmers[Player] or not Player.Parent then
					return
				end

				if not GetWell(Player) then
					return
				end

				-- Disconnected before spawning, not after: SpawnFarmer parents a rig, and anything it
				-- adds under Land would re-enter this handler.
				Connection:Disconnect()
				SpawnFarmer(Player)
			end)

			Players.PlayerRemoving:Connect(function(Leaving)
				if Leaving == Player and Connection.Connected then
					Connection:Disconnect()
				end
			end)

			-- One more look after the connection is live, in case the tile landed in the gap between the
			-- loop breaking and the handler being attached.
			if GetWell(Player) and not Farmers[Player] then
				Connection:Disconnect()
				SpawnFarmer(Player)
			end
		end)
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		Setup(Player)
	end
	-- PUTTING PLAYERS IN THAT GROUP IS WorkerService's JOB, not this one's, and this service used to do
	-- it as well - which is how the two spellings above ever got the chance to disagree. One owner, one
	-- CharacterAdded hook, one DescendantAdded hook for the accessories and tools that arrive late.
	--
	-- The dependency is worth stating: if WorkerConfig.CollisionGroups.Enabled is turned off, nothing
	-- tags characters at all and the farmer becomes solid to players again. That is the switch doing
	-- what it says, and it takes the workers with it.

	Players.PlayerAdded:Connect(Setup)
	Players.PlayerRemoving:Connect(RemoveFarmer)
end

return GoldFarmerService
