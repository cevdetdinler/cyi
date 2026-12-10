-- MysteryShopConfig.luau
-- The Mystery Shop on plot 3,4: opens for ten minutes at the top of every hour with three items drawn
-- from a pool, and shuts again.
--
-- EVERY SERVER SEES THE SAME THREE. The schedule and the draw are both derived from os.time(), never
-- rolled - so two players in different servers comparing notes see the same shop, and a player who
-- rejoins does not reroll it. That is the whole reason the rotation is computed rather than stored.
--
-- Used by:
--   Server.GAME.Shop.MysteryShopService
--   Client.GAME.Shop.MysteryShopController

local MysteryShopConfig = {}

MysteryShopConfig.Enabled = true

-- WORLD
MysteryShopConfig.PlotCoords = "3,4"
MysteryShopConfig.ModelName = "MosMysteryShop"
MysteryShopConfig.ShutterName = "SHUTTER"
MysteryShopConfig.BarrierName = "BARRIER"
MysteryShopConfig.VisualPartName = "Visual"

-- THE SHOPKEEPER.
--
-- Her own published idle, not the shared worker one.
--
-- The AnimSaves model on her rig is the KeyframeSequence it was authored from - an editor save, which
-- cannot be played. This is the uploaded version of it.
MysteryShopConfig.NpcName = "MO"
MysteryShopConfig.NpcIdleAnimationId = "rbxassetid://72973315711817"

-- How far she steps back into the shop while the shutter is down.
--
-- She stands 1.14 studs from the shutter plane, which is less than she is deep - so with the shutter
-- closed her shoulders poked through it. Moved rather than hidden, because the shutter is authored
-- semi-transparent and an NPC blinking out of existence would read worse than one standing back.
MysteryShopConfig.NpcClosedInset = 3
MysteryShopConfig.NpcMoveSeconds = 0.9

-- SCHEDULE, in seconds past the hour.
--
-- Open at :00, shut at :10. Derived from os.time() % 3600 rather than a timer, so it cannot drift, it
-- survives a server restart, and a server that has been up for nine hours agrees with one that just
-- started.
-- These ARE the shipping values. To watch the whole loop in a minute and a half while testing, set
-- CycleSeconds 90 and OpenSeconds 60 - and put them back before release.
--
-- The cycle length is a config number rather than a hardcoded 3600, so testing is ONE edit and the
-- schedule and the draw cannot drift apart - both read this.
MysteryShopConfig.CycleSeconds = 3600
MysteryShopConfig.OpenAtSecond = 0
MysteryShopConfig.OpenSeconds = 600

-- SHUTTER
MysteryShopConfig.ShutterFadeSeconds = 1.2
MysteryShopConfig.VisualFadeSeconds = 0.8
-- The pad's authored transparency when the shop is OPEN. The decal on it is what the player sees.
MysteryShopConfig.VisualOpenTransparency = 0
-- And while it is SHUT (v3.9.411): faded rather than hidden, so the OPENS IN clock above it has a pad to sit on.
-- 1 hides it completely, as before.
MysteryShopConfig.VisualClosedTransparency = 0.6
-- How far away (studs, from the camera) the OPENS IN / CLOSES IN clock above the pad can be read (v3.9.413).
MysteryShopConfig.PadClockMaxDistance = 60

-- THE POOL.
--
-- Three are drawn per hour. Anything here must exist in ItemCatalog, and the service warns at startup
-- about any that do not rather than failing silently at draw time.
--
-- Price is what it costs in cash. Stock is how many one player may buy this hour.
MysteryShopConfig.Pool = {

	-- The first item actually exclusive to this shop. A fourth entry also means the draw finally
	-- ROTATES - with three in the pool and three drawn it was showing the same three every cycle.
	{ Item = "LuckyButton", Price = 4500, Stock = 1 },
	{ Item = "PhoneAWorker", Price = 3500, Stock = 2 },

	-- The strength tiers. Priced steeply per minute rather than flat, so the higher tiers are a
	-- genuine treat to find rather than just the same potion in bulk - III is five times the duration
	-- of I for roughly nine times the price.
	{ Item = "StrengthPotion1", Price = 1200, Stock = 3, Group = "Strength" },
	{ Item = "StrengthPotion2", Price = 4000, Stock = 2, Group = "Strength" },
	{ Item = "StrengthPotion3", Price = 11000, Stock = 1, Group = "Strength" },

	-- Resource tiers, cheaper than the strength ones at the same duration: +1 a hit is a steady trickle
	-- where one-hit felling changes how fast the island can be worked at all.
	{ Item = "ResourcePotion1", Price = 800, Stock = 3, Group = "Resource" },
	{ Item = "ResourcePotion2", Price = 2600, Stock = 2, Group = "Resource" },
	{ Item = "ResourcePotion3", Price = 9000, Stock = 1, Group = "Resource" },

	-- Fish Finder (v3.9.249): 60s of doubled fishing luck. Rare (from ItemCatalog), up to 3 an hour.
	-- Priced between the tier-I and tier-II potions: one minute of better odds is a nice boost for a
	-- fishing session, not a game-changer.
	{ Item = "FishFinder", Price = 2500, Stock = 3 },
}

MysteryShopConfig.SlotCount = 3

-- Same currency the merchant uses. Named rather than hardcoded, so a rename lands in one place.
MysteryShopConfig.Currency = "Cash"

-- UI
MysteryShopConfig.MenuName = "MysteryShopMenu"
MysteryShopConfig.CardTemplateName = "CardTemplate"
MysteryShopConfig.ClosedMessage = "The Mystery Shop is closed"

-- BANNER, matching the plot-unlock one.
MysteryShopConfig.BannerTitle = "MYSTERY SHOP"
MysteryShopConfig.BannerOpenText = "OPEN"
MysteryShopConfig.BannerName = "MysteryShopBanner"
-- Left empty so the cloned banner keeps the plot icon until there is art for it.
MysteryShopConfig.BannerIcon = ""
-- 5.6s, so the banner outlives the MysteryPopUp sting (5.43s) rather than vanishing under it.
MysteryShopConfig.BannerSeconds = 5.6

-- SOUNDS
-- Played WITH THE BANNER rather than at the moment the shop opens.
--
-- Those are the same second today, but the banner queues behind any plot or biome unlock that is
-- already showing - so tying the sound to the banner keeps them together if it ever waits its turn.
MysteryShopConfig.BannerSoundName = "MysteryPopUp"
-- Nothing extra at open: the banner sting covers it, and two at once muddied each other.
MysteryShopConfig.OpenSoundName = ""
MysteryShopConfig.BuySoundName = "Purchase1"

-- Fireworks on a successful buy, the same shared effect the merchant uses.
MysteryShopConfig.BuyFireworkCount = 3
MysteryShopConfig.BuyFireworkSpread = 7

-- SAVED STATE: what the player has already bought this hour, as { Hour = <n>, Bought = { Item = n } }.
-- Stamped with the hour so it clears itself on rotation rather than needing a sweep.
MysteryShopConfig.StoreKey = "MysteryShop"

-- Which hour we are in. The draw is seeded from this, so it is the one number that decides everything.
-- Which cycle we are in. The draw is seeded from this, so it is the one number that decides everything.
function MysteryShopConfig.GetCycleIndex(Now)
	return math.floor((tonumber(Now) or os.time()) / MysteryShopConfig.CycleSeconds)
end

-- Seconds since this cycle began.
function MysteryShopConfig.SecondsIntoCycle(Now)
	return (tonumber(Now) or os.time()) % MysteryShopConfig.CycleSeconds
end

function MysteryShopConfig.IsOpen(Now)
	local Into = MysteryShopConfig.SecondsIntoCycle(Now)
	return Into >= MysteryShopConfig.OpenAtSecond
		and Into < (MysteryShopConfig.OpenAtSecond + MysteryShopConfig.OpenSeconds)
end

-- Seconds until the shop next changes state, so the client can show one countdown for both.
function MysteryShopConfig.SecondsUntilChange(Now)
	local Into = MysteryShopConfig.SecondsIntoCycle(Now)
	local CloseAt = MysteryShopConfig.OpenAtSecond + MysteryShopConfig.OpenSeconds
	if MysteryShopConfig.IsOpen(Now) then
		return CloseAt - Into
	end
	return (MysteryShopConfig.CycleSeconds - Into) + MysteryShopConfig.OpenAtSecond
end

-- The three items for a given hour.
--
-- DETERMINISTIC: seeded only from the hour index, so every server and every player computes the same
-- three without anything being replicated or stored. A shuffle using math.random would give each
-- server its own answer.
--
-- A local generator rather than math.randomseed, because seeding the global one would disturb every
-- other random draw in the game - fruit, lucky blocks, worker pathing - once an hour.
function MysteryShopConfig.GetOfferedItems(Now)
	local Cycle = MysteryShopConfig.GetCycleIndex(Now)
	local Generator = Random.new(Cycle)

	local Bag = {}
	for Index, Entry in ipairs(MysteryShopConfig.Pool) do
		Bag[Index] = Entry
	end

	-- Fisher-Yates on the copy, then walk it from the front.
	for Index = #Bag, 2, -1 do
		local Swap = Generator:NextInteger(1, Index)
		Bag[Index], Bag[Swap] = Bag[Swap], Bag[Index]
	end

	-- ONE PER GROUP.
	--
	-- The potions are three tiers of the same thing, and drawing two of them wastes a slot on a
	-- strictly worse version of something already on the shelf - a Strength I beside a Strength III is
	-- not a choice, it is a mistake waiting to be made. Items with no Group are unlimited.
	--
	-- SKIPPED rather than re-rolled: walking the shuffled bag and passing over a group already taken
	-- keeps the result a pure function of the cycle, which is what makes every server agree. Re-rolling
	-- would need a loop that might never terminate on a pool made mostly of one family.
	local Offered = {}
	local UsedGroups = {}
	for _, Entry in ipairs(Bag) do
		if #Offered >= MysteryShopConfig.SlotCount then
			break
		end
		if Entry.Group == nil or not UsedGroups[Entry.Group] then
			if Entry.Group ~= nil then
				UsedGroups[Entry.Group] = true
			end
			table.insert(Offered, Entry)
		end
	end

	-- Fewer than SlotCount is possible if the groups exhaust the pool. The shop shows what it can
	-- rather than padding with a duplicate.
	return Offered
end

return MysteryShopConfig
