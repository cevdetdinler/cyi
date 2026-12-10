-- CodesConfig.luau
-- Redeemable codes and what they give.
--
-- WHY THIS IS A CONFIG AND NOT A LIVE FETCH
--   Timber 2 pulled its code list from a Trello card over HTTP every five minutes, with the API key
--   and token written into the URL in plain text. That buys the ability to add a code without
--   publishing - at the cost of a credential living in the source, a five-minute delay, and a hard
--   dependency where a failed fetch takes redeeming down until the server restarts. Codes ship with
--   updates anyway, and an update is when you announce one. If live codes are ever wanted, use
--   MessagingService or a DataStore-backed list rather than a third party.
--
-- SHAPE
--   ["CodeName"] = {
--       Rewards = { { Type = "Item", Name = "Fertilizer", Amount = 3 }, ... },
--       Uses = 5000,   -- optional. A GLOBAL cap across every player, counted in a DataStore.
--   }
--
--   Rewards use the same shape as RewardsConfig and are granted through
--   InventoryService.GrantRewards, so stack caps are respected and a full inventory refuses the
--   whole code rather than granting half of it.
--
-- CODES ARE MATCHED CASE-INSENSITIVELY. Players type them by hand off a video; "timber" and
-- "TIMBER" both work. Keep the keys here in the casing you want shown publicly.

local CodesConfig = {}

CodesConfig.Codes = {
	["Comeback"] = {
		Rewards = {
			{ Type = "Currency", Name = "Cash", Amount = 2500 },
		},
	},
	["SuperSecretCode"] = {
		Rewards = {
			-- The gold one [Marc, v3.9.136]. Drinking it turns the 20 nearest whole nodes to gold -
			-- ItemCatalog.GoldPotion.Use, ActionId GildNearbyNodes, handled in InventoryService.
			--
			-- The most valuable thing any code gives, which is the point of the one nobody is told about.
			-- Legendary, and the only other ways to get one are a meteor drop and a rewards-track day.
			--
			-- WORTH KNOWING BEFORE ADVERTISING IT: gilding works on the DRINKER'S OWN Land and refuses if
			-- they have no character or no plot, so somebody who redeems this while standing on a friend's
			-- island gets the potion now and the gold when they go home. That is the potion's rule, not the
			-- code's.
			{ Type = "Item", Name = "GoldPotion", Amount = 1 },
		},
	},
	-- Update 3's decorations code (v3.9.555) [Marc: "can you add a code to the game \"D3COR\" for 1,000 gems"].
	["D3COR"] = {
		Rewards = {
			{ Type = "Currency", Name = "Gems", Amount = 1000 },
		},
	},
}

-- Codes that USED to work. Listed rather than deleted so a player typing an old one is told it
-- expired instead of being told it never existed - deleting the entry gives the wrong message.
CodesConfig.Expired = {
	-- "OldCode",
}

-- The longest a submitted code may be. Anything longer is rejected without a DataStore read.
CodesConfig.MaxLength = 40

-- Global-use counters live here. Changing the name resets every counted code back to zero.
CodesConfig.UsesDataStoreName = "CodeUses_v1"

-- THE LOOT BANNER A SUCCESSFUL REDEEM PUTS UP (v3.9.147), the same one the gifts, the group chest,
-- the follow chest and the starter pack use. Matches FollowChestConfig's pair by name on purpose.
--
-- DELIBERATELY UNSET, so the banner keeps its authored "Loot!" heading - the SAME thing a gift shows
-- [Marc, v3.9.150: "yk how I get gifts and it shows the rewards down there with 'LOOT!' and the
-- rewards exactly that's what i want"]. PlayLoot restores the authored text whenever the title is nil,
-- so leaving this out is what makes a code read identically to a gift rather than nearly like one.
--
-- Set it to a string here if a code should ever announce itself differently; nothing else changes.
-- CodesConfig.LootTitle = "Code Redeemed!"
CodesConfig.LootHoldSeconds = 5

-- Every reply the player can see, in one place. The client prints these on the button as-is.
CodesConfig.Messages = {
	Success = "Redeemed!",
	Invalid = "Invalid code",
	Expired = "Code expired",
	AlreadyUsed = "Already used",
	Empty = "Enter a code",
	Full = "Inventory full",
	UsedUp = "All uses claimed",
	Unavailable = "Try again in a moment",
	Idle = "Redeem!",
}

return CodesConfig
