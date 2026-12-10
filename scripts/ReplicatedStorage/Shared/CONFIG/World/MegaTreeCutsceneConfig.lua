-- MegaTreeCutsceneConfig.luau
-- The white void you fall into the first time you fell a biome's Mega Tree.
--
-- THE CUTSCENE OWNS ITS OWN WHITE. It does not hand off from MegaTreeController's kill flash - it
-- REPLACES it on a first kill, playing the same wash with the same timings and hiding the tree at
-- the same peak. Two modules agreeing on what "full white" means and when it happens is a seam
-- waiting to show; one owner has no seam, and /cutscene gets the identical entry for free.
--
-- FIRST KILL ONLY. The Mega Tree regrows every 30 minutes (MegaTreeConfig.RespawnSeconds), so a
-- locked 24 second cutscene on every kill would turn a farmable boss into a toll booth. The gate is
-- the FirstKill boolean MegaTree.Destroyed has always sent and the client always ignored.
--
-- Used by:
--   Client.GAME.Effects.MegaTreeCutscene    the sequence
--   Client.GAME.World.MegaTreeController    the trigger
--   Client.GAME.Debug.ReplayCutsceneController  /cutscene

local MegaTreeCutsceneConfig = {}

MegaTreeCutsceneConfig.Enabled = true

-- ---------------------------------------------------------------------------------------------
-- TIMELINE. Seconds from the moment the cutscene takes over, which is the whitest frame of the
-- kill flash. Absolute offsets rather than durations chained end to end: a beat sheet you can read
-- top to bottom beats six numbers you have to add up to know when anything happens.
-- ---------------------------------------------------------------------------------------------

-- THE ENTRY WASH, before t=0. Matched to MegaTreeConfig's flash shape (5s split 30% in, 15% held)
-- so a first kill still reads exactly like a felling for as long as the tree is still on screen.
-- The tree is hidden at the peak of this, as it always was.
MegaTreeCutsceneConfig.EnterFadeInSeconds = 1.5
MegaTreeCutsceneConfig.EnterHoldSeconds = 0.75

-- The white receding to reveal that you are somewhere else entirely. This is the entry fade's OUT
-- leg, so the same wash that swallowed the tree is the one that opens onto the void - there is no
-- second fade and therefore nothing to misalign. Slow on purpose: a fast reveal reads as a loading
-- screen.
MegaTreeCutsceneConfig.RevealSeconds = 2.5

-- Empty drift before the fairy exists at all. The void has to be established as a PLACE before
-- anything happens in it, or the fairy is just an object on a white background.
MegaTreeCutsceneConfig.FairySpawnAt = 4.5

-- THREE BEATS, NOT ONE APPROACH.
--
-- The first cut of this had the fairy fly in and be touched, and both halves failed: you never saw
-- it travelling (see CameraShots for why that was a camera problem, not a speed one) and there was
-- no moment where you simply got to LOOK at it before it was over.
--
--   SpawnAt -> OrbitAt   it closes from FairyStartDistance, crossing the frame
--   OrbitAt -> SettleAt  it circles you while you turn to keep watching it
--   SettleAt -> TouchAt  it eases to arm's length in front of you
MegaTreeCutsceneConfig.OrbitAt = 11.5
MegaTreeCutsceneConfig.SettleAt = 17

-- The pet animation starts here - the moment it comes within reach.
MegaTreeCutsceneConfig.TouchAt = 18.5

-- How far INTO the pet animation the fairy actually pulses. The hand does not reach on frame one, so
-- a pulse fired with the animation lands early and reads as the fairy going off by itself. This can
-- only be set by watching it.
MegaTreeCutsceneConfig.TouchContactOffset = 0.9

-- The exit fade begins. Everything after this is ScreenFade.
MegaTreeCutsceneConfig.ExitAt = 21
MegaTreeCutsceneConfig.ExitFadeInSeconds = 2
MegaTreeCutsceneConfig.ExitHoldSeconds = 0.4
MegaTreeCutsceneConfig.ExitFadeOutSeconds = 1.6

-- HARD CEILING. If the sequence has not torn itself down by now, something threw and Stop() is called
-- anyway. The player is 6000 studs up with no HUD and no controls; "locked" must never become
-- "stuck", and this is the last of the five paths that guarantees it.
MegaTreeCutsceneConfig.MaxSeconds = 45

-- ---------------------------------------------------------------------------------------------
-- THE VOID
-- ---------------------------------------------------------------------------------------------

-- Straight up from the player's own island, so two players on one server never share a void and
-- neither can see the other's debris. UP rather than sideways: Roblox destroys parts that fall past
-- workspace.FallenPartsDestroyHeight, and there is no equivalent ceiling.
MegaTreeCutsceneConfig.VoidOffset = Vector3.new(0, 6000, 0)

-- The local folder everything is parented to. Created on the CLIENT, so it does not replicate.
MegaTreeCutsceneConfig.FolderName = "_MegaTreeVoid"

-- The Lighthouse preset that makes it white. Applied through LighthouseController.Apply, never by
-- writing Lighting here - see LighthouseConfig.Void for why.
MegaTreeCutsceneConfig.LightingPreset = "Void"

-- THE SHELL, AND WHY FOG ALONE WAS NOT ENOUGH.
--
-- Fog does not touch the SKYBOX. Roblox draws the sky at infinite distance and unfogged, so a white
-- fog ending at 170 studs still left the DaySky's blue, its clouds and its painted sea filling the
-- frame behind the drifting props - measured, not guessed: the first capture of the void was a
-- character floating in front of a summer afternoon.
--
-- The fix is geometry: a plain white room around the void, sitting BEYOND FogEnd so every wall
-- renders as flat FogColor. No material work, no gradient, no seams - the fog paints it, and it is
-- the same pure white the props dissolve into.
--
-- THE RADIUS IS BOUNDED AT BOTH ENDS, which is the part worth knowing.
--
--   too near  and the wall is inside the fog, so it reads as a visible grey surface rather than as
--             nothing at all - a room instead of a void
--   too far   and Roblox culls it. At 320 studs the walls were verified present, opaque, white and
--             inside the frustum, and still did not draw: render distance falls with graphics
--             quality, and on Studio's default it cut them entirely. The capture showed open sky
--             through six solid walls.
--
-- So it lives in the band between FogEnd (140) and whatever the cheapest client will still draw.
-- 190 has margin on both sides.
MegaTreeCutsceneConfig.ShellRadius = 190

-- ---------------------------------------------------------------------------------------------
-- GLOW
--
-- MagicOrb is authored to read against a dark island at night. In a pure white void the same
-- emitters produced a blown-out disc that swallowed a third of the screen and hid the fairy inside
-- its own halo - white glow on white ground is not brightness, it is erasure.
--
-- So the particles are scaled down hard and the point light is off by default. What actually makes
-- the fairy readable here is the opposite of glow: its neon body is violet, and colour is the only
-- thing that survives a white background.
-- ---------------------------------------------------------------------------------------------

MegaTreeCutsceneConfig.GlowParticleScale = 0.22
MegaTreeCutsceneConfig.FairyLightEnabled = false

-- ---------------------------------------------------------------------------------------------
-- DRIFTING DEBRIS
--
-- Pieces of the player's own world, tumbling past. Island props rather than abstract shapes: a log
-- and an apple say "your world" in a way a glowing polygon does not.
--
-- Paths are relative to ReplicatedStorage.Assets.GAME. A path landing on a Folder picks a random
-- child, so "...Rock.Variants" covers every rock without naming them. A missing path warns and is
-- skipped rather than erroring - the same call PlayDestroyVfx makes for a missing FX name.
-- ---------------------------------------------------------------------------------------------

MegaTreeCutsceneConfig.DriftAssetPaths = {
	"FX_Assets.Log",
	"Fruit.Apple",
	"Fruit.Banana",
	"Fruit.Coconut",
	"ResourceNodeAssets.Stone.Rock.Variants",
	"ResourceNodeAssets.Mushroom.Mushroom.Variants",
	"ResourceNodeAssets.Wood.Tree.DestroyedStates",
}

MegaTreeCutsceneConfig.DriftCount = 26

-- The shell they live on. The OUTER radius must sit inside FogEnd, which is the whole trick: a prop
-- spawned beyond the fog is pure white and fades UP as it drifts closer, so nothing ever pops in.
--
-- The INNER radius is not politeness, it is framing. At 26 a mushroom passed 21 studs from the lens
-- and filled 36 degrees of a 68 degree view - the capture was one enormous pink dome with the
-- cutscene happening somewhere behind it.
MegaTreeCutsceneConfig.DriftInnerRadius = 45
-- Pushed out with FogEnd. The outer radius has to sit deep enough INTO the fog that a recycled prop
-- reappears as pure white; at 130 against a FogEnd of 165 it would wink back into existence still
-- a fifth visible.
MegaTreeCutsceneConfig.DriftOuterRadius = 158

-- THE INNER RADIUS ONLY GOVERNS WHERE A PROP SPAWNS. It drifts in a straight line afterwards, and
-- nothing stopped one heading directly at the lens - a mushroom cap filled the top third of a
-- capture from a prop that had spawned politely far away and then flown into the camera.
--
-- So a prop is recycled when it comes closer than this, exactly as it is when it drifts too far.
-- Comfortably outside DriftInnerRadius, so recycling is never a visible pop close to the camera.
MegaTreeCutsceneConfig.DriftMinDistance = 30

-- Studs per second. Slow enough to read as weightless rather than as wind.
MegaTreeCutsceneConfig.DriftSpeedMin = 1.2
MegaTreeCutsceneConfig.DriftSpeedMax = 4

-- Radians per second of tumble, per axis.
MegaTreeCutsceneConfig.DriftSpinMax = 0.5

-- A TARGET SIZE, NOT A SCALE MULTIPLIER.
--
-- These props were authored at wildly different scales - an apple is 2.8 studs across and a mushroom
-- is 46 - so multiplying them all by the same number keeps them wildly different. Every clone is
-- instead scaled so its LARGEST dimension lands in this band, which is the only way a debris field
-- made of unrelated assets reads as one debris field.
MegaTreeCutsceneConfig.DriftSizeMin = 2.5
MegaTreeCutsceneConfig.DriftSizeMax = 8

-- ---------------------------------------------------------------------------------------------
-- THE GRAVESTONE
--
-- Timber's headstone, tumbling through the void. A BEAT, not set dressing - which is why it is not
-- in the drift pool: at the pool's 2.5 to 8 studs nobody would ever read the name on it, and a
-- headstone that loops past four times on a recycling shell is furniture again.
--
-- One pass, large, slow, close, and then it is gone.
--
-- Its model is authored at GetScale() = 0.1302, so it MUST go through ResizeTo like everything else.
-- A bare ScaleTo(14) would mean 14 / 0.1302 - a 700 stud headstone.
-- ---------------------------------------------------------------------------------------------

MegaTreeCutsceneConfig.GravestoneAssetPath = "Cutscene.Timber Gravestone"
MegaTreeCutsceneConfig.GravestoneSizeStuds = 14

-- Enters during the approach, so it is its own moment rather than competing with the fairy's
-- arrival or with the orbit.
MegaTreeCutsceneConfig.GravestoneAt = 6.5

-- How close it passes, and how long it takes to get there. Slow enough to read the stone.
MegaTreeCutsceneConfig.GravestonePassDistance = 34
MegaTreeCutsceneConfig.GravestoneTravelStuds = 110
MegaTreeCutsceneConfig.GravestoneSeconds = 22

-- A lazy end-over-end tumble. Much less than the debris spin: this one is meant to be legible.
MegaTreeCutsceneConfig.GravestoneSpin = 0.12

-- ---------------------------------------------------------------------------------------------
-- THE FAIRY
-- ---------------------------------------------------------------------------------------------

MegaTreeCutsceneConfig.FairyFolder = "Fairy"
MegaTreeCutsceneConfig.FairyName = "Fairy"

-- A TARGET SIZE IN STUDS, not a scale multiplier - and this one has teeth.
--
-- Model:ScaleTo is ABSOLUTE against the model's AUTHORED scale, not a multiplier on its current
-- size. The fairy rig is authored at GetScale() = 0.0267, so ScaleTo(5) does not mean "five times
-- bigger", it means 5 / 0.0267 = 187 times bigger. The 0.93 stud fairy became 174 studs across and
-- filled the entire frame from 124 studs away; every capture that looked like a giant pink dome was
-- the fairy, not a mushroom.
--
-- Measured and normalised instead, exactly as the drift props are, which is immune to whatever scale
-- any asset happens to be authored at.
--
-- Big enough to read against white, small enough to sit on a hand. 4 was a wall across the frame
-- when it passed the lens during the orbit; 2.6 was hard to pick out at distance. It lands on the
-- player's RIGHT HAND at the end, and a creature much larger than this stops looking like it landed
-- and starts looking like it is standing on them.
MegaTreeCutsceneConfig.FairySizeStuds = 3

-- INSIDE FogStart (95), so it is fully solid from the first frame it exists rather than resolving
-- out of a haze. The dissolve is the debris field's job; the fairy is the subject and should never
-- be competing with the weather.
MegaTreeCutsceneConfig.FairyStartDistance = 85

-- ---------------------------------------------------------------------------------------------
-- MAKING IT READ AGAINST WHITE.
--
-- There WAS a Highlight outline here, and it worked - highlights are not fogged, so it held a crisp
-- silhouette at any distance. Marc did not like the black edge it drew, and he was right that it is
-- the wrong tool: it makes the fairy look like a selected object rather than a living thing.
--
-- Replaced by the two things that were doing the real work anyway - COLOUR and a WAKE. A saturated
-- violet is the only thing that survives a pure white background, and a trail is the clearest read
-- on where something is going. Both are set on the clone, so the authored asset is untouched.
--
-- Set FairyTintColour to nil to keep the rig exactly as authored.
-- ---------------------------------------------------------------------------------------------

-- BLENDED TOWARD the authored colour rather than replacing it. At full strength the rig came out a
-- flat neon magenta - readable, but it stopped looking like the fairy and started looking like a
-- marker. Halfway keeps its own pink and just deepens it enough to hold against white.
--
-- Strength 0 leaves the asset exactly as authored; 1 is a full repaint.
MegaTreeCutsceneConfig.FairyTintColour = Color3.fromRGB(188, 62, 224)
MegaTreeCutsceneConfig.FairyTintStrength = 0.45

MegaTreeCutsceneConfig.TrailWidthScale = 2.6
MegaTreeCutsceneConfig.TrailLifetimeScale = 1.7

-- ---------------------------------------------------------------------------------------------
-- THE ORBIT. It arrives, then circles you while you turn to watch it.
--
-- This beat exists because the first cut had no moment where you could simply LOOK at the thing -
-- it arrived and was immediately touched. Circling is also the only motion that reads unambiguously
-- against a background with no features in it: something crossing your view repeatedly cannot be
-- mistaken for something standing still.
MegaTreeCutsceneConfig.OrbitRadius = 6
MegaTreeCutsceneConfig.OrbitHeight = 1.8
-- ONE clean circle, ending where it started - which is the bearing the camera has swung round to.
--
-- At 1.5 the fairy finished on the far side and the player, who tracks it every frame, had spun one
-- and a half times and then had to turn BACK for the settle. One turn ends with them facing the lens
-- with no reversal, and one rotation reads as deliberate where one and a half reads as dizzy.
MegaTreeCutsceneConfig.OrbitTurns = 1

-- IT COMES TO THE LEFT HAND AND THEN HOLDS STILL.
--
-- The hand is the AIM, not a parent. While it is closing, the target tracks the live hand so it
-- converges on wherever the arm actually is. At TouchAt it FREEZES, and from then on it hovers.
--
-- Riding the hand through the pet animation was the first attempt and it read as welded: the fairy
-- snapped around with every frame of the arm, which is what a held object does, not what a creature
-- perched in the air does. Stationary is the whole point - the player reaches to IT.
--
-- It is frozen RELATIVE TO THE ROOT rather than to the world, so it still follows the body's slow
-- drift. Pinning it in world space would leave it behind as the player floats.
--
-- The rig is R15, so LeftHand exists.
MegaTreeCutsceneConfig.FairyHandPartName = "LeftHand"

-- ---------------------------------------------------------------------------------------------
-- THE OFFSET IS IN WORLD SPACE, NOT HAND SPACE, and the difference was a real bug.
--
-- It used to be a single Vector3 applied as Hand.CFrame * CFrame.new(offset) - which puts it that
-- far along the HAND'S OWN axes. On an R15 hand the local Y axis runs UP THE FOREARM, so "1.1 studs
-- above the hand" actually meant "1.1 studs into the player's arm", and the fairy landed inside it.
--
-- Split into two world-space amounts instead, both of which mean what they say whatever the arm is
-- doing:
--   Out  pushes it away from the BODY, along the flat direction from the root to the hand
--   Up   lifts it, in world up
--
-- Out is what guarantees it can never be inside the player: it is measured outward from the torso,
-- so any arm pose pushes the fairy further from the body rather than into it.
-- ---------------------------------------------------------------------------------------------
MegaTreeCutsceneConfig.FairyHandOutStuds = 2.1
MegaTreeCutsceneConfig.FairyHandUpStuds = 0.9

-- The hover once it has stopped. Small on purpose - enough that it is clearly alive and not a prop
-- stuck in the air, not so much that it looks like it is bobbing away from the hand reaching for it.
MegaTreeCutsceneConfig.FairyRestBobHeight = 0.18
MegaTreeCutsceneConfig.FairyRestBobSpeed = 1.6

-- WHICH SIDE THE WHOLE SHOT LIVES ON. -1 is the player's left, +1 their right.
--
-- One value because three things have to agree or the cutscene reads as broken: the side the fairy
-- enters from, the side the camera finishes on, and the hand it lands on. Split them and the fairy
-- crosses the player mid-approach or the camera looks at the wrong shoulder.
--
-- Perp is derived as StageDir x Up, which is the player's RIGHT, so left is the negative of it.
MegaTreeCutsceneConfig.FairySide = -1

-- Only used if the hand cannot be found - an R6 rig, or a character mid-respawn. In front of the
-- character at the height a hand would be.
MegaTreeCutsceneConfig.FairyArriveOffset = Vector3.new(0, 1.4, -3.2)

-- HOW FAR OFF THE CAMERA'S AXIS IT ENTERS, and the reason the approach is visible at all.
--
-- The camera sits behind the player on a FIXED bearing (see CameraShots). If the fairy also starts
-- on that bearing then the camera, the player and the fairy are collinear, and a collinear fairy
-- projects to the same screen point no matter where the camera aims along the line - LookBias cannot
-- move it, because every aim point on that line is the same direction from the lens.
--
-- Measured, with the fairy on the axis: it sat within fifteen pixels of (790, 340) for the ELEVEN
-- SECONDS of its approach. Starting it 40 studs to one side at 95 studs out puts it about 23 degrees
-- off centre in a 68 degree view, so it enters from the side of the frame and visibly travels in.
MegaTreeCutsceneConfig.FairyEntryOffsetStuds = 55

-- The approach is not a straight line at constant speed. This is how far it swings sideways across
-- the flight, so it drifts in like something alive rather than tracking in like a missile - and,
-- with a fixed camera bearing, that swing is now motion you can actually see.
MegaTreeCutsceneConfig.FairySwingStuds = 30
MegaTreeCutsceneConfig.FairyBobHeight = 1.6
MegaTreeCutsceneConfig.FairyBobSpeed = 1.1
MegaTreeCutsceneConfig.FairySpinSpeed = 1.2

-- Borrowed from FX_Assets.MagicOrb: its Main attachment's emitters and its Trail, reparented onto
-- the fairy so it glows and leaves a wake. Without this it is a dull dot against white.
MegaTreeCutsceneConfig.GlowAssetFolder = "FX_Assets"
MegaTreeCutsceneConfig.GlowAssetName = "MagicOrb"
MegaTreeCutsceneConfig.FairyLightColour = Color3.fromRGB(255, 236, 168)
MegaTreeCutsceneConfig.FairyLightBrightness = 6
MegaTreeCutsceneConfig.FairyLightRange = 26

-- IT SHRINKS AS IT COMES IN TO LAND, from FairySizeStuds down to this across the settle.
--
-- The two ends of the flight want opposite things. Far away it has to be big enough to notice
-- entering an empty white frame; on a hand it has to be small enough that petting it looks like
-- petting something, rather than like a balloon resting on your arm. Interpolating between them
-- across the approach to the hand gets both, and reads as it drawing in rather than as a resize.
--
-- IT DOES NOT GROW BACK AFTERWARDS. There used to be a scale-up on contact to sell the touch; it
-- undid this the moment the moment landed.
MegaTreeCutsceneConfig.FairyLandSizeStuds = 1.8

-- ITS OWN VOICE, positional, parented to the fairy's primary part so it swells as it closes.
--
-- This is the inverse of PlayGlobalSound and deliberately so: everything else in the cutscene is
-- non-positional because there is nothing in a void to have distance from, but the fairy is the one
-- thing that HAS a distance, and hearing it before you can pick it out of the white is half of
-- "you never see it coming".
MegaTreeCutsceneConfig.FairySoundName = "FairyAppear"
MegaTreeCutsceneConfig.FairySoundVolume = 0.5
MegaTreeCutsceneConfig.FairySoundSpeed = 1
-- ONLY CONSULTED WHEN FairySoundLooped IS TRUE, and that is deliberate rather than an oversight.
-- A looped voice plays across the WHOLE distance range and the swell as she closes is the point of
-- giving it one. A one-shot plays at exactly ONE point on that range - the spawn beat, measured at
-- 109 studs from the lens - which against a 110 ceiling is silence. The one-shot goes out flat.
MegaTreeCutsceneConfig.FairySoundMinDistance = 12
MegaTreeCutsceneConfig.FairySoundMaxDistance = 110

-- ONE-SHOT, NOT A LOOP. Marc: "Only use the fairy appear sound at the start that's it". It played as
-- a continuous positional voice for the whole approach, which is a drone once you have actually heard
-- it. It now fires once, at the moment the fairy appears, and the ambient bed carries the rest.
--
-- The one-shot path has to START it at the spawn beat rather than at build time: the fairy is built at
-- t=0 but stays unparented until FairySpawnAt, and a sound outside the DataModel does not play.
MegaTreeCutsceneConfig.FairySoundLooped = false

-- ---------------------------------------------------------------------------------------------
-- WINGS
--
-- The fairy is a BEE: Assets.GAME.Fairy.Fairy is a body Part plus two Cute-Bee_Plane meshes mirrored
-- across the body's Z axis. They are plain anchored parts with no Motor6D and no rig, so the flap is
-- driven per-frame from the body's CFrame rather than by an animation.
--
-- Hinged about the body's X axis, because that is the axis perpendicular to the one the wings are
-- mirrored across. Opposite signs per wing so they beat in mirror instead of both swinging the same
-- way.
-- ---------------------------------------------------------------------------------------------

MegaTreeCutsceneConfig.FairyWingFlapDegrees = 34
MegaTreeCutsceneConfig.FairyWingFlapSpeed = 19

-- IT FLAPS WHEN IT FLIES. Once it has settled on the hand the beat drops to a fraction rather than
-- stopping dead - a bee at rest still shivers its wings, and a creature that freezes completely reads
-- as a prop.
MegaTreeCutsceneConfig.FairyWingRestScale = 0.18

-- ---------------------------------------------------------------------------------------------
-- TBLOX GUY
--
-- Marc's avatar, flying in to wave. He fills the emptiest stretch of the cutscene - between the
-- gravestone pass and the orbit, the fairy is still a distant dot and nothing else is happening.
--
-- On the OPPOSITE side from the fairy, so the two never compete for the same part of the frame.
-- ---------------------------------------------------------------------------------------------

MegaTreeCutsceneConfig.TbloxAssetPath = "Cutscene.TbloxGuy"

MegaTreeCutsceneConfig.TbloxAt = 5.5
-- Long enough that the crossing is a drift rather than a dash. He is weightless, not piloted.
-- RAISED WITH THE START DISTANCE, not left alone: the approach is now ~137 studs instead of ~42, and
-- holding 5.5s would have turned a drift into a 29 stud/second dash. 8.5s puts him at ~16 studs a
-- second, about a running pace, which still reads as gliding. TbloxAt moved a second earlier to pay
-- for it, so he still arrives with time to wave before TbloxLeaveAt.
MegaTreeCutsceneConfig.TbloxApproachSeconds = 8.5

-- HE FADES UP RATHER THAN SWITCHING ON. Marc: "looks like it spawns out of nowhere". A white void
-- has no scenery for him to come out from behind, so the fade is the only arrival cue available.
-- Kept well under TbloxApproachSeconds on purpose: he finishes resolving while still a long way out,
-- so the player watches a figure that CAME OUT of the white and is now flying in, rather than one
-- that is still assembling itself on the way. Covers the first ~36% of the approach.
MegaTreeCutsceneConfig.TbloxFadeSeconds = 2
MegaTreeCutsceneConfig.TbloxWaveDelay = 0.25
-- Arrival is now 5.5 + 8.5 = t+14, the wave fires at t+14.25 and runs 1.75s, so this leaves the beat
-- room to finish before he turns away.
MegaTreeCutsceneConfig.TbloxLeaveAt = 16.5
MegaTreeCutsceneConfig.TbloxLeaveSeconds = 5.5

-- HE CROSSES THE FRAME LEFT TO RIGHT. Marc: "make it come from left to right".
--
-- He enters on the FAIRY'S side and drifts across to pull up on the far side, so his arrival is real
-- screen travel rather than a dot swelling in place - the same problem, and the same fix, as the
-- fairy's off-axis entry. Started high and shallow rather than far away: a long approach straight
-- down the stage bearing is depth, not lateral movement, and reads as no movement at all.
--
-- Kept clear of the fairy in 3D even though they share a side - she enters 85 studs out and low, he
-- enters far out to the side and high above her.
--
-- HE SPAWNS INSIDE THE FOG, WHICH IS THE REAL FIX FOR "IT APPEARS OUT OF NOWHERE". The fade in
-- (TbloxFadeSeconds) stopped him POPPING, but he was still resolving at ~72 studs from the lens with
-- FogStart at 95 - i.e. in completely clear air, so the player watched a ghost solidify in the middle
-- of the frame. Being invisible at the spawn frame was never the point; the whole materialise has to
-- happen where it cannot be resolved.
-- Started ~150 studs out instead of 62, which puts him past FogStart immediately and leaves him about
-- 87% white at the moment the fade completes. What the player actually sees is a shape emerging from
-- the fog as it closes - the same trick the debris already uses when it recycles.
MegaTreeCutsceneConfig.TbloxStartDistance = 55
MegaTreeCutsceneConfig.TbloxStartSideStuds = 130
MegaTreeCutsceneConfig.TbloxStartHeight = 55

-- WHERE HE PULLS UP, MEASURED RATHER THAN GUESSED. The first attempt put him 15 studs ahead and 7.5
-- to the side, which sounds clear and is not: projected, that is ~90 pixels from the player on a
-- 1528-wide frame, i.e. tucked behind their head. The camera sits over the LEFT shoulder and biases
-- its aim toward the fairy, also on the left - so the player lands left of centre and the RIGHT half
-- of the frame is the empty part. He finishes there, which is also what makes the crossing work.
--
-- Measured IN THE STAGE BASIS, not off the player's live facing: the player yaws to track the fairy,
-- so "the player's right" is not a fixed direction and numbers taken against it do not reproduce.
--
-- HE USED TO PULL UP AT forward 4 / side 12, WHICH IS 13 STUDS FROM THE PLAYER AND IN THEIR FACE.
-- Marc's note is that he should not come that close. The fix is DEPTH rather than width: pushing him
-- sideways was already at its limit (he finished at x=1515 on a 1528-wide frame, i.e. against the
-- right edge), whereas pushing him FORWARD buys distance and pulls his screen position back toward
-- centre at the same time, because the off-axis angle falls as the depth grows. forward 14 / side 14
-- is ~21 studs out - half again as far - at a 45 degree bearing instead of 72.
-- RE-TUNED WHEN THE APPROACH GOT LONGER. The camera is on its own timeline (ShotAt), so moving his
-- ARRIVAL from t+12 to t+14 changed where the lens was standing when he got there and quietly pulled
-- him back in to 27 studs / 130 px - most of the way back to the "too close" he started at, without
-- any of these three numbers changing. Anything timed against this shot has to be re-measured when
-- its beat moves, not just when its position does.
MegaTreeCutsceneConfig.TbloxHoverDistance = 24
MegaTreeCutsceneConfig.TbloxSideStuds = 14
MegaTreeCutsceneConfig.TbloxHeight = 6

-- A LAZY ROLL, NOT A FORWARD LEAN. He used to pitch nose-down into the direction of travel, which is
-- what a person FLYING does. Marc's note is that he should "drift into space like me" - so he tumbles
-- gently off-axis instead and rights himself as he arrives. Weightless, not piloted.
MegaTreeCutsceneConfig.TbloxTiltDegrees = 22

-- HE DRIFTS ON THE SPOT the way the player does, rather than holding a dead-still hover. Same shape
-- as PlayerDriftRadius/PlayerDriftSpeed, deliberately: two things adrift in the same void should be
-- adrift in the same way.
MegaTreeCutsceneConfig.TbloxDriftRadius = 1.5
MegaTreeCutsceneConfig.TbloxDriftSpeed = 0.29

MegaTreeCutsceneConfig.TbloxBobHeight = 0.45
MegaTreeCutsceneConfig.TbloxBobSpeed = 1.05

-- THE SAME HOVER THE PLAYER IS ON. "Drift into space like me" - so he uses the player's own hover
-- animation rather than the standing Idle the model shipped with, and the wave layers over the top
-- exactly the way the player's pet animation layers over theirs.
--
-- Left nil to inherit HoverAnimationId. Name an id here only to give him a different one.
MegaTreeCutsceneConfig.TbloxHoverAnimationId = nil

-- Read by NAME off the Animation objects already inside the model, so swapping them in Studio needs
-- no code change. Wave is the stock R15 emote the model shipped with.
--
-- NOTE: these Animation objects are children of the model's own NPC Script, so BuildTblox has to read
-- their ids BEFORE it strips scripts. It failed exactly that way once - no error, just no wave.
MegaTreeCutsceneConfig.TbloxIdleAnimationName = "Idle"
MegaTreeCutsceneConfig.TbloxWaveAnimationName = "Wave"

-- The pulse on contact.
MegaTreeCutsceneConfig.PulseScale = 3.5
MegaTreeCutsceneConfig.PulseSeconds = 0.8

-- ---------------------------------------------------------------------------------------------
-- THE PLAYER
-- ---------------------------------------------------------------------------------------------

-- Marc's animations. The hover carries the whole glide; the pet plays once on arrival.
--
-- The hover is LOOPED and sits UNDER the pet in priority, exactly as ToolAnimator's tool idle sits
-- under its swing, so the glide resumes for the last beat rather than the rig snapping back to a
-- default pose the moment the pet ends.
MegaTreeCutsceneConfig.HoverAnimationId = "rbxassetid://96323444210854"
MegaTreeCutsceneConfig.TouchAnimationId = "rbxassetid://118836812506210"
MegaTreeCutsceneConfig.HoverFadeSeconds = 0.4
MegaTreeCutsceneConfig.TouchFadeSeconds = 0.25

-- The aimless drift, applied to the anchored root under the hover pose. Two frequencies that do not
-- divide into each other, so the path never visibly repeats inside 24 seconds.
MegaTreeCutsceneConfig.PlayerDriftRadius = 3.2
MegaTreeCutsceneConfig.PlayerDriftSpeed = 0.17
MegaTreeCutsceneConfig.PlayerBobHeight = 1.1
MegaTreeCutsceneConfig.PlayerBobSpeed = 0.29
-- THEY START FACING AWAY FROM THE CAMERA, always. The camera sits behind them on the stage bearing,
-- so "away from the lens" is the same direction the fairy will come from.
--
-- This used to be a free-running yaw (Clock * speed) that pointed wherever it happened to point when
-- the cutscene began, so on some runs you opened on the back of their head and on others on their
-- face. It is a SWAY about the stage bearing now: deterministic, still alive, never behind you.
MegaTreeCutsceneConfig.PlayerFaceSwayRadians = 0.35 -- about 20 degrees either side
MegaTreeCutsceneConfig.PlayerYawSpeed = 0.22 -- how fast that sway breathes

-- ---------------------------------------------------------------------------------------------
-- THE CAMERA - a short shot list rather than one formula.
--
-- ============================================================================================
-- WHY LOOKBIAS EXISTS, AND WHY IT IS THE WHOLE FIX.
--
-- The first cut pointed the camera exactly at the fairy for the entire approach. Measured, the fairy
-- sat at (764, 365) of a 1528x729 viewport - dead centre, every single frame. An object pinned to
-- screen centre against a background with no features in it does not appear to move AT ALL, however
-- fast it is really travelling. That is why it "was not really seen flying over", and it is why
-- making it bigger would not have helped.
--
-- So the camera aims at a point interpolated between the PLAYER (0) and the FAIRY (1).
--
-- IT HAS TO BE LOW ON THE APPROACH - much lower than it first looks. Aiming even 40% of the way
-- toward the fairy swings the lens most of the way back onto it, because the aim point is close to
-- the camera while the fairy is far from it, and a small shift near the lens is a large angle. At
-- 0.35 the fairy still only moved 27 pixels across the whole flight. At ~0.12 the camera effectively
-- holds on the PLAYER and the fairy sweeps in from the edge of frame, which is the shot.
--
-- It rises again for the orbit and the touch, where the fairy is off-axis anyway and both of them
-- need to be in frame together.
-- ============================================================================================
--
-- Offset is resolved in a frame built from the player->fairy axis, so:
--   +X right, +Y up, +Z BEHIND the player (away from the fairy), -Z in FRONT of them.
--
-- ============================================================================================
-- THE BASIS FREEZES AT OrbitAt.
--
-- Hanging the camera off the player->fairy axis is right while the fairy is closing from one fixed
-- direction. The moment it starts CIRCLING, that axis sweeps a full turn - and a camera bolted to it
-- would sweep with it, holding the fairy in the same place on screen and turning the whole void
-- around the player. Nauseating, and it would throw away the orbit entirely.
--
-- So the basis is captured once when the orbit starts and held for the rest of the cutscene. The
-- camera settles into a steady front-on shot and the fairy circles THROUGH it.
-- ============================================================================================
MegaTreeCutsceneConfig.CameraShots = {
	-- BEHIND, wide. The player faces away from the lens and the fairy sweeps in from the side.
	--
	-- NEGATIVE X IS THE PLAYER'S LEFT, the same side the fairy enters on and the hand it lands on.
	-- All three are driven by FairySide and must agree.
	{ At = 0, Offset = Vector3.new(-4.5, 2.6, 17), LookBias = 0.1, Fov = 60 },
	{ At = 4.5, Offset = Vector3.new(-4.5, 2.6, 17), LookBias = 0.12, Fov = 70 },
	-- Closing in, still behind and to the left.
	{ At = 11.5, Offset = Vector3.new(-4.2, 2.4, 14), LookBias = 0.35, Fov = 66 },
	-- HELD OUTSIDE THE ORBIT until the orbit is over, and this is a hard constraint rather than
	-- taste. The fairy circles at OrbitRadius (6) around the player; any camera closer than that
	-- sits INSIDE the circle, and the fairy sweeps straight through the lens once per turn. Moving
	-- to the over-the-shoulder distance early put a three stud fairy two studs from the camera and
	-- filled the entire frame with magenta.
	--
	-- This key sits exactly at SettleAt, so the move to the shoulder only begins once the fairy has
	-- stopped circling and started coming in to land.
	{ At = 17, Offset = Vector3.new(-4, 2.2, 13), LookBias = 0.55, Fov = 64 },
	-- OVER THE LEFT SHOULDER for the landing. Head height, behind and to the left, so the player
	-- fills the near corner and the fairy on their hand is the subject.
	--
	-- DELIBERATELY NOT TIGHTER THAN THIS. A closer, narrower version of this shot read well on the
	-- fairy and cropped the void out entirely - no gravestone, no drifting debris, just a character
	-- against white. The fairy shrinking as it lands is what buys the room to stay wide: the subject
	-- gets smaller, so the frame does not have to.
	--
	-- There is NO swing round to the front. The previous cut had one, and moving from there to a
	-- shoulder close would have been two big camera moves within eight seconds, the second undoing
	-- the first.
	-- X is a big fraction of Z on purpose: at -2.9 against 9.5 the camera measured only about six
	-- degrees off dead-behind, which is not a shoulder shot, it is just "behind". -4.2 puts it around
	-- twenty-four degrees round, so the player's shoulder genuinely frames one side.
	{ At = 20, Offset = Vector3.new(-4.2, 1.8, 9.5), LookBias = 0.8, Fov = 62 },
}

-- The slow float on top of the shot list, so even a held shot is never a locked-off tripod.
MegaTreeCutsceneConfig.CameraDriftRadius = 2.6
MegaTreeCutsceneConfig.CameraDriftSpeed = 0.13

-- How long the camera takes to travel between two shots, as a fraction of the gap between them.
-- Below 1 it arrives early and HOLDS, which is what makes a move read as a deliberate camera move
-- rather than as a constant slow drift that never settles.
MegaTreeCutsceneConfig.CameraMoveFraction = 0.75

-- ---------------------------------------------------------------------------------------------
-- SOUND. Cloned from SoundService.SFX by name, the same as every other sound in the Mega Tree fight.
-- Left empty rather than guessed - a wrong name is silent, and silence in a white void is a
-- defensible placeholder.
-- ---------------------------------------------------------------------------------------------

MegaTreeCutsceneConfig.EnterSoundName = "MagicReveal"
MegaTreeCutsceneConfig.TouchSoundName = "FairyTouch"

-- ---------------------------------------------------------------------------------------------
-- THE BLACKOUT
--
-- Everything the game is playing goes silent for the duration, and comes back on teardown. Not a
-- mixing decision: the island's sounds are DIEGETICALLY IMPOSSIBLE here. You are not on the island.
--
-- Handled by Client.GAME.Effects.AudioBlackout, whose header explains why the obvious implementation
-- (mute SoundService.SFX) does nothing in this game.
-- ---------------------------------------------------------------------------------------------

MegaTreeCutsceneConfig.BlackoutEnabled = true

-- EMPTY HANDS. Marc: unequip the axe or pickaxe for the cutscene.
--
-- The tool is parented to the character by the SERVER, so it replicates and follows the player into
-- the void - a floating axe in a white room they are supposed to be adrift and alone in.
--
-- It also drags the pose with it: ToolAnimator holds the held-tool idle at Action priority and the
-- cutscene's hover is Core, so felling the tree with the axe in hand left the player standing in an
-- axe idle for the whole thing rather than drifting.
--
-- Taken off at the peak of the entry wash, like the tree. Nothing puts it back: ToolEquipController
-- re-arms on proximity by itself once the cutscene ends.
MegaTreeCutsceneConfig.UnequipTools = true

-- ---------------------------------------------------------------------------------------------
-- VFX. Both authored by Marc, both resolved through ResolveAssetPath under Assets.GAME.
-- ---------------------------------------------------------------------------------------------

-- The ambient one: a particle VOLUME the player sits inside, not a cloud pinned to the camera. Its
-- emitters run at Speed 0.01 - the particles hang where they are born - and the box is 37x14x41,
-- while PlayerDriftRadius is 3.2. The player never leaves the middle of it, so it is placed once at
-- the void origin and left alone.
MegaTreeCutsceneConfig.AmbientVfxAssetPath = "Cutscene.CutsceneVFX"

-- Leaves runs at rate 100 with a 4s lifetime and Glow at 50 with 2s: about 500 particles alive, with
-- the camera INSIDE the volume. The asset was authored to be seen from outside, near a Mega Tree.
-- Scale it here rather than re-authoring the asset.
MegaTreeCutsceneConfig.AmbientVfxRateScale = 0.55

-- THE BEAMS ARE OFF.
--
-- The model carries six Beams 5 to 10 studs wide - the pale "winter light" sheets. v3.8.3 pushed them
-- out to background distance to stop them smearing across the character; Marc's call on seeing it was
-- that they look bad at any distance and only the particles are wanted. So they are stripped, and the
-- ambient VFX is now purely the Leaves and Glow emitters.
--
-- Kept as a flag rather than deleted from the asset: the asset is Marc's and stays intact in Studio.
MegaTreeCutsceneConfig.AmbientVfxBeamsEnabled = false

-- The burst when you touch it.
MegaTreeCutsceneConfig.TouchVfxAssetPath = "Cutscene.FairyTouch"

-- A BURST, NOT A WINDOW, and this is the one place the house pattern does not apply. Everywhere else
-- in this game a one-shot VFX is played by enabling its emitters for a fraction of a second and then
-- disabling them (FireworkEffect, ResourceNodeController). This asset's emitters run at rates of 1 to
-- 10 per second, so a 0.25s window yields UNDER ONE PARTICLE. It has to be Emit(n).
--
-- The count is derived from each emitter's own authored Rate rather than hard-coded, so retuning the
-- asset in Studio still drives the burst.
MegaTreeCutsceneConfig.TouchVfxBurstSeconds = 1.5

-- ---------------------------------------------------------------------------------------------
-- AMBIENCE
--
-- THIS PLACE HAS NO MUSIC AT ALL. SoundService.Playlists does not exist, so RIVET's
-- PlaylistController.Start() returns early and nothing is ever playing anywhere in the game. The
-- void was not quiet, it was silent - two one-shots across twenty-odd seconds.
--
-- THE BED USED TO BE A UI CHIME SLOWED TO A THIRD SPEED. It is now a real ambient track, so the
-- pitch-stretch is gone: slowing real audio to 0.35 does not make it atmospheric, it makes it broken.
--
-- The accent layer is gone with it. Five randomly pitched UI stings fired every few seconds were
-- standing in for texture the bed did not have; the bed has it now, and leaving them in would only
-- put chimes over music.
-- ---------------------------------------------------------------------------------------------

-- CutsceneAmbience is 190 seconds against a ~27 second cutscene, so it never reaches its own loop
-- point and there is no seam to hear. Looped anyway, because that is a property of the asset rather
-- than an assumption about the timeline.
MegaTreeCutsceneConfig.AmbienceBedName = "CutsceneAmbience"
MegaTreeCutsceneConfig.AmbienceBedVolume = 0.55
MegaTreeCutsceneConfig.AmbienceBedFadeSeconds = 2.5

-- ---------------------------------------------------------------------------------------------
-- THE TRAVEL TRANSITION ON THE WAY OUT  [v3.9.54]
--
-- Marc's Loading screen (StarterGui.Loading) is a bubble wipe with a running character and a
-- "Traveling..." label. It is played once the cutscene has finished putting the player back.
--
-- IT IS DRIVEN BY ITS OWN MODULE, not by this one. StarterGui.Loading.TransitionRunner builds the
-- bubble grid from the viewport size and listens on Communication.SetTransition; the numbers below
-- only decide WHEN it is opened and closed, never how it looks.
-- ---------------------------------------------------------------------------------------------

MegaTreeCutsceneConfig.TransitionEnabled = true

-- How long the wipe stays fully closed before it opens again. The runner's own open and close tweens
-- are roughly 0.4s each on top of this, so this is the HELD middle rather than the whole thing.
MegaTreeCutsceneConfig.TransitionHoldSeconds = 1.2

-- A beat after Stop() before the wipe starts, so the cutscene's own white has finished clearing and
-- the two covers do not overlap into one long blank.
MegaTreeCutsceneConfig.TransitionDelaySeconds = 0.15

return MegaTreeCutsceneConfig
