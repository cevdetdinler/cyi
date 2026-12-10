-- BoatConfig.luau
-- Boats: what you can buy, how each one handles, and every constant the movement uses.
--
-- HOW A BOAT ACTUALLY MOVES, because none of this is Roblox's vehicle system and the numbers below
-- only make sense against it:
--   Three BodyMovers ride the hull's Root part. BodyPosition pins it to sea level on the Y axis ONLY -
--   that is the entire flotation model, there is no buoyancy and no wave simulation. BodyGyro owns
--   heading and tilt, BodyVelocity owns horizontal thrust. The server then hands NETWORK OWNERSHIP to
--   the driver, so the driver's own client integrates the movement every frame and it feels immediate.
--   Everyone else re-runs the same maths locally from a move vector relayed at SyncRate.
--
-- Used by:
--   Server.GAME.Boats.BoatService        spawning, seats, purchases, beaching
--   Client.GAME.Boats.BoatController     the driving loop
--   Client.GAME.Boats.BoatMenuController the catalogue and preview

local BoatConfig = {}

BoatConfig.Enabled = true

-- WORLD
BoatConfig.AssetFolderName = "Boats" -- ReplicatedStorage.Assets.GAME.<this>
BoatConfig.WorldFolderName = "Boats" -- workspace.GAME.<this>
BoatConfig.RootName = "Root"
BoatConfig.SeatsFolderName = "Seats"
BoatConfig.DriverSeatName = "Driver"

-- WHERE THE DOCK IS. Authored as a BoatDock model inside this plot's template, carrying a Prompt
-- part, a SpawnPos attachment and a Cam part.
--
-- THE TILE MUST BE PERMANENTLY COASTAL, which is a stronger requirement than "has water next to it".
-- Most of the island's edge is only water because the player has not expanded there yet, and a dock
-- facing a plot they later buy would end up spawning boats inside their own land. Plot +Y is world +Z,
-- so the seaward side of 2,0 is -Z, and no template exists at 1,-1 or 2,-1 - the only negative-Y tile
-- in the whole set is 0,-1, far away on X. That water can never be built over.
--
-- 2,0 was picked over 1,0 because it ALREADY HAS A JETTY MODELLED INTO IT (the epicdock planks running
-- out to z = -480.6). The dock adds an invisible prompt anchor over the deck and nothing else - the
-- first attempt bolted a bollard, a pad and a sign onto a bare tile, which read as a prop dropped from
-- orbit rather than a dock.
BoatConfig.DockPlotCoords = "2,0"
BoatConfig.DockModelName = "BoatDock"

-- SEA LEVEL.
--
-- MEASURED AT RUNTIME, not trusted from this file. The ocean is a per-client plane that FOLLOWS the
-- player (see OceanConfig) - it is a different rectangle on every screen, and only its Y is stable.
-- So the service reads the part's height once and uses that; the number here is only the fallback for
-- a world where the part is missing, and matches what the plane is authored at today.
BoatConfig.SeaLevelPartName = "OceanTop" -- keep in step with OceanConfig.PartName
BoatConfig.SeaLevelFallbackY = -16.92

-- How far above sea level a hull's root is held. Both boats sat exactly ON the waterline and read as
-- half-sunk; this lifts them. Per-boat RideHeight on an entry in Boats overrides it.
BoatConfig.RideHeight = 2

-- THE MOVERS. Deliberately the legacy BodyMovers rather than AlignPosition/AlignOrientation/
-- LinearVelocity: this is a faithful port, and the feel comes from these exact response curves.
BoatConfig.FloatForce = 1000000 -- BodyPosition MaxForce, Y axis only
BoatConfig.ThrustForce = 4000000 -- BodyVelocity MaxForce, X and Z only
BoatConfig.GyroPMultiplier = 3 -- BodyGyro.P is multiplied by this
BoatConfig.VelocityPMultiplier = 3 -- BodyVelocity.P is multiplied by this

-- FEEL
--
-- ACCELERATION IS A LERP ON THE INPUT, not on the velocity. The move vector is eased toward the stick
-- at DeltaTime * AccelLerp, and thrust is read straight off the eased value - so a boat leans into a
-- turn and coasts out of one without any drag maths.
BoatConfig.AccelLerp = 3
-- Below this on the forward axis counts as REVERSING, and steering inverts - which is how a real hull
-- behaves, and without it backing off a beach steers the wrong way.
BoatConfig.ReverseThreshold = -0.05
-- Turning authority falls off with forward speed: Turn = Steer * (1 - |Forward| / this) * TurnSpeed.
-- At 3 a boat at full throttle keeps two thirds of its turn rate.
BoatConfig.TurnDamping = 3

-- GAMEPAD DRIVING
--
-- On a controller the boat is driven like a car rather than like a character: the TRIGGERS are the
-- throttle and the left stick only steers. Pushing a stick forward to go forward works, but it means
-- steering and throttle share one axis, so a hard turn also cuts the power - which is exactly what
-- the stick does on foot and exactly wrong at sea.
--
-- The triggers are ANALOG, so this gives fine throttle control for free: a light pull idles out of a
-- dock, a full pull is flat out. Nothing else in the game reads them.
BoatConfig.Gamepad = {
	Enabled = true,

	ForwardKey = Enum.KeyCode.ButtonR2,
	ReverseKey = Enum.KeyCode.ButtonL2,

	-- Sticks rest slightly off centre and triggers rarely read a clean zero, so both get a floor.
	-- Below it the boat holds its heading instead of drifting a degree at a time while parked.
	StickDeadzone = 0.15,
	TriggerDeadzone = 0.06,

	-- THE CONTROL CARD, bottom right while driving. Console only - a keyboard player is already
	-- driving with WASD and does not need telling.
	--
	-- Text is a FALLBACK, not a decoration: KeybindIconManager shows the glyph where art exists and
	-- hides the image where it does not, and the row then falls back to this short token. Only
	-- ButtonR2 and ButtonA are drawn today, so Reverse and Steer currently read as text - and will
	-- turn into glyphs on their own the moment those two assets are added, with no code change.
	Hints = {
		{ Key = Enum.KeyCode.ButtonR2, Text = "RT", Label = "Forward" },
		{ Key = Enum.KeyCode.ButtonL2, Text = "LT", Label = "Reverse" },
		{ Key = Enum.KeyCode.Thumbstick1, Text = "L", Label = "Steer" },
		{ Key = Enum.KeyCode.ButtonA, Text = "A", Label = "Exit Boat" },
	},
}

-- THE IDLE BOB IS TWO SINE WAVES ON THE GYRO. That is the whole ocean-motion effect - a stationary
-- boat rocks because of these, not because anything is simulating water.
BoatConfig.BobSpeedPitch = 3
BoatConfig.BobSpeedRoll = 1.5
BoatConfig.BobDegrees = 2
-- How far the hull pitches and rolls from the INPUT, on top of the bob.
BoatConfig.PitchFromInput = 4
BoatConfig.RollFromInput = 3

-- THE WHEEL. Every hull carries a `Wheel` MeshPart, and it is the ONE part not welded down - a Motor6D
-- holds it to the Root instead, so it can turn on the spot. Each client sweeps its own copy from the
-- move vector it already has, which is why steering the wheel costs no network traffic at all: the
-- driver's input is being relayed for the movement regardless.
BoatConfig.WheelPartName = "Wheel"
BoatConfig.WheelMotorName = "WheelMotor" -- the Motor6D, parented to the Root
-- Full lock, either side of centre. 90 rather than a wider sweep because that is what Timber 2's
-- Galleon uses and Marc wanted it to match. Note THEIRS DOES NOT EASE - it is driven straight off the
-- move vector - but ours has to, because remote boats only receive input at SyncRate and would
-- otherwise tick between locks like a switch.
BoatConfig.WheelMaxDegrees = 90
BoatConfig.WheelLerp = 8 -- eased at DeltaTime * this, the same shape as AccelLerp

-- SEAT ANIMATIONS ARE AUTHORED ON THE SEAT: an Animation child of the seat part, which is how Marc set
-- the Driver up. The controller plays whatever it finds, so a seat without one is simply still rather
-- than broken - worth knowing when a new hull is imported, because nothing will warn about it.
BoatConfig.AnimationFadeSeconds = 0.25

-- THE HULL'S OWN AUDIO, authored ON THE MODEL exactly like the seat animations: a Sound named Ambience
-- groans while the boat is under way, and one named Music plays the ship's single soundtrack. Both
-- are 3D - parented to a part, with a rolloff - so they belong to the SHIP and fade as you swim away,
-- unlike the driving wind, which is 2D because it is happening to your ears rather than out there.
-- A hull carrying neither is simply silent rather than broken, so importing a new boat cannot fail on
-- this.
--
-- BOTH SOUNDS SIT ON THE ROOT, and the controller resolves them with a RECURSIVE FindFirstChild, so
-- where a Sound hangs inside the model is not load-bearing. The PirateShip's Music used to hang off a
-- gramophone MeshPart named MusicHold - the prop the removed track picker was built around. That prop
-- went in v3.8.48; the Sound was moved onto the Root first, which is why the ship still plays music.
--
-- ONE TRACK, AND IT LIVES ON THE SOUND. There is no track list here and nothing chooses between tracks
-- at runtime - changing a ship's music means setting SoundId on the Music sound in its model. The
-- track-picking menu, its prompt and its remote were all removed at Marc's request; if one ever comes
-- back, note that the old design deliberately sent a KEY over the remote rather than an asset id, so a
-- crafted call could not make somebody's boat play an arbitrary sound.
BoatConfig.AmbienceSoundName = "Ambience"
BoatConfig.MusicSoundName = "Music"
-- Stopping fades the volume out AND pitches it down over the same half second, which is what makes a
-- ship sound like it is groaning to a halt rather than being switched off. Timber 2's numbers.
BoatConfig.AmbienceFadeSeconds = 0.5
BoatConfig.AmbienceStopPitch = 0.5

-- THE WAKE is every ParticleEmitter under the Root, with its Rate driven by the throttle. It never
-- falls to zero: a drifting hull still disturbs the water, and an emitter that stops dead reads as a
-- bug rather than as stillness.
BoatConfig.WakeRateMax = 30
BoatConfig.WakeRateMin = 1

-- Speed boost hook, for a future powerup. Decays linearly over BoostSeconds.
BoatConfig.BoostSeconds = 5
BoatConfig.BoostAmount = 0.35 -- +35% at the moment it is applied

-- CAMERA AND SOUND, all driven off speed.
BoatConfig.BaseFieldOfView = 70
BoatConfig.FovLerp = 0.4
BoatConfig.FovDivisor = 2
BoatConfig.ShakeAboveSpeed = 30 -- studs/s before the camera starts to shake
BoatConfig.WindSoundName = "Wind"

-- THE CHARACTER'S OWN MOVEMENT SOUNDS, SILENCED WHILE ABOARD (v3.8.57).
--
-- Footsteps were audible while driving. Roblox's default RbxCharacterSounds stops every looped
-- movement sound when the humanoid enters the SEATED state - and these are not Seats: the character is
-- welded on and put on PlatformStand, which has no entry in that script's state table at all. So the
-- footstep loop is never stopped, and its updater keeps it alive on "moving fast AND holding a movement
-- key", both true of somebody steering a boat, because the welded character's velocity IS the hull's.
--
-- Names of Sounds under the character's HumanoidRootPart. Only the LOOPED movement ones need listing:
-- the one-shots (Jumping, Landing, Splash, GettingUp) fire on state TRANSITIONS, which do not happen
-- while PlatformStanding, and Died still belongs to the player wherever they are.
--
-- FreeFalling is deliberately NOT here. Its own updater writes its Volume every frame, so muting it the
-- same way would be a fight rather than a fix; it also only lingers if the player boarded mid-fall.
BoatConfig.SilencedCharacterSounds = { "Running", "Climbing", "Swimming" }

-- HOW OFTEN THE DRIVE PROMPTS ARE RE-ASSERTED (v3.8.58).
--
-- Ownership cannot be settled when a prompt arrives: DescendantAdded can fire before the Owner value
-- the answer depends on has replicated, and a wrong answer there would stand for the rest of the
-- session. A sweep is self-healing in both directions instead. It walks the Boats folder only - a
-- handful of models - so a short interval is cheap.
BoatConfig.DrivePromptSweepSeconds = 1

-- MULTIPLAYER. The driver sends only its two-axis move vector, and every other client re-runs the
-- same maths locally. No position is ever replicated, so a boat cannot judder from a late packet -
-- it just keeps sailing on the last input until StaleSeconds passes.
BoatConfig.SyncRate = 1 / 5
BoatConfig.ThirdPartyRange = 300 -- do not simulate other people's boats further away than this
BoatConfig.StaleSeconds = 2

-- BEACHING. A boat with ground under it is on land, so it is taken away rather than left stranded.
--
-- BeachProbeBelowSea is HOW FAR BELOW SEA LEVEL the probe ends, NOT how far below the boat it goes -
-- and that distinction is the fix for the pirate ship, which used to sit on the island forever. A
-- grounded hull gets pushed up by the solver, and the deeper the hull the further up it goes: measured
-- live, the Boat's root rose 2.40 studs above its float height and the PirateShip's rose 8.03. Probing
-- a fixed distance below the ROOT therefore reached the ground under the small boat and stopped 3.7
-- studs short under the big one. Anchored to the sea instead, the reach is identical for a hull
-- floating normally (float height is sea + RideHeight 2, so 3 below sea is the old 5 studs exactly) and
-- grows to whatever is needed for one that has ridden up.
--
-- The LIFT test catches the other half: a 50 stud ship can wedge itself on a beach with its centre
-- still out over open water, where no downward probe from the middle will ever find land. Nothing but
-- ground holds a boat above its float height - BodyPosition pins the root to it with no buoyancy, and
-- there is no wave motion in Y at all (the idle bob is tilt, on the gyro) - so a hull sitting high is a
-- hull sitting on something. Counted over consecutive checks so a shove cannot delete a boat mid-ocean.
BoatConfig.BeachCheckSeconds = 1
BoatConfig.BeachProbeBelowSea = 3
BoatConfig.BeachLiftStuds = 1.5
BoatConfig.BeachLiftChecks = 2
BoatConfig.FadeSeconds = 2 -- rises and dissolves over this before being destroyed

-- THE CATALOGUE
--
-- YawOffsetDegrees IS THE ONE TO CHECK FIRST if a boat drives backwards, and the Boat's was WRONG for
-- a long time: it was -90, which pointed the Root at +X, at the hull's blunt transom. The boat sailed
-- stern-first, and because every seat is authored against the Root, it also put the driver on the wrong
-- side of the wheel - which is how it was finally noticed.
--
-- BOTH HULLS FACE -X. They were not imported facing opposite ways, whatever this comment used to say.
-- The way to settle it is to MEASURE THE HULL rather than eyeball the model: fire rays across the beam
-- at stations along the length, and the bow is the end that tapers to a point. The Boat narrows to 1.28
-- studs at one end and stops flat at the other; the PirateShip narrows to 2.47. Anchors and deck props
-- are not evidence - both of these have an anchor amidships.
--
-- Currency is "Cash" (charged server-side against the Wallet) or "Robux", in which case Price is the
-- PRODUCT NAME in MarketInfo.Products rather than a number.
BoatConfig.Boats = {
	Boat = {
		DisplayName = "Boat",
		Speed = 35,
		TurnSpeed = 7,
		Seats = 4,
		-- 2,500 puts it in reach around the bamboo tier, roughly 40 minutes in. The dock is on plot 2,0,
		-- which is bought long before that, so the boat is something you save toward after seeing the jetty
		-- rather than a wall in front of it. It buys exploration, not progression - nothing across the water
		-- is required - so it is deliberately priced under a single tool level.
		Price = 1000,
		Currency = "Cash",
		DisplayIndex = 1,
		YawOffsetDegrees = 90, -- Root faces -X, at the pointed prow. Was -90, which sailed it transom-first.
		-- PLACEHOLDER ART, and it does not depict this hull. Marc's call: these are Timber 2's icons for
		-- its River Boat and Galleon, and our models are his own imports (fixed_boat8d_Ship_Small and
		-- Pirate_Ship_NEW_Ship_Large). Swap both lines when real renders exist.
		Icon = "rbxassetid://115881845767483",
	},

	PirateShip = {
		DisplayName = "Pirate Ship",
		Speed = 45,
		TurnSpeed = 5,
		Seats = 7,
		-- SOLD AS A GAMEPASS, not for Cash and not as a one-off product.
		--
		-- Owning the pass IS owning the ship: there is nothing to spend, nothing to grant twice, and
		-- somebody who bought the pass from the shop already has the ship before they ever walk to the
		-- dock. The card reads OWNED for them rather than offering a second purchase.
		--
		-- Price carries the MarketInfo.Passes key so the menu can ask Roblox for the live figure, which
		-- is also how the Robux boat path already worked - the only difference is Passes rather than
		-- Products, and PromptPass rather than PromptProduct.
		Price = "PirateShip",
		Currency = "Pass",
		DisplayIndex = 2,
		YawOffsetDegrees = 90, -- Root faces -X
		-- A 58 stud hull rolling as hard as a dinghy reads as a toy, so its roll is exaggerated and its
		-- pitch damped - the same split Timber 2 gives its Galleon.
		TiltMultX = 5,
		TiltMultY = 1.25,
		Icon = "rbxassetid://76446516392752", -- placeholder, see above
	},
}

-- Resolved once by the service and shared, so the client and server can never disagree about where
-- the water is.
function BoatConfig.GetSeaLevelY()
	local Part = workspace:FindFirstChild(BoatConfig.SeaLevelPartName)
	if Part and Part:IsA("BasePart") then
		return Part.Position.Y
	end

	return BoatConfig.SeaLevelFallbackY
end

-- The height a boat's ROOT is held at, which is sea level plus its ride height.
--
-- Separate from GetSeaLevelY on purpose: sea level is a fact about the world and other things read it,
-- so raising the boats by moving the sea would move everything that asks where the water is. This
-- answers a different question - where does THIS hull sit relative to it.
--
-- Per boat, with a shared default, because the two hulls are different depths and the pirate ship will
-- almost certainly want a different figure once you look at them side by side.
function BoatConfig.GetFloatY(BoatName)
	local Entry = BoatName and BoatConfig.Boats[BoatName]
	local Ride = Entry and tonumber(Entry.RideHeight) or tonumber(BoatConfig.RideHeight) or 0
	return BoatConfig.GetSeaLevelY() + Ride
end

function BoatConfig.Get(BoatName)
	return BoatConfig.Boats[BoatName]
end

-- SPEED AS THE PLAYER READS IT. Studs per second means nothing to anybody, so both the catalogue cards
-- and the driving HUD show road speed. The divisors are Timber 2's exactly - 3.571 is its studs-per-
-- metre figure - and they are here rather than written out twice because the card and the speedometer
-- disagreeing by a rounding step would look like a bug.
BoatConfig.MphCountryCodes = { "US", "UK" }

-- The card template came from Timber 2, whose currency is Gems, so the coin beside a Cash price is
-- retargeted at ours - the same asset AchievementCatalog and UpgradesConfig already use.
BoatConfig.CashIcon = "rbxassetid://94302028312083"

function BoatConfig.FormatSpeed(StudsPerSecond, CountryCode)
	local Value = tonumber(StudsPerSecond) or 0
	local UseMph = table.find(BoatConfig.MphCountryCodes, CountryCode) ~= nil

	Value = Value / 1609.344 / 3.571 * 3600
	if not UseMph then
		return string.format("%.1f", Value * 1.609) .. " KPH"
	end

	return string.format("%.1f", Value) .. " MPH"
end

return BoatConfig
