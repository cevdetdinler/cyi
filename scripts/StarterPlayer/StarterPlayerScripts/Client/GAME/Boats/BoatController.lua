-- BoatController.luau
-- Sitting in a boat, and driving it.
--
-- THE DRIVER'S CLIENT IS THE SIMULATION. The server hands network ownership to whoever holds the
-- wheel, so this loop writes straight to the BodyMovers and Roblox replicates the result - which is
-- why steering feels immediate rather than round-tripped. Everyone else runs the SAME maths from a
-- move vector relayed at BoatConfig.SyncRate, so a boat never judders from a late packet; it just
-- keeps sailing on its last input until the sync goes stale.
--
-- NOTHING HERE IS AUTHORITATIVE. A driver can shove their own hull about, and that is accepted: the
-- movement is cosmetic, and purchases, ownership and beaching all live on the server.
--
-- API:
--   BoatController.Start()
--   BoatController.RequestSit(Seat)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local LocalizationService = game:GetService("LocalizationService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BoatConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BoatConfig"))
local InputService = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("Input"):WaitForChild("InputService"))
local KeybindIconManager = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("KeybindIconManager"))

local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local BoatController = {}

local IsStarted = false
local Remotes = nil
local WorldFolder = nil
local ControlModule = nil
local ToolEquipController = nil

local CurrentBoat = nil
local CurrentSeat = nil
local LerpedMove = Vector3.zero
local FovLerp = 0
local LastSync = 0
local LastBoostAt = nil
local WindSound = nil
-- The volume Marc authored on the Sound in SoundService, kept because the driving loop scales it and
-- would otherwise overwrite it outright - leaving the level in the Explorer as dead decoration.
local WindBaseVolume = 1

-- THE HUD IS TIMBER 2'S, COPIED ACROSS BY HAND (GameUI.Boat). Title, a speed Bar with an Arrow, a
-- Speed readout, and a Compass that drives itself off the camera from its own CompassUpdater script -
-- that one needs nothing from here. Optional: if the frame is missing the driving loop just runs
-- without a dashboard.
local BoatUI = nil
local CountryCode = nil

-- Other people's boats, keyed by player: the last move vector they sent and when.
local RemoteInputs = {}

-- Forward-declared so SetHud can drive it. The control card follows the dashboard exactly - both are
-- the driver's, and neither belongs to a passenger - so hanging it here means every existing call
-- site covers it and a new one cannot forget.
local SetControlsVisible

local function SetHud(Visible, BoatName)
	-- BEFORE the early-out below. The two can legitimately disagree, because the card is console-only
	-- and the dashboard is not, so it has to be re-evaluated even when the dashboard has not moved.
	SetControlsVisible(Visible)

	if not BoatUI or BoatUI.Visible == Visible then
		return
	end
	BoatUI.Visible = Visible
	if Visible and BoatName then
		BoatUI.Title.Text = BoatName
	end
end

local function GetCharacter()
	return LocalPlayer.Character
end

local function GetHumanoid()
	local Character = GetCharacter()
	return Character and Character:FindFirstChildOfClass("Humanoid")
end

local function SetToolsEnabled(Enabled)
	if ToolEquipController and ToolEquipController.SetEnabled then
		pcall(ToolEquipController.SetEnabled, Enabled)
	end
end

-- NOTHING ELSE IS PRESSABLE WHILE SEATED. A seated player is inside the activation radius of every
-- other seat on the same hull, so without this the boat reads as a wall of E prompts you cannot use -
-- you are already sitting down. The dock prompt goes too, and that one is not cosmetic: opening the
-- catalogue fires DespawnBoat, which would delete the hull out from under the person driving it.
--
-- Client-side only, which is what makes it per-player: one passenger sitting down must not blank the
-- prompts for everyone else aboard.
-- THE WHEEL IS THE ONE SEAT THAT IS NOT SHARED (Marc, v3.8.58).
--
-- Anyone may take a PASSENGER seat on anyone's boat - that is what a four-seater is for, and the server
-- allows it deliberately. The DRIVER seat is owner-only, and BoatService has always refused a foreign
-- request for it. What it could not do is stop the prompt being OFFERED: a hull is cloned from a
-- template whose prompts are all Enabled, so every player saw "Drive" floating over every boat in the
-- bay and got silence when they pressed it.
--
-- OWNERSHIP IS READ FROM THE Owner ObjectValue, the same value the server's refusal tests, so the
-- button and the rule cannot disagree about who may steer. The hull's NAME is the fallback: SpawnBoat
-- names it after its owner, and a name is on the model itself rather than in a child that may not have
-- replicated yet.
local function IsOwnBoat(Boat)
	if typeof(Boat) ~= "Instance" then
		return false
	end

	local Owner = Boat:FindFirstChild("Owner")
	if Owner and Owner:IsA("ObjectValue") and Owner.Value then
		return Owner.Value == LocalPlayer
	end

	return Boat.Name == LocalPlayer.Name
end

-- Attachment -> seat -> Seats -> boat, walked fresh every time rather than captured, for the same
-- reason BindPrompt gives below: a prompt can be seen before its model has finished parenting.
local function IsForeignDrivePrompt(Prompt)
	if Prompt.Name ~= "SitPrompt" then
		return false
	end

	local Seat = Prompt.Parent and Prompt.Parent.Parent
	if not Seat or Seat.Name ~= BoatConfig.DriverSeatName then
		return false
	end

	local Boat = Seat.Parent and Seat.Parent.Parent
	return Boat ~= nil and not IsOwnBoat(Boat)
end

local function SetSeatPromptsEnabled(Enabled)
	local function Apply(Root)
		if not Root then
			return
		end
		for _, D in ipairs(Root:GetDescendants()) do
			if D:IsA("ProximityPrompt") and (D.Name == "SitPrompt" or D.Name == "BoatPrompt") then
				-- Standing up turns the seats back on, and "on" for somebody else's wheel is still off.
				D.Enabled = Enabled and not IsForeignDrivePrompt(D)
			end
		end
	end

	Apply(WorldFolder)
	Apply(workspace:FindFirstChild("GAME") and workspace.GAME:FindFirstChild("Plots"))
end

-- ASSERTED ON A SWEEP RATHER THAN ONLY WHEN A PROMPT ARRIVES.
--
-- BindPrompt runs on DescendantAdded, which is the wrong moment to ask who owns a boat: the prompt can
-- arrive before the Owner value the answer depends on, and a wrong answer there would stand for the
-- rest of the session with nothing to correct it. This walks the Boats folder only - a handful of
-- models, not the plots - and asserts BOTH directions every pass, so whatever went wrong, the next
-- second puts it right. Same shape as the processor panel sweep, and for the same reason.
local function RefreshDrivePrompts()
	if not WorldFolder then
		return
	end

	for _, D in ipairs(WorldFolder:GetDescendants()) do
		if D:IsA("ProximityPrompt") and D.Name == "SitPrompt" then
			local Want = CurrentSeat == nil and not IsForeignDrivePrompt(D)
			if D.Enabled ~= Want then
				D.Enabled = Want
			end
		end
	end
end

-- SITTING DOWN IS AN ANIMATION, NOT A SEAT. These are not Roblox Seats - the character is bolted to a
-- plain part by a Motor6D and put on PlatformStand - so no sit animation happens by itself and the
-- default Animate script has nothing to say about the state. Whatever Animation instance the seat
-- carries is played here instead, at ACTION priority so it beats the idle loop Animate leaves running.
--
-- Played on the OWNING client, which is what replicates it: everyone else sees the pose without the
-- server touching a humanoid.
local SeatTrack = nil
local SeatTrackScrubs = false

-- THE DEFAULT ANIMATE SCRIPT HAS TO BE SILENCED, not just out-prioritised. It keeps its idle running at
-- full weight the whole time somebody is aboard - PlatformStand is not a state it reacts to - and it
-- only loses the joints the seat animation actually keyframes. Everything else blends, which is what
-- makes a driver's arms read as almost-right rather than right.
local function SetAnimateEnabled(Enabled)
	local Character = GetCharacter()
	local Animate = Character and Character:FindFirstChild("Animate")
	if Animate and Animate:IsA("LocalScript") then
		Animate.Disabled = not Enabled
	end

	if Enabled then
		return
	end

	-- Disabling the script stops it starting anything NEW; whatever it had running keeps going.
	local Humanoid = GetHumanoid()
	local Animator = Humanoid and Humanoid:FindFirstChildOfClass("Animator")
	if not Animator then
		return
	end
	for _, Track in ipairs(Animator:GetPlayingAnimationTracks()) do
		if Track ~= SeatTrack then
			Track:Stop(0)
		end
	end
end

local function StopSeatAnimation()
	if SeatTrack then
		local Old = SeatTrack
		pcall(function()
			Old:Stop(BoatConfig.AnimationFadeSeconds)
		end)
		-- DESTROYED once the fade has run. PlaySeatAnimation loads a fresh track every time a seat is
		-- taken, and only ever stopped it - so each boarding left one more AnimationTrack on the
		-- character's Animator until the next respawn. Delayed rather than immediate so the fade-out
		-- still plays instead of the pose snapping off.
		task.delay((tonumber(BoatConfig.AnimationFadeSeconds) or 0) + 0.1, function()
			pcall(function()
				Old:Destroy()
			end)
		end)
		SeatTrack = nil
	end
	SeatTrackScrubs = false
	SetAnimateEnabled(true)
end

local function PlaySeatAnimation(Seat)
	StopSeatAnimation()

	local Animation = Seat:FindFirstChildOfClass("Animation")
	local Humanoid = GetHumanoid()
	local Animator = Humanoid and Humanoid:FindFirstChildOfClass("Animator")
	-- A seat with no Animation child is simply still. That is a deliberate non-failure: a hull imported
	-- without one should sail, not error every time somebody sits in it.
	if not (Animation and Animator) or Animation.AnimationId == "" then
		return
	end

	local Ok, Track = pcall(Animator.LoadAnimation, Animator, Animation)
	if not (Ok and Track) then
		return
	end

	-- PRIORITY AND LOOPING ARE THE ANIMATION'S OWN. Both of Marc's takes are authored Action2, which is
	-- higher than anything Animate runs; forcing them down to Action here was making the blend worse
	-- rather than better.
	Track:Play(BoatConfig.AnimationFadeSeconds)
	SeatTrack = Track

	-- THE DRIVER'S TAKE IS A DIAL, NOT A LOOP. Marc's driving animation is a one-second sweep of the
	-- right hand round a circle 1.3 studs across, 1.4 studs in front of the chest - measured, and that
	-- is the wheel's rim. Left to run on its own clock it restarts every second, and its first and last
	-- frames do not meet (the left hand travels 1.2 studs across the take), so the wrap is a visible
	-- snap - which is exactly the constant repeat it reads as.
	--
	-- So the clock is stopped here and Step picks the frame from how far the wheel is turned instead:
	-- centred wheel holds the middle frame and the hands are still, and turning sweeps the arm exactly
	-- as far as the wheel goes. The passenger take is a single frame with no length at all, so it is
	-- left to hold by itself.
	if Seat.Name == BoatConfig.DriverSeatName then
		SeatTrackScrubs = true
		Track:AdjustSpeed(0)
	end

	SetAnimateEnabled(false)
end

local function GetMovers(Boat)
	local Root = Boat and Boat.PrimaryPart
	if not Root then
		return nil
	end
	return Root,
		Root:FindFirstChild("BoatFloat"),
		Root:FindFirstChild("BoatGyro"),
		Root:FindFirstChild("BoatVelocity")
end

-- THE WHEEL TURNS ON EVERYBODY'S SCREEN FOR FREE. It is driven from the same move vector the movement
-- maths already runs on, so the driver's client, the passengers' and anyone watching from a passing
-- boat all sweep their own copy from a number that was being relayed anyway - no extra packet, and no
-- chance of the wheel disagreeing with the heading it is supposed to be causing.
--
-- THE STATE LIVES IN THE JOINT, NOT IN A TABLE BESIDE IT.
--
-- The first version of this kept the eased angle in a weak-keyed table, which is a trap in Roblox: the
-- entry is dropped as soon as the Lua wrapper for the Motor is collected, and the wrapper is
-- collected whenever nothing in Lua happens to be holding it - the joint still sitting in the
-- DataModel does not keep it alive. So mid-turn, at no particular moment, the wheel snapped back to
-- centre and took the driver's arm with it. Reading the angle back out of C1 cannot go stale, needs no
-- cleanup when a hull is destroyed, and leaves exactly one copy of the number.
local function GetWheelMotor(Boat)
	local Root = Boat and Boat.PrimaryPart
	local Motor = Root and Root:FindFirstChild(BoatConfig.WheelMotorName)
	return (Motor and Motor:IsA("Motor6D")) and Motor or nil
end

local function GetWheelSign(Motor)
	local Wheel = Motor.Part1
	return (Wheel and Wheel:GetAttribute("WheelSign")) or 1
end

-- IN INPUT SPACE: +1 is a left turn on EVERY hull. The per-model sign is applied on the way into C1
-- and undone on the way back out, so nothing downstream - least of all the driver's arm - has to know
-- which way this particular wheel happens to spin.
local function GetSteer(Motor)
	local X = Motor.C1:ToEulerAnglesXYZ()
	local Degrees = -math.deg(X)
	return math.clamp(Degrees / (BoatConfig.WheelMaxDegrees * GetWheelSign(Motor)), -1, 1)
end

local function GetBoatSteer(Boat)
	local Motor = GetWheelMotor(Boat)
	return Motor and GetSteer(Motor) or 0
end

local function UpdateWheel(Root, Move, DeltaTime)
	local Motor = Root:FindFirstChild(BoatConfig.WheelMotorName)
	if not (Motor and Motor:IsA("Motor6D")) then
		return
	end


	-- EASED, NOT SET. The steering input is already lerped, but only on the driver's own client - remote
	-- boats get theirs in 5 Hz steps, and a wheel snapping between locks reads as a switch. Smoothing
	-- here means both look the same.
	local Target = math.clamp(Move.X, -1, 1)
	local Current = GetSteer(Motor)
	Current += (Target - Current) * math.min(DeltaTime * BoatConfig.WheelLerp, 1)

	-- The per-model sign goes on HERE and nowhere else - it is measured by the server, because the
	-- wheel's spin axis faces the bow on one of these hulls and the stern on the other. See PrepareWheel.
	-- Part1.CFrame = Part0.CFrame * C0 * C1:Inverse(), so the angle is also negated ONCE, here, rather
	-- than every reader having to work out which way an inverse turns.
	Motor.C1 = CFrame.Angles(-math.rad(Current * BoatConfig.WheelMaxDegrees * GetWheelSign(Motor)), 0, 0)
end

-- THE HULL'S OWN AUDIO AND ITS WAKE.
--
-- Driven from inside ApplyMovement, which means they run for EVERY boat being simulated and not just
-- the one you are steering - a ship sailing past ought to creak and foam as well, and it does, off the
-- move vector already being relayed for it.
--
-- The authored volume is stashed on the Sound itself the first time it plays, because stopping fades
-- it to zero and there would otherwise be nothing left to fade back UP to. An attribute rather than a
-- table beside it, for the same reason the wheel angle lives in its joint: state kept next to the
-- instance cannot be quietly collected out from under the code that needs it.
local function BaseVolume(Sound)
	local Base = Sound:GetAttribute("BaseVolume")
	if not Base then
		Base = Sound.Volume
		Sound:SetAttribute("BaseVolume", Base)
	end
	return Base
end

-- THE CHARACTER'S OWN MOVEMENT SOUNDS ARE WRONG THE MOMENT IT IS BOLTED TO A BOAT (Marc, v3.8.57).
--
-- Footsteps were audible while driving, and the cause is the same design decision that forced
-- SetAnimateEnabled above: these are not Roblox Seats. Roblox's default RbxCharacterSounds stops every
-- looped movement sound on the SEATED state - and PlatformStanding, which this game uses instead, has
-- no entry in that script's state table at all. Nothing ever stops the footstep loop, and its per-frame
-- updater keeps it audible while "velocity > 0.5 AND MoveDirection > 0.5": the welded character's
-- velocity IS the hull's, and the movement key is the one steering the boat.
--
-- MUTED RATHER THAN STOPPED, deliberately. That updater re-Plays a stopped sound on the very next
-- frame, so Stop() would be a fight with no end - but it never writes Volume for these, so zero is a
-- level it does not argue with. See BoatConfig.SilencedCharacterSounds for which sounds and why.
--
-- REASSERTED EVERY FRAME from the drive loop rather than set once on boarding, which also covers a
-- respawn mid-voyage handing the player a brand new character with brand new sounds.
local function SetCharacterSoundsMuted(Muted)
	local Character = GetCharacter()
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	for _, Name in ipairs(BoatConfig.SilencedCharacterSounds or {}) do
		local Sound = Root:FindFirstChild(Name)
		if Sound and Sound:IsA("Sound") then
			-- Stashed BEFORE zeroing, through the same helper the hull sounds use, or the authored level is
			-- gone and there is nothing left to restore on the way out.
			local Base = BaseVolume(Sound)
			local Want = Muted and 0 or Base
			if Sound.Volume ~= Want then
				Sound.Volume = Want
			end
		end
	end
end

local function StartHullSound(Sound)
	if not (Sound and Sound:IsA("Sound")) then
		return
	end
	local Base = BaseVolume(Sound)
	if Sound.IsPlaying and Sound.Volume >= Base then
		return
	end
	if not Sound.IsPlaying then
		Sound:Play()
	end
	-- Tweened back up rather than assigned: a fade-out still running on this property would keep
	-- overwriting a plain assignment, and starting a new tween on the same property cancels the old one.
	TweenService:Create(Sound, TweenInfo.new(0.15), { Volume = Base, PlaybackSpeed = 1 }):Play()
end

-- Every emitter on the boat, not just the ones under Root.
--
-- The wake system only ever scanned Root:GetDescendants(), which was fine when the only emitters were
-- PirateShip's three Wake attachments parented to Root. The new VFXAttachments on Boat sit on the hull
-- MESH, a sibling of Root - so nothing ever touched them and they ran flat out from the moment the
-- boat spawned, parked or not.
local function ForEachEmitter(Boat, Handler)
	for _, Descendant in ipairs(Boat:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Handler(Descendant)
		end
	end
end

local function UpdateHullEffects(Boat, Root, Move)
	StartHullSound(Root:FindFirstChild(BoatConfig.AmbienceSoundName))
	StartHullSound(Boat:FindFirstChild(BoatConfig.MusicSoundName, true))

	-- Never falls to zero: a hull still under way disturbs the water even at idle throttle, and an
	-- emitter that stops dead reads as a bug rather than as stillness.
	local Rate = math.clamp(BoatConfig.WakeRateMax * math.abs(Move.Y),
		BoatConfig.WakeRateMin, BoatConfig.WakeRateMax)

	ForEachEmitter(Boat, function(Emitter)
		Emitter.Enabled = true
		Emitter.Rate = Rate
	end)
end

-- The ship GROANS to a halt rather than being switched off - the pitch drops with the volume over the
-- same half second, which is the whole trick and is Timber 2's.
local function StopHullEffects(Boat, Root)
	local Ambience = Root:FindFirstChild(BoatConfig.AmbienceSoundName)
	if Ambience and Ambience:IsA("Sound") then
		BaseVolume(Ambience)
		local Info = TweenInfo.new(BoatConfig.AmbienceFadeSeconds)
		TweenService:Create(Ambience, Info, {
			Volume = 0,
			PlaybackSpeed = BoatConfig.AmbienceStopPitch,
		}):Play()
		task.delay(BoatConfig.AmbienceFadeSeconds, function()
			-- Guarded: somebody may have taken the wheel again inside that half second.
			if Ambience.Parent and Ambience.Volume <= 0.01 then
				Ambience:Stop()
			end
		end)
	end

	local Music = Boat:FindFirstChild(BoatConfig.MusicSoundName, true)
	if Music and Music:IsA("Sound") then
		Music:Stop()
	end

	-- OFF, not idled down. WakeRateMin is for a boat under way at zero throttle; nobody is at the
	-- wheel here, and a parked hull should not be churning the water at all.
	ForEachEmitter(Boat, function(Emitter)
		Emitter.Rate = BoatConfig.WakeRateMin
		Emitter.Enabled = false
	end)
end

-- THE CONTROL CARD, bottom right while driving.
--
-- Built once from BoatConfig.Gamepad.Hints and then only shown and hidden, rather than rebuilt per
-- seat: the rows never change, and rebuilding would rebind every glyph each time a player sat down.
local ControlsPanel = nil
local ControlsBuilt = false

local function BuildControlsPanel()
	if ControlsBuilt then
		return
	end

	local PlayerGui = LocalPlayer:FindFirstChild("PlayerGui")
	local GameUI = PlayerGui and PlayerGui:FindFirstChild("GameUI")
	ControlsPanel = GameUI and GameUI:FindFirstChild("BoatControls")
	if not ControlsPanel then
		return
	end

	local Template = ControlsPanel:FindFirstChild("RowTemplate")
	if not Template then
		return
	end

	ControlsBuilt = true

	for Index, Hint in ipairs((BoatConfig.Gamepad or {}).Hints or {}) do
		local Row = Template:Clone()
		Row.Name = "Row" .. Index
		Row.LayoutOrder = Index
		Row.Visible = true

		local Label = Row:FindFirstChild("Label")
		if Label then
			Label.Text = Hint.Label or ""
		end

		local KeyImage = Row:FindFirstChild("KeyImage")
		local KeyText = Row:FindFirstChild("KeyText")
		if KeyText then
			KeyText.Text = Hint.Text or ""
		end

		if KeyImage and Hint.Key then
			KeybindIconManager.BindImageToKeybind(KeyImage, { Hint.Key }, false)

			-- THE TEXT IS THE FALLBACK FOR A KEY WITH NO ART. KeybindIconManager hides the image when
			-- it cannot resolve one, and that is indistinguishable from "wrong platform" - so the token
			-- simply mirrors it. Following the image's own Visible rather than deciding separately
			-- means a glyph added later takes over on its own, with nothing here to change.
			local function Mirror()
				if KeyText then
					KeyText.Visible = not KeyImage.Visible
				end
			end
			KeyImage:GetPropertyChangedSignal("Visible"):Connect(Mirror)
			Mirror()
		end

		Row.Parent = ControlsPanel
	end
end

-- Shown only while DRIVING and only on console. A keyboard player is already driving with WASD and a
-- card telling them so is clutter; a passenger has no controls to be told about either.
local ControlsWanted = false

function SetControlsVisible(Visible)
	ControlsWanted = Visible

	if Visible then
		BuildControlsPanel()
	end
	if not ControlsPanel then
		return
	end

	local Want = Visible and InputService.Platform == "Console"
	if ControlsPanel.Visible ~= Want then
		ControlsPanel.Visible = Want
	end
end

-- Picking a controller up mid-voyage should bring the card in, and putting it down should take it
-- away. Without this it would only ever be decided at the moment the player sat down.
local function RefreshControlsForPlatform()
	SetControlsVisible(ControlsWanted)
end

-- Applies a deadzone and rescales what is left, so the first usable input is a small one rather than
-- a jump straight to the deadzone's value.
local function ApplyDeadzone(Value, Deadzone)
	local Magnitude = math.abs(Value)
	if Magnitude <= Deadzone then
		return 0
	end

	return math.sign(Value) * ((Magnitude - Deadzone) / (1 - Deadzone))
end

-- Steering and throttle off a controller: the left stick's X, and the two triggers.
--
-- READ BY POLLING rather than by binding the triggers, deliberately. They are ANALOG - the value
-- lives in Position.Z, not in whether the button is down - and a ContextActionService bind would
-- both flatten that to on/off and SINK a key other systems read.
--
-- The stick's RAW X is used, not ControlModule's move vector, because that vector is camera-relative:
-- steering would then depend on where the player happens to be looking, and swinging the camera mid
-- turn would change which way the hull went.
local function GetGamepadDrive()
	local Settings = BoatConfig.Gamepad or {}
	local Steer, Throttle = 0, 0

	local Ok, States = pcall(function()
		return UserInputService:GetGamepadState(Enum.UserInputType.Gamepad1)
	end)
	if not Ok or not States then
		return 0, 0
	end

	for _, State in ipairs(States) do
		if State.KeyCode == Enum.KeyCode.Thumbstick1 then
			Steer = ApplyDeadzone(State.Position.X, tonumber(Settings.StickDeadzone) or 0.15)
		elseif State.KeyCode == (Settings.ForwardKey or Enum.KeyCode.ButtonR2) then
			Throttle += ApplyDeadzone(State.Position.Z, tonumber(Settings.TriggerDeadzone) or 0.06)
		elseif State.KeyCode == (Settings.ReverseKey or Enum.KeyCode.ButtonL2) then
			Throttle -= ApplyDeadzone(State.Position.Z, tonumber(Settings.TriggerDeadzone) or 0.06)
		end
	end

	return Steer, math.clamp(Throttle, -1, 1)
end

-- The shared movement maths, run for the local driver AND for every remote boat. One function, so a
-- boat can never look different on its driver's screen than on anyone else's.
local function ApplyMovement(Boat, Move, DeltaTime)
	local Root, Float, Gyro, Velocity = GetMovers(Boat)
	if not (Root and Float and Gyro and Velocity) then
		return 0
	end

	local Entry = BoatConfig.Get(Boat:GetAttribute("Type")) or {}
	local Speed = tonumber(Entry.Speed) or 30
	local TurnSpeed = tonumber(Entry.TurnSpeed) or 6

	-- REVERSE INVERTS STEERING. A hull pivots about its stern going backwards, so without this,
	-- backing off a sandbank turns the wrong way and feels broken rather than nautical.
	local Steer = Move.X
	if Move.Y < BoatConfig.ReverseThreshold then
		Steer = -Steer
	end

	-- Move.X, not Steer: the wheel shows what the driver is HOLDING. Reversing inverts where the hull
	-- goes, but the hands have not moved.
	UpdateWheel(Root, Move, DeltaTime)
	UpdateHullEffects(Boat, Root, Move)

	-- Turning authority falls away with throttle, so a boat at full speed carves rather than spins.
	local Forward = math.abs(Move.Y)
	local Turn = Steer * (1 - Forward / BoatConfig.TurnDamping) * TurnSpeed

	local Clock = tick()
	local _, Yaw = Root.CFrame:ToEulerAnglesYXZ()
	local Base = CFrame.new(Root.Position) * CFrame.Angles(0, Yaw + math.rad(Turn), 0)

	-- THE TWO SINE TERMS ARE THE ENTIRE SEA. A stationary boat rocks because of these, not because
	-- anything simulates water - the ocean is a flat plane and the hull is pinned to it.
	local Pitch = math.sin(Clock * BoatConfig.BobSpeedPitch) * BoatConfig.BobDegrees
		+ Move.Y * BoatConfig.PitchFromInput
	local Roll = math.sin(Clock * BoatConfig.BobSpeedRoll) * BoatConfig.BobDegrees
		+ Move.X * BoatConfig.RollFromInput

	Gyro.CFrame = Base * CFrame.Angles(
		math.rad(Pitch) * (tonumber(Entry.TiltMultY) or 1),
		0,
		math.rad(Roll) * (tonumber(Entry.TiltMultX) or 1)
	)

	local Boost = 1
	if LastBoostAt then
		local Remaining = 1 - math.clamp((Clock - LastBoostAt) / BoatConfig.BoostSeconds, 0, 1)
		Boost = 1 + Remaining * BoatConfig.BoostAmount
	end

	Velocity.Velocity = Base.LookVector * Move.Y * Speed * Boost
	-- Re-aimed every frame so the hull is held at the surface wherever it has drifted to, rather than
	-- being dragged back toward wherever it spawned.
	--
	-- GetFloatY, not GetSeaLevelY: this runs every frame and would otherwise drag the boat straight
	-- back down to the waterline, undoing the ride height the server spawned it at. The Type attribute
	-- is what the server stamped the hull with, so the per-boat figure is honoured here too.
	Float.Position = Vector3.new(Root.Position.X,
		BoatConfig.GetFloatY(Boat:GetAttribute("Type")), Root.Position.Z)

	return Root.AssemblyLinearVelocity.Magnitude
end

local function StopBoat(Boat)
	local Root, _, Gyro, Velocity = GetMovers(Boat)
	if not Root then
		return
	end

	if Velocity then
		Velocity.Velocity = Vector3.zero
	end
	if Gyro then
		-- Levelled off as it stops, or a boat abandoned mid-turn stays permanently heeled over.
		local _, Yaw = Gyro.CFrame:ToEulerAnglesYXZ()
		Gyro.CFrame = CFrame.new(Gyro.CFrame.Position) * CFrame.Angles(0, Yaw, 0)
	end

	-- Centred for the same reason the gyro is levelled: nothing is stepping this any more, so a wheel
	-- left at full lock stays there for as long as the hull is moored.
	local Motor = GetWheelMotor(Boat)
	if Motor then
		Motor.C1 = CFrame.identity
	end

	StopHullEffects(Boat, Root)
end

local function LeaveSeat()
	local Seat, Boat = CurrentSeat, CurrentBoat
	CurrentSeat, CurrentBoat = nil, nil
	LerpedMove = Vector3.zero

	local Humanoid = GetHumanoid()
	if Humanoid then
		Humanoid.PlatformStand = false
		Humanoid.AutoRotate = true
	end

	-- Given back the moment the weld is: from here the player is walking again, and their footsteps are
	-- their own. Restored through the stashed authored volume, so it comes back to what it was rather
	-- than to a constant written here.
	SetCharacterSoundsMuted(false)

	if Seat then
		Remotes.ExitSeat:FireServer(Seat)
	end

	if Boat and Boat.Parent and Seat and Seat.Name == BoatConfig.DriverSeatName then
		StopBoat(Boat)
		SetHud(false)
		Camera.FieldOfView = BoatConfig.BaseFieldOfView
		FovLerp = 0
		if WindSound then
			WindSound:Stop()
		end
	end

	StopSeatAnimation()

	-- Re-enabled LAST, so nothing can arm a tool while the character is still welded on.
	SetSeatPromptsEnabled(true)
	SetToolsEnabled(true)
end

local function AttemptSit(Seat)
	if CurrentSeat or not Seat or not Seat.Parent then
		return
	end

	local Occupant = Seat:FindFirstChild("Occupant")
	if Occupant and Occupant.Value then
		return
	end

	local Boat = Seat.Parent and Seat.Parent.Parent
	if not Boat then
		return
	end

	local Ok, Accepted = pcall(function()
		return Remotes.SitInSeat:InvokeServer(Seat)
	end)
	if not (Ok and Accepted) then
		return
	end

	CurrentSeat = Seat
	CurrentBoat = Boat
	LerpedMove = Vector3.zero
	FovLerp = 0

	-- The axe arms itself near any node, and a boat drifting past the shoreline is near plenty of
	-- them. Suppressed for the whole voyage rather than fought frame by frame.
	SetToolsEnabled(false)
	SetSeatPromptsEnabled(false)

	-- After the tools, deliberately: an equipped axe would be holding the arms in a pose of its own.
	PlaySeatAnimation(Seat)

	-- THE SEAT GOING AWAY IS THE EXIT SIGNAL. The beaching sweep clears the Seats folder before the
	-- hull is destroyed, precisely so a passenger is released rather than deleted along with it.
	Seat.Destroying:Connect(function()
		if CurrentSeat == Seat then
			LeaveSeat()
		end
	end)

	if WindSound and Seat.Name == BoatConfig.DriverSeatName then
		WindSound.Volume = 0
		WindSound:Play()
	end
end

-- Used by BoatMenuController after a spawn, so buying a boat ends with the player already at the
-- wheel rather than standing on the jetty looking at it. Same path as the seat prompt, so there is
-- only ever one way into a seat.
function BoatController.RequestSit(Seat)
	AttemptSit(Seat)
end

-- Is the local player aboard, and on what? Returns the boat and the seat, or nil.
--
-- EXPOSED SO NOTHING ELSE HAS TO GUESS. Anything that moves the character has to know, because a seat
-- here is a plain part joined by a Motor6D rather than a Seat - so while somebody is aboard, the
-- character and the hull are ONE physics assembly and moving one moves the other. Reading PlatformStand
-- or hunting for a Motor6D from the outside would be a second, worse answer to a question this module
-- already knows exactly.
--
-- BOTH ARE RECHECKED FOR A PARENT. The beaching sweep clears the Seats folder before destroying a hull,
-- and Seat.Destroying calls LeaveSeat - but a caller asking inside that same frame would otherwise be
-- told the player is aboard a boat that is already gone.
function BoatController.GetSeatedBoat()
	if CurrentSeat and CurrentSeat.Parent and CurrentBoat and CurrentBoat.Parent then
		return CurrentBoat, CurrentSeat
	end

	return nil
end

local function BindPrompt(Prompt)
	if not Prompt:IsA("ProximityPrompt") or Prompt.Name ~= "SitPrompt" then
		return
	end

	-- Boats stream in while someone is aboard, so a fresh hull must not arrive advertising seats.
	if CurrentSeat then
		Prompt.Enabled = false
	end

	Prompt.Triggered:Connect(function(Player)
		if Player ~= LocalPlayer then
			return
		end
		-- Attachment -> seat part. Resolved at TRIGGER time, never captured when the prompt was bound:
		-- the prompt may have been seen before the model finished parenting.
		local Attachment = Prompt.Parent
		local Seat = Attachment and Attachment.Parent
		if Seat and Seat:IsA("BasePart") then
			AttemptSit(Seat)
		end
	end)
end

local function Step(DeltaTime)
	-- OTHER PEOPLE'S BOATS, re-simulated locally from their last relayed input.
	local Clock = tick()
	for Player, Data in pairs(RemoteInputs) do
		if Clock - Data.At > BoatConfig.StaleSeconds then
			RemoteInputs[Player] = nil
		else
			local Boat = WorldFolder:FindFirstChild(Player.Name)
			local Root = Boat and Boat.PrimaryPart
			local Character = GetCharacter()
			local Here = Character and Character.PrimaryPart
			-- Range-gated: simulating a hull nobody can see is wasted every frame.
			if Root and Here and (Root.Position - Here.Position).Magnitude <= BoatConfig.ThirdPartyRange then
				ApplyMovement(Boat, Data.Move, DeltaTime)
			end
		end
	end

	if not (CurrentSeat and CurrentSeat.Parent) then
		SetHud(false)
		return
	end

	-- Reasserted every frame: a respawn or a Humanoid state change would otherwise stand the
	-- character up out of the weld mid-voyage.
	local Humanoid = GetHumanoid()
	if Humanoid then
		Humanoid.PlatformStand = true
	end

	-- Same reassertion, same reason: PlatformStand is what leaves the footstep loop running, so the mute
	-- belongs exactly where PlatformStand is set.
	SetCharacterSoundsMuted(true)

	-- PASSENGERS GET NO DASHBOARD. The HUD is the driver's instrument panel, not a boat indicator.
	if CurrentSeat.Name ~= BoatConfig.DriverSeatName then
		SetHud(false)
		return
	end
	if not (CurrentBoat and CurrentBoat.Parent) then
		SetHud(false)
		return
	end

	-- THE INPUT IS EASED, NOT THE VELOCITY. This lerp is the entire acceleration curve - the hull is
	-- nearly massless, so there is no inertia doing it for us, and the feel comes from here.
	-- SHAPED LIKE A MOVE VECTOR either way, so everything downstream - the lerp, the wheel, the tilt,
	-- the sync to other clients - stays identical on both control schemes. Only where the two numbers
	-- come from changes.
	local Raw
	if (BoatConfig.Gamepad or {}).Enabled ~= false and InputService.Platform == "Console" then
		local Steer, Throttle = GetGamepadDrive()

		-- SIGNS TRACED THROUGH, not guessed, because Move below negates BOTH of these and getting
		-- either backwards is the kind of thing that only shows up on hardware:
		--   stick right, X = +1  ->  Move.X = -1  ->  Turn negative  ->  hull swings right
		--   R2, Throttle = +1    ->  Raw.Z = -1   ->  Move.Y = +1    ->  forward
		-- which matches what ControlModule hands back for D and W respectively.
		Raw = Vector3.new(Steer, 0, -Throttle)
	else
		Raw = ControlModule and ControlModule:GetMoveVector() or Vector3.zero
	end

	LerpedMove = LerpedMove:Lerp(Raw, math.min(DeltaTime * BoatConfig.AccelLerp, 1))
	local Move = Vector2.new(-LerpedMove.X, -LerpedMove.Z)

	local Speed = ApplyMovement(CurrentBoat, Move, DeltaTime)

	-- The arm is driven by the WHEEL, not by the input: the wheel is already eased, so the hand inherits
	-- that smoothing for free and can never be somewhere the wheel is not.
	if SeatTrackScrubs and SeatTrack and SeatTrack.Length > 0 then
		-- RE-ASSERTED, not set once at Play: AdjustSpeed called before the asset has finished loading
		-- does not reliably stick, and a track still running on its own clock while this line also moves
		-- it fights itself every frame.
		if SeatTrack.Speed ~= 0 then
			SeatTrack:AdjustSpeed(0)
		end

		-- LEFT IS THE START OF THE TAKE. The hand sits at the character's -X at t=0 and +X at t=1, and a
		-- left turn sweeps the rim leftward over the top - so +1 (left) is frame ZERO, not frame one.
		-- Mapping it the other way round had the arm sweeping against the wheel, and pinned the take to
		-- its first frame while holding right.
		local Normalised = (1 - GetBoatSteer(CurrentBoat)) / 2
		-- Held just short of the end, because at exactly Length a looping track wraps to the first frame.
		SeatTrack.TimePosition = Normalised * (SeatTrack.Length - 0.001)
	end

	local Type = CurrentBoat:GetAttribute("Type")
	local Entry = Type and BoatConfig.Get(Type)
	SetHud(true, Entry and (Entry.DisplayName or Type) or Type)

	if BoatUI and BoatUI.Visible and Entry then
		-- The needle never quite reaches the end of the bar (clamped at .9) and carries a fast, tiny
		-- wobble on top - both Timber 2's, and both are why it reads as an instrument rather than a
		-- progress bar.
		local Percent = math.clamp(Speed / (tonumber(Entry.Speed) or 1), 0, 0.9)
		BoatUI.Bar.Arrow.Position = UDim2.fromScale((Percent + math.sin(tick() * 30) / 300) + 0.05, 1)
		BoatUI.Speed.Text = BoatConfig.FormatSpeed(Speed, CountryCode)
	end

	-- Speed sells itself through the camera rather than a number: field of view widens, the view
	-- shakes past a threshold, and the wind rises.
	FovLerp = FovLerp + ((Speed / BoatConfig.FovDivisor) - FovLerp) * BoatConfig.FovLerp
	Camera.FieldOfView = BoatConfig.BaseFieldOfView + FovLerp

	local Over = math.max(Speed - BoatConfig.ShakeAboveSpeed, 0)
	if Over > 0 then
		local Clock2 = tick()
		Camera.CFrame = Camera.CFrame * CFrame.new(
			(math.sin(Clock2 * 30) * 2 * Over / 35) / 15,
			0,
			(math.sin(Clock2 * 15) * 4 * Over / 35) / 15
		)
	end

	if WindSound then
		-- Scaled AGAINST the authored level rather than replacing it, so the Sound's own Volume stays the
		-- one knob that sets how loud the wind gets.
		WindSound.Volume = WindBaseVolume * math.clamp(Speed / 45, 0, 1)
		WindSound.PlaybackSpeed = 0.7 + Speed / 35
	end

	if tick() - LastSync > BoatConfig.SyncRate then
		LastSync = tick()
		Remotes.SyncBoat:FireServer(Move.X, Move.Y)
	end
end

function BoatController.Start()
	if IsStarted or BoatConfig.Enabled == false then
		return
	end
	IsStarted = true

	task.spawn(function()
		Remotes = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Boats")
		WorldFolder = workspace:WaitForChild("GAME"):WaitForChild(BoatConfig.WorldFolderName)

		local GameUI = LocalPlayer:WaitForChild("PlayerGui"):WaitForChild("GameUI")
		BoatUI = GameUI:FindFirstChild("Boat")
		if BoatUI then
			BoatUI.Visible = false
		end

		-- Fails often enough in Studio that the pcall result is allowed to stay nil; KPH is the fallback.
		pcall(function()
			CountryCode = LocalizationService:GetCountryRegionForPlayerAsync(LocalPlayer)
		end)

		pcall(function()
			local PlayerModule = LocalPlayer:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule")
			ControlModule = require(PlayerModule:WaitForChild("ControlModule"))
		end)

		pcall(function()
			ToolEquipController = require(script.Parent.Parent:WaitForChild("Resources")
				:WaitForChild("ToolEquipController"))
		end)

		-- OPTIONAL, AND STILL OPTIONAL NOW THAT IT EXISTS. Marc added SoundService.SFX.Wind
		-- (rbxassetid://687874741) and that is all it took to wake this layer up - the name is the whole
		-- contract, via BoatConfig.WindSoundName. Delete the Sound and the boats go quiet rather than
		-- erroring, which is why this is a FindFirstChild and not a WaitForChild.
		local SFX = SoundService:FindFirstChild("SFX")
		local Template = SFX and SFX:FindFirstChild(BoatConfig.WindSoundName, true)
		if Template and Template:IsA("Sound") then
			WindBaseVolume = Template.Volume
			WindSound = Template:Clone()
			WindSound.Looped = true
			WindSound.Parent = SoundService
		end

		for _, D in ipairs(WorldFolder:GetDescendants()) do
			BindPrompt(D)
		end
		WorldFolder.DescendantAdded:Connect(BindPrompt)

		-- Ownership is settled here, on a sweep, rather than inside BindPrompt above.
		task.spawn(function()
			RefreshDrivePrompts()
			while true do
				task.wait(tonumber(BoatConfig.DrivePromptSweepSeconds) or 1)
				RefreshDrivePrompts()
			end
		end)

		Remotes.SyncBoat.OnClientEvent:Connect(function(X, Y, Player)
			if Player == LocalPlayer then
				return
			end
			RemoteInputs[Player] = {
				Move = Vector2.new(math.clamp(X, -1, 1), math.clamp(Y, -1, 1)),
				At = tick(),
			}
		end)

		Remotes.StopBoat.OnClientEvent:Connect(function(Player, BoatName)
			RemoteInputs[Player] = nil
			local Boat = WorldFolder:FindFirstChild(BoatName)
			if Boat then
				StopBoat(Boat)
			end
		end)

		-- Rises and dissolves rather than blinking out, so a beached boat reads as being taken away.
		Remotes.BoatFade.OnClientEvent:Connect(function(Boat)
			if typeof(Boat) ~= "Instance" or not Boat:IsA("Model") then
				return
			end
			local Info = TweenInfo.new(BoatConfig.FadeSeconds, Enum.EasingStyle.Linear)
			for _, Part in ipairs(Boat:GetDescendants()) do
				if Part:IsA("BasePart") then
					Part.CanCollide = false
					TweenService:Create(Part, Info, { Transparency = 1 }):Play()
				end
			end
			local Root = Boat.PrimaryPart
			if Root then
				Root.Anchored = true
				TweenService:Create(Root, Info, { CFrame = Root.CFrame + Vector3.new(0, 5, 0) }):Play()
			end
		end)

		Players.PlayerRemoving:Connect(function(Player)
			RemoteInputs[Player] = nil
		end)

		InputService.PlatformChanged:Connect(RefreshControlsForPlatform)

		-- Jump is the exit, matching every other seat in the game.
		UserInputService.JumpRequest:Connect(function()
			if CurrentSeat then
				LeaveSeat()
			end
		end)

		LocalPlayer.CharacterAdded:Connect(function()
			if CurrentSeat then
				LeaveSeat()
			end
		end)

		RunService.RenderStepped:Connect(function(DeltaTime)
			local Ok, Err = pcall(Step, DeltaTime)
			if not Ok then
				warn("[Boats] step failed: " .. tostring(Err))
			end
		end)
	end)
end

return BoatController
