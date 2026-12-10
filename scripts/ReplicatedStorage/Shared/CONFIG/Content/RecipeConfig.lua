-- RecipeConfig.luau
-- The dishes you can cook, and how a recipe becomes known.
--
-- A recipe is DISCOVERED the first time you hold everything it needs. Until then the card is a
-- sealed scroll - no dish, no name, no ingredients - so finding one is a reveal rather than a
-- checklist you were reading all along.
--
-- Discovery is PERMANENT. Cooking the dish spends the ingredients, but the recipe stays known: it is
-- knowledge, not stock.
--
-- IsUnlocked is the single seam every caller goes through. Adding merchant-bought or plot-gated
-- recipes later means changing that one function rather than hunting every place that assumed a
-- recipe was available.
--
-- Used by:
--   Server.GAME.Kitchen.KitchenService
--   Client.GAME.Kitchen.KitchenController

local RecipeConfig = {}

RecipeConfig.Enabled = true

RecipeConfig.PlotCoords = "1,7"
RecipeConfig.StationModelName = "CookingStation"
-- Opened by standing on the plot's pad, like the worker hut and the merchant - not a keypress.
-- Everything else on the island opens on approach, and the pad already exists on every tile.
RecipeConfig.PadName = "Visual"
-- A BOX test against the pad, not a radius - matching the worker hut. The pad is a flat plate a
-- few thousandths of a stud thick, so its own height cannot be the vertical test: a standing
-- character's root sits about three studs up.
RecipeConfig.OpenPadMargin = 1.5

-- Three pots on the go at once.
RecipeConfig.SlotCount = 3

-- The station's particles, switched on while anything is cooking.
RecipeConfig.CookingParticleNames = { "Fire1", "Fire2", "Smoke" }

-- Played when you press COOK.
RecipeConfig.CookSoundName = "CookSuccess"

-- On collecting a finished dish. The same Dig the garden uses for a harvest, so the two read as the
-- same kind of moment.
RecipeConfig.CollectSoundName = "Dig"

-- Order here is the order they appear in the picker, so the cheap ones lead.
RecipeConfig.Order = { "Bread", "Pancakes", "StrawberryShortcake", "PumpkinPie", "GranolaBar", "PumpkinSpiceLatte", "BerryCupcake", "CaramelApple" }

RecipeConfig.Recipes = {
	Bread = {
		DisplayName = "Bread",
		Output = "Bread",
		OutputAmount = 1,
		-- 60s. Doubled with the rest of the menu (v3.9), on top of the earlier 10 -> 30 that stopped
		-- bread out-earning every dessert: three flour and nothing else was pure flour throughput with
		-- no fruit and no garden behind it.
		CookSeconds = 60,
		Rarity = "Common",
		Ingredients = {
			{ Item = "Flour", Amount = 3 },
		},
	},

	Pancakes = {
		DisplayName = "Pancakes",
		Output = "Pancakes",
		OutputAmount = 2,
		-- 40s, doubled with the rest of the menu. Still the quickest dish, which is what makes it the
		-- one you set going while doing something else.
		CookSeconds = 40,
		Rarity = "Common",
		Ingredients = {
			{ Item = "Flour", Amount = 2 },
			{ Item = "Banana", Amount = 3 },
		},
	},

	-- The Bee Hive's sink. Discovery works in the player's favour here: the hive pays 5-10 honey a
	-- claim, so the first claim that lands 6 or more reveals this card on its own - which is how a
	-- new plot is supposed to introduce itself.
	StrawberryShortcake = {
		DisplayName = "Strawberry Shortcake",
		Output = "StrawberryShortcake",
		OutputAmount = 1,
		-- 120s. Doubled with the rest of the menu, on top of the earlier 35 -> 60 that stopped the RARE
		-- recipe out-earning the EPIC one that costs more and cooks as long. Six strawberries is a
		-- commitment and the clock should say so.
		CookSeconds = 120,
		Rarity = "Rare",
		Ingredients = {
			{ Item = "Flour", Amount = 4 },
			{ Item = "Strawberry", Amount = 6 },
		},
	},

	PumpkinPie = {
		DisplayName = "Pumpkin Pie",
		Output = "PumpkinPie",
		OutputAmount = 1,
		-- 120s, doubled with the rest of the menu. The longest cook in the game, which is what the
		-- deepest recipe should be.
		CookSeconds = 120,
		Rarity = "Epic",
		Ingredients = {
			{ Item = "Flour", Amount = 5 },
			{ Item = "Pumpkin", Amount = 4 },
			{ Item = "Apple", Amount = 2 },
		},
	},

	-- AUTUMN DISHES (v3.9.302). HONEY IS THE LIMIT on all four: the hive pays 5-10 every 5 minutes (twice
	-- that with Busy Bee), so the honey-heavy dishes are paced by the hive, not the stove. Priced on the
	-- same ladder as the rest - Bread 1,200 up to Pumpkin Pie 5,800 - by what goes into them.

	-- The cheap one. Acorns are plentiful now (per chop, 1-3), so it is mostly honey.
	GranolaBar = {
		DisplayName = "Granola Bar",
		Output = "GranolaBar",
		OutputAmount = 1,
		CookSeconds = 60,
		Rarity = "Common",
		Ingredients = {
			{ Item = "Acorn", Amount = 3 },
			{ Item = "Flour", Amount = 1 },
			{ Item = "Honey", Amount = 3 },
		},
	},

	-- Two pumpkins (450 each) carry it - the garden's crop, sweetened.
	PumpkinSpiceLatte = {
		DisplayName = "Pumpkin Spice Latte",
		Output = "PumpkinSpiceLatte",
		OutputAmount = 1,
		CookSeconds = 90,
		Rarity = "Rare",
		Ingredients = {
			{ Item = "Pumpkin", Amount = 2 },
			{ Item = "Honey", Amount = 3 },
			{ Item = "Acorn", Amount = 2 },
		},
	},

	-- The first four-ingredient dish (the card row shrinks to fit, KitchenController). Two jars of jam are
	-- most of its value.
	BerryCupcake = {
		DisplayName = "Berry Cupcake",
		Output = "BerryCupcake",
		OutputAmount = 1,
		CookSeconds = 120,
		Rarity = "Epic",
		Ingredients = {
			{ Item = "Jam", Amount = 2 },
			{ Item = "Berry", Amount = 2 },
			{ Item = "Flour", Amount = 1 },
			{ Item = "Honey", Amount = 1 },
		},
	},

	-- THE TOP AUTUMN DISH: the Jam recipe meant to beat both Jam (700) and Apple Juice (4,800), and Pumpkin
	-- Pie (5,800) too. The longest cook on the menu to match.
	CaramelApple = {
		DisplayName = "Caramel Apple",
		Output = "CaramelApple",
		OutputAmount = 1,
		CookSeconds = 150,
		Rarity = "Legendary",
		Ingredients = {
			{ Item = "Apple", Amount = 5 },
			{ Item = "Honey", Amount = 3 }, -- 5 -> 3 (v3.9.303): 5 was a whole hive claim per apple
			{ Item = "Jam", Amount = 2 },
		},
	},
}

-- Whether a player can currently AFFORD a recipe.
--
-- Separate from whether they KNOW it: being short of flour greys the COOK button, it does not seal
-- the card back up. Discovery is one-way.
function RecipeConfig.CanAfford(Name, GetAmount)
	local Recipe = RecipeConfig.Recipes[Name]
	if not Recipe or type(GetAmount) ~= "function" then
		return false
	end

	for _, Entry in ipairs(Recipe.Ingredients) do
		if (GetAmount(Entry.Item) or 0) < Entry.Amount then
			return false
		end
	end
	return true
end

-- Whether a recipe is KNOWN.
--
-- The single seam. Every caller asks this rather than reading the saved list directly, so a future
-- change - bought from the merchant, gated behind a plot, granted by a quest - happens here and
-- nowhere else.
function RecipeConfig.IsUnlocked(Name, Known)
	if not RecipeConfig.Recipes[Name] then
		return false
	end
	return (Known and Known[Name]) == true
end

-- Which recipes a player has just discovered, given what they hold.
--
-- Returns the newly discovered ones only, so the caller can announce them without having to work out
-- what changed.
function RecipeConfig.FindNewlyDiscovered(Known, GetAmount)
	local Discovered = {}
	for Name in pairs(RecipeConfig.Recipes) do
		if not (Known and Known[Name]) and RecipeConfig.CanAfford(Name, GetAmount) then
			Discovered[#Discovered + 1] = Name
		end
	end
	return Discovered
end

return RecipeConfig
