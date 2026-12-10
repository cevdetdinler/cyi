-- FishConfig.luau
-- Fish in the ocean: how many, how deep, how they wander, and how they school.
--
-- PORTED FROM TIMBER 2's UnderwaterRenderer, which is worth reading for the trick at the heart of it:
-- there is NO FLOCKING MATHS. One spawn in three becomes a LEADER; the rest of its school are ordinary
-- fish that chase the leader's position plus a fixed random offset. That is the whole algorithm, and it
-- looks like schooling because a shoal really is just "everyone goes where that one goes, roughly".
--
-- STREAMED, NOT PLACED. Fish exist only near the player and are destroyed when they get far enough
-- away, so the sea is populated everywhere without anything being authored anywhere.
--
-- CLIENT-ONLY AND COSMETIC. Nothing here replicates, nothing is authoritative, and no two players see
-- the same fish. They are scenery that moves.
--
-- Used by: Client.GAME.World.FishController

local FishConfig = {}

FishConfig.Enabled = true

-- WHERE THE MODELS COME FROM. One is picked at random per spawn, and a school all takes the same one
-- so a shoal is not a mixed bag of species.
FishConfig.SourceFolder = "Fishes"        -- under ReplicatedStorage.Assets.GAME
FishConfig.ContainerName = "_Fish"        -- created in Workspace at runtime, client-side only

-- WHICH OF THEM ACTUALLY GO IN THE SEA  (v3.9.2)
--
-- AN ALLOWLIST, NOT A BLOCKLIST, and deliberately so. The folder is where fish models are KEPT; it is
-- not a declaration that every one of them is finished and wanted in the water. Before this, dropping a
-- model in there put it in the ocean on the next join with nobody deciding that - which is exactly what
-- happened to Catfish.
--
-- So a new fish stays out of the sea until its name is added here. Name it and it swims.
--
-- Set to nil to go back to "every model in the folder".
FishConfig.SpawnModels = {
	"Fish1",
	--"Catfish"  -- held back on Marc's call (v3.9.2); uncomment when it is wanted in the water
	"Carp",
	"Nibble_fish"
	
}

-- HOW MANY, AND HOW FAR
--
-- Timber 2's numbers at its higher detail tier. The radius is deliberately larger than you can see
-- through the underwater fog (which ends at 250) so fish are never seen popping into existence.
FishConfig.MaxFish = 45
FishConfig.SpawnRadius = 250
FishConfig.DespawnRadius = 260

-- Fins and tail are only animated on fish within this many studs of the CAMERA (v3.9.472, for frame
-- rate) - past it the wiggle is not visible. The swim itself is unaffected.
FishConfig.AnimateRadius = 80

-- What the three above become with the Underwater Detail setting turned OFF (GAME v3.9.17).
--
-- Fewer fish AND a tighter radius, not just fewer: the count alone would spread the same reduced
-- shoal over the same water, so the sea would look empty rather than cheaper. Shrinking the radius
-- keeps the fish near the player, where they are the thing actually worth rendering.
--
-- DespawnRadius stays 10 studs beyond SpawnRadius, the same margin the full-detail pair has - the
-- gap is what stops a fish at the boundary being spawned and culled on alternate frames.
FishConfig.LowDetailMaxFish = 18
FishConfig.LowDetailSpawnRadius = 150
FishConfig.LowDetailDespawnRadius = 160
-- Spread over time rather than Timber 2's one-per-frame, so the population fills in at the same rate on
-- a 30fps device as on a 240fps one.
FishConfig.SpawnsPerSecond = 12
-- How often the far-away ones are swept up. Cheap; it is a distance check per fish.
FishConfig.CullSeconds = 2

-- HOW DEEP
--
-- Measured DOWN from sea level, which comes from BoatConfig.GetSeaLevelY at runtime - never hardcoded,
-- for the same reason the swimmer and the boats share it.
--
-- THEY SPAWN SHALLOW AND THEN SPREAD. New fish appear in the top few studs, but a wander target may be
-- anywhere between just above the seabed and just under the surface, so within a hop or two the whole
-- water column is populated. Timber 2 does the same and it is why its sea does not look layered.
FishConfig.MinSpawnDepth = 3
FishConfig.MaxSpawnDepth = 15
-- Never inside the seabed, never breaking the surface.
FishConfig.FloorClearance = 3
FishConfig.SurfaceClearance = 2

-- FINDING THE SEABED
--
-- A fish only spawns where there IS seabed below it. The probe runs from sea level downward.
--
-- THIS RULE ALONE DOES NOT KEEP FISH OUT OF THE ISLANDS, which is what it claimed until v3.9.5 and
-- what Marc saw as fish swimming through the land. The probe only asks "is there floor below this
-- point", and the reef runs UNDERNEATH the islands - so a point in the middle of an island answers yes
-- and the fish swims straight into it. See LAND AVOIDANCE below for the rule that actually does it.
--
-- 60 rather than Timber 2's 45. The reef sits 9 to 25 studs under the surface and the Sand basement
-- 33 below it (v3.9.1 raised both by 9), so this has plenty of margin and needs no attention if the
-- floor moves again.
FishConfig.FloorProbeStuds = 60

-- LAND AVOIDANCE  (v3.9.5)
--
-- What stops fish phasing through the islands. Two checks, both against everything in the world EXCEPT
-- the seabed, the fish themselves and the local character:
--
--   1. THE DESTINATION MUST BE IN OPEN WATER. A sphere of this radius around the target must be empty.
--      A raycast cannot do this job - a ray that STARTS inside a part does not hit it, which is exactly
--      the case being tested for.
--   2. THE WAY THERE MUST BE CLEAR. A ray from the fish to the target. Endpoints can both be legal
--      water with an island between them, and the hop is a straight tween, so without this a fish still
--      cuts the corner through the land.
--
-- SOLID THINGS ONLY. Both checks use RespectCanCollide, so the ocean planes, the coral and anything
-- else non-collidable are invisible to them and need no filter list that would have to be maintained.
FishConfig.AvoidLand = true
-- Half the widest fish plus a margin. Too large and fish refuse to swim near a coastline at all; too
-- small and a nose clips the rock before the body registers it.
FishConfig.LandClearanceStuds = 4

-- SWIMMING
--
-- Slow on purpose. Fish that move at a player's pace read as darting insects; at 5 studs/s they drift.
FishConfig.SwimStudsPerSecond = 5
-- THEY HOLD A COURSE  (v3.9.0)
--
-- A fish keeps a HEADING and mostly carries on along it, rather than picking a fresh random point every
-- hop. Timber 2 does the latter - a new point anywhere within reach each time - and the result is a
-- sea of fish jittering on the spot, because a random target is as likely to be behind them as ahead.
-- Real fish cruise: long straight runs with the occasional lazy turn.
--
-- So each hop turns the existing heading by AT MOST this much and then swims a good distance along it.
-- Small angle plus long hop equals a straight line; raise the angle for restless fish, lower it for
-- fish that look like they are commuting.
FishConfig.TurnDegreesPerHop = 22
FishConfig.HopMinStuds = 24
FishConfig.HopMaxStuds = 48
-- How far a hop may drift up or down. Kept small against the hop length, so the path is a shallow glide
-- rather than a porpoise.
FishConfig.DepthDriftStuds = 4
-- When the way ahead has no seabed under it - the edge of the reef, or an island in the way - the fish
-- turns harder instead of carrying on. This is the whole obstacle avoidance and it is enough.
FishConfig.AvoidTurnDegrees = 75
-- Give up looking for a reachable point after this many tries and just idle a moment. Timber 2 destroys
-- the fish instead ("Give up, this is low priority") - which is fine there and looks like a pop here.
FishConfig.WanderAttempts = 8

-- SCHOOLING
--
-- One spawn in SchoolChance becomes a leader and brings a shoal with it. At 3, a third of spawns are
-- schools, so most of what you see is a group and the singles read as strays.
FishConfig.SchoolChance = 3
FishConfig.SchoolMin = 3
FishConfig.SchoolMax = 6
-- How loosely the shoal holds station on its leader. Wider than it sounds - a school that keeps exact
-- formation looks like a flight of aircraft.
FishConfig.SchoolSpreadXZ = 7
FishConfig.SchoolSpreadUp = 5
FishConfig.SchoolSpreadDown = 2
-- Followers re-aim this often. Faster than a leader's hop, so the shoal trails rather than teleports.
FishConfig.FollowSeconds = 0.6

-- HOW EACH MODEL IS BUILT  (v3.9.7 - and "backwards" is only the easy half of it)
--
-- NOTHING ABOUT A FISH MODEL TELLS THE CODE WHICH END IS THE NOSE, and every one Marc has made has come
-- out of Blender in its own pose. Fish1 lies along Z with its head at +Z. THE CARP AND THE NIBBLE FISH
-- STAND ON THEIR TAILS: head at +Y, back at -Z.
--
-- Standing up is not itself the bug - what breaks a fish is how that pose sits relative to its Base
-- part, which is the thing the swim actually drives. The nibble fish's Base is turned under it in a way
-- that cancels out exactly, so it was right all along. THE CARP'S IS TURNED THE OTHER WAY, leaving it
-- nose-to-the-rear AND upside down against its own Base - so v3.9.0's one fixed half turn aimed it by
-- the tail. That is what Marc saw and reported: "the carp is swimming backwards".
--
-- v3.9.0 could only say NoseFacesPositiveZ = "turn it round", one bit for every model in the game, and
-- one bit cannot describe a fish that is also upside down, nor tell two models apart. So a model now
-- declares its own axes instead:
--
--   Nose = the local axis the MOUTH points along
--   Up   = the local axis the BACK points along (the dorsal fin, the dark side)
--
-- HOW TO READ THEM OFF A NEW MODEL: drop it in Workspace, clear its rotation, look at which way the
-- mouth points and which way the dorsal fin points, write those two down. That is the whole job. They
-- are read in the pose you SEE - the model's pivot, the frame Studio's move handles show you - and the
-- controller works out for itself how that sits against the Base part. Nothing else about the rig
-- matters and no part has to be named anything in particular.
--
-- Each is one of "+X" "-X" "+Y" "-Y" "+Z" "-Z", and the two must name DIFFERENT axes: "+Y" with "-Y"
-- describes no orientation at all. A pair that does not parse, or names one axis twice, is warned about
-- once at startup and falls back to DefaultAxes rather than silently aiming a fish somewhere nobody can
-- account for.
--
-- A model not listed here uses DefaultAxes, so the Roblox-standard case stays a case nobody has to think
-- about. The nibble fish IS listed even though it needs no correction, because what the entry records is
-- how the model is built, and it is built like the carp - if it is ever re-exported or its pivot moves,
-- this is the line that keeps it swimming.
--
-- THIS ALSO DRIVES THE SWIM STROKE below - the tail sways about the model's own Up and the side fins
-- flap about its own Nose - so a fish corrected here is not then wrong again there. The carp had no tail
-- stroke at all before this: the joint search looked along Z for the rearmost joint and picked out a
-- pectoral fin, which then failed the "must be behind the middle" guard and left the tail unanimated.
FishConfig.DefaultAxes = { Nose = "+Z", Up = "+Y" }
FishConfig.ModelAxes = {
	Carp = { Nose = "+Y", Up = "-Z" },
	Nibble_fish = { Nose = "+Y", Up = "-Z" },
}

-- THE SWIM ITSELF, DRIVEN ON THE RIG  (v3.9.0)
--
-- Marc rigged Fish1 with Motor6D joints and no animation track, so the swim is generated rather than
-- played: a travelling sine down the body, written to each joint's Transform every frame.
--
-- WRITING Transform, NOT C0. Transform is the channel an Animator drives and it composes ON TOP of the
-- authored C0/C1, so the rig's rest pose is never touched and nothing here has to know where Marc put
-- the joints. It also means a real animation track, if one is ever made, simply overwrites this.
--
-- NO ASSET, AND THAT IS A FEATURE. An animation id would have to be published and granted to this
-- universe; Timber 2's fish track (rbxassetid://14976975397) belongs to Timber 2 and an inaccessible
-- animation does not fail loudly, it returns a track stuck at Length 0 forever. Generated motion cannot
-- fail to load.
--
-- The tail is the loudest joint and everything else is a smaller, later echo of it - which is roughly
-- what a fish does.
FishConfig.TailSwayDegrees = 26
FishConfig.DorsalSwayDegrees = 7
FishConfig.PectoralSwayDegrees = 14
-- Beats per second at cruising speed. Slow enough to read as a fish rather than a wasp.
FishConfig.SwimBeatsPerSecond = 1.6
-- How far behind the tail the other joints lag, as a fraction of a beat. The lag is what makes it look
-- like one travelling wave instead of several parts wobbling in time.
FishConfig.BodyWavePhase = 0.25
-- Each fish is given a random phase so a shoal never beats in unison - the single thing that most makes
-- a group of copies look like a group of copies.
FishConfig.PhaseRandomised = true
-- How far out a joint has to sit on X before it counts as a side fin rather than a body part. As a
-- fraction of the model's width, so it holds for any fish added later.
FishConfig.SideFinWidthFraction = 0.25

-- A published track, if there ever is one, takes over from the generated swim above.
FishConfig.AnimationId = ""
-- Each fish plays at a slightly different rate so a shoal never flaps in lockstep. Timber 2's spread.
FishConfig.AnimationSpeedMin = 0.9
FishConfig.AnimationSpeedMax = 1.2
FishConfig.AnimationLoadTimeout = 3

return FishConfig
