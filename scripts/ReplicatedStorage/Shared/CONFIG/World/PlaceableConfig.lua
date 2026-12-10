-- PlaceableConfig.luau
-- Items you place in the world rather than use on yourself.
--
-- A placeable is bought, held in the inventory, then PLACED: the item is spent, a model appears on
-- your plot, it works for a while, and it vanishes.
--
-- Separate from PowerConfig because a power is granted TO a player and follows them, while a
-- placeable stands still and affects what is near IT. The two need different rules for range,
-- ownership and expiry.
--
-- Used by:
--   Server.GAME.Placeables.PlaceableService
--   Client.GAME.Placeables.PlacementController

local PlaceableConfig = {}

PlaceableConfig.Enabled = true

-- How far in front of the player the ghost sits while choosing a spot.
PlaceableConfig.PlaceDistanceStuds = 10

-- The ghost's colours.
PlaceableConfig.ValidColour = Color3.fromRGB(80, 230, 80)
PlaceableConfig.InvalidColour = Color3.fromRGB(230, 60, 60)
-- ZERO. A Highlight's fill does not render on a transparent part, so the ghost stays opaque and
-- the Highlight provides the preview look.
PlaceableConfig.GhostTransparency = 0

-- Played when a placement is accepted.
PlaceableConfig.PlaceSoundName = "CraftPower"

-- What blocks a placement is decided by ResourceNodeUtils, not a tag list here.
--
-- Nodes are tagged per TYPE - ResourceNode_Tree, ResourceNode_Rock - so a single "ResourceNode" tag
-- never matched anything and nothing ever blocked.

-- How much clear space a placement needs, as a fraction of the model's own footprint.
--
-- Under 1 so a drill can sit snugly beside a tree rather than needing its whole width clear, which
-- would make most of a developed plot unusable.
PlaceableConfig.ClearanceFraction = 0.6

-- Extra studs added to the pivot-to-base offset, so the model sits ON the ground rather
-- than slightly in it. Measured offsets can be a fraction short due to mesh geometry not
-- matching the bounding box perfectly.
-- Raised enough that the base plate clearly sits ON the ground.
-- The drill's mesh extends slightly below the bounding box's mathematical bottom, and the
-- base plate is wide enough that even a small sink is visible. Err on the side of too high
-- rather than too low.
PlaceableConfig.PlacementYOffset = 1.0

PlaceableConfig.Items = {
	Rocket_Barrel = {
		ItemName = "Rocket_Barrel",
		DisplayName = "Rocket Barrel",
		ModelFolder = "PowerUps",
		ModelName = "Rocket_Barrel",

		-- Matched to the drill: same reach, same run, same on-model countdown. It is the drill's twin
		-- with a different way of hitting things, so anything a player has already learned about one
		-- carries over.
		DurationSeconds = 60,
		ReachStuds = 50,
		ShowTimer = true,

		-- BOTH, unlike the drill.
		--
		-- A rocket does not care whether the thing in front of it is rock or wood, and mine-only was
		-- why it looked broken: the island is mostly trees, so a barrel put down anywhere except on
		-- the stone lane found nothing in range and sat there for sixty silent seconds.
		Interactions = { "Mine", "Chop" },

		-- Slower than the drill's 1.2 and one node at a time, because each hit is a visible rocket with
		-- a flight and a blast. Six per pulse at drill cadence would be forty rockets in the air.
		PulseIntervalSeconds = 1,
		NodesPerPulse = 1,

		-- THE ROCKETS ARE THE POWER'S OWN.
		--
		-- Named rather than copied: the flight, the arc, the mesh, the Shoot and Explode clips and the
		-- blast all come from PowerConfig.Powers.Rockets, so retuning that power retunes this too and
		-- the two can never drift into looking like different weapons.
		RocketPower = "Rockets",

		-- Fired from the barrel's mouth rather than its base.
		RocketLaunchHeightStuds = 4,

		-- NO RUN SOUND. The drill has one because a drill that bites silently reads as broken; a barrel
		-- between shots is SUPPOSED to be quiet. Each rocket carries its own Shoot and Explode clips, so
		-- the firing is what you hear - a drill hum underneath it would be the wrong machine entirely.
	},

	Sprinkler = {
		DisplayName = "Sprinkler",
		ItemName = "Sprinkler",

		ModelFolder = "PowerUps",
		ModelName = "Sprinkler",

		-- Long enough to gild a decent number of trees at one-every-8-seconds.
		DurationSeconds = 60,

		-- Smaller than the drill: you place it near a cluster, not in the middle of the island.
		ReachStuds = 25,

		-- One tree per pulse, with a long gap between, so it is not a free golden forest.
		Interaction = "Chop",
		PulseIntervalSeconds = 8,
		NodesPerPulse = 1,

		-- No ground cracks: the sprinkler is water, not impact.
		EffectName = nil,

		-- The model already carries its own VFX, sound, and timer billboard.
		-- No separate RunSoundName needed - Sound1 inside the model handles it.

		ShowTimer = false,

		-- Turns trees GOLD rather than chopping them. The PlaceableService checks this flag.
		GildsInsteadOfChopping = true,
	},

	Drill = {
		DisplayName = "Drill",
		ItemName = "Drill",

		ModelFolder = "PowerUps",
		ModelName = "Drill",

		-- Long enough to be worth walking away from, short enough that it is not a permanent turret.
		-- TESTING: a minute while the drill is being tuned.
		DurationSeconds = 60,

		ReachStuds = 50,

		-- Which node interaction it destroys. Keyed off the INTERACTION rather than a list of node
		-- names, so any mineable added later is covered without touching this.
		Interaction = "Mine",

		-- A pulse every this often, rather than continuously: a visible rhythm reads as a machine
		-- working, where constant destruction reads as nothing happening at all.
		PulseIntervalSeconds = 1.2,
		-- No cap: hit everything in range each pulse.
		NodesPerPulse = 6,

		-- The ground cracks, borrowed from Earthquake.
		EffectFolder = "FX_Assets",
		EffectName = "Earthquake",
		EffectScale = 0.8,
		EffectLifeSeconds = 1.6,
		EffectCount = 2,
		EffectSpreadStuds = 7,

		-- Only the GROUND emitters, not the ones on the Top part.
		--
		-- The Earthquake asset carries emitters in two places: cracks on its flat base, and dust and
		-- debris thrown upward from a part named Top. The drill wants the cracks only - the upward
		-- burst reads as an explosion rather than boring.
		EffectSkipParts = { "Top" },

		PulseSoundName = "TotemImpact",

		-- Runs for the drill's whole life, looped.
		--
		-- RollOffMaxDistance is deliberately tiny: a drill is a local nuisance, and six of them across
		-- an island would be unbearable if each carried. Roughly one tile's width, so you hear the one
		-- you are standing near and nobody else's.
		RunSoundName = "Drill",
		RunSoundMinDistance = 8,
		RunSoundMaxDistance = 45,
		RunSoundVolume = 0.35,

		-- The drill head turns while it works.
		--
		-- Spun on the CLIENT rather than the server: a server-side spin would replicate a CFrame
		-- sixty times a second to every player for the whole twenty seconds, to move one mesh.
		SpinPartName = "Meshes/DRILL_1_Circle",
		SpinDegreesPerSecond = 420,

		-- The head plunges as it turns, like a drill actually biting.
		--
		-- Small: a big travel reads as the whole thing bouncing rather than boring into the ground.
		SpinBobStuds = 0.35,
		SpinBobCyclesPerSecond = 2.2,

		-- The countdown above it, like the Golden Farmer's.
		ShowTimer = true,
	},
}

return PlaceableConfig
