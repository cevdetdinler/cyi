-- MarketInfo.luau
-- Game-neutral purchase id registry.
--
-- IDS MUST BE UNIQUE PER NAME. PurchaseManager.ResolveProductNameById walks this table and returns the
-- FIRST name whose id matches, and pairs() has no order - so two names sharing one id means the receipt
-- grants whichever of them the hash happened to reach first. That is why the merchant buys below are
-- five TIERS rather than one product per item: five names, five ids, no ambiguity.

return {
	Products = {
		-- MERCHANT BUY TIERS. One product per rarity rank, not per item - see MerchantConfig.GetBuyTier.
		-- WHICH item a tier purchase grants is decided by the intent the player latched before the
		-- prompt (profile key MerchantBuyIntent), because a receipt carries only the product id.
		--
		-- Named Merchant_Tier<N> deliberately: Merchant_Buy_Tier1 would be swallowed by the
		-- Merchant_Buy_ prefix branch in ProductRewardHandler and silently grant nothing.
		Merchant_Tier1 = 3708896132, --  39 R$  Common
		Merchant_Tier2 = 3708897780, --  79 R$  Rare
		Merchant_Tier3 = 3708897821, -- 149 R$  Epic
		-- Registered but unreachable today: nothing in MerchantConfig.BuyStock is Legendary or Mythic.
		-- They cost nothing to leave here and light up the moment such an item is stocked.
		Merchant_Tier4 = 3708897866, -- 289 R$  Legendary
		Merchant_Tier5 = 3708898014, -- 449 R$  Mythic

		-- LUCKY PACK STEPS. Three price points, not one per step: a receipt only carries the product
		-- id, so the STEP being bought is decided by the intent latched before the prompt, exactly like
		-- the merchant tiers above. Which of the three a step uses comes from the rarity of what it
		-- holds - see LuckyPackConfig.GetProductFor.
		LuckyPack_Tier1 = 3710643401, --  29 R$  Common
		LuckyPack_Tier2 = 3710643535, --  49 R$  Rare, Epic
		LuckyPack_Tier3 = 3710643605, --  79 R$  Legendary, Mythic

		-- The one-time starter pack.
		Starterpack = 3710789985,

		-- INSTANT, on a processing machine's panel: pays out everything that machine still owes, at once.
		-- 120 R$. Roblox has this product named "GIft Processor", which is a typo on the product itself
		-- and not something this table can fix - rename it on the site if it ever shows to players.
		--
		-- WHICH machine is decided by the intent latched before the prompt (profile key
		-- InstantProcessIntent), for the same reason the merchant tiers are: a receipt carries only a
		-- product id.
		InstantProcess = 3711290578,

		-- CASH PACKS, the four cards in the shop's CASH row.
		--
		-- ONE PRODUCT PER PACK, unlike the merchant and lucky pack tiers above. Those share products
		-- because WHICH item a receipt grants depends on an intent latched beforehand; a cash pack always
		-- grants the same fixed amount, so there is nothing to disambiguate and each gets its own id.
		-- That also means a receipt can be honoured with no profile state at all, which is the safest
		-- shape for the one purchase type players will make most often.
		-- NAMED MoneyX, NOT CashX, AND THAT IS NOT COSMETIC.
		--
		-- PurchaseManager splits a product name on "_" and, when the first part is "Cash", runs RIVET's
		-- own built-in payout: BalancingConfig.GetCashProduct(tonumber(secondPart)). Named Cash_Small
		-- that became GetCashProduct(nil) followed by IncrementCurrency(Player, "Cash", nil), and all of
		-- it ran BEFORE ProductRewardHandler.Apply - so the purchase completed and the player got nothing.
		-- Cash_<number> is RIVET's reserved convention and this game does not use it.
		MoneyBag = 3711349696,
		MoneyCrate = 3711544244,
		MoneyChest = 3711544289,
		MoneyTruck = 3711544378,

		-- GEM PACKS (v3.9.516), the four cards in the shop's GEMS row - the cash packs' twins, paid in Gems by
		-- ProductRewardHandler from ExclusiveShopConfig.GemPacks. No underscores, for the reason above.
		GemPouch = 3719033672, --    500 Gems
		GemSack = 3719036587, --   2,500 Gems
		GemChest = 3719036654, --  10,000 Gems
		GemVault = 3719036703, --  35,000 Gems

		-- THE OFFLINE EARNINGS 2X, offered on the welcome-back panel.
		--
		-- Grants a SECOND helping of exactly what was already paid, so the receipt needs no intent latched
		-- beforehand - the server is still holding the amounts it just granted. Its own id for the same
		-- reason the cash packs have theirs: one product, one fixed outcome, nothing to disambiguate.
		OfflineDouble = 3711567511,

		-- THE LOOT PACK, the Offer_LootPack card. Its own product rather than one of the Merchant_Tier
		-- ids: those are shared between eight outcomes and resolve from an intent latched before the
		-- prompt, so a pack pointed at one would have granted a random merchant item instead.
		LootPack = 3711349545,

		-- THE BOOST PACKS, the limited-time banner at the top of the screen. One product per pack, so a
		-- receipt names exactly what was bought. No underscores in the names - see BoostPackConfig.
		BoostPackPotion = 3714412422,
		BoostPackMegaPotion = 3714419216,

		-- The 4th ENCHANTMENT SLOT (v3.9.230), bought in the inventory's Enchantments panel. Its own
		-- product, so the receipt names exactly what was bought.
		EnchantSlot4 = 3715029601,
		-- Animal Farm slots 4-10 (v3.9.369): each purchase unlocks the next one. PetService.GrantFarmSlot.
		FarmSlot = 3717006515,
		-- Pet eggs bought with Robux (v3.9.381): ONE product ("Pet Egg!") shared by every egg. The server
		-- remembers which egg the player tapped just before the prompt (EggService ChooseRobuxEgg).
		PetEgg = 3717101643,
		-- The limited Puppy Egg (v3.9.382), Robux only: 1 egg R$49, 3 eggs R$99.
		PuppyEgg1 = 3717534979,
		PuppyEgg3 = 3717535061,
	},
	Passes = {
		-- The shop's gamepasses. Named by what they DO rather than by slot, so moving a card in the
		-- layout cannot repoint it at the wrong pass.
		GalaxyTools = 1962697782,
		PirateShip = 1962439714,
		SuperWorkers = 1966560293,
		DoubleResources = 1962067746,
		DoubleMoney = 1966464289,
		InstantProcessors = 1966530290,
		RainbowResources = 1966141485,
		-- MASTER BUILDER (v3.9.486; id v3.9.491): decoration clipping and the fine grid (DecorationConfig). 160 R$.
		MasterBuilder = 2038364736,
	},
	Subscriptions = {},
}
