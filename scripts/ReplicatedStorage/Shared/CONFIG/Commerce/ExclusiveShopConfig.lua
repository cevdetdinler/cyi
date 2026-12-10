-- ExclusiveShopConfig.luau
--
-- The Robux shop: a vertical list of wide OFFER banners, one per row, in the order written here.
--
-- Each offer is a bundle bought with a single dev product. The contents are listed so the row can show
-- what is inside without the player having to buy first - the whole point of this layout over a grid
-- of unlabelled buttons.
--
-- PRICES ARE NOT SET HERE. They come from Roblox via PurchaseController.FormatProductCost, so the
-- button always shows what the product actually costs rather than a number that drifts the moment
-- anyone edits it on the dashboard.
--
-- Fields per offer:
--   Id           string   stable key, used for layout order and for the NEW tag's memory
--   ProductName  string   must exist in CONFIG.Commerce.MarketInfo.Products
--   Title        string   the big line
--   Subtitle     string   the small line under the contents, optional
--   Tag          string   corner flash, e.g. "NEW!" - optional
--   Contents     list     { Type, Name, Amount } - what the bundle grants
--   GradientTop  Color3   banner colours
--   GradientBottom Color3
--   Stroke       Color3

local ExclusiveShopConfig = {}

ExclusiveShopConfig.MenuName = "ExclusiveShopMenu"
ExclusiveShopConfig.Title = "EXCLUSIVE SHOP!"

-- Rows visible before it scrolls. The reference shows about two and a half, which is deliberate: a
-- partly visible third row is what tells you there is more below.
ExclusiveShopConfig.RowsVisible = 2.4

-- PLACEHOLDER OFFERS.
--
-- The ProductNames below are the five Merchant tiers, the only products currently in MarketInfo. They
-- are here so the layout can be looked at with real prices attached - the bundles themselves still
-- need their own products and ids before any of this can ship.
ExclusiveShopConfig.Offers = {
	{
		Id = "LootPack",
		ProductName = "Merchant_Tier3",
		Title = "LOOT PACK!",
		Subtitle = "Limited-Time Pack!",
		Contents = {
			{ Type = "Currency", Name = "Cash", Amount = 25000 },
			{ Type = "Item", Name = "LuckyButton", Amount = 5 },
			{ Type = "Item", Name = "ResourcePotion3", Amount = 3 },
			{ Type = "Item", Name = "StrengthPotion3", Amount = 3 },
			{ Type = "Item", Name = "PhoneAWorker", Amount = 2 },
		},
		GradientTop = Color3.fromRGB(255, 214, 64),
		GradientBottom = Color3.fromRGB(214, 138, 8),
		Stroke = Color3.fromRGB(92, 54, 0),
	},
	{
		Id = "StarterBundle",
		ProductName = "Merchant_Tier1",
		Title = "STARTER BUNDLE",
		Subtitle = "Everything to get going",
		Tag = "NEW!",
		Contents = {
			{ Type = "Currency", Name = "Cash", Amount = 5000 },
			{ Type = "Item", Name = "ResourcePotion1", Amount = 3 },
			{ Type = "Item", Name = "StrengthPotion1", Amount = 3 },
		},
		GradientTop = Color3.fromRGB(120, 233, 255),
		GradientBottom = Color3.fromRGB(0, 132, 214),
		Stroke = Color3.fromRGB(0, 52, 92),
	},
	{
		Id = "LuckyCrate",
		ProductName = "Merchant_Tier5",
		Title = "LUCKY CRATE",
		Subtitle = "Chance for the rarest drops!",
		Contents = {
			{ Type = "Item", Name = "LuckyButton", Amount = 20 },
			{ Type = "Currency", Name = "Cash", Amount = 100000 },
			{ Type = "Item", Name = "ResourcePotion3", Amount = 10 },
		},
		GradientTop = Color3.fromRGB(226, 130, 255),
		GradientBottom = Color3.fromRGB(126, 0, 194),
		Stroke = Color3.fromRGB(52, 0, 82),
	},
}

-- THE CASH ROW.
--
-- Four fixed-amount packs, keyed by the frame name in the shop's CashRow so a card cannot end up
-- pointing at the wrong product by being moved in the layout.
--
-- AMOUNTS MATCH THE AUTHORED TITLES. The cards already read 10K / 50K / 250K / 1M, so these are the
-- numbers a player has been shown - changing one means changing the Title on the frame too, and the
-- Title is what they will believe.
--
-- PRICES ARE NOT HERE, for the same reason no other price in this file is: they come from Roblox via
-- PurchaseController.FormatProductCost, so the button always shows what the product really costs.
-- PRODUCT NAMES ARE MoneyX, NOT Cash_X, AND THAT MATTERS.
--
-- PurchaseManager splits a product name on "_" and treats a leading "Cash" as RIVET's own built-in
-- cash product - it calls BalancingConfig.GetCashProduct(tonumber(secondPart)) and pays out itself,
-- before ProductRewardHandler ever runs. A pack called Cash_Small hit that path with a nil amount and
-- the player received nothing at all. The Frame names below are still Cash_Small and so on because
-- those are the authored UI frames; only the PRODUCT names had to move.
ExclusiveShopConfig.CashPacks = {
	{ Frame = "Cash_Small", ProductName = "MoneyBag", Amount = 10000 },
	{ Frame = "Cash_Medium", ProductName = "MoneyCrate", Amount = 50000 },
	{ Frame = "Cash_Large", ProductName = "MoneyChest", Amount = 250000 },
	{ Frame = "Cash_Huge", ProductName = "MoneyTruck", Amount = 1000000 },
}

-- Looked up by frame name, so the controller can bind whatever cards exist without caring about order.
function ExclusiveShopConfig.GetCashPack(FrameName)
	for _, Pack in ipairs(ExclusiveShopConfig.CashPacks) do
		if Pack.Frame == FrameName then
			return Pack
		end
	end

	return nil
end

-- The same lookup by product, for the server granting a receipt.
function ExclusiveShopConfig.GetCashPackByProduct(ProductName)
	for _, Pack in ipairs(ExclusiveShopConfig.CashPacks) do
		if Pack.ProductName == ProductName then
			return Pack
		end
	end

	return nil
end

-- THE GEMS ROW (v3.9.515) [Marc: "from the money dev products in the exclusive shop also create one for diamonds
-- right below it"]. The cash row's twin, right under it: four fixed-amount packs keyed by the frame name in the
-- shop's GemRow, paid by ProductRewardHandler exactly like the cash packs but in Gems.
--
-- Amounts picked against egg prices (Grasslands 300, Mystic 900, Autumn 2,700): the small pack is about a
-- Grasslands egg and a half, and the bigger packs give more per Robux, like the cash row.
--
-- NO UNDERSCORES in the product names, for the reason the cash packs are MoneyX: PurchaseManager and
-- ProductRewardHandler both branch on name prefixes before "_". The products must be registered in
-- MarketInfo.Products; until they are, a press shows "Coming soon!" instead of a prompt.
ExclusiveShopConfig.GemPacks = {
	{ Frame = "Gems_Small", ProductName = "GemPouch", Amount = 500 },
	{ Frame = "Gems_Medium", ProductName = "GemSack", Amount = 2500 },
	{ Frame = "Gems_Large", ProductName = "GemChest", Amount = 10000 },
	{ Frame = "Gems_Huge", ProductName = "GemVault", Amount = 35000 },
}

function ExclusiveShopConfig.GetGemPack(FrameName)
	for _, Pack in ipairs(ExclusiveShopConfig.GemPacks) do
		if Pack.Frame == FrameName then
			return Pack
		end
	end

	return nil
end

function ExclusiveShopConfig.GetGemPackByProduct(ProductName)
	for _, Pack in ipairs(ExclusiveShopConfig.GemPacks) do
		if Pack.ProductName == ProductName then
			return Pack
		end
	end

	return nil
end

-- THE LOOT PACK, the Offer_LootPack card in the exclusive shop.
--
-- A FIXED BUNDLE, not a random draw. It was three random pulls from the Mystery Shop's pool, which
-- meant the card could only ever show "?" for most of what it gave - and a shop card that cannot say
-- what you are buying is a bad shop card. Everything here is exactly what lands, so the row on the
-- card IS the contents.
--
-- ITS OWN PRODUCT, unlike the three Offers above which point at Merchant_Tier<N>. Those are the
-- MERCHANT'S shared tier products: a receipt for one says only what was paid, and the item comes from
-- an intent latched before the prompt. Pointing the Loot Pack at one would have handed over a random
-- merchant item instead of a pack.
ExclusiveShopConfig.LootPack = {
	ProductName = "LootPack",
	FrameName = "Offer_LootPack",

	-- WHAT THE PACK GIVES, and what the card shows. One list, so the two cannot disagree.
	--
	-- The Magic Processing Potion leads because it is the reason to buy: it is otherwise only obtainable
	-- from felling the Magic Mega Tree or a lucky group claim. The rest are Mystery Shop stock at
	-- quantities that shop never sells in one go.
	--
	-- AMOUNTS ARE A STARTING POINT. Against the Mystery Shop's own prices this is roughly 30-40k of
	-- stock plus the potion, so it wants weighing against whatever the product ends up costing.
	Contents = {
		{ Type = "Item", Name = "MagicProcessingPotion", Amount = 1 },
		-- The Lucky Loot enchantment (Rare, 1,200 Gems in the shop) replaced 3 Lucky Buttons.
		{ Type = "Enchant", Name = "LuckyLoot", Amount = 1 },
		{ Type = "Item", Name = "ResourcePotion3", Amount = 2 },
		{ Type = "Item", Name = "StrengthPotion3", Amount = 2 },
		{ Type = "Item", Name = "PhoneAWorker", Amount = 2 },
	},

	-- Sits under the title, so the card says in words what the row shows in icons.
	Subtitle = "Everything below, guaranteed!",
}

-- Nothing to roll: the pack is a fixed list. Kept as a function so callers do not reach into the table
-- directly and so a future randomised pack has somewhere to live.
function ExclusiveShopConfig.GetLootPackContents()
	local Rewards = {}
	for _, Entry in ipairs(ExclusiveShopConfig.LootPack.Contents or {}) do
		table.insert(Rewards, {
			Type = Entry.Type or "Item",
			Name = Entry.Name,
			Amount = Entry.Amount or 1,
		})
	end
	return Rewards
end

-- Looked up by Id rather than by position, so reordering the list above cannot repoint anything.
function ExclusiveShopConfig.GetOffer(Id)
	for _, Offer in ipairs(ExclusiveShopConfig.Offers) do
		if Offer.Id == Id then
			return Offer
		end
	end

	return nil
end

return ExclusiveShopConfig
