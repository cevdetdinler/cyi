-- EnchantmentConfig
-- Enchantments: owned in the inventory's Enchantments section, equipped into slots.
--
-- STATUS (v3.9.224): live. Enchantments are bought for Gems, saved, equipped from the inventory, and
-- their effects run. Slots 2-3 unlock with Cash; slot 4 (Robux) needs its ProductId set.
--
-- Slots are shown in order, left to right, top to bottom.
--   Unlock = "Free"   always open
--   Unlock = "Cash"   Cost is paid in Cash
--   Unlock = "Robux"  ProductName is the MarketInfo product; Price is only a display fallback until
--                     the real Robux price has loaded

local EnchantmentConfig = {}

EnchantmentConfig.Slots = {
	{ Unlock = "Free" },
	{ Unlock = "Cash", Cost = 25000 },
	{ Unlock = "Cash", Cost = 100000 },
	{ Unlock = "Robux", ProductName = "EnchantSlot4", Price = 99 },
}

-- The enchantments. Bought once with Gems from the Enchantments shop (plot 2,8), owned forever,
-- and only do anything while EQUIPPED in a slot. Order here is shop order.
--
-- Each entry's Effect table holds its tuning; EnchantmentService.GetEffect(Player, Id) returns it
-- only while that enchantment is equipped, which is how every system asks.
--
-- ROBUX: every card also sells for Robux on the merchant's per-rarity tier products (the Mystery Shop's
-- system - see MerchantConfig action "EnchantBuy"), so there is no product to set per enchantment.
EnchantmentConfig.List = {
	{
		Id = "LuckyLure",
		DisplayName = "Lucky Lure",
		Description = "Catch rare fish more often!",
		Rarity = "Rare",
		Price = 850,
		Image = "rbxassetid://128621982576693",
		Effect = { FishingLuckMultiplier = 2 },
	},
	{
		Id = "Alchemist",
		DisplayName = "Alchemist",
		Description = "Potions last longer!",
		Rarity = "Epic",
		Price = 1500,
		Image = "rbxassetid://114375863575616",
		Effect = { PotionDurationMultiplier = 1.5 },
	},
	{
		Id = "OverclockedProcessors",
		DisplayName = "Overclocked Processors",
		Description = "Machines work 2x faster and sometimes make extra!",
		Rarity = "Legendary",
		Price = 2400,
		Image = "rbxassetid://122745975795622",
		-- BonusChance is rolled per item converted; a hit gives one extra output (the station's Ratio).
		Effect = { SpeedMultiplier = 2, BonusChance = 0.1 },
	},
	{
		Id = "LuckyLoot",
		DisplayName = "Lucky Loot",
		Description = "Find Gems, fruit and bonus drops more often!",
		Rarity = "Rare",
		Price = 1200,
		Image = "rbxassetid://121362786966607",
		Effect = { DropChanceMultiplier = 1.5 },
	},
	{
		Id = "MidasTouch",
		DisplayName = "Midas Touch",
		Description = "Things you break can grow back gold!",
		Rarity = "Rare",
		Price = 1300,
		Image = "rbxassetid://72119838488722",
		Effect = { Chance = 0.2 },
	},
	{
		Id = "BoomingBombs",
		DisplayName = "Booming Bombs",
		Description = "Breaking things can cause a big boom!",
		Rarity = "Legendary",
		Price = 1800,
		Image = "rbxassetid://91441527960149",
		Effect = { Chance = 0.1, Count = 5, RadiusStuds = 25 },
	},
	{
		Id = "Earthquakes",
		DisplayName = "Earthquakes",
		Description = "Breaking things can start an earthquake!",
		Rarity = "Common",
		Price = 550,
		Image = "rbxassetid://75943514405438",
		-- The quake's length is PowerConfig.Powers.Earthquake.DurationSeconds (20). Never stacks.
		Effect = { Chance = 0.1 },
	},
	{
		Id = "SuperSeeds",
		DisplayName = "Super Seeds",
		Description = "Crops grow faster and can give double!",
		Rarity = "Rare",
		Price = 850,
		Image = "rbxassetid://124180226853888",
		-- GrowthBonus stacks additively with every other growth boost.
		Effect = { GrowthBonus = 0.1, DoubleChance = 0.15 },
	},
	{
		Id = "SpeedyBoots",
		DisplayName = "Speedy Boots",
		Description = "Run 2x faster!",
		Rarity = "Common",
		Price = 700,
		Image = "rbxassetid://139981861121481",
		Effect = { WalkSpeedMultiplier = 2 },
	},
	{
		Id = "BusyBee",
		DisplayName = "Busy Bee",
		Description = "Your bee makes honey 2x faster!",
		Rarity = "Rare",
		Price = 950,
		Image = "rbxassetid://119177452122741",
		-- ProducerService asks every producer for a per-player speed; this answers 2 for the Bee Hive. The
		-- Mega Mushroom Seed's enchant boost lifts it to 2.5 (the bonus part of any *Multiplier).
		Effect = { Producer = "BeeHiveProducer", ProducerSpeedMultiplier = 2 },
	},
}

-- By Id, built from the list above.
EnchantmentConfig.Enchantments = {}
for Order, Entry in ipairs(EnchantmentConfig.List) do
	Entry.Order = Order
	EnchantmentConfig.Enchantments[Entry.Id] = Entry
end

function EnchantmentConfig.Get(Id)
	return EnchantmentConfig.Enchantments[Id]
end

-- Player attributes the server mirrors state onto, so the client never has to wait on the profile.
-- STACKING: false = each enchantment is bought once and then shows OWNED. true = buy it again for
-- extra copies (for combining later); the save already stores a count, and only one of each kind can
-- ever be equipped either way.
EnchantmentConfig.AllowDuplicates = true

EnchantmentConfig.OwnedAttribute = "EnchantOwned" -- "Id:Count" pairs, comma-separated
EnchantmentConfig.EquippedAttribute = "EnchantEquipped" -- comma-separated ids, slot order
EnchantmentConfig.SlotsAttribute = "EnchantSlots" -- how many slots are unlocked

return EnchantmentConfig
