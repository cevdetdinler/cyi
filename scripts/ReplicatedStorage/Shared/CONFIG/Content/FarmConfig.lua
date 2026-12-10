-- FarmConfig.luau
-- The Animal Farm (v3.9.369): pets sent to the farm dig up a reward every few minutes, banked in Farm
-- Storage until the player presses Collect All in the Farm menu (opened at the barn's BarnVisual pad).
-- Server: Server.GAME.Pets.FarmService. Client: Client.GAME.Pets.FarmMenuController / FarmPetsController.

local FarmConfig = {}

-- SLOTS (v3.9.371: 9, all visible). Unlocked in order: the free ones first, then Cash, then Robux
-- (MarketInfo.Products.FarmSlot - one Robux purchase unlocks the next slot).
FarmConfig.Slots = {
	{ Unlock = "Free" },
	{ Unlock = "Free" },
	{ Unlock = "Free" },
	{ Unlock = "Cash", Cost = 50000 },
	{ Unlock = "Cash", Cost = 150000 },
	{ Unlock = "Cash", Cost = 400000 },
	{ Unlock = "Robux" },
	{ Unlock = "Robux" },
	{ Unlock = "Robux" },
}
FarmConfig.FreeSlots = 3
FarmConfig.MaxSlots = #FarmConfig.Slots
FarmConfig.SlotProduct = "FarmSlot"

-- DIGGING. Every farm pet digs once per DigSeconds. While the player is away it keeps digging, but only
-- for up to OfflineCapSeconds - so a day away pays the same as three hours.
FarmConfig.DigSeconds = 300
FarmConfig.OfflineCapSeconds = 3 * 60 * 60
-- ...and at most this many digs in total, across every farm pet, from one time away (v3.9.439). Three pets
-- over 3 hours would be 108; this keeps an absence's payout in check. The digs are shared out evenly.
FarmConfig.OfflineMaxDigs = 70

-- WHAT A DIG CAN BE. Weights; Gems, Potions and Jackpot are multiplied by the pet's rarity luck.
FarmConfig.Rewards = {
	Cash = 55,
	Materials = 25,
	Gems = 14,
	Potions = 5,
	Jackpot = 1,
}
FarmConfig.LuckyKinds = { Gems = true, Potions = true, Jackpot = true }

-- Rarer pets roll the lucky kinds more often.
FarmConfig.RarityLuck = {
	Common = 1,
	Uncommon = 1.15,
	Rare = 1.3,
	Epic = 1.5,
	Legendary = 1.75,
	Mythic = 2,
}

-- Pets from later eggs dig bigger amounts: by the pet's egg's place in BiomeConfig.Order.
-- [4] = the Robux Puppy Egg's pets (EggConfig.Eggs.Puppy.FarmTier = 4, v3.9.446): a step above Autumn.
-- [5] = the Savannah Egg's pets (EggConfig.Eggs.Savannah.FarmTier = 5, v3.9.557): between Autumn and the Puppy
-- Egg - a free egg never out-digs the paid one. Indexed by tier, not ordered by size.
FarmConfig.EggTierAmount = { 1, 1.5, 2.25, 2.5, 2.4 }

-- AMOUNTS, by how far the PLAYER has got (1 = Grasslands, 2 = Mystical Forest open, 3 = Autumn Heights
-- open), so farm Cash never becomes pocket change. Ranges are { min, max } before the egg-tier multiplier.
-- v3.9.390 [Marc: "late game cash please nerf it"]: the third range HALVED from { 3000, 7000 }. Nine Autumn
-- Legendaries were digging ~580k Cash an hour (~1.7M per 3h offline cap); now ~290k. Only late-game Cash -
-- the egg-tier multiplier is untouched, so Gems and materials are unchanged.
-- v3.9.518: a fourth range for Savannah open, a modest step over Autumn.
FarmConfig.CashByProgress = { { 150, 400 }, { 800, 2000 }, { 1500, 3500 }, { 1800, 4200 } }
FarmConfig.GemsRange = { 2, 6 }
FarmConfig.MaterialRange = { 2, 6 }
-- Raw materials from every biome the player has opened.
FarmConfig.MaterialsByProgress = {
	{ "Logs", "Stone", "Bamboo", "Coal" },
	{ "Mushroom", "Sandstone", "Cactus" },
	{ "BirchLogs", "CopperOre", "Berry", "Acorn" },
	{ "AcaciaLogs", "GoldOre" }, -- Savannah (v3.9.518 / 519)
}
-- ONLY WHAT THE PLAYER HAS UNLOCKED (v3.9.450) [Marc: "check if the digging rewards are actually stuff that
-- player unlocked"]. The lists above go by which BIOMES are open, not by what the player can gather -
-- Bamboo needs Axe 2, Mushroom Axe 3, Sandstone Pickaxe 3, Cactus 4, Birch Axe 5, Copper Pickaxe 4 - so a
-- dig could hand over a material the player had never seen, which then sat in the inventory with its HUD
-- row still hidden (the farm's grant never marks it discovered). Now a material is only dug if it is in
-- the player's MaterialsUnlocked (obtained at least once) or listed here as always allowed. With nothing
-- eligible, the dig pays Cash instead.
FarmConfig.MaterialsAlwaysAllowed = { Logs = true }
-- A potion that should only be dug once a plot is owned: { PotionName = "x,y" }. Empty - potions are plain
-- boosts the game already hands out from day one, and the Fish Finder stays dig-able before the dock
-- [Marc: "fish finder can stay"]. e.g. { FishFinder = "5,5" } would hold it back until the fishing dock.
FarmConfig.PotionRequiresPlot = {}

-- Potions, also by progress (cumulative).
FarmConfig.PotionsByProgress = {
	{ "ResourcePotion1", "StrengthPotion1", "HoneyPotion" }, -- CashPotion removed (v3.9.387): it did nothing
	{ "FishFinder" },
	{ "ResourcePotion2", "StrengthPotion2" },
}

-- JACKPOT: half the time a pile of Gems, half the time an enchantment the player doesn't own yet - never
-- a Legendary. Owning every eligible one turns it into the Gem pile.
FarmConfig.JackpotGems = { 40, 120 }
FarmConfig.JackpotEnchantChance = 0.5
FarmConfig.JackpotEnchantRarities = { Common = true, Rare = true, Epic = true }

-- Mirrored onto the player for the Farm menu.
FarmConfig.StorageAttribute = "FarmStorage" -- JSON { Cash, Gems, Items = { [Name] = n }, Enchants = { Id, ... } }
FarmConfig.ProgressAttribute = "FarmProgress" -- JSON { [uid] = seconds into the current dig }
FarmConfig.SlotsAttribute = "PetFarmSlots"

-- Where farm pets roam: inside the plot's FarmArea part, never inside a FarmAvoid part (both under the
-- Animal_Farm_Plot of tile FarmTile).
FarmConfig.FarmTile = "-3,1"

-- Farms further than this from the camera (studs) stop being simulated on that client - pets freeze where
-- they stand. They wake again inside CullDistance - CullMargin. Islands are hundreds of studs apart.
FarmConfig.CullDistance = 250
FarmConfig.CullMargin = 30
FarmConfig.AreaPartName = "FarmArea"
FarmConfig.AvoidPartName = "FarmAvoid"

return FarmConfig
