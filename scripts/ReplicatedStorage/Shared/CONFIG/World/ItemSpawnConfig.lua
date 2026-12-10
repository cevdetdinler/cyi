-- ItemSpawnConfig.luau
-- Rare interactive props that appear on a player's own plots and are triggered by chopping them.
--
-- Spawning and triggering are both SERVER-owned. The client only renders the spawn burst and the
-- explosion, and asks to pop something it is standing next to; it never decides what appears, where,
-- or what the reward is.
--
-- WORLD CONTRACT
--   Assets live in ReplicatedStorage.Assets.GAME.<AssetFolder>.<ItemName>. A spawned item is placed
--   under the owner's plot, tagged <TagPrefix><ItemName>, and carries:
--     Attribute "SpawnOwner" (string)  -- the player it belongs to; nobody else can pop it
--     Attribute "Exploded"   (bool)    -- set just before removal, so clients play the payoff
--
-- Used by:
--   Server.GAME.ItemSpawns.ItemSpawnService
--   Client.GAME.ItemSpawns.ItemSpawnController

local ItemSpawnConfig = {}

ItemSpawnConfig.Enabled = true
ItemSpawnConfig.AssetFolder = "ItemSpawns"
ItemSpawnConfig.TagPrefix = "ItemSpawn_"

-- Every this many seconds each player gets ONE roll at SpawnChance.
--
-- RAISED IN v3.9.84 [Marc: "can you make luckyblocks much more common" / "not crazy common tho"].
-- Two numbers move together, because one alone gets it wrong in opposite ways: raising only the
-- CHANCE brings bombs and totems up just as fast, and raising only the lucky block's WEIGHT makes it
-- more common by making the other two rarer, which is a different game rather than a livelier one.
--
--   spawn of any kind   45s / 0.25          = one per 3.0 min   (was 6.3)
--   ...of which Lucky    180 / 380 = 47.4%  = one per 6.3 min   (was 18.8)
--   ...Bomb and Totem    100 / 380 = 26.3%  = one per 11.4 min  (was 18.8)
--
-- So lucky blocks are ~3x more common and the other two roughly 1.6x. Still a surprise rather than
-- scenery, which is what "not crazy common" asks for.
--
-- MaxActivePerPlayer is left at 3 and does not bind: a spawn every 3 minutes against a 180s despawn
-- settles at about ONE item out at a time, so the cap is still only there for the pathological case.
ItemSpawnConfig.RollIntervalSeconds = 45
-- The first roll can use its own timing. Both are back to the normal cycle now; they were 10s and
-- guaranteed during testing.
ItemSpawnConfig.FirstRollSeconds = 45
ItemSpawnConfig.FirstRollGuaranteed = false
-- Multiplied by the LuckyBlockChance upgrade, which runs 1.0 -> 1.5, so a fully upgraded player rolls
-- 0.375 - comfortably inside 1 and still not a certainty.
ItemSpawnConfig.SpawnChance = 0.25
ItemSpawnConfig.MaxActivePerPlayer = 3 -- several can be out at once, not one at a time
-- Minimum gap between two spawned items. Only matters now that several can be out at once.
ItemSpawnConfig.MinDistanceFromItems = 18
ItemSpawnConfig.DespawnSeconds = 180 -- an untouched spawn eventually clears itself

-- Placement
ItemSpawnConfig.PlacementAttempts = 40 -- random points tried before giving up this roll
-- Floor between accepted hits on one item, so a client cannot send a swing every frame and
-- open a block instantly regardless of how many hits it should take.
ItemSpawnConfig.MinHitInterval = 0.25
-- How long a detonated item is left in place after its emitters stop. The longest particle
-- lives 2s, so this has to exceed that or the tail is cut off when the model is removed and
-- the burst ends abruptly instead of fading.
ItemSpawnConfig.ParticleTailSeconds = 3
ItemSpawnConfig.MinDistanceFromNodes = 8 -- studs; keeps a spawn from burying itself in a tree
-- ...but it must still be NEAR one. Bombs are about clearing trees, so a bomb in an empty corner is
-- useless. A point has to sit within this of some node to be accepted.
ItemSpawnConfig.MaxDistanceFromNodes = 20
-- Plots carrying a building (sawmill, merchant, worker hut) are skipped entirely. Placement only
-- avoids resource nodes, so a bomb could land inside a structure - and those tiles have few trees to
-- blow up anyway. Read from PlotExpansionConfig.NotablePlots, so a new special plot is excluded
-- automatically.
ItemSpawnConfig.SkipNotablePlots = true

-- Plots nothing may spawn on, by coord.
--
-- Separate from SkipNotablePlots, which skips tiles that hold a BUILDING and does so from the plot
-- banner list. These are tiles excluded for their own reasons - shape, decoration, whatever makes an
-- item land badly there - and putting them in the banner list to get this behaviour would also give
-- them an unlock banner they should not have.
ItemSpawnConfig.ExcludedPlots = {
	["-3,5"] = true,
	["0,5"] = true,
	["-1,2"] = true,
	["3,2"] = true,
	["4,8"] = true,
	["4,9"] = true,
	["4,11"] = true,
	["4,12"] = true,
	["-4,8"] = true,
	["-4,9"] = true,
	["-4,11"] = true,
	["-4,12"] = true,
}
ItemSpawnConfig.GroundOffset = 0 -- studs above the surface the item is seated

-- FINDING THE SURFACE TO SEAT AGAINST (v3.9.71)
--
-- Items used to be seated on the TILE'S COLLISION BOX - PrimaryPart.Position.Y + Size.Y / 2 - which is
-- not the ground. Every tile carries a terrain mesh on top of that box, so an item placed on the box
-- sits inside the mesh by however thick the mesh happens to be there. Measured on five Lucky Blocks:
-- four sank, by EXACTLY the mesh's height above the box (1.00, 1.00, 3.48, 4.03 studs). That is the
-- lucky blocks phasing through the ground that Marc reported.
--
-- ItemSpawnService now probes down for the real surface instead, include-filtered to the tile so the
-- ray can only hit that tile's own geometry rather than a worker or another item.
--
-- THE PROBE STARTS LOW ON PURPOSE. A tile's resource nodes are parented inside it, so they are
-- includable too - drop the probe from far overhead and it will happily seat a bomb on a tree canopy.
-- Twelve studs clears the tallest terrain rise measured (4.03) with room to spare and stays well under
-- any canopy; the service also rejects any hit whose surface is not facing up.
ItemSpawnConfig.SurfaceProbeUpStuds = 12
-- How far below the box top the probe still looks, for a tile whose mesh dips under it.
ItemSpawnConfig.SurfaceProbeDownStuds = 16

-- HOW FAR THE PROPS ARE HEARD AND FELT. Both are new in 3.6.8 and both fix the same class of bug: a
-- spawn is a WORLD event that every client watches, so anything it plays without a bound reaches
-- everyone in the server regardless of which island they are standing on.
--
-- The sounds had no rolloff and were anchored to the MODEL, which plays with no falloff at all, so a
-- lucky block being hit on one island was heard at full volume on every other. Applied to the clone at
-- play time, so the source assets are left as authored.
ItemSpawnConfig.SoundMinDistance = 10
ItemSpawnConfig.SoundMaxDistance = 80
-- The camera kick had no gate whatsoever. It is now YOUR OWN SPAWNS ONLY (SpawnOwner), and only while
-- you are within this many studs of one - which is the case that ownership alone misses, since an
-- untouched spawn detonates on its own despawn timer wherever you happen to be standing.
ItemSpawnConfig.ShakeRangeStuds = 80

-- Spawn burst. No dedicated star asset exists yet, so this points at an existing one - swap the name
-- when a proper star effect is imported.
ItemSpawnConfig.SpawnVfxFolderName = "FX_Assets"
ItemSpawnConfig.SpawnVfxName = "LootSpawn" -- replaces the Expand placeholder
ItemSpawnConfig.SpawnVfxSeconds = 0.35

-- Ambient sparkle that sits on the item the whole time it is waiting to be found, so a rare spawn
-- reads as special from across the island. Same caveat as above: MagicOrb is the closest thing in the
-- place to floating stars, so swap the name once a dedicated star effect exists.
ItemSpawnConfig.AmbientVfxFolderName = "FX_Assets"
ItemSpawnConfig.AmbientVfxName = "MagicOrb"
ItemSpawnConfig.AmbientVfxHeight = 0 -- studs above the model centre the sparkle sits

-- Weighted table of what can appear. Weights are relative, so a second item can be added without
-- rebalancing the first.
ItemSpawnConfig.Items = {
	Bomb = {
		Weight = 100,

		-- Presentation while it sits there
		Scale = 0.75, -- multiplies the authored model size
		Tool = "Axe", -- equipped on approach, so walking up to it arms you like a tree does
		HoverBaseStuds = 2.2, -- constant lift off the ground, so the bob never dips into it
		HoverStuds = 0.6, -- how far it bobs above and below that lifted height
		HoverSpeed = 2, -- bobs per second
		SpinDegreesPerSecond = 45,

		-- Trigger
		PopRange = 15, -- studs; under ToolEquipRange (13) so the axe is in hand before you can pop it

		-- Payoff
		BlastRadius = 30,

		-- A flat disc on the ground showing exactly what the blast will reach. Grows outward to the
		-- radius rather than appearing at full size, so the player can see the area fill in.
		RangeIndicatorEnabled = true,
		RangeIndicatorHeight = 0.5,
		RangeIndicatorColour = Color3.fromRGB(255, 60, 60),
		RangeIndicatorTransparency = 0.55,
		RangeIndicatorGrowSeconds = 0.45, -- studs; every interactive node inside is felled
		MaterialMultiplier = 2, -- felled trees pay this many times their normal full-tree yield

		-- Presentation on detonation
		ExplosionSeconds = 0.4, -- how long the bomb's own emitters stay enabled
		SoundName = "Explosion_Prize",
		-- The emitters live on this child of the model; everything else is hidden on detonation.
		ExplosionPartName = "Bomb Explosion",
		-- Camera kick. Honours the player's RIVET "CameraShake" setting, so anyone who has turned it off
		-- is left alone. Set ShakeStuds to 0 to disable outright.
		ShakeStuds = 0.7,
		ShakeSeconds = 0.35,
	},
	LuckyBlock = {
		-- 180 against 100 and 100: the block is what Marc asked to see more of, so it takes a bigger
		-- share of each spawn as well as there being more spawns. See RollIntervalSeconds for the
		-- arithmetic the two numbers produce together.
		Weight = 180,
		Tool = "Axe",
		-- 1 -> 1.4 (v3.9.572 LIVE HOTFIX) [Marc: "the lucky block is kinda too small, it'd be easier to find if it
		-- had a beam or light going up from it"]: a 5.8 stud block instead of 4.1. The beam is authored on the
		-- template (Meshes/LUCKYBLOCK2: BeaconBase/BeaconTop attachments, BeaconCore + BeaconGlow beams, a
		-- BeaconLight), so it spins, bobs and swells with the block; its top attachment is 50 studs up at scale
		-- 1, so 70 studs over a spawned block.
		Scale = 1.4,

		-- Hit rather than walked into, unlike the bomb. A random count in this range, rolled per
		-- spawn on the SERVER so a client cannot shorten it.
		Interaction = "Hit",
		MinHits = 5,
		MaxHits = 10,

		-- It swells as it takes damage, so progress is readable without a health bar.
		GrowPerHit = 0.22,
		HitTweenSeconds = 0.12,
		HitSoundName = "MagicHit",
		-- Varied per hit so repeated strikes do not sound like one clip on a loop. Matches the
		-- 0.08 the node system uses for chopping.
		HitSoundPitchVariance = 0.08,
		-- Same chips-and-dust burst a struck rock throws, so hitting a block reads as impact rather
		-- than the model quietly resizing. Resolved from the node catalog's VFX folders.
		HitVfxName = "StoneMineVFX",
		HitVfxSeconds = 0.15,
		-- A far smaller nudge than the detonation shake, so a hit registers in the hand without
		-- competing with the burst at the end.
		HitShakeStuds = 0.32,
		HitShakeSeconds = 0.16,
		-- The block itself jolts on a hit, on top of the camera nudge. Small, since it is already
		-- swelling on every strike and two large motions at once reads as noise.
		HitWobbleStuds = 0.85,
		HitWobbleDegrees = 16,
		HitWobbleSeconds = 0.18,

		-- Same hover and range treatment as the bomb, but sitting HIGHER than it. The block is a 4.13
		-- stud cube where the bomb is small, and it bobs 0.6 and jolts up to 0.85 on every hit - at the
		-- bomb's 2.2 the bottom of that oscillation was measurably 0.25 studs through the floor.
		-- The GROWTH is a separate problem, handled in ItemSpawnController.StepIdle: ScaleTo scales about
		-- the centre pivot, so without a matching lift the block sinks further with every hit.
		HoverBaseStuds = 2.8,
		HoverStuds = 0.6,
		HoverSpeed = 2,
		SpinDegreesPerSecond = 45,
		PopRange = 15,

		ExplosionPartName = "Bomb Explosion",
		ExplosionSeconds = 0.4,
		SoundName = "Explosion_Prize",
		ShakeStuds = 0.7,
		ShakeSeconds = 0.35,

		-- What breaking it can give. Weighted, so more powers slot in without touching code.
		Rewards = {
			{ Power = "Sawblades", Weight = 100 },
			{ Power = "Earthquake", Weight = 100 },
			{ Power = "Rockets", Weight = 100 },
		},
	},
	Totem = {
		Weight = 100,
		Tool = "Axe",
		Scale = 0.85,

		Interaction = "Hit",
		-- Hits are spread across the stages, so the count is a multiple of how many there are.
		MinHits = 4,
		MaxHits = 6,

		-- Sheds a stage as it takes damage rather than swelling. Listed TOP DOWN: the top falls off
		-- first, the way a tree comes apart.
		-- Only the pieces that FALL OFF. "Fourth" is the base and stays standing until the totem breaks -
		-- listing it here shed it early and left the player swinging at nothing.
		Stages = { "First", "Second", "Third" },
		StageDropSeconds = 0.5,

		-- Wood, so it sounds and splinters like a tree.
		HitSoundName = "TotemImpact",
		-- Varied per hit, so four or five strikes in a row do not sound like one clip repeating.
		HitSoundPitchVariance = 0.08,
		HitVfxName = "Tree Cutting VFX",
		HitShakeStuds = 0.18,
		-- Leans away from the chopper and springs back, the way a struck tree does. Without this the
		-- totem absorbed hits without reacting at all.
		HitLeanDegrees = 18,
		HitLeanSeconds = 0.06,
		HitSpringSeconds = 0.38,
		HitShakeSeconds = 0.14,

		-- Sits on the ground rather than hovering; it is a carved post, not a floating prize.
		HoverBaseStuds = 0,
		HoverStuds = 0,
		SpinDegreesPerSecond = 0,
		PopRange = 14,

		ExplosionPartName = "Bomb Explosion",
		ExplosionSeconds = 0.4,
		SoundName = "Explosion_Prize",
		ShakeStuds = 0.7,
		ShakeSeconds = 0.35,

		Rewards = {
			{ Power = "Frenzy", Weight = 100 },
		},
	},
}

return ItemSpawnConfig
