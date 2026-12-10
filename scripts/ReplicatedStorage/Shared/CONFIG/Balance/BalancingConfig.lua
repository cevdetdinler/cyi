-- BalancingConfig.lua
-- Central per-game balancing and tuning config.
--
-- WHAT BELONGS HERE:
--   Numbers and small tables that define how your game feels and pays out.
--   Examples: XP curves, round rewards, economy payouts, product amounts, timed rotation settings.
--
-- WHAT DOES NOT BELONG HERE:
--   Large content lists or feature definitions that deserve their own config modules.
--   Examples: map pools, gamemode definitions, killstreak definitions, weapon catalogs, item databases.
--
-- HOW TO USE THIS MODULE:
--   1. Fill the sections below with the balance values your game needs.
--   2. Require this module from game code or framework adapters that need tuning values.
--   3. Split sections into dedicated CONFIG modules once they grow large enough to become their own system.
--
-- EXAMPLE 1 - SIMPLE XP CURVE:
--   BalancingConfig.Progression.LevelXp = {
--   	Base = 100,
--   	Exponent = 1.2,
--   	Offset = 0,
--   	UseSmartRounding = true,
--   }
--   local XpNeeded = BalancingConfig.GetLevelXp(15)
--
-- EXAMPLE 2 - MATCH REWARDS:
--   BalancingConfig.Rewards.Cash = {
--   	Kill = 25,
--   	RoundWin = 100,
--   	FirstPlace = 250,
--   }
--   local CashReward = BalancingConfig.Rewards.Cash.RoundWin or 0
--
-- EXAMPLE 3 - PRODUCT AMOUNTS OR ROTATIONS:
--   BalancingConfig.Products.Currency = {
--   	SmallGemPack = 100,
--   	LargeGemPack = 500,
--   }
--   BalancingConfig.Rotation = {
--   	IntervalHours = 4,
--   	SlotCount = 6,
--   }
--   local SecondsUntilRefresh = BalancingConfig.GetSecondsUntilNextRotation()
--
-- NOTES:
--   GetLevelXp() and SmartRound() are generic helpers. Keep them if your game wants a curved progression formula.
--   If your game does not use rotation windows, leave Rotation.Enabled = false and ignore those helpers.

local BalancingConfig = {}

BalancingConfig.Progression = {
	LevelXp = {
		Base = 100,
		Exponent = 1.2,
		Offset = 0,
		UseSmartRounding = true,
	},
}

BalancingConfig.Rewards = {
	Cash = {},
	Experience = {},
	Other = {},
}

BalancingConfig.Products = {
	Currency = {},
	Bundles = {},
	CashByTier = {},
	GemsByProduct = {},
}

BalancingConfig.Rotation = {
	Enabled = false,
	IntervalHours = 24,
	SlotCount = 0,
	Cosmetics = {
		Enabled = false,
		IntervalHours = 24,
		SlotCount = 0,
		Pool = {},
	},
}

BalancingConfig.SmartRoundRules = {
	{ MaxValue = 150, Step = 2 },
	{ MaxValue = 200, Step = 5 },
	{ MaxValue = 500, Step = 10 },
	{ MaxValue = 1000, Step = 25 },
	{ MaxValue = 10000, Step = 50 },
	{ MaxValue = 200000, Step = 1000 },
	{ MaxValue = 500000, Step = 5000 },
}

BalancingConfig.SmartRoundFallbackStep = 50000

function BalancingConfig.SmartRound(Number)
	local NumericValue = tonumber(Number) or 0

	for _, Rule in ipairs(BalancingConfig.SmartRoundRules) do
		if NumericValue < Rule.MaxValue then
			return math.round(NumericValue / Rule.Step) * Rule.Step
		end
	end

	return math.round(NumericValue / BalancingConfig.SmartRoundFallbackStep) * BalancingConfig.SmartRoundFallbackStep
end

function BalancingConfig.GetLevelXp(Level)
	local NumericLevel = math.max(1, math.floor(tonumber(Level) or 1))
	local LevelXp = BalancingConfig.Progression.LevelXp
	local RawXp = (LevelXp.Base * (NumericLevel ^ LevelXp.Exponent)) + LevelXp.Offset

	if LevelXp.UseSmartRounding then
		return BalancingConfig.SmartRound(RawXp)
	end

	return math.round(RawXp)
end

function BalancingConfig.GetRotationSeed(CurrentTime)
	local Rotation = BalancingConfig.Rotation
	if Rotation.Enabled ~= true or Rotation.IntervalHours <= 0 then
		return 0
	end

	local Now = tonumber(CurrentTime) or os.time()
	local IntervalSeconds = Rotation.IntervalHours * 3600

	return math.floor(Now / IntervalSeconds)
end

function BalancingConfig.GetSecondsUntilNextRotation(CurrentTime)
	local Rotation = BalancingConfig.Rotation
	if Rotation.Enabled ~= true or Rotation.IntervalHours <= 0 then
		return 0
	end

	local Now = tonumber(CurrentTime) or os.time()
	local IntervalSeconds = Rotation.IntervalHours * 3600
	local SecondsIntoWindow = Now % IntervalSeconds

	return IntervalSeconds - SecondsIntoWindow
end

function BalancingConfig.GetCashProduct(Tier, _Rebirth)
	local NumericTier = math.floor(tonumber(Tier) or 0)
	return tonumber(BalancingConfig.Products.CashByTier[NumericTier]) or 0
end

function BalancingConfig.GetGemProductAmount(ProductName)
	if type(ProductName) ~= "string" then
		return 0
	end

	return tonumber(BalancingConfig.Products.GemsByProduct[ProductName]) or 0
end

function BalancingConfig.GetCosmeticRotation(CurrentTime)
	local CosmeticRotation = BalancingConfig.Rotation.Cosmetics
	if CosmeticRotation.Enabled ~= true then
		return {}
	end

	local Pool = CosmeticRotation.Pool
	if type(Pool) ~= "table" or #Pool == 0 then
		return {}
	end

	local IntervalHours = tonumber(CosmeticRotation.IntervalHours) or 24
	local SlotCount = math.max(0, math.floor(tonumber(CosmeticRotation.SlotCount) or 0))
	if IntervalHours <= 0 or SlotCount <= 0 then
		return {}
	end

	local Seed = math.floor((tonumber(CurrentTime) or os.time()) / (IntervalHours * 3600))
	local RandomObject = Random.new(Seed)
	local Bag = table.clone(Pool)
	local Results = {}
	local MaxCount = math.min(SlotCount, #Bag)

	for _ = 1, MaxCount do
		local Index = RandomObject:NextInteger(1, #Bag)
		table.insert(Results, Bag[Index])
		table.remove(Bag, Index)
	end

	return Results
end

return BalancingConfig
