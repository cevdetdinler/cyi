-- MushroomCutsceneConfig.luau
-- The first time the Mega Mushroom falls: Spore Bloom -> Path to Autumn (v3.9.283).
--
-- THE STORY, in one breath. The Mega Mushroom bursts into a cloud of glowing spores. They rise over
-- the Mystical Forest - every mushroom on the island pulses as they pass - and drift on to the empty
-- sea at the island's edge. Where each spore lands, a piece of Autumn Heights grows out of the water.
-- The title card names the biome that has just opened, the scene cuts back to the player, and the
-- last spore settles into their hands as the Mega Mushroom Seed they just earned.
--
-- AUTUMN HEIGHTS IS A VISION, NOT THE REAL THING. Beating the Mega Mushroom OPENS the biome for
-- purchase; the player owns none of it yet, so there is nothing on their island to show. The tiles
-- seen rising are CLIENT-SIDE clones of the plot templates, placed exactly where the real ones will
-- go when bought, and destroyed at the cut back. Nobody else sees them, nothing is replicated or
-- saved, and a tile the player already owns (a /cutscene replay) is never doubled.
--
-- THE PLAYER NEVER LEAVES THE ISLAND, unlike the Grasslands void. They are frozen where they stand
-- and the camera does the travelling - which is why this scene has to lock out input that the void
-- never needed to (the player is 6000 studs from anything there): prompts are switched off and the
-- tool is put away so no click can chop or open anything behind the camera's back.
--
-- FIRST KILL ONLY, exactly like the void. The Mega Mushroom regrows every hour.
--
-- ============================================================================================
-- REUSING IT FOR A NEW BIOME'S BOSS (v3.9.290). Everything below is the SHARED default; a boss biome
-- overrides only what differs in MushroomCutsceneConfig.Biomes. To give a new boss this scene:
--   1. BiomeConfig.MegaTreeCutscenes["<Boss Biome>"] = "Mushroom"   ("Mushroom" = this scene)
--   2. Optionally, a Biomes["<Boss Biome>"] entry below. Any key in this file can go in it.
-- Derived when not given, so step 2 can be skipped entirely:
--   RevealBiome  the NEXT biome in BiomeConfig.Order (its tiles are the ones that rise)
--   CardTitle    RevealBiome in capitals
--   SeedItem     BiomeConfig.MegaTreeSeeds["<Boss Biome>"]
-- No PulseTagPrefix -> no node pulse. Tiles are found by their Biome ATTRIBUTE at runtime, so the
-- reveal biome can gain plots freely; spores scale up to one per tile.
-- Test any boss with /mushroom-cutscene <biome name>, e.g. /mushroom-cutscene mystical forest.
-- ============================================================================================
--
-- Used by:
--   Client.GAME.Effects.MushroomCutscene       the sequence
--   Client.GAME.World.MegaTreeController       the trigger (BiomeConfig.MegaTreeCutscenes)
--   Client.GAME.Debug.ReplayCutsceneController /cutscene mushroom, /mushroom-cutscene [biome]

local MushroomCutsceneConfig = {}

MushroomCutsceneConfig.Enabled = true

-- TEST ONLY. Slows the scene's clock (0.25 = quarter speed) for checking frames in Studio. Must be 1.
MushroomCutsceneConfig.TimeScale = 1

-- Played by a replay command that names no biome.
MushroomCutsceneConfig.DefaultBossBiome = "Mystical Forest"

-- PER-BOSS OVERRIDES, keyed by the BOSS biome (names match BiomeConfig exactly). See the header.
MushroomCutsceneConfig.Biomes = {
	["Mystical Forest"] = {
		RevealBiome = "Autumn Heights",
		CardTitle = "AUTUMN HEIGHTS",
		-- The forest's own mushrooms light up as the spores pass over them.
		PulseTagPrefix = "ResourceNode_Mushroom",
	},
	-- THE AUTUMN HEIGHTS MEGA TREE (v3.9.552) [Marc: "can you get the mushroom mega tree cutsscene and also do it for
	-- the new mega tree"]. The same scene in autumn colours: the tree bursts into glowing embers-and-leaves instead
	-- of purple spores, the island's birches light up as they pass, and the SAVANNAH rises out of the sea. It drops
	-- no seed, so the scene skips the seed-in-hands beat and ends after the cut back (MushroomCutscene NoSeed).
	["Autumn Heights"] = {
		RevealBiome = "Savannah",
		CardTitle = "SAVANNAH",
		PulseTagPrefix = "ResourceNode_Birch Tree",
		SporeColours = {
			Color3.fromRGB(255, 140, 40),
			Color3.fromRGB(255, 196, 60),
			Color3.fromRGB(235, 80, 40),
			Color3.fromRGB(255, 226, 120),
		},
		PopColour = Color3.fromRGB(255, 150, 50),
		ChargeColour = Color3.fromRGB(255, 120, 30),
		PulseColour = Color3.fromRGB(255, 170, 70),
		GradeTint = Color3.fromRGB(255, 222, 170),
	},
}

-- ---------------------------------------------------------------------------------------------
-- TIMELINE - absolute seconds from the moment the cutscene takes over (the burst is already firing).
-- ---------------------------------------------------------------------------------------------

-- THE CHARGE AND THE POP. For PopAt seconds the mushroom fills with light (a local Highlight) while
-- the camera draws in; then it goes off: a flash sphere, a light burst, a screen flash, two shockwave
-- rings (cap height and ground), the game's own explosion/fairy VFX recoloured, camera shake and an
-- FOV kick - and the spores light up and scatter out of it.
MushroomCutsceneConfig.PopAt = 0.6

-- The mushroom is hidden here, a beat after the pop, inside its flash - so it is never SEEN vanishing,
-- the same contract the kill flash keeps for the Grasslands tree.
MushroomCutsceneConfig.HideTreeAt = 0.7

-- SPORES: burst out of the cap at the pop, hang, then stream away over the forest toward the sea.
MushroomCutsceneConfig.SporeBurstSeconds = 2.4
MushroomCutsceneConfig.SporeTravelAt = 3.2
MushroomCutsceneConfig.SporeArriveAt = 8.4

-- AUTUMN RISES: each tile comes up out of the sea as its spore lands, nearest tile first.
MushroomCutsceneConfig.RiseStartAt = 8.6
MushroomCutsceneConfig.RiseSpreadSeconds = 3.6 -- first tile to last tile
MushroomCutsceneConfig.RiseSeconds = 1.5 -- one tile, sea to place
MushroomCutsceneConfig.RiseDepthStuds = 55 -- how far below its real height a tile starts

-- THE TITLE CARD.
MushroomCutsceneConfig.CardAt = 13.6
MushroomCutsceneConfig.CardSeconds = 4
MushroomCutsceneConfig.CardKicker = "A NEW BIOME AWAITS"
-- CardTitle is per boss (Biomes), defaulting to the revealed biome's name in capitals.

-- THE CUT BACK to the player, under a short white wash (the vision is torn down at its peak).
MushroomCutsceneConfig.CutBackAt = 17.6
MushroomCutsceneConfig.CutBackIn = 0.45
MushroomCutsceneConfig.CutBackHold = 0.15
MushroomCutsceneConfig.CutBackOut = 0.75

-- THE SEED: the last spore drifts down into the player's hands and becomes the seed.
MushroomCutsceneConfig.SeedSporeAt = 18.6
MushroomCutsceneConfig.SeedRevealAt = 20.4
MushroomCutsceneConfig.EndAt = 22.6

-- Hard ceiling, the same guarantee the void has: a frozen player with no HUD must never stay frozen.
MushroomCutsceneConfig.MaxSeconds = 40

-- A Skip button appears this long in. Tapping it (or B on a pad) ends the scene cleanly - the tree,
-- the rewards and the restore all still happen; only the pictures are skipped.
MushroomCutsceneConfig.SkipAppearsAt = 2
MushroomCutsceneConfig.SkipText = "Skip"

-- ---------------------------------------------------------------------------------------------
-- SPORES
-- ---------------------------------------------------------------------------------------------

-- The MINIMUM number of spores. The scene always uses at least one per Autumn Heights tile, so adding
-- tiles to the biome never leaves one rising with nothing landing on it.
MushroomCutsceneConfig.SporeCount = 32
-- Each spore is the game's MagicOrb (glow emitters + trail), recoloured and scaled up so it reads from
-- a hundred studs away.
MushroomCutsceneConfig.SporeOrbAssetPath = "FX_Assets.MagicOrb"
MushroomCutsceneConfig.SporeGlowScale = 4.5
MushroomCutsceneConfig.SporeTrailWidthScale = 3
MushroomCutsceneConfig.SporeTrailSeconds = 0.7
-- How additive the spores' glow is. Anything additive washes every colour to white against this game's
-- bright sky, so they are drawn normally and made bright instead.
MushroomCutsceneConfig.SporeLightEmission = 0
MushroomCutsceneConfig.SporeBrightness = 2.5
MushroomCutsceneConfig.SporeColours = {
	Color3.fromRGB(196, 92, 255),
	Color3.fromRGB(110, 225, 255),
	Color3.fromRGB(255, 120, 214),
	Color3.fromRGB(150, 255, 190),
}
-- Every Nth spore carries a point light - enough to glow on the ground below, not enough to cost.
MushroomCutsceneConfig.SporeLightEvery = 4
MushroomCutsceneConfig.SporeLightRange = 16
MushroomCutsceneConfig.SporeLightBrightness = 2.5
-- How far out and up the burst throws them.
MushroomCutsceneConfig.SporeBurstRadius = 45
MushroomCutsceneConfig.SporeBurstHeight = 30
-- The height the swarm travels at, above the island surface.
MushroomCutsceneConfig.SporeTravelHeight = 46
-- Wander on top of the travel path, so the swarm drifts rather than marching.
MushroomCutsceneConfig.SporeWanderStuds = 7
MushroomCutsceneConfig.SporeWanderSpeed = 0.9

-- ---------------------------------------------------------------------------------------------
-- MUSHROOMS PULSE as the swarm passes over them.
-- ---------------------------------------------------------------------------------------------

-- PulseTagPrefix is per boss (Biomes): the CollectionService tag prefix of the nodes that light up.
MushroomCutsceneConfig.PulseColour = Color3.fromRGB(200, 120, 255)
MushroomCutsceneConfig.PulseBrightness = 3
MushroomCutsceneConfig.PulseRange = 22
MushroomCutsceneConfig.PulseSeconds = 1.4
-- The wave runs outward from the stump between these two times.
MushroomCutsceneConfig.PulseWaveFrom = 2.4
MushroomCutsceneConfig.PulseWaveTo = 7.8

-- ---------------------------------------------------------------------------------------------
-- AUTUMN
-- ---------------------------------------------------------------------------------------------

-- The leaves and glow volume Marc authored for the void, reused as the autumn air over the vision.
MushroomCutsceneConfig.LeavesAssetPath = "Cutscene.CutsceneVFX"
MushroomCutsceneConfig.LeavesRateScale = 0.8
-- The warm grade the screen drifts into as autumn rises, and back out of at the cut.
MushroomCutsceneConfig.GradeTint = Color3.fromRGB(255, 226, 196)
MushroomCutsceneConfig.GradeSaturation = 0.12
MushroomCutsceneConfig.GradeSeconds = 3
-- ---------------------------------------------------------------------------------------------
-- POP AND PUFF EFFECTS. Each spec clones one FX asset's emitters, scales them (size and speed) and
-- tints them; Count is per emitter. Skip drops emitters by name; SkipRings drops the asset's own
-- randomly-tilted rings (the scene draws its own flat shockwaves instead).
-- ---------------------------------------------------------------------------------------------

MushroomCutsceneConfig.PopColour = Color3.fromRGB(200, 120, 255)
MushroomCutsceneConfig.ChargeColour = Color3.fromRGB(170, 90, 255)
MushroomCutsceneConfig.ChargeFillTransparency = 0.5
MushroomCutsceneConfig.PopFlashStuds = 45
MushroomCutsceneConfig.PopFlashSeconds = 0.4
MushroomCutsceneConfig.ShockwaveStuds = 170
MushroomCutsceneConfig.ShockwaveSeconds = 1.1
MushroomCutsceneConfig.ShockwaveTexture = "rbxassetid://9797234118" -- GalaxyExplosion's ring
MushroomCutsceneConfig.PopShakeStuds = 1.4
MushroomCutsceneConfig.PopShakeSeconds = 0.9
MushroomCutsceneConfig.PopFovKick = 10

MushroomCutsceneConfig.PopVfx = {
	{ Path = "GalaxyFX.GalaxyExplosion", Scale = 6, Count = 25, SkipRings = true },
	{ Path = "FX_Assets.SmallExplosion", Scale = 5, Count = 14, Skip = { Explosion = true, Flames = true, Cloud = true } },
	{ Path = "Cutscene.FairyTouch", Scale = 7, Count = 3 },
}
-- Where each spore touches down.
MushroomCutsceneConfig.LandVfx = {
	{ Path = "Cutscene.FairyTouch", Scale = 2.5, Count = 1, Skip = { Sparkles = true } },
	{ Path = "FX_Assets.Sparkles", Scale = 1.5, Count = 6 },
}
-- The seed appearing in the player's hands.
MushroomCutsceneConfig.SeedVfx = {
	{ Path = "Cutscene.FairyTouch", Scale = 1, Count = 2 },
	{ Path = "FX_Assets.Sparkles", Scale = 0.6, Count = 10 },
}
-- Clones are built a few per frame while the burst plays, so building 31 tiles never hitches.
MushroomCutsceneConfig.BuildFrameBudget = 0.004

-- ---------------------------------------------------------------------------------------------
-- CAMERA. The shot keys themselves (positions, timings, FOVs) live in MushroomCutscene beside the
-- geometry they are built from; the camera follows a spline through them. Only the handheld drift
-- is tuned here.
-- ---------------------------------------------------------------------------------------------

MushroomCutsceneConfig.CameraDriftStuds = 1.6
MushroomCutsceneConfig.CameraDriftSpeed = 0.18

-- ---------------------------------------------------------------------------------------------
-- LOOK AND SOUND
-- ---------------------------------------------------------------------------------------------

MushroomCutsceneConfig.LetterboxFraction = 0.11
MushroomCutsceneConfig.LetterboxSeconds = 0.6

MushroomCutsceneConfig.AmbienceBedName = "CutsceneAmbience"
MushroomCutsceneConfig.AmbienceBedVolume = 0.5
MushroomCutsceneConfig.AmbienceFadeSeconds = 2
MushroomCutsceneConfig.ChargeSoundName = "CraftPower"
MushroomCutsceneConfig.BurstSoundName = "MagicExplosive"
MushroomCutsceneConfig.BurstLayerSoundName = "MagicReveal"
MushroomCutsceneConfig.TravelSoundName = "Wind"
MushroomCutsceneConfig.LandSoundName = "Pop"
MushroomCutsceneConfig.RiseSoundName = "MagicHit"
MushroomCutsceneConfig.CardSoundName = "PlotUnlock"
MushroomCutsceneConfig.SeedSoundName = "MagicSeed"

-- The seed in the hands: the item's own icon, so a re-drawn icon carries here with no change. SeedItem
-- comes from BiomeConfig.MegaTreeSeeds for the boss (overridable per boss in Biomes).
MushroomCutsceneConfig.SeedSizeStuds = 2.6
MushroomCutsceneConfig.SeedHandOutStuds = 2.4
MushroomCutsceneConfig.SeedHandUpStuds = 0.6

return MushroomCutsceneConfig
