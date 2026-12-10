-- SwimController.luau
-- Swimming in the ocean. The player is held by the water rather than falling through it, steers in all
-- three dimensions, and can swim down to the seabed and back out again.
--
-- See Shared.CONFIG.World.SwimConfig for why this has to exist (the ocean is a non-collidable Part, not
-- terrain, so the engine does not think there is any water there) and for the tuning.
--
-- API:
--   SwimController.Start()
--   SwimController.IsSwimming() -> boolean
--
-- CLIENT-SIDE, AND THAT IS NOT A SHORTCUT. A player's own character is simulated on their own machine,
-- so the mover below replicates outward like any other movement - the same reasoning that puts the boat
-- simulation on the driver's client. Nothing here is authoritative over anything but the local
-- character, and drowning is not a mechanic, so there is nothing for a server check to protect.
--
-- TWO MOVERS, CREATED ON ENTRY AND DESTROYED ON EXIT - a BodyVelocity owning where the swimmer goes,
-- and a BodyGyro owning which way they face. They are destroyed rather than zeroed, because destroying
-- them is what HANDS CONTROL BACK: the assembly keeps the speed it had and carries on ballistically,
-- which IS the launch out of the water, and the humanoid takes its own rotation back the moment the
-- gyro is gone. A mover left parented at zero force would have to be undone by something else, and the
-- character would stop dead at the waterline.
--
-- NO BodyForce, UNLIKE THE PORT THIS CAME FROM. Timber 2 needs one to cancel gravity because its own
-- BodyVelocity spends most of its time at zero MaxForce, so gravity is live whenever you steer. This
-- one holds all three axes at infinite force the whole time it exists, so gravity never gets a frame in
-- edgeways and there is nothing to cancel.

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
-- Shared, not client RIVET. Matches how ItemSpawnController and PowerController resolve it.
-- Burst effects have to ask for themselves - Emit fires even when Enabled is false - and they ask
-- HERE rather than PlayerSettings, because POTATO MODE forces Particles off without writing it.
local SettingsApplyController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))
local SwimConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("SwimConfig"))
-- Sea level lives with the boats because they were floating on it first. Reused rather than copied:
-- two sources for where the water is would be two places to change and one to forget.
local BoatConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BoatConfig"))

local SwimController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Mover = nil
local Gyro = nil
local Swimming = false

-- The way the swimmer is facing, as a flat unit vector. Held here rather than read off the root each
-- frame: the gyro IS the facing, so reading it back would only return what we last asked for and the
-- turn could never lag behind the steer or lead it.
local Heading = Vector3.new(0, 0, -1)
-- WHERE THE HEAD IS POINTING, as a unit vector, eased toward the swim direction while steering and back
-- to straight up when not. +Y is a swimmer stood upright in the water; anything else is one lying along
-- it. Held here for the same reason Heading is - the gyro IS the pose, so reading it back would only
-- return what was last asked for.
local Lean = Vector3.yAxis
-- Integrated here rather than read back off the assembly each frame, for the same reason.
local Velocity = Vector3.zero

-- Stamped by a jump input and consumed by Update rather than acted on inside the input handler: two
-- things writing the velocity from different threads is how a kick gets eaten by the same frame's step.
local JumpAt = -math.huge

local MOVER_NAME = "_SwimBuoyancy"
local GYRO_NAME = "_SwimHeading"

local FloorParams = RaycastParams.new()
FloorParams.FilterType = Enum.RaycastFilterType.Exclude
-- ONLY SOLID THINGS COUNT AS THE BOTTOM. The sea is full of non-collidable parts - the ocean planes
-- themselves, and every piece of coral once the seabed is dressed - and a probe that stopped on those
-- would pin the swimmer a stud under the surface, or on top of a weed.
FloorParams.RespectCanCollide = true

function SwimController.IsSwimming()
	return Swimming
end

local function RestoreHumanoid(Humanoid)
	if not Humanoid then
		return
	end

	pcall(function()
		Humanoid:SetStateEnabled(Enum.HumanoidStateType.GettingUp, true)
		-- Physics is a state nothing leaves on its own; Swimming out of water is nearly as sticky.
		-- Handing the state machine back explicitly is what lets the character stand up on the beach.
		if Humanoid.Health > 0 then
			Humanoid:ChangeState(Enum.HumanoidStateType.Freefall)
		end
	end)
end

-- IDEMPOTENT, AND THAT IS LOAD-BEARING RATHER THAN TIDY.
--
-- Update calls this from several guards that trip on EVERY FRAME for as long as the condition lasts -
-- and the PlatformStand one lasts for an entire voyage. A boat driver is not in a Roblox Seat; they are
-- bolted to the hull with a Motor6D and held on PlatformStand, so the character is part of the boat's
-- own assembly. Before this guard existed, every frame aboard re-ran the whole restore and pushed the
-- humanoid back into Freefall - sixty state writes a second, fighting the PlatformStanding state the
-- boat depends on, through a weld, on a physically simulated hull. That is what made boats jittery to
-- drive (reported by Marc, v3.8.98).
--
-- So: if there is nothing held, there is nothing to undo, and this must cost nothing.
local function StopSwim(Humanoid)
	if not (Swimming or Mover or Gyro) then
		return
	end

	if Mover then
		Mover:Destroy()
		Mover = nil
	end

	if Gyro then
		Gyro:Destroy()
		Gyro = nil
	end

	if not Humanoid then
		local Character = LocalPlayer.Character
		Humanoid = Character and Character:FindFirstChildOfClass("Humanoid")
	end
	RestoreHumanoid(Humanoid)

	Swimming = false
end

local function StartSwim(Root, Humanoid, Character)
	local Entry = Root.AssemblyLinearVelocity

	-- THE DIVE CARRIES YOU UNDER. Seeded from the speed the character actually arrived with, plus a
	-- fixed duck downward so that even a walk off the edge breaks the surface rather than stopping on
	-- it. Nothing measures "was this a jump" - the entry speed already says so.
	local Keep = tonumber(SwimConfig.EntryHorizontalKeep) or 0
	Velocity = Vector3.new(
		Entry.X * Keep,
		math.min(Entry.Y, -(tonumber(SwimConfig.EntryDownwardVelocity) or 0)),
		Entry.Z * Keep)

	local Cap = tonumber(SwimConfig.MaxVerticalSpeed) or math.huge
	Velocity = Vector3.new(Velocity.X, math.clamp(Velocity.Y, -Cap, Cap), Velocity.Z)

	Mover = Instance.new("BodyVelocity")
	Mover.Name = MOVER_NAME
	-- Legacy BodyVelocity to match the boats, which are a faithful port built on these. One kind of
	-- mover in the water rather than two.
	Mover.MaxForce = Vector3.new(math.huge, math.huge, math.huge)
	Mover.Velocity = Velocity
	Mover.Parent = Root

	-- ENTERS FACING WHATEVER IT WAS FACING. Nothing here guesses that a dive implies a direction - the
	-- heading only starts moving once the player actually steers.
	local Look = Root.CFrame.LookVector
	local Flat = Vector3.new(Look.X, 0, Look.Z)
	Heading = (Flat.Magnitude > 0.001) and Flat.Unit or Vector3.new(0, 0, -1)

	-- ENTERS UPRIGHT and lies down over the first stroke, rather than snapping flat on the frame the
	-- water is touched.
	Lean = Vector3.yAxis

	Gyro = Instance.new("BodyGyro")
	Gyro.Name = GYRO_NAME
	Gyro.CFrame = CFrame.lookAt(Vector3.zero, Heading)
	-- ALL THREE AXES, not just yaw. Yaw is what this is for, but pitch and roll come free with it and
	-- are worth having: an unheld assembly gets shoved about, and a diver would otherwise surface
	-- tipped onto their side and stay there. Since v3.9.10 pitch is not free at all - it is what lays
	-- the swimmer flat, and without this torque the stock swim animation plays on a standing body.
	Gyro.MaxTorque = Vector3.new(1, 1, 1) * math.huge
	Gyro.P *= tonumber(SwimConfig.GyroPMultiplier) or 1
	Gyro.Parent = Root

	pcall(function()
		-- Otherwise the humanoid spends the whole swim trying to stand up out of open water.
		Humanoid:SetStateEnabled(Enum.HumanoidStateType.GettingUp, false)
	end)

	-- AND THE JUMP VALUES ARE LEFT ALONE, DELIBERATELY.
	--
	-- This used to set JumpHeight and JumpPower to zero for the length of the swim, and that cost mobile
	-- players the only way out of the water they had.
	--
	-- Roblox's own touch controls only show the jump button while the humanoid can actually jump:
	-- PlayerModule.ControlModule.TouchJump gates the button on JumpPower > 0 or JumpHeight > 0 (whichever
	-- UseJumpPower selects) together with the Jumping state being enabled, and it re-runs that gate on
	-- every change to either property. So zeroing them here HID THE BUTTON the instant a player touched
	-- the water, and a phone has no spacebar to fall back on. Measured mid-swim: the gate read false as
	-- this shipped and true with the jump left alone. Reported by a tester - "jump button didn't work in
	-- the water, I can't get out of the water manually, only with a reset".
	--
	-- Nothing is given up by leaving them. The mover below holds all three axes at infinite force for the
	-- whole swim, so a humanoid's own jump impulse is overwritten on the next step and never reaches the
	-- player; the ascent is the kick in Update, not the humanoid's.

	FloorParams.FilterDescendantsInstances = { Character }

	Swimming = true
end

-- THE SURFACE SPLASH.
--
-- A one-shot burst on the waterline, fired when you break the surface and then every so often while
-- you are swimming near it.
--
-- Emit() rather than Enabled, because this is a BURST: enabling an emitter and disabling it a moment
-- later gives a stream with soft ends, which reads as a fountain rather than as an impact.
local LastSplashAt = 0

local function PlaySplash(Position)
	if SwimConfig.Splash == false then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(SwimConfig.SplashAssetFolder or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(SwimConfig.SplashAssetName or "Expand")
	if not Template then
		return
	end

	-- THE ASSET MAY BE A PART OR AN ATTACHMENT.
	--
	-- Splash is a Part with its own attachment and emitters, so it goes into the world as itself. An
	-- Attachment cannot exist on its own and needs a part to sit on. Handling both means swapping the
	-- asset in config never needs a code change.
	local Holder
	if Template:IsA("BasePart") then
		Holder = Template:Clone()
		Holder.Anchored = true
		Holder.CanCollide = false
		Holder.CanQuery = false
		Holder.CanTouch = false
		Holder.Transparency = 1
		Holder.CFrame = CFrame.new(Position)
	else
		Holder = Instance.new("Part")
		Holder.Anchored = true
		Holder.CanCollide = false
		Holder.CanQuery = false
		Holder.CanTouch = false
		Holder.Transparency = 1
		Holder.Size = Vector3.new(1, 1, 1)
		Holder.CFrame = CFrame.new(Position)
		Template:Clone().Parent = Holder
	end

	Holder.Name = "SwimSplash"
	Holder.Parent = workspace

	local Longest = 0
	for _, Descendant in ipairs(Holder:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			-- Switched OFF first. The authored emitters ship enabled, and leaving them running would
			-- give a fountain that never stops on top of the burst.
			Descendant.Enabled = false
			-- ASKED FOR EXPLICITLY: Emit fires even with Enabled false, so ParticleController's watcher
			-- cannot gate a burst from outside. See the note there.
			if SettingsApplyController.GetSetting("Particles") ~= false then
				Descendant:Emit(Descendant.Rate > 0
					and math.ceil(Descendant.Rate * (tonumber(SwimConfig.SplashSeconds) or 0.25)) or 12)
			end
			Longest = math.max(Longest, Descendant.Lifetime.Max)
		end
	end

	Debris:AddItem(Holder, Longest + 0.5)
end

local function TrySplash(Root, Surface, Force)
	if SwimConfig.Splash == false then
		return
	end

	-- Only near the surface. A diver well under it is not disturbing the waterline, and trailing
	-- splashes from a surface ten studs above reads as a bug.
	local Depth = Surface - Root.Position.Y
	if not Force and Depth > (tonumber(SwimConfig.SplashMaxDepthStuds) or 3) then
		return
	end

	local Now = os.clock()
	if not Force and (Now - LastSplashAt) < (tonumber(SwimConfig.SplashIntervalSeconds) or 1) then
		return
	end
	LastSplashAt = Now

	-- Fixed to the WATERLINE, not to the character: the splash belongs to the surface being broken, so
	-- it stays put while the swimmer sinks past it.
	PlaySplash(Vector3.new(
		Root.Position.X,
		Surface + (tonumber(SwimConfig.SplashSurfaceOffsetStuds) or 0.3),
		Root.Position.Z))
end

local function Lerp(From, To, Alpha)
	return From + (To - From) * math.clamp(Alpha, 0, 1)
end

-- HOW HARD THE WATER IS PUSHING YOU TOWARD THE SURFACE, in studs/s, for a given depth.
--
-- A SPRING ABOUT A FLOAT LINE, TAPERED OUT WITH DEPTH.
--
-- SIGNED, so it pulls DOWN on a swimmer who has drifted above the line as well as up on one below it.
-- Without that half the lift overshoots the waterline on the way up and hands the player out of the
-- swim entirely, which is a worse bug than never lifting them at all.
--
-- The taper is what keeps the seabed explorable: past BuoyancyDepthStuds this returns zero and the
-- water is exactly as neutral as it was before any of this existed. It eases in over the last 40% of
-- that range so the lift arrives gradually as a swimmer rises, rather than switching on at a line they
-- cannot see.
local function Buoyancy(Depth)
	if SwimConfig.SurfaceBuoyancy == false then
		return 0
	end

	local Fade = tonumber(SwimConfig.BuoyancyDepthStuds) or 0
	if Fade <= 0 or Depth >= Fade then
		return 0
	end

	local Below = Depth - (tonumber(SwimConfig.BuoyancyFloatDepth) or 0)
	local Max = tonumber(SwimConfig.BuoyancyRise) or 0
	local Pull = math.clamp(Below * (tonumber(SwimConfig.BuoyancyStiffness) or 0), -Max, Max)

	return Pull * math.clamp((Fade - Depth) / (Fade * 0.4), 0, 1)
end

-- Heading rotated toward Wanted by at most MaxRadians. Both are flat unit vectors, and so is the result.
--
-- A CAPPED ROTATION RATHER THAN A LERP, because lerping two nearly opposite directions collapses them
-- through zero length on the way past - and a reversal is exactly the case that has to work. Turning
-- round is the single most common thing a swimmer does.
local function TurnToward(From, Wanted, MaxRadians)
	local Angle = math.acos(math.clamp(From:Dot(Wanted), -1, 1))
	if Angle ~= Angle or Angle <= MaxRadians then
		return Wanted
	end

	-- Cross.Y says which side of the current heading the wanted one is on, so the turn takes the short
	-- way round. A dead 180 has no side; it turns whichever way the sign falls, which is as good an
	-- answer as any and is over in a fraction of a second either way.
	local Sign = (From:Cross(Wanted).Y >= 0) and 1 or -1
	return (CFrame.fromAxisAngle(Vector3.yAxis, Sign * MaxRadians) * From).Unit
end

-- The flat steering input tilted into wherever the camera is pointed, so looking down and swimming
-- forward takes you down. Without this the input has no Y at all and the seabed is scenery.
local function SwimDirection(MoveDirection)
	local Flat = Vector3.new(MoveDirection.X, 0, MoveDirection.Z)
	if Flat.Magnitude <= 0.01 then
		return nil
	end
	Flat = Flat.Unit

	local Camera = workspace.CurrentCamera
	if not Camera then
		return Flat
	end

	local Pitch = math.asin(math.clamp(Camera.CFrame.LookVector.Y, -1, 1))

	-- Ordinary looking-about while paddling along the surface must not start a descent, so the first
	-- few degrees either way count as level.
	local Dead = math.rad(tonumber(SwimConfig.PitchDeadzoneDegrees) or 0)
	if math.abs(Pitch) <= Dead then
		Pitch = 0
	else
		Pitch = Pitch - (Pitch > 0 and Dead or -Dead)
	end

	Pitch *= tonumber(SwimConfig.VerticalLookInfluence) or 0
	if Pitch == 0 then
		return Flat
	end

	return (Flat * math.cos(Pitch) + Vector3.yAxis * math.sin(Pitch)).Unit
end

local function Update(DeltaTime)
	if SwimConfig.Enabled == false then
		if Swimming then
			StopSwim()
		end
		return
	end

	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	local Humanoid = Character and Character:FindFirstChildOfClass("Humanoid")

	if not (Root and Humanoid) or Humanoid.Health <= 0 then
		StopSwim(Humanoid)
		return
	end

	-- ABOARD A BOAT IS NOT SWIMMING, and this is the guard that matters most here. A seated character is
	-- welded to a hull that floats ON the waterline, so its root sits within a stud or two of the
	-- surface - exactly the range this controller grabs. Without this it would drag the driver out of
	-- the seat it is bolted into, and fight the weld every frame while doing it.
	if Humanoid.PlatformStand then
		StopSwim(Humanoid)
		return
	end

	local Surface = BoatConfig.GetSeaLevelY()
	local RootY = Root.Position.Y

	if Swimming then
		-- Let go once clearly clear of the water, taking the speed with them. The margin is hysteresis:
		-- a character resting exactly at the waterline must not be grabbed and dropped every frame.
		if RootY > Surface + (tonumber(SwimConfig.ExitMarginStuds) or 0) then
			StopSwim(Humanoid)
			return
		end

		if not Mover or not Mover.Parent then
			-- The character was rebuilt underneath us - respawn, or a reset mid-swim.
			StopSwim(Humanoid)
			return
		end

		-- THE POSE, AND ONLY THE POSE. Re-asserted every frame because the humanoid's own state machine
		-- takes it straight back - measured, within a quarter of a second, every time. None of the
		-- movement below comes from this state; see the note at the top of SwimConfig.
		if SwimConfig.UseStockSwimState ~= false
			and Humanoid:GetState() ~= Enum.HumanoidStateType.Swimming then
			pcall(function()
				Humanoid:ChangeState(Enum.HumanoidStateType.Swimming)
			end)
		end
	else
		if RootY >= Surface then
			return
		end
		StartSwim(Root, Humanoid, Character)
		-- Forced, so breaking the surface always splashes regardless of when the last one was.
		TrySplash(Root, Surface, true)
	end

	-- And while surfacing: the interval and the depth check inside decide whether it actually fires.
	TrySplash(Root, Surface, false)

	-- WHERE THE PLAYER IS ASKING TO GO, in three dimensions.
	local Direction = SwimDirection(Humanoid.MoveDirection)
	local Wanted = Direction and (Direction * (tonumber(SwimConfig.SwimSpeed) or 0)) or Vector3.zero

	-- PLUS WHATEVER THE WATER IS DOING ON ITS OWN near the top. Folded into the WANTED velocity rather
	-- than added to the result, so it eases in through the same lerp as everything else and a swimmer
	-- can always out-swim it - at 14 studs/s against 4, a dive near the surface still descends, it just
	-- descends more slowly, which is what water feels like. Zero below BuoyancyDepthStuds, so none of
	-- this reaches the seabed.
	Wanted += Vector3.new(0, Buoyancy(Surface - RootY), 0)

	-- Steering eases in; letting go eases out. One rule, so releasing the stick reads as the water
	-- slowing you rather than as a mover being switched off underneath you.
	local Rate = Direction and (tonumber(SwimConfig.SwimAccelLerp) or 0) or (tonumber(SwimConfig.DragPerSecond) or 0)
	local Alpha = DeltaTime * Rate
	Velocity = Vector3.new(
		Lerp(Velocity.X, Wanted.X, Alpha),
		Lerp(Velocity.Y, Wanted.Y, Alpha),
		Lerp(Velocity.Z, Wanted.Z, Alpha))

	-- A JUMP IS A KICK UPWARD, and near the top it is the kick that gets you OUT.
	--
	-- THIS IS WHAT STOPS THE WATER BEING A TRAP: this controller owns vertical velocity, so an ordinary
	-- jump has nothing to push against. Measured on the old model, a player floating a stud from their
	-- own beach could not climb a 1.3 stud bank and was stuck in the sea until they respawned.
	--
	-- Applied AFTER the easing above, not before, so it is never averaged away by the same frame's drag.
	-- This is the bug Timber 2 has: it writes the ascent into a mover whose force is zero whenever the
	-- player is steering, so over there you cannot rise while swimming forward.
	if os.clock() - JumpAt < (tonumber(SwimConfig.AscendWindow) or 0) then
		local Depth = Surface - RootY
		local Kick = (Depth <= (tonumber(SwimConfig.JumpOutDepthStuds) or 0))
			and (tonumber(SwimConfig.JumpOutSpeed) or 0)
			or (tonumber(SwimConfig.AscendVelocity) or 0)
		Velocity = Vector3.new(Velocity.X, math.max(Velocity.Y, Kick), Velocity.Z)
	end

	local Cap = tonumber(SwimConfig.MaxVerticalSpeed) or math.huge
	Velocity = Vector3.new(Velocity.X, math.clamp(Velocity.Y, -Cap, Cap), Velocity.Z)

	-- NOT INTO THE SEABED, AND NOT THROUGH THE BOTTOM WHERE THERE ISN'T ONE.
	--
	-- The floor is CanCollide so the character cannot pass it, but it can be pressed into it, which reads
	-- as sinking into the sand - so descent stops just above whatever is below. And OceanFloor does not
	-- cover the whole ocean, so where nothing is below, MaxDepthStuds is the bottom instead. Without that
	-- second half a player in an uncovered stretch descends forever; measured, past -70 and still going.
	if Velocity.Y < 0 then
		local Blocked = false

		local MaxDepth = tonumber(SwimConfig.MaxDepthStuds)
		if MaxDepth and (Surface - RootY) >= MaxDepth then
			Blocked = true
		end

		local Probe = tonumber(SwimConfig.FloorProbeStuds) or 0
		local Clearance = tonumber(SwimConfig.FloorClearanceStuds) or 0
		if not Blocked and Probe > 0 then
			local Hit = workspace:Raycast(Root.Position, Vector3.new(0, -Probe, 0), FloorParams)
			if Hit and (Root.Position.Y - Hit.Position.Y) <= Clearance then
				Blocked = true
			end
		end

		if Blocked then
			Velocity = Vector3.new(Velocity.X, 0, Velocity.Z)
		end
	end

	-- AND FACING THE WAY THEY ARE SWIMMING.
	--
	-- STEERED OFF MoveDirection, NOT off the eased velocity above. That one is already smoothed once,
	-- and turning off it would stack that lag on top of the gyro's and read as a barge coming about.
	--
	-- AND HELD WHEN THERE IS NO STEER. MoveDirection blinks to zero on the odd frame; more importantly a
	-- player who lets go must keep facing where they were pointed rather than snap back to some default.
	if Gyro then
		local Steer = Vector3.new(Humanoid.MoveDirection.X, 0, Humanoid.MoveDirection.Z)
		if Steer.Magnitude > 0.01 then
			local Turn = math.rad(tonumber(SwimConfig.TurnDegreesPerSecond) or 0)
			Heading = TurnToward(Heading, Steer.Unit, Turn * DeltaTime)
		end

		if SwimConfig.BodyFollowsSwim == false then
			Gyro.CFrame = CFrame.lookAt(Vector3.zero, Heading)
		else
			-- AIMED BY WHERE THE HEAD POINTS, not by yaw alone. Along the swim while steering - so a
			-- level swim is flat and face-down and a dive is head-first - and back to straight up when
			-- not, which is treading water. See SwimConfig: the stock animation is authored for a body
			-- the ENGINE has already pitched over, and outside terrain water nothing does that.
			local Wanted = Direction or Vector3.yAxis
			Lean = Lean:Lerp(Wanted, math.clamp(DeltaTime * (tonumber(SwimConfig.BodyLeanLerp) or 0), 0, 1))
			Lean = (Lean.Magnitude > 0.001) and Lean.Unit or Wanted

			-- The swimmer's right, which is horizontal and square to the heading whatever the body is
			-- doing. Heading is flat and unit, so this can never be the zero vector the way crossing
			-- Lean with Y could once the body is stood upright.
			local Right = Heading:Cross(Vector3.yAxis).Unit

			-- GRAM-SCHMIDT, not an assumption. Lean is EASED, so mid-turn it lags out of the vertical
			-- plane that Right is square to - and fromMatrix given two axes that are not perpendicular
			-- builds a skewed frame rather than refusing.
			Right = Right - Lean * Right:Dot(Lean)
			Right = (Right.Magnitude > 0.001) and Right.Unit or Vector3.xAxis

			-- X = right, Y = head. fromMatrix takes Z as X:Cross(Y), which puts the chest along -Z:
			-- looking down for a flat swimmer, forward for an upright one, exactly as it should be.
			Gyro.CFrame = CFrame.fromMatrix(Vector3.zero, Right, Lean)
		end
	end

	Mover.Velocity = Velocity
end

function SwimController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if SwimConfig.Enabled == false then
		return
	end

	-- Dropped on respawn so a fresh character never inherits a mover parented to the old one, and so a
	-- player who dies mid-swim starts dry. The old humanoid is gone, so there is no state machine left
	-- to hand back and nothing to restore onto - just drop everything.
	LocalPlayer.CharacterAdded:Connect(function()
		StopSwim(nil)
		JumpAt = -math.huge
		Velocity = Vector3.zero
	end)

	-- JumpRequest rather than reading Humanoid.Jump, so this file never has to know which controller is
	-- in front of the player.
	--
	-- It covers the touch jump button too, though not the way it looks: that button does not raise
	-- JumpRequest itself, and nothing in the whole PlayerModule does - it writes Humanoid.Jump, and the
	-- ENGINE raises JumpRequest off that write. Measured on the local character: driving Humanoid.Jump
	-- gave exactly one JumpRequest per write against none at all while idle. The button only ever needed
	-- to exist; see the note in StartSwim about what was hiding it.
	UserInputService.JumpRequest:Connect(function()
		if Swimming then
			JumpAt = os.clock()
		end
	end)

	-- Heartbeat rather than RenderStepped: this is physics, and it should run after the frame's
	-- simulation rather than before it is drawn.
	RunService.Heartbeat:Connect(function(DeltaTime)
		local Ok, Err = pcall(Update, DeltaTime)
		if not Ok then
			-- Never leaves the player held by a mover it can no longer drive, or stuck unable to jump.
			StopSwim(nil)
			warn("SwimController: " .. tostring(Err))
		end
	end)
end

return SwimController
