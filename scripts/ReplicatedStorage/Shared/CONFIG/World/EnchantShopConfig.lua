-- EnchantShopConfig
-- The Enchantments shop on plot 2,8: an NPC selling enchantments for Gems.
--
-- STATUS (v3.9.224): live. A "Shop" prompt on the shopkeeper opens GameUI.EnchantShopMenu, which lists
-- EnchantmentConfig.List and sells for Gems through EnchantmentService.
--
-- Read by: Client.GAME.Shop.EnchantShopController

local EnchantShopConfig = {}

EnchantShopConfig.Enabled = true

-- Where it lives on the player's plot: workspace.GAME.Plots.<Player>.Land.<PlotCoords>.<NpcName>
EnchantShopConfig.PlotCoords = "2,8"
EnchantShopConfig.NpcName = "NPC"

EnchantShopConfig.MenuName = "EnchantShopMenu"
EnchantShopConfig.CardTemplateName = "CardTemplate"

-- The prompt on the shopkeeper that opens the menu.
EnchantShopConfig.PromptActionText = "Shop"
EnchantShopConfig.PromptObjectText = "Enchantments"
EnchantShopConfig.PromptDistance = 10

-- Played on a successful buy (SoundService.SFX).
EnchantShopConfig.BuySoundName = "Upgrade_X"

-- The tile part holding the ProximityPrompt that opens the menu (a copy of the garden's prompt).
EnchantShopConfig.PromptPartName = "EnchantPrompt"

-- ---------------------------------------------------------------------------------------------
-- THE ROTATION (v3.9.226): the shelf rerolls every RestockSeconds, like the merchant.
-- ---------------------------------------------------------------------------------------------
--
-- COMPUTED, NOT STORED. The cycle is the server-clock time divided by RestockSeconds, and the offers
-- are picked by a Random seeded with that cycle number - so every client and the server work out the
-- SAME shelf on their own, with nothing to replicate or save. The server re-derives it on every buy,
-- so a client cannot buy something that is not on the shelf.
--
-- Everyone in every server sees the same shelf at the same time.
EnchantShopConfig.RestockSeconds = 25 * 60
EnchantShopConfig.OffersPerCycle = 3
-- How likely each rarity is to land on the shelf (relative). Rarer ones show up less often.
EnchantShopConfig.RarityWeights = {
	Common = 50,
	Rare = 30,
	Epic = 12,
	Legendary = 6,
	Mythic = 2,
}
-- Changing this reshuffles every future shelf without touching the timing.
EnchantShopConfig.Seed = 7331

-- STOCK (v3.9.260): how many of each offer ONE PLAYER may buy per restock, by rarity. The card counts
-- DOWN to 0 and then shows SOLD OUT until the shelf rolls. Tracked per player per cycle on the
-- profile (StoreKey), the Mystery Shop's way - a stale cycle simply reads as a full shelf. Robux buys
-- are not limited by it.
EnchantShopConfig.StockByRarity = {
	Common = 3,
	Rare = 2,
	Epic = 1,
	Legendary = 1,
	Mythic = 1,
}
EnchantShopConfig.StoreKey = "EnchantShopBought"
-- Player attribute the server mirrors this cycle's purchases onto: "<Cycle>|Id:n,Id:n".
EnchantShopConfig.BoughtAttribute = "EnchantShopBought"

local EnchantmentConfig = require(script.Parent.Parent:WaitForChild("Content"):WaitForChild("EnchantmentConfig"))

-- How many of this enchantment one player may buy per restock (StockByRarity, above).
function EnchantShopConfig.GetStock(Id)
	local Entry = EnchantmentConfig.Get(Id)
	return Entry and (EnchantShopConfig.StockByRarity[Entry.Rarity] or 1) or 0
end

function EnchantShopConfig.GetCycle(Now)
	return math.floor((tonumber(Now) or 0) / EnchantShopConfig.RestockSeconds)
end

function EnchantShopConfig.SecondsUntilRestock(Now)
	local Period = EnchantShopConfig.RestockSeconds
	return Period - ((tonumber(Now) or 0) % Period)
end

-- The enchantment ids on the shelf for a cycle, in shelf order. Weighted by rarity, no repeats.
function EnchantShopConfig.GetOffers(Cycle)
	local Generator = Random.new(EnchantShopConfig.Seed + (tonumber(Cycle) or 0) * 7919)
	local Pool = {}
	for _, Entry in ipairs(EnchantmentConfig.List) do
		table.insert(Pool, Entry)
	end

	local Picked = {}
	local Count = math.min(EnchantShopConfig.OffersPerCycle, #Pool)
	for _ = 1, Count do
		local Total = 0
		for _, Entry in ipairs(Pool) do
			Total += EnchantShopConfig.RarityWeights[Entry.Rarity] or 1
		end
		local Roll = Generator:NextNumber() * Total
		for Index, Entry in ipairs(Pool) do
			Roll -= EnchantShopConfig.RarityWeights[Entry.Rarity] or 1
			if Roll <= 0 or Index == #Pool then
				table.insert(Picked, Entry.Id)
				table.remove(Pool, Index)
				break
			end
		end
	end
	return Picked
end

-- Is this enchantment on the shelf right now? A few seconds of grace across a restock, so a click that
-- left just before the timer hit zero is not refused.
function EnchantShopConfig.IsOffered(Id, Now)
	local Cycle = EnchantShopConfig.GetCycle(Now)
	if table.find(EnchantShopConfig.GetOffers(Cycle), Id) then
		return true
	end
	local Elapsed = (tonumber(Now) or 0) % EnchantShopConfig.RestockSeconds
	return Elapsed < 5 and table.find(EnchantShopConfig.GetOffers(Cycle - 1), Id) ~= nil
end

-- The shopkeeper: Roblox's own R15 idle on a loop, with a wave every WaveEverySeconds.
-- Both are Roblox-owned, so they load in any place. Set WaveAnimationId to "" to turn the wave off.
EnchantShopConfig.IdleAnimationId = "rbxassetid://507766666"
EnchantShopConfig.WaveAnimationId = "rbxassetid://507770239"
EnchantShopConfig.WaveEverySeconds = 8

return EnchantShopConfig
