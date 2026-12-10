-- SwimConfig.luau
-- Swimming in the ocean: staying up, going down to the seabed, and getting back out again.
--
-- WHY THIS HAS TO BE BUILT AT ALL
--   Roblox swims a character automatically in TERRAIN water. This ocean is not terrain - it is a flat,
--   non-collidable Part that follows each client (see OceanConfig), chosen so the sea can span islands
--   two thousand studs apart without needing a part larger than the 2048 stud limit. As far as the
--   engine is concerned there is no water there at all, so walking off the island was a fall into empty
--   space: measured before this existed, the character crossed the surface at Y -16.9 and kept
--   accelerating until FallenPartsDestroyHeight destroyed it.
--
-- NEUTRAL AT DEPTH, BUOYANT NEAR THE TOP  (v3.9.11; was neutral everywhere from v3.8.95)
--   v3.8.86 held the swimmer chest-deep on a spring that reached the whole water column and threw a
--   diver back out. v3.8.95 deleted it on Marc's call, because a spring that returns you to the
--   surface is a spring that will not let you reach the bottom, and the bottom is the point now.
--
--   THAT WENT ONE STEP TOO FAR, which the measurement below is what showed. Roblox's own swimming was
--   tested in a block of real terrain water: an idle character rises at 4.9 studs/s, steadily, and
--   settles 0.74 studs under the surface and stays there. A sea that holds you at any depth forever is
--   not what water does, and it is not what anyone who has swum in a Roblox game expects.
--
--   So the lift is BACK, but it is DEPTH-LIMITED - see SURFACE BUOYANCY below. The top ten studs float
--   you the way Roblox does; below that the water is exactly as neutral as v3.8.95 made it, so the
--   seabed 30-odd studs down is still somewhere you can stop and look around.
--
-- THE STOCK SWIM STATE IS ONLY AN ANIMATION, AND THAT IS MEASURED
--   Timber 2 calls Humanoid:ChangeState("Swimming") every frame and appears to get its swim for free.
--   It does not. Tested here at Y +103 with the state held every frame and no movers: the character
--   fell at 91.6, 143.9 then 196.2 studs/s - exactly Gravity x t, no buoyancy at all - while the
--   humanoid's own state machine kept overriding back to GettingUp and Freefall, and a forward input
--   moved it 0.3 studs where an ordinary freefall managed 8.8. Outside terrain water the state gives
--   the POSE and nothing else. Every stud of the swimming below is driven by this file's own mover.
--
-- SEA LEVEL IS NOT DEFINED HERE. It comes from BoatConfig.GetSeaLevelY, which measures the authored
-- ocean part at runtime. A second copy of that number is exactly how the boats and the swimmer would
-- end up disagreeing about where the water is.
--
-- Used by: Client.GAME.World.SwimController

local SwimConfig = {}

SwimConfig.Enabled = true

-- SWIMMING ALONG
--
-- SwimSpeed is the whole-body speed in the water, in any direction - this controller owns all three
-- axes, so a dive travels at the same rate as a paddle along the surface.
SwimConfig.SwimSpeed = 14
-- Eased rather than snapped, the same shape the boats use for their thrust: water has weight.
SwimConfig.SwimAccelLerp = 5

-- HOW YOU GET DOWN TO THE SEABED
--
-- The steering input is flat - MoveDirection has no Y - so on its own it could only ever paddle across
-- the surface, and the floor 30-odd studs below would be scenery you can never reach. This tilts the
-- swim into wherever the CAMERA is pointed: look down and swim forward and you go down, which is what
-- Roblox's own terrain swimming does and what anyone who has swum in a Roblox game already expects.
--
-- 1 = the swim follows the camera's pitch exactly. 0 = flat paddling only, seabed unreachable.
-- Below 1 it flattens the dive without forbidding it.
SwimConfig.VerticalLookInfluence = 1
-- Looking straight down should not read as "swim straight down at full speed" the instant the camera
-- dips. Pitch under this many degrees is ignored entirely, so ordinary looking-about while swimming
-- along the surface does not start a descent.
SwimConfig.PitchDeadzoneDegrees = 8

-- ENTERING THE WATER
--
-- A dive should carry you under rather than stopping you dead at the surface. Timber 2's number, and
-- it is a good one: enough to duck a running jump clearly beneath the waterline without launching the
-- player at the seabed.
SwimConfig.EntryDownwardVelocity = 15
-- How much of the sideways speed you arrived with survives the entry. Water is not air; a sprint off
-- the jetty should slow, not skate.
SwimConfig.EntryHorizontalKeep = 0.35

-- GETTING BACK UP, AND OUT
--
-- A jump while swimming is a kick upward. Held rather than instantaneous so a player can hold the
-- button to rise steadily from the bottom instead of tapping it thirty times.
--
-- TIMBER 2'S VERSION OF THIS IS BROKEN AND THE BUG IS NOT PORTED: it writes the ascent into a
-- BodyVelocity whose MaxForce is zeroed whenever MoveDirection is non-zero, so over there you cannot
-- rise while you are swimming forward. Here the ascent always wins.
SwimConfig.AscendVelocity = 26
-- How long one jump press keeps pushing. Long enough that a held button reads as continuous.
SwimConfig.AscendWindow = 0.35
-- The kick that clears the surface, applied when a jump is made near the top. Sized to clear a low
-- bank comfortably rather than to look impressive - aiming should never be part of getting out.
SwimConfig.JumpOutSpeed = 55
-- How near the surface counts as "near enough to climb out" for that kick, rather than an ordinary
-- underwater ascent.
SwimConfig.JumpOutDepthStuds = 3

-- COMING TO REST
--
-- Let go of the stick and the swimmer slows to a stop instead of coasting forever. This is Timber 2's
-- station-hold brake as a drag rather than as a rigid clamp: the same "the water stops you" feel
-- without the snap of a mover being switched to infinite force on the frame you release.
-- Per second, as a fraction of remaining speed.
SwimConfig.DragPerSecond = 4

-- SURFACE BUOYANCY  (v3.9.11 - Marc asked for some of Roblox's float back)
--
-- MEASURED FROM THE REAL THING FIRST. A character dropped 60 studs down in a block of terrain water,
-- with no input at all, rose at 4.9 studs/s - dead steady, so a terminal velocity rather than a spring
-- - and settled 0.74 studs under the surface and held there indefinitely.
--
-- Copying that number outright would undo the seabed. The water column here is only 30 to 33 studs, so
-- at 4.9 studs/s a player who stops to look at the coral is back at the surface in about six seconds.
-- Roblox gets away with it because its water is usually a pond you cross, not a place you go.
--
-- SO IT IS A SPRING ABOUT A FLOAT LINE, FADED OUT WITH DEPTH. Three things fall out of that:
--   near the surface   you are pulled to FloatDepth from either side, so you bob and settle there
--                      rather than being shoved through the waterline and out of the swim
--   mid-water          the pull tapers off, so the lift arrives gradually as you come up rather than
--                      switching on at an invisible line
--   deep               nothing at all. Identical to v3.8.95. The seabed is still explorable.
--
-- It is applied to the WANTED velocity, not added on after, so it eases in with everything else and a
-- swimmer can always out-swim it: at 14 studs/s against 4, a dive still descends near the surface, it
-- just descends more slowly, which is what water feels like.
SwimConfig.SurfaceBuoyancy = true
-- The most it will ever move you, up or down. Under Roblox's 4.9 on purpose - this is a nudge home,
-- not a current.
SwimConfig.BuoyancyRise = 4
-- Where you come to rest, in studs below the surface. Roblox measured 0.74; at this depth the root is
-- under the water and the head and shoulders are out of it, which is what floating should look like.
-- Well clear of ExitMarginStuds above, so a floating swimmer is never grabbed and released.
SwimConfig.BuoyancyFloatDepth = 0.75
-- Below this the water is completely neutral and this whole section costs nothing. 10 against a 30-33
-- stud column is the top third: enough that the surface behaves like a surface, far enough from the
-- floor that stopping to look at the kelp is never interrupted.
SwimConfig.BuoyancyDepthStuds = 10
-- How hard it pulls toward the float line, per stud of error per second. This is what makes it settle
-- instead of overshoot: the further from the line, the harder the pull, and it reaches zero exactly AT
-- the line. 2.5 means a swimmer 1.6 studs under is already at the full BuoyancyRise.
SwimConfig.BuoyancyStiffness = 2.5

-- CEILINGS
--
-- Nothing here builds arbitrary force the way the old spring could, but a fall from a great height
-- still arrives with whatever speed it arrived with, and it should not be carried down to the floor.
SwimConfig.MaxVerticalSpeed = 60

-- NOT SWIMMING THROUGH THE SEABED
--
-- The floor is CanCollide, so the character cannot pass it - but it can be pressed into it, which
-- looks like sinking into sand. Descent stops this far above whatever is below.
SwimConfig.FloorClearanceStuds = 3
-- How far ahead to look for that floor. Measured from the SWIMMER, not from sea level, so it does not
-- care how deep the sea is.
SwimConfig.FloorProbeStuds = 12

-- THE BOTTOM OF THE SEA WHERE THERE ISN'T ONE
--
-- OceanFloor does not cover the whole ocean - probed at (-1500, -3000), well inside its own footprint,
-- there is nothing underneath at all. Without a limit a player who looks down and holds forward in one
-- of those stretches simply keeps going: measured at 8.4 studs/s, past -70 and still descending, with
-- nothing below to ever stop them.
--
-- So this is the hard floor of the water. Set just below the Sand basement slabs, which sit 33.4 studs
-- under the surface as of v3.9.1: where they exist the swimmer lands on them first and never reaches
-- this, and where they do not the swimmer stops a few studs lower and it reads as the same seabed.
--
-- KEEP THIS IN STEP WITH THE SEABED. It was 50 while the slabs were at 42.4; if the floor is ever moved
-- again, a stale value here is a bottom that is either unreachable or noticeably deeper than the real
-- one in open water.
SwimConfig.MaxDepthStuds = 38

-- WHICH WAY THE SWIMMER FACES
--
-- KEPT FROM v3.8.94, DELIBERATELY, even though the swim model around it changed. The stock swim state
-- is what would normally rotate a swimmer, and the measurement at the top of this file is exactly why
-- it cannot be trusted to: it does not reliably hold outside terrain water. Leaving facing to it would
-- reintroduce the bug v3.8.94 fixed - steered 90 degrees off its heading, the character crossed 41
-- studs of open sea travelling perfectly sideways.
--
-- At 540 a quarter turn lands in about 0.4s and a full reversal in about 0.6s, both measured.
SwimConfig.TurnDegreesPerSecond = 540
-- How hard that gyro holds the heading it is given. 3 is the boats' number (BoatConfig.GyroPMultiplier)
-- and is deliberately the same: one water, one feel.
SwimConfig.GyroPMultiplier = 3

-- THE SWIMMING POSE
--
-- Roblox's own swim animation, via the humanoid's Swimming state. Nothing here loads an asset, so
-- nothing here can fail to load - and it is genuinely the stock animation: measured in play, the track
-- rbxassetid://913384386 named "Swim" running at weight 1.00.
--
-- The state is re-asserted every frame because the humanoid's own state machine takes it back - also
-- measured, it reverted within a quarter of a second every time.
SwimConfig.UseStockSwimState = true

-- AND THE BODY HAS TO LIE DOWN FOR IT  (v3.9.10 - Marc: "it should be horizontal")
--
-- HAVING THE STOCK ANIMATION IS NOT THE SAME AS LOOKING LIKE YOU ARE SWIMMING. In terrain water the
-- ENGINE pitches the character over and the Swim animation supplies the stroke on top of an already
-- prone body. Outside terrain water nothing pitches anything, and the gyro above was pinning the root
-- bolt upright on all three axes with infinite torque - so the crawl was being performed by a standing
-- man. Measured mid-swim: root pitch -15.8 degrees against a gyro target of 0, with the torso only
-- 4 degrees off the root. The animation was never the problem and swapping it would not have helped.
--
-- So the gyro is now aimed by WHERE THE HEAD SHOULD POINT rather than by yaw alone:
--
--   swimming    the head points along the swim direction, so a level swim is flat and face-down and a
--               dive is genuinely head-first. This is what terrain swimming does.
--   not steering  the head returns to straight up, which is treading water. Also what Roblox does, and
--               it means a player who stops mid-water does not float there like a corpse.
--
-- Set false to go back to yaw-only and a permanently upright swimmer.
SwimConfig.BodyFollowsSwim = true
-- How fast the body lies down and stands back up, per second. Fast enough that setting off reads as
-- pushing into the stroke, slow enough that it is not a snap. Below the turn rate on purpose: rolling
-- onto your front is a slower movement than turning round.
SwimConfig.BodyLeanLerp = 6

-- ENGAGE / RELEASE
--
-- Taken hold of the moment the root drops below the surface, and let go only once it is clearly ABOVE
-- it. The gap between the two is hysteresis: without it a character resting exactly at the waterline
-- would be grabbed and released every frame.
SwimConfig.ExitMarginStuds = 0.75

-- THE SURFACE SPLASH.
--
-- Fires when you break the waterline and then keeps ticking while you are swimming AT the surface. It
-- is switched off below SplashMaxDepthStuds: a diver ten studs down should not be trailing splashes
-- from a surface they left.
SwimConfig.Splash = true

-- FX_Assets.Splash - the water burst, authored for exactly this.
--
-- It is a PART with its own attachment and emitters, unlike the Expand attachment this used to borrow,
-- so it drops straight into the world with no holder of its own.
SwimConfig.SplashAssetFolder = "FX_Assets"
SwimConfig.SplashAssetName = "Splash"

-- Just proud of the waterline, so the burst sits ON the surface rather than being cut in half by it.
SwimConfig.SplashSurfaceOffsetStuds = 0.3

-- How deep you can be and still make one. Past this you are under the water, not entering it.
SwimConfig.SplashMaxDepthStuds = 3

-- The repeat while surfacing. The entry splash is immediate and does not wait for this.
SwimConfig.SplashIntervalSeconds = 1

-- How long the emitters run before the holder is cleaned up. Particle lifetimes are added on top, so
-- a tail is never cut mid-flight.
SwimConfig.SplashSeconds = 0.25

return SwimConfig
