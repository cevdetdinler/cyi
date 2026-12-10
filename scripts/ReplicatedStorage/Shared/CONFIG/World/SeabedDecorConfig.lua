-- SeabedDecorConfig.luau
-- Coral and other seabed dressing, scattered on the ocean floor and streamed around the player.
--
-- THE SAME SHAPE AS THE FISH, on purpose: a client-only population with a spawn radius, a cull radius
-- and a cap, so the two read as one system and are tuned the same way. See FishConfig.
--
-- Ported from Timber 2's UnderwaterRenderer, which does coral and fish in one script. Split here
-- because they have nothing in common but the raycast: coral is placed once and never moves again.
--
-- Used by: Client.GAME.World.SeabedDecorController

local SeabedDecorConfig = {}

SeabedDecorConfig.Enabled = true
SeabedDecorConfig.SourceFolder = "UnderwaterAssets"
SeabedDecorConfig.ContainerName = "_SeabedDecor"

-- WHICH MODELS
--
-- nil means EVERYTHING IN THE FOLDER, and that is the deliberate difference from FishConfig.SpawnModels.
-- A fish is an entity that has to be finished before it belongs in the sea; this folder is a PALETTE of
-- scatter, and something dropped in it is wanted straight away. Name them here to narrow it.
--
SeabedDecorConfig.SpawnModels = nil

-- HOW OFTEN EACH ONE IS DRAWN. Anything not named here is 1; these are relative, not percentages.
--
-- Timber 2 has no table like this - it holds 7 COPIES of Kelp in the folder against 1 of each coral, so
-- a third of its seabed is kelp and nobody decided that. Same outcome, except here it is a number that
-- can be changed without touching the assets.
--
-- KELP IS DRAWN RARELY BUT ARRIVES IN CLUMPS. One kelp draw plants a whole stand (see Clumps below), so
-- 0.35 against six corals at 1 still leaves kelp about a quarter of everything on the seabed. Read this
-- as "how often a STAND appears", not "how much kelp there is".
SeabedDecorConfig.Weights = {
	Kelp = 0.35,
}

-- HOW MANY, AND HOW FAR
--
-- Denser and shorter-ranged than the fish: coral is static, so it costs a draw call and no thinking,
-- and a sparse seabed reads as an empty one. The radius still sits outside the underwater fog (250) so
-- nothing is seen appearing.
-- 380 rather than the 260 this started at: at 260 the reef read as a sand dune with ornaments on it.
-- Static anchored parts are close to free once placed, so the budget is a look decision, not a cost one.
SeabedDecorConfig.MaxDecor = 380

-- What MaxDecor becomes with the Underwater Detail setting turned OFF (GAME v3.9.17). The seabed is
-- the heaviest thing underwater - 380 meshes against the fish's 45 - so this is the larger half of
-- what that setting buys a weak device.
SeabedDecorConfig.LowDetailMaxDecor = 150
SeabedDecorConfig.SpawnRadius = 200
SeabedDecorConfig.DespawnRadius = 230
-- Fast, because of the gate below: the scatter only starts as the player reaches the water, so it has
-- to be there by the time they are looking at it rather than filling in around them.
SeabedDecorConfig.SpawnsPerSecond = 140
SeabedDecorConfig.CullSeconds = 3

-- NOTHING IS BUILT WHILE THE PLAYER IS UP ON DRY LAND. The sea surface is opaque (v3.9.4), so a seabed
-- dressed for someone standing on a hill is a few hundred parts nobody can see. The gate sits this far
-- ABOVE the waterline, so the scatter is already filling in as they go under rather than starting then.
-- Set to nil to build it always.
--
-- IN PRACTICE THIS GATE IS OPEN ON THE ISLAND (found v3.9.474): the island's ground sits only a few studs
-- above the sea - a player on the beach has their root about 5 studs over it - so "up on dry land" only
-- ever happens on a hill. The reef is built whenever the player is home. CameraUnderwater below is what
-- keeps that cheap; this gate is left as it is so the reef is still there the moment someone dives.
SeabedDecorConfig.SpawnAboveSeaStuds = 12

-- SHADOWS AND SWAY ONLY WHILE THE CAMERA IS UNDER THE SURFACE (v3.9.474) [Marc: "when i walk when my
-- camera is still i tend to drop to like 70-80 fps"]. The surface is opaque, so from above it nobody can
-- see the reef - the main pass already culls it - but every piece still went into the SHADOW map, every
-- frame: measured in play, the reef was HALF of all shadow triangles (1.80M with it, 0.90M without) and
-- about 0.9 ms of GPU with the camera held still, and its kelp rewrote 275 bones a frame. Now a piece
-- casts no shadow and the kelp holds its pose until the CAMERA goes under, and both come back as it does,
-- so the underwater look is unchanged.
--
-- Two thresholds in studs above sea level, so a camera bobbing on the waterline cannot flip a few hundred
-- parts every frame: under once the camera is below Sea + On, back up once it is above Sea + Off.
SeabedDecorConfig.CameraUnderwater = {
	On = 0.5,
	Off = 1.5,
}

-- SIZE VARIATION  -  what Marc asked for
--
-- A uniform scale per piece, so six meshes read as dozens. Applied with Model:ScaleTo for models and
-- straight on Size for a lone MeshPart, which stretches the mesh with it.
--
-- The range is wide on purpose: small coral fills the gaps between the large ones, and the eye reads
-- the SPREAD of sizes rather than any one of them. A narrow range just makes six identical shrubs.
SeabedDecorConfig.MinScale = 0.55
SeabedDecorConfig.MaxScale = 2.3
-- Biases the draw toward the small end, so big coral are landmarks rather than the norm. 1 is uniform;
-- above 1 favours small.
SeabedDecorConfig.ScaleBias = 1.8

-- HOW IT SITS
--
-- Random yaw, and a partial lean onto the seabed's normal. FULL alignment looks wrong - real coral
-- grows toward the light, not perpendicular to the rock - so this only leans it most of the way, and
-- never past the cap.
SeabedDecorConfig.YawRandom = true
SeabedDecorConfig.TiltToNormal = 0.65
SeabedDecorConfig.MaxTiltDegrees = 30
-- Sunk slightly into the floor so the base is never seen hovering over a bump in the mesh.
SeabedDecorConfig.SinkStuds = 0.4

-- WHERE IT IS ALLOWED
--
-- Depths measured DOWN from sea level, which comes from BoatConfig.GetSeaLevelY - never hardcoded.
-- Too shallow and coral grows out of the water; too deep and it is dressing nobody will ever see.
SeabedDecorConfig.MinFloorDepth = 4
SeabedDecorConfig.MaxFloorDepth = 90
-- The probe down onto Workspace.OceanFloor, from sea level. Matches FishConfig.FloorProbeStuds.
SeabedDecorConfig.FloorProbeStuds = 120
-- A piece whose top would come within this of the surface is not placed. Timber 2 rejects the same
-- case; it is what stops a large coral standing out of the sea like a rock.
SeabedDecorConfig.SurfaceClearance = 3
-- The seabed runs UNDERNEATH the islands, so "there is floor here" does not mean "this is open water" -
-- the same trap that had fish swimming through the land until v3.9.5. Nothing solid may be within this
-- of the spawn point.
SeabedDecorConfig.LandClearanceStuds = 3
-- Minimum gap between two pieces, measured between their bases. Without it the scatter clumps, because
-- a uniform disc happily draws the same spot twice.
--
-- A piece may carry its OWN spacing (see Clumps), and when two disagree the LARGER of the two wins - so
-- kelp packs tightly against kelp in its own stand while coral still keeps its distance from all of it.
SeabedDecorConfig.MinSpacingStuds = 5

-- CLUMPING  -  what Marc asked for when he added the kelp
--
-- Kelp does not grow as single stalks with five metres of bare sand between them; it grows in STANDS.
-- A named piece here stops being scattered one at a time: one accepted draw becomes a whole stand, and
-- the spacing rule is relaxed INSIDE it and tightened BETWEEN stands.
--
--   Count             how many stalks a stand tries for. Every one is validated on its own - its own
--                     floor ray, its own depth window, its own land test - so a stand that runs off the
--                     edge of a shelf simply comes up short instead of hanging over it.
--   RadiusStuds       how far a stalk may sit from the middle of its stand.
--   SpacingStuds      the gap INSIDE a stand. Well under MinSpacingStuds, which is the whole point.
--   SeparationStuds   the gap between two stands of the same thing. Without this the stands merge back
--                     into an even field of kelp and the clumping is invisible.
--
-- The sizes still vary stalk to stalk within a stand - a stand of identical stalks reads as wallpaper.
SeabedDecorConfig.Clumps = {
	Kelp = {
		Count = { 4, 9 },
		RadiusStuds = 8,
		SpacingStuds = 2.2,
		SeparationStuds = 45,
	},
}

-- PER-PIECE OVERRIDES. Any key above can be restated here for one named piece; anything left out falls
-- through to the value above. This exists because kelp is not coral shaped: it is 19.2 studs tall
-- UNSCALED, against 1.5 to 11.4 for the corals.
--
-- MEASURED: the seabed sits 30 to 33 studs under the surface across 93% of itself, and 33.4 at its very
-- deepest. So the whole water column is about two kelp tall, and every number below follows from that:
--
--   MinScale/MaxScale  0.7 to 1.4 is 13.5 to 26.9 studs of kelp. The top of that only fits where the
--                      water is deepest, which is most places, and the SurfaceClearance test rejects
--                      the rest rather than letting a frond break the surface.
--   ScaleBias          BELOW 1, the opposite of the coral. Small coral fills gaps between big ones;
--                      short kelp just looks like it failed. Kelp should reach.
--   MinFloorDepth      18, so shallow water is not full of attempts that can only ever be rejected.
--   TiltToNormal       nearly none. Coral grows off the rock face; kelp grows UP, toward the light,
--                      whatever the seabed under it is doing.
SeabedDecorConfig.Overrides = {
	Kelp = {
		MinScale = 0.7,
		MaxScale = 1.4,
		ScaleBias = 0.8,
		MinFloorDepth = 18,
		TiltToNormal = 0.2,
		MaxTiltDegrees = 10,
		SinkStuds = 0.8,
	},
}

-- SWAY  -  the reason the kelp is rigged
--
-- The kelp is a SKINNED mesh: one MeshPart with a five-bone chain running up it, an AnimationController
-- and an Animator. There is no Animation asset anywhere in it, so nothing plays and nothing ever will -
-- a rig with no track on it is just an expensive static mesh.
--
-- So the bend is driven here instead, by writing Bone.Transform directly. Each bone leans by a few
-- degrees against the one below it and the chain COMPOUNDS, which is why the number per bone is small
-- and the tip still travels a long way. Two axes at different rates, so it circles lazily rather than
-- wagging flat, and a random phase per stalk so a stand does not move as one object.
--
-- Costs one sine pair and one CFrame per bone per frame, and only for stalks close enough to read.
-- Nothing else in the folder has bones, so nothing else pays for this.
SeabedDecorConfig.Sway = {
	Enabled = true,
	-- Beyond this, a stalk holds its last pose. It is 19 studs of frond seen through fog - the motion is
	-- gone long before the kelp is.
	RadiusStuds = 140,
	DegreesPerBone = 5.5,
	Speed = 1.1,
	-- Phase carried up the chain, in radians per bone. This is what makes it a travelling bend instead of
	-- the whole stalk hinging at once.
	PhasePerBone = 0.7,
	-- Amplitude spread stalk to stalk, as a fraction either side of DegreesPerBone.
	Variation = 0.35,
	-- The second axis: a fraction of the first, at a different rate, so the tip traces a slow ellipse.
	CrossFactor = 0.45,
	CrossRate = 0.62,
}

return SeabedDecorConfig
