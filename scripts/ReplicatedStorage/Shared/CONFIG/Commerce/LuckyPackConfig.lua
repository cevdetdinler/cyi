-- LuckyPackConfig.luau
--
-- Which steps of the Lucky Pack are FREE and which cost Robux.
--
-- The pack rerolls daily, so this cannot be a fixed list. It is generated from the day number and
-- nothing else - every player and every server works out the same pack for the same day without any of
-- it being stored, and the whole ladder can be shown days ahead. Same approach as the daily rewards.
--
-- TWO RULES SHAPE IT:
--
--   1. A HARD CAP on how many steps can be free. Without one a bad roll could hand out most of the
--      ladder, and the pack stops being a purchase.
--   2. One of the free slots is pushed to the FRONT. A player who opens the pack and sees a paywall on
--      step one has no reason to engage; a free first or second step gets them onto the ladder, and
--      the sequential claiming does the rest.
--
-- API:
--   LuckyPackConfig.GetSteps(Day) -> { { Free = boolean }, ... }
--   LuckyPackConfig.IsFree(Day, Index) -> boolean

local LuckyPackConfig = {}

LuckyPackConfig.StepCount = 8

-- The most a PAID step can ever hand out. Rolled randomly up to this, never past it - an eight step
-- ladder of unbounded amounts is how a pack accidentally becomes better value than every other thing
-- in the shop.
--
-- Seeds are the exception: a single seed is not a prize, so they come in a handful.
LuckyPackConfig.MinAmount = 2
LuckyPackConfig.MaxPaidAmount = 5
LuckyPackConfig.MinSeedAmount = 25
LuckyPackConfig.MaxSeedAmount = 30

-- Free steps stay at the same floor but cannot reach the top of the paid range, or there is no reason
-- to buy the next rung.
LuckyPackConfig.MaxFreeAmount = 3

-- What the pack can contain.
--
-- BOOSTS AND SEEDS ONLY. No raw materials: planks, stone, iron and the rest are what the WORLD gives
-- you for chopping and processing, and selling them here competes with the loop that produces them.
-- Everything in this list either does something when used or grows into something.
LuckyPackConfig.Pool = {
	-- Boosts and consumables
	"LuckyButton",
	-- ResourcePotion1 removed: the tier 2 and 3 potions stay because they are what drive the top price
	-- rungs, but three resource potions in an eighteen item pool made them the commonest thing in it.
	"ResourcePotion2",
	"ResourcePotion3",
	"StrengthPotion1",
	"StrengthPotion2",
	"StrengthPotion3",
	-- PhoneAWorker swapped out for the Magic Processing Potion.
	--
	-- NOT A LIKE-FOR-LIKE SWAP: PhoneAWorker is Epic and this is Legendary, and the pack's price rung
	-- is picked from the drawn item's rarity. So the legendary share of the pool goes from 2 in 17 to
	-- 3 in 17 - 12% to 18% - and the pack lands on the top rung, LuckyPack_Tier3, correspondingly more
	-- often. Drop the potion to Epic in the catalogue if the old pricing mix is wanted back.
	"MagicProcessingPotion",
	"HoneyPotion",
	"DiscountTag",
	"Megaphone",

	-- NOT IN THE POOL, and only because they have no icon in the catalogue: CashPotion, LuckPotion
	-- and MutationPotion. A step showing an empty card is worse than one less thing to win, and on a
	-- PAID rung it is worse still - you would be asked for Robux for a blank square.
	--
	-- Add the images and these three can come straight back in.

	-- Garden tools. They boost what a plot produces rather than being produce themselves.
	"Drill",
	"Sprinkler",
	"WateringCan",
	"Fertilizer",

	-- Seeds
	"PumpkinSeed",
	"StrawberrySeed",
	"WheatSeed",
}

-- Anything whose name ends in Seed gets the seed amounts. Matched on the name rather than listed
-- separately, so a seed added to the pool later is handled without anyone remembering to.
local function IsSeed(ItemName)
	return typeof(ItemName) == "string" and ItemName:sub(-4) == "Seed"
end

-- THE OPENING IS FIXED, AND THE REST IS ROLLED.
--
-- Steps 1, 3 and 4 are always free and step 2 is always paid. The shape is deliberate: the first pull
-- costs nothing so everyone starts the ladder, the second asks for Robux while they are still in it,
-- and two more free ones immediately after mean a player who declined does not simply stop - they carry
-- on and meet the next paid step further up with the ladder already half climbed.
--
-- FixedFree and FixedPaid win over everything below. MaxFree counts them, so raising it adds free steps
-- to the random tail rather than to the opening.
LuckyPackConfig.FixedFree = { 1, 3, 4 }
LuckyPackConfig.FixedPaid = { 2 }

-- Never more than this many free, whatever the roll says.
--
-- Three of them are now spent on the fixed opening, so at 4 exactly one lands randomly in the tail.
LuckyPackConfig.MaxFree = 4

-- Seeded on the day alone. A LOCAL generator, not the global one - seeding the shared RNG would
-- disturb every other roll in the game.
local function GeneratorFor(Day)
	return Random.new(Day * 7919 + 104729)
end

function LuckyPackConfig.GetSteps(Day)
	Day = math.floor(tonumber(Day) or 0)

	local Count = LuckyPackConfig.StepCount
	local Steps = {}
	for Index = 1, Count do
		Steps[Index] = { Free = false }
	end

	local Cap = math.clamp(LuckyPackConfig.MaxFree, 0, Count)
	if Cap == 0 then
		return Steps
	end

	local Generator = GeneratorFor(Day)

	-- THE FIXED OPENING FIRST, so the random tail below can never overwrite it or crowd it out.
	local Locked = {}
	local Used = 0

	for _, Index in ipairs(LuckyPackConfig.FixedPaid or {}) do
		if Steps[Index] then
			Steps[Index].Free = false
			Locked[Index] = true
		end
	end

	for _, Index in ipairs(LuckyPackConfig.FixedFree or {}) do
		-- A step named in both lists is a config mistake; paid wins, because a step that was meant to be
		-- the paid one silently turning free is the more expensive way to be wrong.
		if Steps[Index] and not Locked[Index] and Used < Cap then
			Steps[Index].Free = true
			Locked[Index] = true
			Used += 1
		end
	end

	-- WHATEVER IS LEFT OF THE ALLOWANCE goes anywhere in the tail, so the back half of the ladder still
	-- varies day to day rather than reading as the same eight steps forever.
	local Remaining = Cap - Used

	local Pool = {}
	for Index = 1, Count do
		if not Locked[Index] then
			table.insert(Pool, Index)
		end
	end

	while Remaining > 0 and #Pool > 0 do
		local Pick = Generator:NextInteger(1, #Pool)
		Steps[Pool[Pick]].Free = true
		table.remove(Pool, Pick)
		Remaining -= 1
	end

	-- CONTENTS, rolled from the same generator so the whole pack comes out of one seed and any two
	-- callers agree on every field, not just on which steps are free.
	for Index = 1, Count do
		local Step = Steps[Index]
		Step.Index = Index

		local ItemName = LuckyPackConfig.Pool[Generator:NextInteger(1, #LuckyPackConfig.Pool)]
		Step.Item = ItemName

		if IsSeed(ItemName) then
			-- Seeds ignore the free/paid split: 2 seeds is not a prize on either side of it.
			Step.Amount = Generator:NextInteger(
				LuckyPackConfig.MinSeedAmount, LuckyPackConfig.MaxSeedAmount)
		else
			local Ceiling = Step.Free and LuckyPackConfig.MaxFreeAmount or LuckyPackConfig.MaxPaidAmount
			-- Floored so nothing ever hands out a single item.
			Step.Amount = Generator:NextInteger(
				math.min(LuckyPackConfig.MinAmount, Ceiling), Ceiling)
		end
	end

	return Steps
end

function LuckyPackConfig.IsFree(Day, Index)
	local Steps = LuckyPackConfig.GetSteps(Day)
	local Step = Steps[Index]
	return Step ~= nil and Step.Free
end

-- WHICH PRODUCT A PAID STEP USES.
--
-- Three price points rather than one per step, keyed on the rarity of what the step holds - so what
-- you pay tracks what you get, and a step never quietly changes price when its contents are reshuffled.
--
-- Mythic rides with Legendary: nothing in the pack is Mythic today, but leaving it out would fall
-- through to the cheapest tier the moment something Mythic is added, which is the wrong way to fail.
LuckyPackConfig.ProductByRarity = {
	Common = "LuckyPack_Tier1", --  29 R$
	Uncommon = "LuckyPack_Tier1", --  29 R$
	Rare = "LuckyPack_Tier2", --  49 R$
	Epic = "LuckyPack_Tier2", --  49 R$
	Legendary = "LuckyPack_Tier3", --  79 R$
	Mythic = "LuckyPack_Tier3", --  79 R$
}

-- Unknown rarities take the DEAREST tier, not the cheapest. Getting this backwards would let a
-- mistyped rarity sell a Legendary for 29.
LuckyPackConfig.FallbackProduct = "LuckyPack_Tier3"

function LuckyPackConfig.GetProductFor(Rarity)
	if type(Rarity) ~= "string" then
		return LuckyPackConfig.FallbackProduct
	end

	return LuckyPackConfig.ProductByRarity[Rarity] or LuckyPackConfig.FallbackProduct
end

return LuckyPackConfig
