-- MerchantConfig.luau
-- Per-game tunables for the GAME merchant (station, sell prices, UI wiring).
--
-- WORLD CONTRACT
--   A merchant is a part named StationPartName authored inside a plot tile, containing a child named
--   StationHitboxName which is the part actually tested. Same shape as the processing station, so the
--   visual pad and the trigger volume stay independent. Stations are resolved per player inside their
--   OWN spawned plot, so a merchant can never sell another player's inventory.
--
-- Used by:
--   Server.GAME.Merchant.MerchantService     (authoritative selling)
--   Client.GAME.Merchant.MerchantController  (menu, selection, sell requests)

-- Both are pure data tables with no requires of their own, so pulling them in here cannot loop back
-- round. GetBuyTier needs them: a Robux buy is priced by the item's RARITY, which lives in one and is
-- ranked in the other.
local Content = script.Parent.Parent:WaitForChild("Content")
local ItemCatalog = require(Content:WaitForChild("ItemCatalog"))
local RarityConfig = require(Content:WaitForChild("RarityConfig"))
-- Same reasoning: pure data plus pure predicates, and it requires nothing but RunService.
local DevModeConfig = require(script.Parent.Parent:WaitForChild("Data"):WaitForChild("DevModeConfig"))

local MerchantConfig = {}

-- WORLD
MerchantConfig.StationPartName = "Visual"
MerchantConfig.StationHitboxName = "HITBOX"

-- ECONOMY
-- [Item] = price per unit, paid in Currency. This table is the ONLY thing that decides what is
-- sellable and for how much: an item missing from it cannot be sold, will not appear in the menu, and
-- is dropped from any sell request whatever the client sends. Add materials here deliberately as they
-- are designed - nothing is sellable by default.
-- Logs are deliberately NOT sellable, so raw wood has to be processed first.
-- Fruit prices scale with how rare the drop is rather than sitting flat, so the rarer find is the
-- better payday: Apple 1-in-34 trees, Banana 1-in-67, Coconut 1-in-200.
MerchantConfig.Currency = "Cash" -- technical Wallet key; player-facing name is still TBD
MerchantConfig.SellPrices = {
	-- NOTE: RAW materials are deliberately NOT sellable - Logs, Stone, Coal, Bamboo, IronOre, Mushroom
	-- and Sandstone all have no price. They exist to be processed, and giving one a price hands the
	-- player a way to skip the chain it feeds. IronBar stays unsellable for the same reason: it is fuel
	-- for the Kiln, not a product.
	--
	-- EVERY TIER NEEDS SOMETHING OF ITS OWN TO SELL, and the stone tier does not have one - which is
	-- what Marc hit in play in v3.8.47. Its chain is Stone -> Stonecutter -> Brick, and brick's only
	-- consumer is the KILN, which needs an iron bar and is therefore two tiers away. So unlocking an
	-- entire material moved the player's income by ZERO.
	--
	-- BRICK WAS BRIEFLY GIVEN A PRICE HERE AND THAT WAS THE WRONG FIX (reverted same version, Marc's
	-- call): brick is an INTERMEDIATE, and pricing it lets the player skip the Kiln chain it exists to
	-- feed. Income is meant to come from CRAFTED GOODS at the end of a chain - clothing, pots, banana
	-- crates - not from selling the parts.
	--
	-- What was done instead, none of it a new material sale: the MINE was unstarved (it already pays
	-- Cash rather than an item, which is exactly the right shape - see ProcessingConfig), the BANANA
	-- CRATE was made worth crafting, and the stone band's plot costs came down to match what a bridge
	-- tier should cost. If stone ever wants a good of its own it needs a new recipe and new art, which
	-- is a content decision rather than a number here.
	--
	-- PLANKS ARE THE ONE EXCEPTION, and they have to be. A new player's Wallet.Cash starts at ZERO and
	-- there is no join grant, so before this line existed there was nothing in the game a fresh player
	-- could hold and sell: every crafted good is behind a machine on a plot they cannot afford yet, the
	-- first real faucet (Clothing at 600) is behind AXE 2, and coal is a 1-in-5 drop worth 25 at the Mine.
	-- Logs stay unsellable, so the sawmill is still mandatory and the chain is not skipped - this IS the
	-- chain, steps 2 and 3 of the core loop, and it is the only reason plot costs can be charged in Cash
	-- at all.
	--
	-- 4 rather than the 3 it carried before it was removed: at roughly 30 logs a minute early on that is
	-- ~120 Cash/min, which is what the first tier of plot prices is built against.
	-- 2. Low on purpose: planks are the sawmill's output AND the plot currency, so selling them should
	-- always feel like the worse option. It cannot be zero, though - see above, it is the only faucet a
	-- fresh player has.
	Planks = 2,

	Apple = 5,
	-- FISH sell for GEMS (v3.9.227), not Cash - see MerchantConfig.GetSellCurrency. Golden is 2x the base
	-- fish and Diamond 4x (Diamond is five times rarer). Base prices mirror FishingConfig.Fish[].Price.
	-- v3.9.362: every fish's Gem price raised 50% (rounded, halves up).
	Nibble_fish = 5,
	GoldenNibble_fish = 10,
	DiamondNibble_fish = 20,
	Carp = 8,
	GoldenCarp = 16,
	DiamondCarp = 32,
	Goldfish = 15,
	GoldenGoldfish = 30,
	DiamondGoldfish = 60,
	Catfish = 21,
	GoldenCatfish = 42,
	DiamondCatfish = 84,
	Squid = 53,
	GoldenSquid = 106,
	DiamondSquid = 212,
	Pufferfish = 90,
	GoldenPufferfish = 180,
	DiamondPufferfish = 360,
	Tuna = 375,
	GoldenTuna = 750,
	DiamondTuna = 1500,
	Shark = 1800,
	GoldenShark = 3600,
	DiamondShark = 7200,
	Banana = 10,
	Coconut = 120, -- 100 -> 120 (v3.9.438)
	-- A crafted GOOD, not a gathered material. Priced to beat selling the bamboo raw, since fifty
	-- bamboo and fifteen seconds of loom time have to be worth more than the bamboo alone - otherwise
	-- nobody uses the station.
	Clothing = 250,
	-- 650 for 5 brick (50 stone) plus an IronBar of fuel. It was 500 for EIGHT brick, which is 80 stone
	-- and ten iron ore - the worst return of any machine in the game and a reason to skip the Kiln
	-- entirely. The recipe was cut to 5 in ProcessingConfig at the same time; both halves had to move or
	-- the pot stayed a trap.
	Pot = 550,
	-- 350 for 5 planks (10) and 3 bananas (30), so the crate clears 310 over its parts. At 3 seconds a
	-- craft it is the volume good that carries the wood tier into the stone one, so it has to beat the
	-- fruit it eats by a real margin.
	--
	-- The margin got much wider when planks and bananas came down; 400 would have made it an 11x
	-- conversion on two things a worker gathers for free, which is well past anything else in the game.
	BananaCrate = 375, -- 350 -> 375 (v3.9.443)
	-- Grown from a 5 cash seed, three per plant - so a full harvest turns 5 into 90.
	-- The three crops are priced against their GROW TIMES (CropConfig), not against each other's unit
	-- value: 8 beds of any of them nets 320-420 Cash a minute, and what differs is how often you have to
	-- come back. Wheat is 60s and pays most per minute because it demands the most replanting; pumpkin is
	-- 120s and can be left running. Change a grow time and this table has to move with it.
	-- THE CROPS ARE DERIVED FROM THEIR SEED PRICES (BuyStock below): each sells for whatever makes ONE
	-- BED return about 2x its seed. The seed is consumed on planting - ReturnsSeed is false - so a bed
	-- that does not clear its seed is a bed nobody plants. Move a seed price and its crop must follow.
	--
	-- 2x rather than more: the garden is the most attention-hungry thing in the game, eight beds
	-- replanted by hand every minute or two. At 2x it earns 1,200-1,800/min for that effort without
	-- beating a levelled worker crew that runs unattended.
	Strawberry = 200, -- 3 per bed, 90s, seed 300 -> ~1,600/min for eight beds
	Pumpkin = 450, -- 2 per bed, 120s, seed 450 -> ~1,800/min
	Wheat = 60, -- 5 per bed, 60s, seed 150 -> ~1,200/min, and the most replanting
	-- 3 wheat at 60 = 180 in, so 225 keeps the mill's 1.25x. Flour's real value is as a kitchen INPUT -
	-- selling it should stay the worse option.
	-- AN INGREDIENT, PRICED LIKE ONE. Level with Apple, so selling Flour is not a living - it is meant
	-- to be baked into something, not carted to the merchant.
	--
	-- NOTHING CONSUMES IT YET. No panel takes Flour as an input and no recipe mentions it, so at this
	-- price the Windmill is a straight loss: three Wheat is worth 180 and the Flour it makes is worth 5.
	-- That is the intended end state once baking exists - Bread, Pancakes, Shortcake and Pie all have
	-- prices already and nothing produces them - but until then there is no reason to run the Windmill.
	Flour = 5,

	-- Claimed from the Bee Hive. Sellable on the same footing as the crops - it is an Item, not an
	-- intermediate material, so the not-sellable rule above does not apply to it.
	--
	-- 35. NOTE that no kitchen recipe uses honey any more - the "Honey Cake" the old note here talked
	-- about is not in RecipeConfig. Honey's only other sink is the Potion Station (5 Honey + 5 Glass ->
	-- HoneyPotion), and a HoneyPotion is DRUNK rather than sold, which is why it has no price below.
	Honey = 50,

	-- A 10% bonus with any catch while fishing. Pays CASH, unlike the fish themselves (which pay Gems).
	Shell = 3000, -- 100 -> 3000 (v3.9.443)

	-- Autumn Heights' first selling product (v3.9.253), from the Apple Cider Keg. Priced between the
	-- Strawberry Shortcake (4,400) and the Pumpkin Pie (5,800) range of the Kitchen: Acorns are the slow
	-- part (10% per felled birch, five per cider), so one cider is real work. Tune freely.
	-- 4,000 -> 4,800 (v3.9.264): a bit better, still under the Jam recipe planned to top both.
	-- 4,800 -> 7,500 (v3.9.305): raised with the late-game Autumn dishes, which it had fallen below. Sits
	-- just under the Pumpkin Spice Latte (8,000), since it needs no honey.
	AppleCider = 7500,

	-- Copper Scrap (v3.9.435), from the Copper Scrap Processor (row 19): 3 Copper Bars + 3 Birch Planks, 12s -
	-- the deepest chain in Autumn Heights, so its best-paying good, above the Berry Cupcake (12,000).
	CopperScrap = 6250, -- 15,000 -> 12,500 (v3.9.448) -> 6,250 (v3.9.527, halved)

	-- Gold Bar (v3.9.538), from the Gold Furnace on "-5,24": 10 Gold Ore + 5 Acacia Planks + 5 Coal + 5 Copper
	-- Ore, 14s. 6,875 -> 15,000 (v3.9.560 balance): it eats ~75 raw materials (50 of them Acacia Logs, inside the
	-- planks) against Copper Scrap's ~39, and the next biome's goods should be worth more per material - so
	-- ~2.4x Copper Scrap rather than +10%.
	-- 15,000 -> 5,000 (v3.9.563, Marc): Savannah earnings nerfed; the totem is now the real payoff.
	GoldBar = 5000,

	-- Gold Totem (v3.9.541), from the Totem Kiln on "2,24". 12,500 -> 45,000 (v3.9.560 balance) with its
	-- recipe cut to 2 Gold Bars + 5 Copper Bars + 5 Acacia Planks + 3 Coal: at 12,500 for TEN Gold Bars the
	-- totem sold for far less than what went into it. Now ~20% over its inputs (2 bars = 30k plus the rest).
	-- 45,000 -> 20,000 (v3.9.563, Marc): still well over its 2 Gold Bars (10,000) plus the rest.
	GoldTotem = 20000,

	-- Jam (v3.9.264), from the Jam Press. Berries are free and plentiful, so it is the quick, smaller
	-- earner next to Apple Juice; a later recipe that USES jam is meant to beat both.
	Jam = 700,

	-- AUTUMN KITCHEN DISHES (v3.9.302). LATE-GAME PRICES (v3.9.304): these only become possible in Autumn
	-- Heights (Jam, Acorns, Berries), where plots cost 30k-125k, so they sit ~2.5-3x above the early menu
	-- (Bread 1,200 .. Pumpkin Pie 5,800) rather than on its ladder. Honey paces them, so the price per dish
	-- is high but the rate is capped by the hive.
	GranolaBar = 5000, -- 3500 -> 5000 (v3.9.443)
	PumpkinSpiceLatte = 8000,
	BerryCupcake = 15000, -- 12000 -> 15000 (v3.9.443)
	CaramelApple = 18000, -- the top dish in the game

	-- THE KITCHEN, PRICED AGAINST ITS OWN CLOCK (v3.8.47). These were PLACEHOLDER, held to the single
	-- rule "beat the ingredients sold raw", and that rule alone produced a menu with the incentives
	-- upside down: Pumpkin Pie is the EPIC recipe with the most ingredients and a SIXTY second cook,
	-- and it cleared 257 Cash a minute while Pancakes - Common, 20 seconds - cleared 750.
	--
	-- Every recipe's ingredients are themselves sellable, so what a dish actually earns is the MARGIN
	-- over its inputs, divided by its cook time. Priced so the four land within reach of each other per
	-- minute and differ in HOW OFTEN YOU COME BACK - the same shape the three crops have:
	--
	--   Bread          3 Flour (135)                      -> 260   +125 / 10s = 750/min
	--   Pancakes       2 Flour + 3 Banana (150), x2 out   -> 200   +250 / 20s = 750/min
	--   Shortcake      4 Flour + 6 Strawberry (360)       -> 750   +390 / 35s = 669/min
	--   Pumpkin Pie    5 Flour + 4 Pumpkin + 2 Apple (443)-> 1200  +757 / 60s = 757/min
	--
	-- So the rare recipes now pay far more PER DISH, which is what makes them worth the ingredients,
	-- without paying more per minute than standing at the cheap one. Change a cook time or an
	-- ingredient price and these have to move with it.
	-- 2.5x the ingredients, which is higher than the garden's 2x on purpose: cooking sits at the end of
	-- the longest chain in the game - grow, harvest, mill, cook, sell - and four steps deserve a better
	-- margin than one. At 2x the desserts actually paid LESS per minute than bread, which is the ladder
	-- upside down.
	--
	--   Bread          3 Flour (675)                        -> 1200   1.8x   30s
	--   Pancakes       2 Flour + 3 Banana (480), x2 out     ->  450   1.9x   20s
	--   Shortcake      4 Flour + 6 Strawberry (2100)        -> 4400   2.1x   60s
	--   Pumpkin Pie    5 Flour + 4 Pumpkin + 2 Apple (2935) -> 5800   2.0x   60s
	--
	-- NERFED FROM 2.5-3.5x TO ABOUT 2x ACROSS THE BOARD.
	--
	-- The kitchen was the best sustained income in the game by a distance - the two desserts cleared
	-- 5,250 and 6,065 a minute against a garden earning 1,200-1,800 and a sandstone belt earning 2,520.
	-- Cooking is meant to be the reward for running the whole chain, not a multiplier that makes every
	-- other tier pointless.
	--
	-- The LADDER IS PRESERVED: bread and pancakes at the bottom, then the rare, then the epic on top.
	-- Only the height came down, not the shape.
	--
	-- Cook times carry the balance here, not prices - see RecipeConfig. Bread is 30s because three
	-- flour in ten seconds was pure flour throughput with no fruit; the shortcake is 60s so the rare
	-- does not out-earn the epic that costs more.
	Bread = 1200,
	Pancakes = 1300, -- 450 -> 1300 (v3.9.443)
	StrawberryShortcake = 4400,
	-- The prize at the end of the kitchen, and the only dish worth a plateau plot on its own.
	PumpkinPie = 10000, -- 5800 -> 10000 (v3.9.443)

	-- GLASS IS NO LONGER SELLABLE (owner call).
	--
	-- At 420 it was the sandstone tier's cash product, and at 10 sandstone a pane and 10s a conversion
	-- that is 6 panes a minute - about 2,520 Cash/min once a player has the plots and processors to keep
	-- the furnace fed. That runaway is what this removes.
	--
	-- GLASS STILL HAS A SINK: it is the Potion Station's fuel (Honey + Glass -> HoneyPotion), so the
	-- Glass Furnace is not dead, it just no longer prints money. That was always described as its "real
	-- use" in the note this replaces.
	--
	-- KNOWN CONSEQUENCE, and the reason this line argued with itself for so long: the sandstone tier now
	-- has NO cash product of its own. It is on record that dropping Glass to 125 already made that
	-- stretch pay 750/min - below the Kiln two tiers earlier, "starved rather than grindy" - and
	-- removing it goes further than that. If the late game feels income-dead, this is the first place to
	-- look, and putting Glass back at 150-200 is the smaller fix.
	--
	-- Previous value: Glass = 420

	-- STILL UNSELLABLE, and each for a reason: Logs and Stone and Bamboo and IronOre and Mushroom and
	-- Sandstone are RAW (process them first); Coal is the Smelter's fuel and the Mine's input; IronBar
	-- is the Kiln's fuel; Glass is the Potion Station's. Planks, Brick, Clothing and Pot are the
	-- sellable end of each chain.
	--
	-- NOTE: MushroomStew is deliberately absent. It is fairy fuel and nothing else - the only thing you
	-- can do with a bowl is feed it to the hut, so there is no cash value to weigh that against.
	--
	-- It sold for 300 briefly. Removing it also removes the trap that price created: the number had to
	-- stay above whatever the Cauldron's fuel was worth, or brewing to sell lost money.
}

-- WHAT THE MERCHANT SELLS TO THE PLAYER. Same contract as SellPrices in the other direction: an item
-- missing from this table cannot be bought, does not appear in the BUY tab, and is refused whatever the
-- client asks for.
--
-- THREE DIFFERENT THINGS GET CALLED "STOCK" AND THEY ARE SCOPED DIFFERENTLY:
--   WHICH items   GLOBAL, and derived rather than stored - GetStockedItems below. Everyone on every
--                 server is looking at the same shelf, and it rotates for all of them at once.
--   Stock (here)  the AMOUNT, global - one number, the same for every player, changed in one place.
--   Remaining     what is LEFT, per player, held in the profile under MerchantStock. One player buying
--                 the last Sprinkler empties their own shelf and nobody else's.
-- The restock timer is global as well, since it is now the rotation boundary. A Robux restock is still
-- worth buying - it refills YOUR shelf, right now, without waiting for the rotation - it just no longer
-- reshuffles what is on it.
--
-- Rarity is NOT listed here. It comes from ItemCatalog[Item].Rarity, so the card's colours and the
-- item's identity cannot drift apart.
--
-- How many DIFFERENT items the merchant carries at once.
--
-- Everything used to be stocked every restock, so nothing was ever absent and there was no
-- reason to come back and look. Carrying a subset makes the shop worth checking.
-- 3. There are TEN items in BuyStock, so a single rolled slot left the shop looking permanently
-- bare next to the pinned entries. (Counted v3.9.126, when it was eleven; Hotdog left in v3.9.127.)
--
-- WORTH KNOWING WHEN TUNING THE DRAW: eight of the ten are Rare, one Epic (Sprinkler) and two Common
-- (WheatSeed, StrawberrySeed) - and WheatSeed is pinned, so it never enters the pool. The rarity
-- weights therefore have far less to do than the table suggests; most draws are choosing between Rares.
MerchantConfig.StockSlots = 3

-- What an item costs RIGHT NOW, after any active Discount Tag.
--
-- Shared so the server's charge and the client's price label are the same arithmetic. Two copies of
-- this would eventually disagree and the shop would quote a price it then refused to honour.
--
-- ROUNDS DOWN, deliberately. Round-to-nearest gives no discount at all on small prices: at 10% off, a
-- 5 cash seed rounds straight back to 5, and so does 3, 2 and 1. Flooring means the discount is always
-- visible somewhere.
--
-- Clamped to 1 so nothing is ever free. A 1 cash item therefore shows no discount, which is the least
-- bad option without fractional currency.
-- PLAYER IS OPTIONAL AND ONLY /dev READS IT (v3.8.55). Applied to the BASE price, before the
-- discount tag, so a dev with a tag on still gets the tag's arithmetic rather than a special case -
-- and the price the client draws stays the price the server charges, which is the whole point of
-- this function being shared.
--
-- ITEMNAME IS OPTIONAL AND ONLY THE EXCLUSION LIST READS IT. Callers that pass a name get the
-- NoDiscountItems rule applied; callers that do not are unaffected, so nothing that already used
-- this function had to change.
-- A FOLLOWING COW (ShopDiscount pet perk, v3.9.357) adds its discount when Player is given, on the server
-- and the client alike (EggConfig.GetPerkBonus reads replicated attributes), so the drawn price and the
-- charged price still agree. It stacks with a Discount Tag; NoDiscountItems stay full price.
local EggConfigModule = nil
local function PetShopDiscount(Player)
	if not Player then
		return 0
	end
	if EggConfigModule == nil then
		local Ok, Loaded = pcall(function()
			return require(script.Parent.Parent:WaitForChild("Content"):WaitForChild("EggConfig"))
		end)
		EggConfigModule = Ok and Loaded or false
	end
	if not EggConfigModule or not EggConfigModule.GetPerkBonus then
		return 0
	end
	return tonumber(EggConfigModule.GetPerkBonus(Player, "ShopDiscount")) or 0
end

function MerchantConfig.GetDiscountedPrice(BasePrice, Discount, Player, ItemName)
	local Price = math.max(0, math.floor(tonumber(DevModeConfig.Price(Player, BasePrice)) or 0))
	local Fraction = math.clamp((tonumber(Discount) or 0) + PetShopDiscount(Player), 0, 0.95)

	-- Excluded outright rather than discounted by zero, so the reason is readable at the call site.
	if ItemName ~= nil and MerchantConfig.NoDiscountItems[ItemName] then
		return Price
	end

	if Fraction <= 0 or Price <= 0 then
		return Price
	end

	return math.max(1, math.floor(Price * (1 - Fraction)))
end

-- How likely a tier is to be picked for one of those slots.
--
-- Weights rather than percentages, so adding a rarer item later does not mean rebalancing the
-- others - a Mythic at weight 1 is simply rare against the rest, whatever else exists.
MerchantConfig.RarityWeights = {
	Common = 100,
	Rare = 45,
	Epic = 18,
	Legendary = 6,
	Mythic = 2,
}

-- Items that are ALWAYS carried, whatever the roll.
--
-- The cheap seed is the entry point to the whole garden chain: a new player who finds the shop
-- empty of it has nothing to do at all.
--
-- Pinned items skip the rarity draw and are added afterwards, so they do not eat the rolled slot -
-- which is why five can be pinned while StockSlots is 1.
--
-- ONLY THE SEED IS PINNED now that StockSlots is back to 3. Everything else was pinned while it was
-- being worked on, and with seven pinned entries the three rolled slots were the small half of the
-- shop - so the rotation, which is the whole reason to come back and look, was invisible.
--
-- WheatSeed stays: it is the entry point to the garden chain, and a new player who finds the shop
-- without it has nothing to do there at all.
MerchantConfig.AlwaysStocked = {
	WheatSeed = true,
}

-- PRICED FOR REAL (v3.8.47). Six of these carried a 5-cash TESTING price, which meant the shop's
-- entire boost shelf cost less than one plank.
--
-- THE ANCHOR FOR THE BOOSTS is the Mystery Shop, where a 60-second Strength Potion I is 1,200. Every
-- power sold here runs THIRTY seconds (PowerConfig), so half that is the ceiling, and they sit at
-- 600-900 by how much the thirty seconds is worth: instant regrow is the strongest, a shop discount
-- the weakest since it only pays back against what you were going to buy anyway.
--
-- THE ANCHOR FOR THE SEEDS is the bed they fill. A seed is CONSUMED on planting, so it is a repeat
-- purchase and its price is a straight tax on the crop's yield - kept at roughly A THIRD of what one
-- bed returns, which leaves the garden clearly worth running without making it free money.
--
-- A THIRD, UP FROM A QUARTER (v3.8.88, Marc: "the seeds are too cheap in the shop"). Two things were
-- wrong rather than one. Wheat was 8 against a 60 cash bed - a SEVEN AND A HALF fold return, so the
-- only wrong move at the shop was not buying every seed on the shelf. And the ordering was inverted:
-- pumpkin is the slow rare crop and its own comment called it the dearer seed, while it was priced
-- BELOW strawberry. Both fixed below; the garden still clears 260-320 Cash a minute across eight beds,
-- down from 320-416, so it stays worth running and stops being free money.
MerchantConfig.BuyStock = {
	-- HOTDOG IS GONE (v3.9.127, Marc: "remove the hotdog from the merchant shop it was only a test
	-- item"). It was the placeholder this tab was built against, back when it was the only thing the
	-- merchant sold. Its ItemCatalog entry is deliberately LEFT: a profile can still be holding one, and
	-- the inventory panel reads the catalogue to draw what it holds.

	-- 3 strawberries a bed at 30 = 90 out, so 30 in leaves 60 - eight beds on a 90s cycle is ~320/min.
	StrawberrySeed = { Price = 300, Stock = 20 },

	-- Slower crop, dearer seed, fewer in stock - so the choice between the two is a real one rather than
	-- "buy whichever". 2 pumpkins at 50 = 100 out against 35 in, ~260/min on a 120s cycle.
	--
	-- NOW ACTUALLY THE DEAREST SEED, which is what this comment claimed all along while the number said
	-- otherwise: it was 20, below strawberry's 25, so the rare slow crop was also the cheapest to plant.
	PumpkinSeed = { Price = 450, Stock = 10 },

	-- The cheap volume seed: plentiful stock, low price, low unit value. 5 wheat at 12 = 60 out, 20 in,
	-- ~320/min on a 60s cycle. Still the best per minute of the three, and still the one that demands
	-- the most replanting to get it - which is the trade the three crops are built on.
	WheatSeed = { Price = 150, Stock = 25 },

	Drill = { Price = 2500, Stock = 5 },

	-- Priced with the drill, because it IS the drill: same reach, same duration, same job. What you
	-- pay for is the rockets doing it rather than a bit. Rare for the same reason the drill is.
	Rocket_Barrel = { Price = 1500, Stock = 5 },

	-- Epic, so it surfaces rarely, and it is a PLACEABLE rather than a thirty-second power - it keeps
	-- working after it is bought, which is why it sits well above everything else on this shelf.
	Sprinkler = { Price = 2800, Stock = 2 },

	-- The strongest of the thirty-second powers: instant regrow means a stand of trees you can fell
	-- back to back for half a minute.
	Fertilizer = { Price = 2500, Stock = 5 },

	WateringCan = { Price = 2000, Stock = 3 },

	Megaphone = { Price = 10000, Stock = 5 },

	-- The cheapest, because it only ever pays back a fraction of a purchase you were making anyway.
	DiscountTag = { Price = 18000, Stock = 1 },
}

-- ITEMS THE DISCOUNT TAG DOES NOT APPLY TO.
--
-- A tag that discounts the next tag is a compounding loop: pop one, buy the next 10 percent cheaper,
-- pop that, and so on. The saving is small but the shape is wrong - a discount should never pay part
-- of the cost of its own replacement.
--
-- Keyed by ITEM NAME, so this is where anything else that should stay full price goes.
MerchantConfig.NoDiscountItems = {
	DiscountTag = true,
}

-- How long a rotation lasts. Five minutes, matching the 4:37 the authored RestockBar was mocked up
-- with. It is also the CYCLE LENGTH for the draw below, so changing it changes when the shop rotates
-- for everybody at once.
MerchantConfig.RestockSeconds = 600

-- WHICH ITEMS ARE CARRIED, and this is UNIVERSAL [Marc, v3.9.126: "make the merchant items that are in
-- stock universal too" - "we thought it was already universal"].
--
-- It used to be a math.random() draw per player, stored in their profile, so two people standing at
-- their own merchants saw completely different shelves. Same shape as the Mystery Shop now: seeded only
-- from the cycle index, so every server and every player computes the same answer with nothing
-- replicated and nothing stored.
--
-- A LOCAL GENERATOR rather than math.randomseed, for the reason MysteryShopConfig gives: seeding the
-- global one would disturb every other draw in the game - fruit, lucky blocks, worker pathing - once
-- every rotation.
--
-- THE POOL IS SORTED BY NAME, AND THAT LINE IS THE WHOLE THING. BuyStock is a DICTIONARY, and pairs()
-- has no defined order - it can differ between two machines walking the same table. Seeding the
-- generator identically and then feeding it candidates in a different order gives a different answer,
-- so the shop would have looked universal in a single-server test and quietly diverged in production.
-- The Mystery Shop never needed this because its pool is an array.
function MerchantConfig.GetCycleIndex(Now)
	return math.floor((tonumber(Now) or os.time()) / MerchantConfig.RestockSeconds)
end

-- When the current rotation ends, as an ABSOLUTE os.time(). Written into the profile as RestockAt so
-- the client's existing countdown needs no changes - it already measures against the server clock.
function MerchantConfig.GetCycleEndsAt(Now)
	return (MerchantConfig.GetCycleIndex(Now) + 1) * MerchantConfig.RestockSeconds
end

-- The item names carried this cycle: everything pinned, plus StockSlots drawn by rarity weight.
function MerchantConfig.GetStockedItems(Now)
	local Picked = {}
	local Taken = {}

	-- Pinned entries are added first and skip the draw, so they cannot eat a rolled slot.
	local Always = {}
	for ItemName in pairs(MerchantConfig.AlwaysStocked or {}) do
		if MerchantConfig.BuyStock[ItemName] then
			table.insert(Always, ItemName)
		end
	end
	table.sort(Always)
	for _, ItemName in ipairs(Always) do
		table.insert(Picked, ItemName)
		Taken[ItemName] = true
	end

	local Pool = {}
	for ItemName in pairs(MerchantConfig.BuyStock) do
		if not Taken[ItemName] then
			table.insert(Pool, ItemName)
		end
	end
	-- SEE THE NOTE ABOVE. Without this the seed is deterministic and the result is not.
	table.sort(Pool)

	local Generator = Random.new(MerchantConfig.GetCycleIndex(Now))
	local Slots = math.max(1, tonumber(MerchantConfig.StockSlots) or 3)

	for _ = 1, math.min(Slots, #Pool) do
		local Total = 0
		for _, ItemName in ipairs(Pool) do
			local Item = ItemCatalog.Items[ItemName]
			local Rarity = (Item and Item.Rarity) or "Common"
			Total += (MerchantConfig.RarityWeights or {})[Rarity] or 1
		end
		if Total <= 0 then
			break
		end

		local Roll = Generator:NextNumber() * Total
		local Running = 0
		for Index, ItemName in ipairs(Pool) do
			local Item = ItemCatalog.Items[ItemName]
			local Rarity = (Item and Item.Rarity) or "Common"
			Running += (MerchantConfig.RarityWeights or {})[Rarity] or 1
			if Roll <= Running then
				table.insert(Picked, ItemName)
				-- Removed so one item cannot fill two slots.
				table.remove(Pool, Index)
				break
			end
		end
	end

	return Picked
end

-- Dev-product names, built from the item name so the real catalogue needs no new code.
--   Merchant_Buy_<Item>      buy one
--   Merchant_Restock_<Item>  refill that one entry
--   Merchant_RestockAll      refill everything and reset the timer
--
-- STILL UNREGISTERED, all three, and nothing prompts them any more. Every Robux button in the menu -
-- buy, restock one, restock all - goes through the TIER products below instead. These names are kept
-- because ProductRewardHandler still routes them, so a dedicated per-item product lights up with no
-- code change if one is ever registered, and it lands in the same MerchantService entry points as the
-- tier path so the two cannot behave differently.
MerchantConfig.BuyProductPrefix = "Merchant_Buy_"
MerchantConfig.RestockProductPrefix = "Merchant_Restock_"
MerchantConfig.RestockAllProduct = "Merchant_RestockAll"

-- EVERY ROBUX BUTTON IN THE MENU, PRICED BY RARITY TIER.
--
-- There are five dev products and twenty-one things the merchant could sell one for, so a button
-- prices itself by the item's RARITY rank rather than owning a product per item. Index = rank:
-- RarityConfig ranks Common..Mythic 1..5 already, so the rank IS the tier and there is no second table
-- to keep in step with it.
--
-- ONE PRODUCT SERVES SEVERAL ACTIONS, which is only safe because of the intent latch. A dev-product
-- receipt carries an id and nothing else, so the product alone cannot say whether the player pressed
-- BUY or RESTOCK, any more than it can say which of the seven Rare items they were looking at. The
-- button records what it was before opening the prompt (profile key MerchantBuyIntent) and the server
-- re-derives the tier from that record before honouring it - so a forged intent can still only ever be
-- honoured at the price point actually paid.
--
-- CONSEQUENCE WORTH KNOWING: rarity, not cash price. A 300-cash StrawberrySeed and a 10,000-cash
-- Megaphone are priced thirty-three times apart in Cash and identically in Robux, because Common and
-- Rare are what the tiers read. Re-tier an item by changing its ItemCatalog rarity, not by adding
-- anything here.
-- AND: restocking one item costs the same as buying one of it, since both price off that item's
-- rarity. Restocking is the better deal by design - it refills the whole shelf - which is what keeps
-- the button worth pressing once something has sold out.
MerchantConfig.BuyTierProducts = {
	"Merchant_Tier1", -- Common
	"Merchant_Tier2", -- Rare
	"Merchant_Tier3", -- Epic
	"Merchant_Tier4", -- Legendary
	"Merchant_Tier5", -- Mythic
}

-- Which tier an item is bought at, or nil if the merchant does not sell it at all.
--
-- Shared for the same reason as GetDiscountedPrice: the client prompts with this and the server grants
-- with it. Two copies would eventually disagree and the shop would charge for one item and hand over
-- another.
--
-- Falls back to the default rarity rather than erroring on an unknown one. ItemCatalog carries an
-- "Uncommon" (Honey) that RarityConfig has no tier for, so an unmapped rarity has to land somewhere.
-- The tier an item's RARITY puts it in, with no opinion on who is selling it.
--
-- Split out of GetBuyTier so a second shop can price against the same ladder. GetBuyTier still refuses
-- anything the merchant does not stock, which is correct for the merchant - you cannot Robux-buy a
-- thing off a shelf it is not on - but that guard has nothing to do with what a rarity is worth.
function MerchantConfig.GetRarityTier(ItemName)
	if typeof(ItemName) ~= "string" then
		return nil
	end

	local Entry = ItemCatalog.Items and ItemCatalog.Items[ItemName]
	if not Entry then
		return nil
	end

	local RarityName = Entry.Rarity or RarityConfig.Default
	local Tier = RarityConfig.Tiers[RarityName] or RarityConfig.Tiers[RarityConfig.Default]
	local Rank = math.floor(tonumber(Tier and Tier.Rank) or 1)

	return math.clamp(Rank, 1, #MerchantConfig.BuyTierProducts)
end

function MerchantConfig.GetBuyTier(ItemName)
	if typeof(ItemName) ~= "string" or MerchantConfig.BuyStock[ItemName] == nil then
		return nil
	end

	return MerchantConfig.GetRarityTier(ItemName)
end

-- The dev-product name to prompt for a Robux buy of this item, or nil if it is not sellable.
function MerchantConfig.GetBuyTierProduct(ItemName)
	local Tier = MerchantConfig.GetBuyTier(ItemName)
	return Tier and MerchantConfig.BuyTierProducts[Tier] or nil
end

-- WHICH CURRENCY A SALE PAYS IN (v3.9.227). Everything pays MerchantConfig.Currency (Cash) except the
-- items listed here. Fish pay Gems - every species in all three variants.
MerchantConfig.SellCurrencyByItem = {}
for _, Fish in ipairs({ "Nibble_fish", "Carp", "Goldfish", "Catfish", "Squid", "Pufferfish", "Tuna", "Shark" }) do
	for _, Prefix in ipairs({ "", "Golden", "Diamond" }) do
		MerchantConfig.SellCurrencyByItem[Prefix .. Fish] = "Gems"
	end
end

function MerchantConfig.GetSellCurrency(ItemName)
	return MerchantConfig.SellCurrencyByItem[ItemName] or MerchantConfig.Currency
end

-- What the merchant will accept a Robux purchase FOR. The client sends one of these; anything else is
-- refused rather than guessed at.
MerchantConfig.PurchaseActions = {
	Buy = true, -- one of that item, and one off the shelf
	Restock = true, -- refill that one shelf, granting no item
	RestockAll = true, -- refill every shelf and reset the timer

	-- The Mystery Shop, riding the same tier products rather than needing five of its own.
	--
	-- Priced off the item's rarity exactly as a merchant Buy is, so a Legendary costs the same in Robux
	-- wherever it is sold. The action is separate only so the receipt knows WHICH shop to grant from -
	-- the Mystery Shop has its own per-cycle stock to decrement.
	MysteryBuy = true,

	-- The Enchantments shop (v3.9.225), on the same tier products and the same rarity ladder. Its own
	-- action so the receipt grants the ENCHANTMENT (EnchantmentService) rather than an inventory item.
	EnchantBuy = true,
}

-- RESTOCK ALL HAS NO ITEM, so there is no rarity to price it from. It takes the TOP of the ladder.
--
-- Not an arbitrary pick: it refills every shelf at once, so it has to sit above any single-item
-- restock. Priced level with one, nobody would ever press the single one again.
function MerchantConfig.GetRestockAllTier()
	return #MerchantConfig.BuyTierProducts
end

-- The tier an ACTION is charged at, or nil if the pair is not something the merchant sells.
--
-- The one place that decides a price for every Robux button in the menu. The client prompts with it
-- and the server re-derives with it, so the quoted price and the charged price cannot drift.
function MerchantConfig.GetActionTier(Action, ItemName)
	if MerchantConfig.PurchaseActions[Action] ~= true then
		return nil
	end

	if Action == "RestockAll" then
		return MerchantConfig.GetRestockAllTier()
	end

	-- The Mystery Shop prices off RARITY ALONE, because its stock is its own - requiring the item to be
	-- on the merchant's shelves would have made every exclusive item unbuyable with Robux, which is
	-- exactly what it did.
	if Action == "MysteryBuy" then
		return MerchantConfig.GetRarityTier(ItemName)
	end

	-- Enchantments are not catalogue items, so their rarity comes from EnchantmentConfig. Same ladder:
	-- a Rare enchantment costs what a Rare item costs.
	if Action == "EnchantBuy" then
		local Ok, EnchantmentConfig = pcall(require, script.Parent.Parent:WaitForChild("Content"):WaitForChild("EnchantmentConfig"))
		local Entry = Ok and EnchantmentConfig.Get(ItemName)
		if not Entry then
			return nil
		end
		local Tier = RarityConfig.Tiers[Entry.Rarity] or RarityConfig.Tiers[RarityConfig.Default]
		local Rank = math.floor(tonumber(Tier and Tier.Rank) or 1)
		return math.clamp(Rank, 1, #MerchantConfig.BuyTierProducts)
	end

	-- Buy and Restock price off the item AND require the merchant to stock it.
	return MerchantConfig.GetBuyTier(ItemName)
end

-- The dev-product name to prompt for an action, or nil if it is not sellable.
function MerchantConfig.GetActionProduct(Action, ItemName)
	local Tier = MerchantConfig.GetActionTier(Action, ItemName)
	return Tier and MerchantConfig.BuyTierProducts[Tier] or nil
end

-- The tier a product name belongs to, or nil if it is not one of them. The reverse of the above, for
-- the receipt side.
function MerchantConfig.GetTierForProduct(ProductName)
	if typeof(ProductName) ~= "string" then
		return nil
	end

	for Tier, Name in ipairs(MerchantConfig.BuyTierProducts) do
		if Name == ProductName then
			return Tier
		end
	end

	return nil
end

-- Cosmetic payout burst on a successful sale: money icons fly from the merchant into the player,
-- each with its own pop, reusing the same effect as gathering so earning reads consistently.
-- The icon COUNT is fixed, not the money earned - a burst that scaled with a 4,000 Cash sale would
-- be unusable. The count is capped again by MaterialPop.MaxIcons inside the effect.
MerchantConfig.SellPop = {
	Enabled = true,
	Image = "rbxassetid://82522579374502",
	-- Flown instead (or as well) when the sale paid Gems - selling fish.
	GemImage = "rbxassetid://111201659987970",
	Count = 6,
	HeightOffset = 3, -- studs above the station the icons burst from
}

-- UI
MerchantConfig.MenuName = "MerchantMenu" -- under RivetUI.Menus
MerchantConfig.CheckIcon = "rbxassetid://128900221458166"
-- Alternating sale sounds, cycled in order so repeated sales do not sound identical.
MerchantConfig.SoldSoundNames = { "Purchase1", "Purchase2" }
-- Sparkle burst on the pressed button, via RIVET's MenuController.Sparkles. Roughly this many
-- sparkles, emitted in waves of 10. Set to 0 to disable.
--
-- Named for the sell side because that is where it started, but it is now the count for EVERY button
-- in the menu - buy, buy with Robux, restock one, restock all. One number, because a menu where some
-- buttons sparkle and others do not reads as the quiet ones being broken.
MerchantConfig.SellSparkleCount = 20

-- Firework launched from the merchant pad on a sale that actually returned value. Kept lower and
-- quicker than the plot-expansion one: that celebrates a one-off purchase, this can fire repeatedly
-- as the player sells, so it stays smaller and gets out of the way faster.
MerchantConfig.FireworkVfxFolderName = "FX_Assets"
MerchantConfig.FireworkVfxName = "Firework"
MerchantConfig.FireworkStartHeight = 1
MerchantConfig.FireworkLaunchStuds = 7
MerchantConfig.FireworkLaunchSeconds = 0.35
MerchantConfig.FireworkBurstSeconds = 0.2
MerchantConfig.FireworkFlySeconds = 0.35
-- Three rockets rather than one, for a bit more going on. Kept tight and quickly staggered: this
-- fires on every sale, so it should read as a flourish rather than a display.
MerchantConfig.FireworkCount = 3
MerchantConfig.FireworkSpreadStuds = 4
MerchantConfig.FireworkStaggerSeconds = 0.09
MerchantConfig.FireworkHeightVariance = 0.28

return MerchantConfig