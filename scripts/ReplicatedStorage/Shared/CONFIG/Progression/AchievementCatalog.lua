-- AchievementCatalog.lua
-- Per-game achievement definitions.
--
-- Each achievement is a LADDER of stages. You climb one at a time: finish a stage, claim it, and the
-- next appears with a bigger target. So one entry here is a long-running goal rather than a single
-- tick, and adding a stage extends it without touching anything else.
--
-- Progress carries over on claim - AchievementManager subtracts the target rather than zeroing - so
-- overshooting a stage is never wasted.
--
-- Rewards are ITEM NAMES from ItemCatalog, granted through InventoryManager.GiveItem. Cash is an item
-- like any other.
--
-- Structure:
--   AchievementName = {
--   	DisplayName = "...",
--   	Description = "...",
--   	Stages = {
--   		{ Needed = 10, Rewards = { Cash = 500 }, Currencies = { Cash = true } },
--   	},
--   }

local AchievementCatalog = {}

-- The unlock banner is the same for EVERY achievement: one icon, one sound. A per-achievement
-- icon would mean twelve images for something that shows for three seconds, and the Icon field
-- on each definition already covers the menu card.
AchievementCatalog.BannerIcon = "rbxassetid://94194214000720"
AchievementCatalog.BannerSoundName = "Positive_Notify"

-- The icon shown on a CASH reward tile.
--
-- Taken from the wallet bar's own CashHold rather than the merchant's sell pop, which turned out to
-- be an old log image - so every reward tile was showing a log.
AchievementCatalog.CurrencyIcon = "rbxassetid://94302028312083"

-- Per-currency reward tile icons (v3.9.232). Anything not listed falls back to CurrencyIcon.
AchievementCatalog.CurrencyIcons = {
	Cash = "rbxassetid://94302028312083",
	Gems = "rbxassetid://111201659987970",
}

-- THE TARGETS WERE NEVER SET AGAINST A CREW OF WORKERS (v3.8.47, second pass). The Needed values date
-- from before workers automated gathering, so the ladders that a worker can advance FOR you finished
-- in minutes: a level 5 crew fells roughly 60 trees a minute, which retired the 1,000-tree final stage
-- of Lumberjack in under twenty minutes and did the same to Prospector. The sawmill converts a whole
-- stack in one press, so Craftsman's 250 was over before the player noticed it existed.
--
-- Rules used, so a new ladder can be added consistently:
--   * A ladder a WORKER can advance needs targets an order of magnitude bigger than a hand-played one.
--   * The last stage of any ladder should be the work of the WHOLE game, not of one session.
--   * A ladder measuring something the player must do BY HAND (cooking, planting, buying plots) keeps
--     human-sized numbers, because nothing else is going to move it.
-- Ladders driven by spawn rates rather than by effort - Lucky Blocks, Totems, Gold Trees - are left
-- alone: their pace is set in their own configs, not here.

-- FIRST STAGES PAY AN ITEM AS WELL AS CASH, AND PAY MORE OF BOTH (v3.8.88).
--
-- Marc: "make the early early rewards good but then nerf them later on... or keep them steady", and
-- "achievemnts can be smth else + cash etc". Both are done here, and the second is what makes the
-- first work.
--
-- THE NERF IS RELATIVE, NOT ABSOLUTE. Nothing below stage 2 moved. The early stages roughly doubled
-- and the late ones were left exactly as v3.8.47 authored them, so the ladder still climbs - it just
-- climbs from a higher first rung. Cutting late payouts outright would have been the wrong reading of
-- "nerf later": a 20,000 stage that takes 25,000 trees is already a smaller reward per hour than a 800
-- stage that takes two minutes, which is the shape wanted.
--
-- WHY THE ITEMS MATTER MORE THAN THE CASH HERE. After the v3.8.88 opening rebalance a new player's
-- first ten minutes cost almost NO cash - the whole stone lane is paid in logs and planks - so cash
-- alone at stage 1 was a reward with nothing to spend it on. An item is useful the second it lands:
-- Fertilizer is instant regrow, which is straightforwardly more chopping, and chopping is the entire
-- opening. Every item named below was checked against ItemCatalog; a name that is not in it is granted
-- silently as nothing, so do not add one from memory.
--
-- AchievementManager iterates every key in Rewards and routes anything listed in Currencies to the
-- wallet instead of the bag, so "Cash plus an item" needs no code - only this table.
--
-- REWARD CURVE (v3.8.47). Every one of the 42 stages paid a flat 500 Cash, so the whole system was
-- worth 21,000 - about one plateau plot - and the last stage of a ladder paid the same as the first,
-- which made finishing one pointless.
--
-- Each ladder now climbs roughly 3-4x a stage, and the ladders are priced against WHEN they finish
-- rather than all alike: chopping and selling start early and stay modest, cooking and the garden pay
-- more because their stations are plateau unlocks, and Playtime is the outlier because its last stage
-- is fifty hours. About 304,000 across everything, which is a real faucet next to the ~1.05M of plot
-- costs without ever being the main one.

AchievementCatalog.Definitions = {
	-- CHOPPING -----------------------------------------------------------------------------------
	TreesFelled = {
		DisplayName = "Lumberjack",
		Description = "Fell trees on your island.",
		Icon = "rbxassetid://76090984770875",
		-- A LUMBERJACK CREW FELLS ~60 TREES A MINUTE at level 5, so the old 1,000 final stage was under
		-- twenty minutes of idling. 25,000 is the ladder the whole game climbs.
		Stages = {
			-- 25 trees is about two minutes in, so this is the first achievement most players ever finish -
			-- and Fertilizer is the best possible thing to hand a brand new chopper, since instant regrow
			-- means the three trees on "0,0" stop being the ceiling for half a minute.
			{ Needed = 25, Rewards = { Cash = 800, Fertilizer = 2 }, Currencies = { Cash = true } },
			{ Needed = 250, Rewards = { Cash = 2500, ResourcePotion1 = 1 }, Currencies = { Cash = true } },
			{ Needed = 2500, Rewards = { Cash = 6000 }, Currencies = { Cash = true } },
			{ Needed = 25000, Rewards = { Cash = 20000 }, Currencies = { Cash = true } },
		},
	},

	-- MINING -------------------------------------------------------------------------------------
	RocksMined = {
		DisplayName = "Prospector",
		Description = "Mine rocks for stone and ore.",
		Icon = "rbxassetid://92041211246071",
		-- Miners are capped at 5 like lumberjacks but there is far less rock on the island than tree, so
		-- this climbs to two thirds of Lumberjack rather than matching it.
		Stages = {
			-- Lands moments after the player first reaches stone, which is now the two minute mark.
			{ Needed = 25, Rewards = { Cash = 1000, StrengthPotion1 = 1 }, Currencies = { Cash = true } },
			{ Needed = 200, Rewards = { Cash = 3000, Fertilizer = 2 }, Currencies = { Cash = true } },
			{ Needed = 1800, Rewards = { Cash = 7000 }, Currencies = { Cash = true } },
			{ Needed = 16000, Rewards = { Cash = 22000 }, Currencies = { Cash = true } },
		},
	},

	-- FARMING ------------------------------------------------------------------------------------
	CropsHarvested = {
		DisplayName = "Green Fingers",
		Description = "Harvest crops from the garden.",
		Icon = "rbxassetid://76892911736617",
		Stages = {
			-- SEEDS ARE THE RIGHT ITEM HERE AND NOWHERE EARLIER. The garden is on "0,6", a plateau plot,
			-- so a seed handed out in the first hour has no bed to go in - but a player who has just
			-- harvested five crops owns the garden by definition, and seeds are its running cost.
			{ Needed = 5, Rewards = { Cash = 1200, WheatSeed = 12 }, Currencies = { Cash = true } },
			{ Needed = 25, Rewards = { Cash = 3000, StrawberrySeed = 10 }, Currencies = { Cash = true } },
			{ Needed = 100, Rewards = { Cash = 7500 }, Currencies = { Cash = true } },
			{ Needed = 500, Rewards = { Cash = 24000 }, Currencies = { Cash = true } },
		},
	},

	-- COOKING ------------------------------------------------------------------------------------
	DishesCooked = {
		DisplayName = "Island Chef",
		Description = "Cook dishes at the cooking station.",
		Icon = "rbxassetid://120806682002972",
		Stages = {
			{ Needed = 3, Rewards = { Cash = 1500, ResourcePotion2 = 1 }, Currencies = { Cash = true } },
			{ Needed = 15, Rewards = { Cash = 3000 }, Currencies = { Cash = true } },
			{ Needed = 60, Rewards = { Cash = 10000 }, Currencies = { Cash = true } },
			{ Needed = 250, Rewards = { Cash = 30000 }, Currencies = { Cash = true } },
		},
	},

	-- TRADING ------------------------------------------------------------------------------------
	ItemsSold = {
		DisplayName = "Merchant's Friend",
		Description = "Sell goods to the merchant.",
		Icon = "rbxassetid://99914133300323",
		Stages = {
			-- Counted per ITEM sold, and a merchant trip is a whole stack of planks - so these run high.
			-- A DiscountTag is the thematically right item on the selling ladder, and it is the one power
			-- whose value scales with how much shopping the player was going to do anyway.
			{ Needed = 50, Rewards = { Cash = 600, DiscountTag = 2 }, Currencies = { Cash = true } },
			{ Needed = 600, Rewards = { Cash = 1200 }, Currencies = { Cash = true } },
			{ Needed = 6000, Rewards = { Cash = 4500 }, Currencies = { Cash = true } },
			{ Needed = 50000, Rewards = { Cash = 15000 }, Currencies = { Cash = true } },
		},
	},

	-- PROCESSING ---------------------------------------------------------------------------------
	ItemsProcessed = {
		DisplayName = "Craftsman",
		Description = "Turn raw materials into goods at the machines.",
		Icon = "rbxassetid://136081497928784",
		-- COUNTED PER ITEM CONVERTED, and one press of the sawmill converts the player's whole stack - so
		-- 250 was a couple of visits. Gains a fourth stage: with 11 machines on the island this is the
		-- ladder that tracks actually running the place, and it deserves somewhere to go.
		Stages = {
			{ Needed = 50, Rewards = { Cash = 600, Fertilizer = 1 }, Currencies = { Cash = true } },
			{ Needed = 500, Rewards = { Cash = 1200 }, Currencies = { Cash = true } },
			{ Needed = 5000, Rewards = { Cash = 5000 }, Currencies = { Cash = true } },
			{ Needed = 40000, Rewards = { Cash = 18000 }, Currencies = { Cash = true } },
		},
	},

	-- EXPANSION ----------------------------------------------------------------------------------
	PlotsUnlocked = {
		DisplayName = "Landowner",
		Description = "Expand your island.",
		Icon = "rbxassetid://124962429483755",
		Stages = {
			-- THERE ARE 125 BUYABLE PLOTS. Stopping at 25 retired the ladder a fifth of the way through the
			-- island, on the one thing the whole game is about. Gains a fourth stage, and the last one is
			-- every plot in Grasslands plus a good share of the Forest.
			-- Five plots is roughly the stone lane, so this one fires at about two minutes too.
			{ Needed = 5, Rewards = { Cash = 500, Fertilizer = 2 }, Currencies = { Cash = true } },
			{ Needed = 20, Rewards = { Cash = 2500, PhoneAWorker = 2 }, Currencies = { Cash = true } },
			{ Needed = 55, Rewards = { Cash = 8000 }, Currencies = { Cash = true } },
			{ Needed = 100, Rewards = { Cash = 30000 }, Currencies = { Cash = true } },
		},
	},

	-- GOLD ---------------------------------------------------------------------------------------
	GoldTreesFelled = {
		DisplayName = "Midas Touch",
		Description = "Chop golden trees.",
		Icon = "rbxassetid://74373248826916",
		Stages = {
			{ Needed = 10, Rewards = { Cash = 1000, LuckyButton = 1 }, Currencies = { Cash = true } },
			{ Needed = 50, Rewards = { Cash = 3000 }, Currencies = { Cash = true } },
			{ Needed = 125, Rewards = { Cash = 12000 }, Currencies = { Cash = true } },
		},
	},

	-- LUCK ---------------------------------------------------------------------------------------
	LuckyBlocksDestroyed = {
		DisplayName = "Lucky",
		Description = "Destroy lucky blocks.",
		Icon = "rbxassetid://123475857147427",
		Stages = {
			{ Needed = 5, Rewards = { Cash = 700, LuckyButton = 1 }, Currencies = { Cash = true } },
			{ Needed = 25, Rewards = { Cash = 2000 }, Currencies = { Cash = true } },
			{ Needed = 100, Rewards = { Cash = 8000 }, Currencies = { Cash = true } },
		},
	},

	TotemsDestroyed = {
		DisplayName = "The Totem's Curse",
		Description = "Destroy totems.",
		Icon = "rbxassetid://117531443908563",
		Stages = {
			{ Needed = 3, Rewards = { Cash = 1000, LuckyButton = 1 }, Currencies = { Cash = true } },
			{ Needed = 15, Rewards = { Cash = 2500 }, Currencies = { Cash = true } },
			{ Needed = 60, Rewards = { Cash = 10000 }, Currencies = { Cash = true } },
		},
	},

	-- GATHERING ----------------------------------------------------------------------------------
	FruitCollected = {
		DisplayName = "Going Bananas",
		Description = "Collect fruit from around the island.",
		Icon = "rbxassetid://129158739336180",
		Stages = {
			-- 12% a felled tree, so a working crew brings in ~7 a minute. Left human-scaled at the bottom
			-- and stretched at the top to match.
			{ Needed = 25, Rewards = { Cash = 700, LuckyButton = 2 }, Currencies = { Cash = true } },
			{ Needed = 250, Rewards = { Cash = 2000 }, Currencies = { Cash = true } },
			{ Needed = 2000, Rewards = { Cash = 9000 }, Currencies = { Cash = true } },
		},
	},

	-- FISHING, ENCHANTMENTS, POTIONS, EVENTS (v3.9.232) --------------------------------------------
	-- All four are things the player does BY HAND, so they keep human-sized targets (see the rules at
	-- the top). Gem rewards where it fits: Gems are the fishing/enchantment currency.

	-- Every FISH landed (loot catches like potions do not count). ~6 catches a minute, so the stages
	-- are roughly 5 minutes, half an hour, two hours and seven hours of fishing.
	FishCaught = {
		DisplayName = "Fisherman",
		Description = "Catch fish.",
		Icon = "rbxassetid://90151120271321",
		Stages = {
			{ Needed = 25, Rewards = { Gems = 50, ResourcePotion1 = 1 }, Currencies = { Gems = true } },
			{ Needed = 150, Rewards = { Gems = 200 }, Currencies = { Gems = true } },
			{ Needed = 750, Rewards = { Gems = 750 }, Currencies = { Gems = true } },
			{ Needed = 2500, Rewards = { Gems = 2500 }, Currencies = { Gems = true } },
		},
	},

	-- Potions DRUNK from the inventory. Paid in potions, so it feeds itself.
	PotionsUsed = {
		DisplayName = "Taking a Sip",
		Description = "Drink potions.",
		Icon = "rbxassetid://124754458171194",
		Stages = {
			{ Needed = 5, Rewards = { Cash = 1000, ResourcePotion1 = 2 }, Currencies = { Cash = true } },
			{ Needed = 25, Rewards = { Cash = 3000, StrengthPotion2 = 1 }, Currencies = { Cash = true } },
			{ Needed = 100, Rewards = { Cash = 8000, ResourcePotion2 = 2 }, Currencies = { Cash = true } },
			{ Needed = 300, Rewards = { Cash = 20000, GoldPotion = 1 }, Currencies = { Cash = true } },
		},
	},

	-- Events BEATEN: the Magic Mega Tree felled with you helping (at least its minimum hits), or a
	-- Meteor Shower fully completed (the consolation payout does not count).
	EventsBeaten = {
		DisplayName = "Event Attender",
		Description = "Beat events like the Magic Mega Tree and Meteor Showers.",
		Icon = "rbxassetid://75463302125293", -- the meteor, from the Meteor Shower event bar
		Stages = {
			{ Needed = 1, Rewards = { Cash = 2000, Gems = 50 }, Currencies = { Cash = true, Gems = true } },
			{ Needed = 5, Rewards = { Gems = 250 }, Currencies = { Gems = true } },
			{ Needed = 15, Rewards = { Gems = 750, MagicProcessingPotion = 1 }, Currencies = { Gems = true } },
			{ Needed = 40, Rewards = { Gems = 2000, Cash = 25000 }, Currencies = { Cash = true, Gems = true } },
		},
	},

	-- DECORATING (v3.9.539) ------------------------------------------------------------------------
	-- The most decorations ever standing on your island at once. A HIGH-WATER MARK, not a count of placements, so
	-- picking a piece up and putting it down again earns nothing (DecorationService keeps the record). Done by
	-- hand, so human-sized targets; paid in Gems because Gems are what decorations cost - the first stage alone
	-- buys a couple more pieces. The last stage is a fully decorated island, near the 500 cap.
	DecorationsPlaced = {
		DisplayName = "Making The Island Home",
		Description = "Decorate your island.",
		Icon = "rbxassetid://108363597827601", -- the Decor button on the HUD
		-- NEEDED IS PER STAGE: progress carries over on claim (the manager subtracts the target), so these
		-- add up to 1, 10, 50, 150 and 300 decorations standing at once - under the 500 cap.
		Stages = {
			{ Needed = 1, Rewards = { Gems = 50 }, Currencies = { Gems = true } },
			{ Needed = 9, Rewards = { Gems = 150 }, Currencies = { Gems = true } },
			{ Needed = 40, Rewards = { Gems = 500 }, Currencies = { Gems = true } },
			{ Needed = 100, Rewards = { Gems = 1500 }, Currencies = { Gems = true } },
			{ Needed = 150, Rewards = { Gems = 4000 }, Currencies = { Gems = true } },
		},
	},

	-- TIME ---------------------------------------------------------------------------------------
	-- Measured in MINUTES rather than seconds: a stage of 3600 reads as a mistake, where 60 reads as
	-- an hour. TotalPlaytime is already in the save template, so this has something to advance from.
	Playtime = {
		DisplayName = "Veteran",
		Description = "Spend time on the island.",
		Icon = "rbxassetid://98566330795157",
		Stages = {
			-- The one ladder priced by the CLOCK rather than by a tier: 600 minutes is ten hours and 3,000 is
			-- fifty, so its last stage is the largest single achievement payout in the game by a distance.
			{ Needed = 30, Rewards = { Cash = 1500, StrengthPotion1 = 1 }, Currencies = { Cash = true } },
			{ Needed = 120, Rewards = { Cash = 3500 }, Currencies = { Cash = true } },
			{ Needed = 600, Rewards = { Cash = 15000 }, Currencies = { Cash = true } },
			{ Needed = 3000, Rewards = { Cash = 60000 }, Currencies = { Cash = true } },
		},
	},
}

return AchievementCatalog
