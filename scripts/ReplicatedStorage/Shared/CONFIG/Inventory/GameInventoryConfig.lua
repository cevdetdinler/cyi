-- GameInventoryConfig.luau
-- Game-specific backend inventory/economy config for Timberlike.
-- Defines currency keys, timed effects, gift rewards, and generic passive producers.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- The hive's tuning lives with the hive, not here: BeeConfig owns how long the bar takes and how
-- much honey a claim pays, and the producer entry below simply spends those numbers. Two places
-- holding the same fill time is how they end up disagreeing.
local BeeConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BeeConfig"))

local GameInventoryConfig = {}

GameInventoryConfig.DefaultStackCap = 999999999
GameInventoryConfig.MaxTransactionAmount = 999999999
GameInventoryConfig.MaxActiveEffectDuration = 24 * 60 * 60

GameInventoryConfig.Currencies = {
	Cash = {
		DisplayName = "Cash",
	},
	Gems = {
		DisplayName = "Gems",
	},
	RollCurrency = {
		DisplayName = "Roll Currency",
	},
}

GameInventoryConfig.Effects = {
	-- The Honey Potion, made at the Potion Station from honey and glass.
	--
	-- Both halves of "better crops" at once: they ripen faster AND pay more. The yield half plugs into
	-- the CropYieldMultiplier seam already sitting in GardenService.Harvest, and the growth half into
	-- GardenGrowthMultiplier, which the Watering Can already uses.
	PollinationBoost = {
		DisplayName = "Pollination",
		-- The HUD timer icon, same image as the potion itself.
		Icon = "rbxassetid://117759964132512",
		Duration = 60,
		Modifiers = {
			CropYieldMultiplier = 2,
			GardenGrowthMultiplier = 2,
		},
	},

	-- CashBoost, LuckBoost and MutationBoost were removed in v3.9.389: no script ever read their
	-- multipliers, and the potions that applied them are gone. A timer still running in an old save just
	-- counts down (TimedEffectService steps every effect, defined or not; PowerController skips it).
}

-- Gift boxes opened by InventoryService.OpenGift, keyed by the catalogue item's GiftId. EMPTY since
-- v3.9.389: StarterGift and ResourceGift were never granted by anything and had no icon, so they were
-- removed (see RemovedItems). The open-gift path is kept for the next real gift.
GameInventoryConfig.Gifts = {}

-- StarterLumberProducer / StarterCashProducer were removed in v3.9.389: examples no player was ever given.
GameInventoryConfig.Producers = {
	-- The Bee Hive plot. Manual, so the bar fills and WAITS to be claimed rather than paying itself
	-- out - the claim is the moment, and an Auto producer would have nothing to press.
	--
	-- Only the honey is declared here. The claim also starts the pollination boost, but that is not
	-- a reward the producer can express (the growth half needs a garden window), so BeeHiveService
	-- applies both boost halves after this producer's Claim returns.
	BeeHiveProducer = {
		DisplayName = "Bee Hive",
		Mode = "Manual",
		Interval = BeeConfig.FillSeconds,
		Capacity = BeeConfig.StoredClaimCap,
		Rewards = {
			{ Type = "Item", Name = "Honey", MinAmount = BeeConfig.HoneyMin, MaxAmount = BeeConfig.HoneyMax },
		},
	},
}

GameInventoryConfig.DefaultUnlockedProducers = {}

-- ITEMS TAKEN OUT OF THE GAME (v3.9.248). Deleting a catalogue entry does not touch saves: a player who
-- held one kept the stack in Inventory.Generic for ever - invisible (every panel draws from the
-- catalogue) but still saved. InventoryService.NormalizeInventory drops any name listed here, and every
-- inventory read and write goes through it, so old stacks vanish on that player's next inventory write
-- with no migration step. Name them exactly as their catalogue key was.
GameInventoryConfig.RemovedItems = {
	Hotdog = true,
	-- v3.9.388: both did nothing when drunk (their boosts were read by no script) and had no icon.
	CashPotion = true,
	MutationPotion = true,
	-- v3.9.389: never granted by anything (Materials was a prototype placeholder; Diamond had no rock to
	-- mine), and none had an icon.
	StarterGift = true,
	ResourceGift = true,
	Materials = true,
	Diamond = true,
}

return GameInventoryConfig
