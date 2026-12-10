-- PowerConfig.luau
-- Timed powers won from lucky blocks.
--
-- Used by:
--   Server.GAME.Powers.PowerService      grants, times out, and does the felling
--   Client.GAME.Powers.PowerController   spins the blades
--
-- The SERVER owns felling and timing; the client only draws. Blade positions are not synced between
-- them - the server fells in a RING around the player rather than per blade, so the two cannot
-- disagree about whether a tree was in reach.

local PowerConfig = {}

PowerConfig.Powers = {
	Sawblades = {
		DisplayName = "Sawblades",
		Icon = "rbxassetid://92270111998264",
		DurationSeconds = 20,

		-- Visuals
		AssetFolder = "ItemSpawns",
		AssetName = "Sawblades",
		BladeCount = 3,
		OrbitStuds = 11, -- how far out they circle
		OrbitHeightStuds = 2.5, -- above the player's root
		OrbitDegreesPerSecond = 420, -- how fast they travel around the player
		SpinDegreesPerSecond = 3600, -- each blade turning on its own axis
		BladeScale = 0.6, -- bigger than the first pass

		-- Felling. Reach is measured from the player, not per blade, so a tree the blades visibly
		-- sweep through is always in range.
		ReachStuds = 18, -- felling only, NOT a visual. Covers the blade's outer edge plus margin, so a
		-- tree the tip merely grazes still falls - clipping it to the orbit left a gap at the tip.
		HitIntervalSeconds = 0.12, -- how often the blades bite
		HitsPerTick = 2, -- chop actions per node per tick, so a tree falls in a couple of passes

		-- The looping saw lives ON the model, so it is played from the clone rather than looked up.
		EquipSoundName = "Upgrade_X", -- one-shot when the power lands
	},
	Earthquake = {
		DisplayName = "Earthquake",
		Icon = "rbxassetid://121944980761677",
		DurationSeconds = 20,

		-- Planes are dropped REPEATEDLY wherever the player is, rather than placed once at the start,
		-- so the quake travels with them instead of being left behind the moment they walk away.
		AssetFolder = "FX_Assets",
		AssetName = "Earthquake",
		EffectCount = 2, -- planes per burst
		EffectSpreadStuds = 7, -- scatter around the player for each burst
		EffectScale = 0.8,
		-- THE QUAKE'S COST IS OVERDRAW, NOT LOGIC (v3.9.90). Measured on a PC playtest: 41.1 fps
		-- baseline against 29.5 fps with a quake running - 28% lost, +9.57 ms a frame - which is the
		-- reported "caused my fps to drop even though I am on PC".
		--
		-- AND IT IS ALMOST ENTIRELY RENDERING. The per-frame Lua work - a raycast and a reposition for
		-- every live plane - was timed separately at 0.221 ms, TWO PERCENT of the cost. The other
		-- 9.35 ms is the GPU drawing overlapping transparent ground planes on top of each other.
		--
		-- So the lever is HOW MANY PLANES ARE ALIVE AT ONCE, and nothing else was worth touching:
		--   alive = (EffectCount / EffectIntervalSeconds) x (EffectLifeSeconds + particle tail 1.8s)
		--   before: (2 / 0.55) x (1.6 + 1.8) = 12.4, measured peak 14
		--   after:  (2 / 0.70) x (1.2 + 1.8) =  8.6, and MaxLivePlanes caps it at 8
		EffectIntervalSeconds = 0.7, -- how often a fresh burst drops
		EffectLifeSeconds = 1.2,
		-- A HARD CEILING, not just a slower cadence. The two numbers above only set the AVERAGE; this
		-- bounds the worst case, and keeps it bounded if either is ever retuned upward again. The
		-- oldest plane is retired to make room, so the effect stays centred on the player rather than
		-- thinning out behind them.
		MaxLivePlanes = 8, -- how long one plane lasts before cleanup

		-- Felling is measured from the player, so it follows them the same way the visuals do.
		ReachStuds = 20,
		HitIntervalSeconds = 0.2,
		HitsPerTick = 2,

		ShakeStuds = 0.22,
		ShakeSeconds = 0.25,

		-- The asset carries a 2.09s clip. Replayed on this cadence so the rumble covers the whole run
		-- without copies stacking.
		SoundIntervalSeconds = 2,
	},
	Rockets = {
		DisplayName = "Rockets",
		DurationSeconds = 20,
		Icon = "rbxassetid://101819589458215",

		-- Visuals
		AssetFolder = "ItemSpawns",
		AssetName = "Rocket",
		ExplosionFolder = "FX_Assets",
		ExplosionName = "SmallExplosion",
		RocketScale = 1,

		-- One rocket per shot, fired fast. Each picks its own target, so a dense patch gets peppered.
		FireIntervalSeconds = 0.5, -- one rocket every half second
		FlightSeconds = 0.9, -- slower, so you can watch one travel rather than it snapping across
		-- How high the arc rises above the straight line between player and target, as a share of the
		-- distance - so a long shot arcs higher than a short one rather than a fixed hump.
		ArcHeightRatio = 0.35,
		LaunchHeightStuds = 3,

		ExplosionSeconds = 0.3,

		-- Felling. The server clears on its own timer; the rockets are what you see doing it.
		ReachStuds = 50, -- rockets range far, so both targeting and felling use this
		HitIntervalSeconds = 0.5, -- one chop per rocket, matched to the fire rate
		HitsPerTick = 1,
		-- ONE node per tick, not everything in range.
		--
		-- The shared clear fells every node within reach on each tick, which is right for blades and
		-- a quake - they physically sweep an area. A rocket hits ONE tree, so clearing fifty studs at
		-- once made the visual a lie and the power absurd.
		SingleTarget = true,
		-- A ROCKET FELLS WHAT IT HITS (v3.9.406). One chop per rocket on a random tree left most hits
		-- looking like nothing happened; now the tree it lands on drops, paying as if chopped down by hand.
		-- HitsPerTick is ignored while this is on. Set false to go back to one chop per rocket.
		FellOnHit = true,
	},
	-- STRENGTH POTIONS. Three tiers of the same effect, differing only in how long they last.
	--
	-- OneHitChop is an existing flag, not a new mechanic: PowerService turns it into the FrenzyUntil
	-- attribute and ResourceNodeService jumps a node straight to its last state when it is set. That
	-- path is shared by every node, so these fell trees AND rocks with no extra work.
	--
	-- No walk speed bonus and no character VFX, deliberately: Frenzy is the flashy one you earn, and
	-- these are the bought version of the same power. Giving them the aura too would make Frenzy feel
	-- like the lesser thing.
	--
	-- FAMILY (v3.8.66): the three tiers are the SAME effect at three lengths, so they share a pool and
	-- their durations add. All one tier, because there is nothing to be stronger about - one-hit chop is
	-- one-hit chop.
	StrengthPotion1 = {
		DisplayName = "Strength Potion I",
		DurationSeconds = 60,
		OneHitChop = true,
		Icon = "rbxassetid://85901137624625",
		Family = "Strength",
		FamilyTier = 1,
	},

	-- RESOURCE BOOST: +1 on top of whatever the hit already paid.
	--
	-- BonusResourceEvery is how often it applies: 2 means every OTHER hit, 1 means every hit. Counted
	-- per hit rather than rolled, so "every other" is exactly that and not a coin flip that can miss
	-- five in a row - a boost the player paid for should be predictable.
	--
	-- A FLAT +1, deliberately, not a multiplier. Bamboo pays 2-3 a hit and a gilded tree already doubles
	-- everything, so a multiplier here would compound with the gold farmer and the lucky roll into
	-- something far larger than "a tiny bit".
	--
	-- FAMILY (v3.8.66): I and II are the same strength and differ only in length, so they are one tier
	-- and pool. III is genuinely stronger and gets its own tier - see it below.
	ResourcePotion1 = {
		DisplayName = "Resource Boost Potion I",
		DurationSeconds = 60,
		BonusResource = 1,
		BonusResourceEvery = 2,
		Icon = "rbxassetid://134253257216891",
		Family = "Resource",
		FamilyTier = 1,
	},

	ResourcePotion2 = {
		DisplayName = "Resource Boost Potion II",
		DurationSeconds = 180,
		BonusResource = 1,
		BonusResourceEvery = 2,
		Icon = "rbxassetid://87062056596004",
		-- Same strength as I, so the same tier: three minutes of the identical boost.
		Family = "Resource",
		FamilyTier = 2,
	},

	ResourcePotion3 = {
		DisplayName = "Resource Boost Potion III",
		DurationSeconds = 300,
		BonusResource = 1,
		-- Every hit, which is what separates III from the other two rather than only its duration.
		BonusResourceEvery = 1,
		Icon = "rbxassetid://113112866771897",
		-- A HIGHER TIER, so it interrupts a I or II rather than being watered down by one. Their time is
		-- banked and picks up the moment this runs out.
		Family = "Resource",
		FamilyTier = 3,
	},

	StrengthPotion2 = {
		DisplayName = "Strength Potion II",
		DurationSeconds = 180,
		OneHitChop = true,
		Icon = "rbxassetid://92134163348374",
		Family = "Strength",
		FamilyTier = 2,
	},

	StrengthPotion3 = {
		DisplayName = "Strength Potion III",
		DurationSeconds = 300,
		OneHitChop = true,
		Icon = "rbxassetid://139615405831079",
		Family = "Strength",
		FamilyTier = 3,
	},

	-- THE MAGIC MEGA TREE'S DROP, and a Lucky Pack pull.
	--
	-- No Family, deliberately. Families exist so tiers of the same potion POOL their time instead of
	-- overwriting each other, and there is only one of these - a family of one would just be bookkeeping.
	--
	-- Five minutes matches Strength III and Resource III, the other top-tier potions, so the longest
	-- boost in the game does not suddenly have a fourth different duration.
	MagicProcessingPotion = {
		DisplayName = "Magic Processing Potion",
		DurationSeconds = 300,
		ProcessingSpeedMultiplier = 2,
		Icon = "rbxassetid://87608757300280",
	},

	Frenzy = {
		DisplayName = "Frenzy",
		DurationSeconds = 60,
		Icon = "rbxassetid://87016564344602",

		-- Fells any node in ONE hit, whatever its normal state count. Applied server-side in the chop
		-- path, so it obeys tool gates exactly as a normal swing does - a level 1 axe still cannot
		-- touch bamboo, frenzy or not.
		OneHitChop = true,

		-- A slight lift, not a sprint. Restored to whatever the player had rather than a fixed number,
		-- since another effect could be changing it too.
		WalkSpeedBonus = 10,

		-- Worn by the PLAYER rather than placed in the world. The asset's own attachments sit 3 studs
		-- below its origin, which is exactly the distance from HumanoidRootPart to the feet - so
		-- parenting it at the root puts the base on the ground with the player inside it.
		CharacterVfxFolder = "FX_Assets",
		CharacterVfxName = "Celestial",
	},

	-- Bought from the merchant and clicked in the inventory: felled trees and rocks spring back after
	-- a beat, so the only limit on materials becomes how fast you can swing.
	--
	-- No AssetName and no CharacterVfxName, so it draws nothing in the world - just the HUD timer.
	-- PowerController skips its blade fallback for exactly this shape.
	Fertilizer = {
		DisplayName = "Fertilizer",
		DurationSeconds = 30,
		Icon = "rbxassetid://103808478409248",

		-- Read by ResourceNodeService when a node starts regrowing.
		--
		-- NOT actually instant, despite the name. StartRegrow runs on EVERY chop rather than only on
		-- the felling one, so a zero delay undoes each hit in the frame it lands and the tree can
		-- never be broken at all. It has to stay down long enough to read as broken.
		InstantRegrow = true,
		-- How long a felled node stays down before it springs back.
		-- 5, up from 1.5. At 1.5 a node was back before the player could turn round, which made the
		-- island effectively infinite for thirty seconds - and because a boost REPLACES the delay rather
		-- than scaling it, it stepped straight over the plot tiers in ResourceNodeCatalog too: a 28
		-- second late-game regrow became 1.5, undoing that pacing entirely.
		--
		-- 5 is still a 3x to 5.6x speedup depending on island size, so it stays clearly worth using - you
		-- just cannot quite outrun it any more. Regrowth Speed still divides it, so a maxed player gets
		-- 3.3 seconds.
		RegrowDelaySeconds = 5,
		-- Zero means the node returns in one motion rather than stepping back a state at a time.
		RegrowStepSeconds = 0,
	},
	-- Bought from the merchant and clicked in the inventory: garden crops grow half again as fast
	-- while it lasts.
	--
	-- Draws nothing in the world - just the HUD timer - so it has no AssetName, same as Fertilizer.
	WateringCan = {
		DisplayName = "Watering Can",
		DurationSeconds = 30,
		Icon = "rbxassetid://134440908555783",

		-- Read by PowerService, which hands the window to GardenService. Growth is wall-clock and
		-- offline, so the garden records its OWN window on the profile rather than asking this power
		-- whether it is running - the power's timer is session state and dies on rejoin.
		GardenGrowthMultiplier = 1.5,
	},
	-- Bought from the merchant and clicked in the inventory: the whole crew works 25 percent faster
	-- while it lasts.
	--
	-- Applied to BOTH halves of a worker's cycle - the swing interval and the walk speed - because a
	-- worker spends much of its time travelling and boosting only the swing would fall well short of
	-- 25 percent overall.
	--
	-- 1.25 for 90s, up from 1.1 for 30s. At ten percent for half a minute it was almost impossible to
	-- SEE it working, which is a bad property for something you paid for and clicked - the point of a
	-- consumable boost is that the moment you spend it feels different.
	--
	-- Draws nothing in the world, so no AssetName. See Fertilizer.
	Megaphone = {
		DisplayName = "Megaphone",
		DurationSeconds = 90,
		Icon = "rbxassetid://119590539897276",

		-- Stamped on the Player as an attribute and read by WorkerService each step. Worker output is
		-- online-only, so this needs no persisted window the way the garden does.
		WorkerSpeedMultiplier = 1.25,
	},
	-- Bought from the merchant and clicked in the inventory: everything the merchant sells is 10 percent
	-- cheaper while it lasts - EXCEPT another Discount Tag. See MerchantConfig.NoDiscountItems.
	--
	-- Stock 1 rather than 2 (MerchantConfig). It only ever pays back a fraction of a purchase you were
	-- making anyway, and holding a couple to pop before every big buy is bookkeeping rather than a
	-- decision - one at a time makes it a thing you spend on one purchase.
	--
	-- Draws nothing in the world, so no AssetName. See Fertilizer.
	DiscountTag = {
		DisplayName = "Discount Tag",
		DurationSeconds = 30,
		Icon = "rbxassetid://129647863878218",

		-- Stamped on the Player as an attribute. Player attributes replicate, so the client reads the
		-- SAME value to draw its price labels as the server does to charge - see
		-- MerchantConfig.GetDiscountedPrice.
		MerchantDiscount = 0.1,
	},
	-- The Grasslands Mega Tree's own seed. Dropped by the boss and spent from the inventory, so the
	-- player chooses the moment rather than being handed a boost they were not ready for.
	--
	-- Every flag below already existed for another power - this is three of them at once, which is what
	-- makes it read as a boss reward rather than a bigger Fertilizer.
	GrasslandsMegaSeed = {
		DisplayName = "Grasslands Seed",
		DurationSeconds = 60,
		-- The HUD timer icon. Deliberately NOT the same as the inventory item's icon: one is the seed
		-- sitting in your bag, the other is the boost running on the boost bar.
		Icon = "rbxassetid://138588944637334",

		-- One-hit chop, the same flag Frenzy uses.
		OneHitChop = true,

		-- Instant regrow, the same flag Fertilizer uses. Still a real 1.5s delay, because StartRegrow
		-- runs on EVERY chop and a zero wait undoes each hit in the frame it lands - see v3.6.35.
		InstantRegrow = true,
		RegrowDelaySeconds = 1.5,
		RegrowStepSeconds = 0,

		-- Slower than doubled. 2x put a levelled player at 50 studs, which was uncontrollable.
		-- Multiplied by whatever the Walk Speed upgrade gives, so it stacks rather than overwriting it -
		-- UpgradesService owns the final number.
		PlayerWalkSpeedMultiplier = 1.4,

		-- The aura, welded to the character for the duration. Worn rather than spawned in the world,
		-- which is what WearVfx already does for the other powers - it parents to the character so a
		-- death cleans it up with no extra bookkeeping.
		--
		-- Still no AssetName: that is the orbiting-object path (Sawblades) and would spawn blades
		-- alongside the aura.
		CharacterVfxName = "Nature",
		CharacterVfxFolder = "FX_Assets",
	},

	-- FISH FINDER (v3.9.249), a Mystery Shop item. 60 seconds of doubled fishing luck: every fish above
	-- Common and the golden/diamond chance are twice as likely. Stacks with Lucky Lure (multiplied).
	-- Draws nothing in the world, so no AssetName - only the HUD timer.
	FishFinder = {
		DisplayName = "Fish Finder",
		DurationSeconds = 60,
		Icon = "rbxassetid://137835821510341",
		FishingLuckMultiplier = 1.5,
	},

	-- The Mega Mushroom's seed (v3.9.241), the Forest boss reward. Same idea as the Grasslands Seed - a
	-- burst of power the player chooses when to spend - built from the Forest's things: the machines,
	-- the drops, and the enchantments.
	--
	-- Longer than the Grasslands Seed's 60s: it is the second boss's reward and should feel bigger.
	MegaMushroomSeed = {
		DisplayName = "Mega Mushroom Seed",
		DurationSeconds = 90,
		Icon = "rbxassetid://116846675047335",

		-- Processors 3x as fast - stronger than the Magic Processing Potion's 2x, which it outranks
		-- while both run (the strongest wins, see PowerService.RefreshShared).
		ProcessingSpeedMultiplier = 3,

		-- Double drops: +1 material on EVERY hit, the Resource Potion flag at its strongest setting.
		BonusResource = 1,
		BonusResourceEvery = 1,

		-- Every EQUIPPED enchantment 1.5x stronger: chances x1.5 (Midas 20% -> 30%), and the BONUS part
		-- of each multiplier x1.5 (Speedy Boots 2x -> 2.5x). See EnchantmentService.GetEffect.
		EnchantPowerMultiplier = 1.5,

		CharacterVfxName = "MagicalAura",
		CharacterVfxFolder = "FX_Assets",
	},

	-- The Autumn Heights Mega Tree's seed (v3.9.567) [Marc: "boost your pets for a minute by 50%"]. Every
	-- following pet's perk 1.5x for 60s - Gems, fishing luck, extra drops, shop discount and Cash alike.
	-- Folded into the PetPerkMultiplier player attribute (PowerService.RefreshShared), which
	-- EggConfig.GetPerkBonus multiplies its total by - so server and client read the same boosted number.
	-- Stacks with petting (a Happy pet is x1.1 first, then x1.5).
	AutumnHeightsSeed = {
		DisplayName = "Autumn Heights Seed",
		DurationSeconds = 60,
		Icon = "rbxassetid://115331728002237",
		PetPerkMultiplier = 1.5,
		CharacterVfxName = "Solar", -- v3.9.568 (Marc)
		CharacterVfxFolder = "FX_Assets",
	},
}

-- EFFECT FAMILIES: potions that do the same thing share one pool of time and ONE HUD cell.
--
-- A family is keyed by Family on the powers above, and each power names a FamilyTier. The strongest
-- tier with time left is the one running; weaker tiers are frozen while it does and resume afterwards,
-- so a cheap potion drunk during an expensive one is never wasted and never waters it down. Drinking
-- the same tier again simply adds its seconds.
--
-- NOT every power that shares an effect belongs to a family. Frenzy and the Grasslands Seed also grant
-- one-hit chop, but they carry an aura and a speed change with their own lifetime, so they keep their
-- own timer and their own cell - they just no longer fight the potions for the attribute.
--
-- Icon is the FALLBACK for the family's HUD cell. In practice the cell shows the icon of the tier
-- actually running, which the server sends with the timer.
PowerConfig.Families = {
	Strength = {
		DisplayName = "Strength",
		Icon = "rbxassetid://85901137624625",
	},
	Resource = {
		DisplayName = "Resource Boost",
		Icon = "rbxassetid://134253257216891",
	},
}

return PowerConfig
