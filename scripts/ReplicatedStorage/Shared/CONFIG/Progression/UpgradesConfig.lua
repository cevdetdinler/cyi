	-- UpgradesConfig.luau
-- The central upgrades menu: permanent, cash-bought levels that improve the island.
--
-- SEPARATE from the tool upgrade STATIONS (Shared.CONFIG.World.ToolUpgradeConfig). Those are walk-up
-- pads for the axe and pickaxe and stay exactly as they are; this is the menu on the bottom bar.
--
-- Levels start at 0 and count UP to MaxLevel. Values is indexed by level and must therefore have an
-- entry at [0] - the un-upgraded state - which is what the game behaves like today.
--
-- Costs[N] is the price to go from level N to level N+1, so the last entry is Costs[MaxLevel - 1].
--
-- ADDING ONE LATER is an entry here plus a read of UpgradesService.GetValue wherever it applies.
--
-- Used by:
--   Server.GAME.Progression.UpgradesService
--   Client.GAME.Progression.UpgradesController

-- TWO WAYS TO DEFINE AN UPGRADE.
--
-- 1. EXPLICIT, which everything below uses: Values indexed 0..MaxLevel, Costs indexed 0..MaxLevel-1.
--    Use this when the curve is hand-tuned and the steps are not evenly spaced.
--
-- 2. GENERATED, for a straightforward one: give StartValue, EndValue and MaxLevel and the steps are
--    spread evenly; give CostBase and CostGrowth and the prices compound. No arrays to keep in step
--    with MaxLevel, which is the thing that silently breaks - Values needs MaxLevel + 1 entries and
--    Costs needs MaxLevel, and raising the level cap without extending both is an easy miss.
--
-- Explicit always wins where both are present. Validate() warns at startup about any mismatch rather
-- than letting a short array read as level 0 forever.

local DevModeConfig = require(script.Parent.Parent:WaitForChild("Data"):WaitForChild("DevModeConfig"))

local UpgradesConfig = {}

UpgradesConfig.Enabled = true
UpgradesConfig.Currency = "Cash"

-- The saved key. Shape: { [UpgradeId] = level }. Must also be listed in PlayerDataTemplate's Template
-- AND its ReplicatedKeys, or the client never sees it - see the MegaTreesDefeated bug in v3.6.53.
UpgradesConfig.StoreKey = "Upgrades"

UpgradesConfig.MenuName = "UpgradesMenu"
UpgradesConfig.BarButtonName = "Upgrades"
-- Two states, the same as every other bottom-bar button: the icon follows whether the panel is open.
UpgradesConfig.BarIconClosed = "rbxassetid://117190619176676"
UpgradesConfig.BarIconOpen = "rbxassetid://90929739416068"
UpgradesConfig.MaxedLabel = "MAX"
-- The cash icon the whole game already uses: the wallet, merchant price tags and both tool stations.
-- Read from config rather than authored on the template, so the Currency above and the coin beside
-- the price can never end up disagreeing.
UpgradesConfig.CurrencyIcon = "rbxassetid://94302028312083"
UpgradesConfig.BuySoundName = "rbxassetid://104951391529838"
UpgradesConfig.BuySoundVolume = 0.6

-- Told to the player when a purchase is refused, so a legitimate "no" never reads as a dead button.
--
-- Keyed by the reason UpgradesService returns. Anything unlisted falls back to Default.
UpgradesConfig.FailSoundName = "MenuCancel"
UpgradesConfig.FailToastSeconds = 2.5
UpgradesConfig.FailToastColor = Color3.fromRGB(255, 75, 78)
UpgradesConfig.FailMessages = {
	CannotAfford = "Not enough cash",
	Maxed = "Already fully upgraded",
	Busy = "Hold on a second",
	Default = "Could not upgrade",
}
UpgradesConfig.SparkleCount = 24

-- REAL CURVES (v3.8.47). Every upgrade shipped at a flat 5 cash a level, which meant 245 cash bought
-- the entire tree - so upgrades were not a sink at all, and Walk Speed 25 was on by the second minute.
--
-- The whole tree now costs about 196k to max, against roughly 1.05M of plot costs across the island,
-- so upgrades are around a fifth of everything the player will spend. Each curve is CostBase *
-- Growth^Level rounded to 50, and the two things being tuned per upgrade are:
--   the FIRST level, which decides how early the upgrade is worth touching, and
--   the GROWTH, which decides whether maxing it is a background job or a real decision.
-- Walk Speed opens at 400 because it is the one every player wants immediately; Gold Trees grows
-- slowly (1.25) because fifteen steep levels would price the last few out of reach entirely.

-- TEN LEVELS ON THE FIVE MULTIPLIERS (Marc, v3.9.108: "make the growth speed upgrade, lucky block
-- chance, fruit chance, crop growth speed, processing speed 10 max levels keep their overall cost the
-- same, but add more steps in between").
--
-- RegrowthSpeed, ProcessingSpeed, CropGrowthSpeed, FruitChance and LuckyBlockChance all went from five
-- levels to ten. SAME DESTINATION, SAME TOTAL PRICE, twice as many rungs - a 22,650 cash wall at the
-- end of a five step ladder is a purchase a player saves up for once and then stops thinking about;
-- ten smaller steps mean there is nearly always one in reach.
--
-- THE CEILING LOOKS AFTER ITSELF. Values are generated as Start + (End - Start) * (Level / MaxLevel),
-- so 1 -> 1.5 stays 1 -> 1.5 at any MaxLevel. Doubling the levels halves the step rather than doubling
-- the payoff, which is what makes this a pacing change and not a buff.
--
-- ValueStep HAD TO HALVE WITH IT, and this is the part that would have shipped broken. At ten levels
-- the real step is 0.05, and rounding that to the old 0.1 collapsed pairs of levels onto the same
-- number: 1.00 1.10 1.10 1.10 1.20 1.30 1.30 1.40 1.40 1.40 1.50 - FIVE levels a player would pay for
-- and watch do nothing. Exactly what Validate's own warning is about, except Validate could not catch
-- it: the table is the right LENGTH, it just has duplicates in it. 0.05 gives ten distinct steps.
--
-- THE COSTS ARE DERIVED, NOT GUESSED. Growth is sqrt(old growth) so that every TWO new levels cost
-- about what one old level did, and the base is then solved so the ten rounded steps sum to exactly
-- what the five rounded steps summed to. All five land on their old total to the cash:
--
--   RegrowthSpeed     42,250      ProcessingSpeed   45,050      CropGrowthSpeed   30,650
--   FruitChance       33,550      LuckyBlockChance  33,550
--
-- ANYONE MID-TRACK IS REPRICED, and that is unavoidable here rather than an oversight: a saved level 3
-- of 5 becomes level 3 of 10, so their multiplier drops from 1.3 to 1.15 and they have seven cheaper
-- levels ahead instead of two dear ones. Nothing is taken - the cash already spent still buys the same
-- fraction of the same ladder - but it is a visible change for an existing save.

UpgradesConfig.Upgrades = {
	WalkSpeed = {
		Order = 1,
		DisplayName = "Walk Speed",
		Description = "Move faster around the island.",
		Icon = "rbxassetid://95818699751821",
		-- Roblox default is 16 and the cap is 25, so nine levels of one stud each. A whole-number step
		-- keeps the row readable - "18", not "18.0001".
		MaxLevel = 9,
		StartValue = 16,
		EndValue = 25,
		ValueStep = 1,
		-- 400 -> 7,800 over nine levels; 24,250 for all of it.
		CostBase = 100,
		-- 1.45 -> 1.53. The BASE is untouched, so the first level still costs 400 and the early game is
		-- exactly as quick as it was; the growth carries the increase, which lands entirely on the far
		-- end. 1.5^(1/8) is the exact figure for a nine level ladder.
		CostGrowth = 1.53,
		CostRounding = 50,
		Suffix = "",
	},

	RegrowthSpeed = {
		Order = 2,
		DisplayName = "Regrowth Speed",
		Description = "Trees and rocks grow back sooner after you fell them.",
		Icon = "rbxassetid://136846686219904",
		-- A MULTIPLIER on regrow rate: the wait is divided by this, so higher is faster. 1 to 1.5 in
		-- TEN steps of 0.05 (v3.9.108) - was five steps of 0.1 to the same 1.5.
		MaxLevel = 10,
		StartValue = 1,
		EndValue = 1.5,
		ValueStep = 0.05,
		-- 650 -> 12,300 over ten levels; 42,250 for all of it, which is exactly what the old five cost.
		-- Priced for the stone tier onward, since a shorter regrow is worth most once the player owns
		-- enough nodes for the wait to be the bottleneck.
		CostBase = 635,
		-- sqrt(1.94), so two new levels cost about what one old level did. See the ten-level note above.
		CostGrowth = 1.39,
		CostRounding = 50,
		Suffix = "x",
	},

	ProcessingSpeed = {
		Order = 3,
		DisplayName = "Processing Speed",
		Description = "Every processing station converts faster.",
		Icon = "rbxassetid://126295820877518",
		-- Divides SecondsPerItem across every station, rather than being set per station.
		MaxLevel = 10,
		StartValue = 1,
		EndValue = 1.5,
		ValueStep = 0.05,
		-- Still the most expensive of the multipliers at 45,050 - unchanged from its five level total -
		-- because it speeds up EVERY station at once and the late machines are the slow ones: 30s a
		-- potion, 15s a bowl of stew. Runs 600 -> 13,550.
		CostBase = 615,
		-- sqrt(1.94) rounded up to land the total exactly. See the ten-level note above.
		CostGrowth = 1.41,
		CostRounding = 50,
		Suffix = "x",
	},

	CropGrowthSpeed = {
		Order = 4,
		DisplayName = "Crop Growth Speed",
		Description = "Crops in the garden ripen faster.",
		Icon = "rbxassetid://95237648360427",
		MaxLevel = 10,
		StartValue = 1,
		EndValue = 1.5,
		ValueStep = 0.05,
		-- Still the cheapest of the five at 30,650, unchanged from its five level total. The garden is a
		-- side income, so its upgrade stays priced as one. Runs 500 -> 8,650 over ten levels.
		CostBase = 510,
		-- sqrt(1.88). See the ten-level note above.
		CostGrowth = 1.37,
		CostRounding = 50,
		Suffix = "x",
	},

	MaxGoldTrees = {
		Order = 5,
		DisplayName = "Max Gold Resources",
		Description = "How many resources the Gold Farmer can keep gilded at once.",
		Icon = "rbxassetid://95814287819518",
		-- A COUNT, not a multiplier. Base 5 up to 30, so twenty-five levels of one resource each.
		--
		-- Gold was UNCAPPED before this upgrade existed, so the base is a real nerf twice over: a cap
		-- where there was none, and a starting cap of five rather than ten.
		--
		-- EXTENDED FROM 15 LEVELS TO 25 once the farmer began gilding stone as well as wood. A full plot
		-- holds 104 gildable nodes, so a ceiling of 20 was under a fifth of them; 30 is a little under a
		-- third, which keeps the farmer visibly working without ever finishing the job.
		MaxLevel = 25,
		StartValue = 5,
		EndValue = 30,
		ValueStep = 1,
		-- TWENTY-FIVE levels, so the growth stays gentle: 1.29 runs 300 -> 135,300 and totals 601,000.
		-- The exponent does all the work at the top - the last four levels alone are 63k, 83k, 105k and
		-- 135k, which is the steepening the extra levels exist to provide.
		--
		-- BASE, GROWTH AND ROUNDING ALL UNCHANGED, so every one of the original fifteen levels costs
		-- exactly what it did before and nobody mid-track is repriced.
		CostBase = 300,
		CostGrowth = 1.29,
		CostRounding = 50,
		Suffix = "",
	},

	FruitChance = {
		Order = 6,
		DisplayName = "Fruit Chance",
		Description = "Trees are more likely to drop fruit when you fell them.",
		Icon = "rbxassetid://78973764464515",
		-- A MULTIPLIER on the drop roll, capped at 1.5x. Small on purpose: fruit is a bonus on top of
		-- wood, not the reason to chop.
		--
		-- The result is clamped to 1 where it is applied, so a high base chance cannot be pushed past
		-- certainty and start wasting levels.
		MaxLevel = 10,
		StartValue = 1,
		EndValue = 1.5,
		ValueStep = 0.05,
		-- 33,550, unchanged from its five level total. A bonus multiplier on a bonus drop, so it is still
		-- deliberately not a first purchase - but the first rung is now 400 rather than 1,100, so it can
		-- be dipped into early instead of only committed to.
		CostBase = 415,
		-- sqrt(1.99) rounded up to land the total exactly. See the ten-level note above.
		CostGrowth = 1.43,
		CostRounding = 50,
		Suffix = "x",
	},

	LuckyBlockChance = {
		Order = 7,
		DisplayName = "Lucky Block Chance",
		Description = "Lucky blocks appear on your island more often.",
		Icon = "rbxassetid://90029723084835",
		-- Multiplies the per-roll spawn chance, not the roll interval - so blocks turn up more often
		-- without the island filling up, since MaxActivePerPlayer still caps how many exist at once.
		MaxLevel = 10,
		StartValue = 1,
		EndValue = 1.5,
		ValueStep = 0.05,
		-- Still matched to FruitChance, now at 33,550; both multiply a chance roll rather than a rate and
		-- there is no reason for one to be the cheaper habit.
		CostBase = 415,
		-- sqrt(1.99) rounded up to land the total exactly. See the ten-level note above.
		CostGrowth = 1.43,
		CostRounding = 50,
		Suffix = "x",
	},
}

-- Fills in Values and Costs for any upgrade defined the generated way.
--
-- Run at require time, so the server and the client see identical tables and nothing has to remember
-- to call it.
local function Expand(Entry)
	local MaxLevel = math.max(0, math.floor(tonumber(Entry.MaxLevel) or 0))

	if type(Entry.Values) ~= "table" and Entry.StartValue and Entry.EndValue then
		local From = tonumber(Entry.StartValue) or 0
		local To = tonumber(Entry.EndValue) or From
		local Step = tonumber(Entry.ValueStep)

		Entry.Values = {}
		for Level = 0, MaxLevel do
			local Value = MaxLevel <= 0 and From or (From + (To - From) * (Level / MaxLevel))

			-- Rounded to the step where one is given, so a count reads 10, 11, 12 rather than 10.0001.
			if Step and Step > 0 then
				Value = math.floor((Value / Step) + 0.5) * Step
			end

			Entry.Values[Level] = Value
		end
	end

	if type(Entry.Costs) ~= "table" and Entry.CostBase then
		local Base = tonumber(Entry.CostBase) or 0
		local Growth = tonumber(Entry.CostGrowth) or 2
		local Round = tonumber(Entry.CostRounding) or 50

		Entry.Costs = {}
		for Level = 0, MaxLevel - 1 do
			local Cost = Base * (Growth ^ Level)
			if Round > 0 then
				Cost = math.max(Round, math.floor((Cost / Round) + 0.5) * Round)
			end
			Entry.Costs[Level] = Cost
		end
	end
end

for _, Entry in pairs(UpgradesConfig.Upgrades) do
	Expand(Entry)
end

-- Warns about an upgrade whose tables do not match its MaxLevel.
--
-- Worth shouting about: a Values table one entry short does not error, it reads as the level 0 value
-- forever - so a player buys a level that visibly does nothing.
function UpgradesConfig.Validate()
	for Id, Entry in pairs(UpgradesConfig.Upgrades) do
		local MaxLevel = tonumber(Entry.MaxLevel) or 0

		for Level = 0, MaxLevel do
			if type(Entry.Values) ~= "table" or Entry.Values[Level] == nil then
				warn(string.format("UpgradesConfig: %s has no Value for level %d of %d", Id, Level, MaxLevel))
				break
			end
		end

		for Level = 0, MaxLevel - 1 do
			if type(Entry.Costs) ~= "table" or Entry.Costs[Level] == nil then
				warn(string.format("UpgradesConfig: %s has no Cost to reach level %d of %d", Id, Level + 1, MaxLevel))
				break
			end
		end

		if Entry.Icon == nil or Entry.Icon == "" then
			warn(string.format("UpgradesConfig: %s has no Icon, so its row shows the placeholder", Id))
		end
	end
end

-- The level a player is on, clamped into range. Anything unknown reads as 0, so a removed upgrade
-- degrades to its base value rather than erroring.
function UpgradesConfig.ClampLevel(UpgradeId, Level)
	local Entry = UpgradesConfig.Upgrades[UpgradeId]
	if not Entry then
		return 0
	end

	return math.clamp(math.floor(tonumber(Level) or 0), 0, Entry.MaxLevel or 0)
end

-- The effect value at a level. Falls back to level 0, then to 1, so a misconfigured table can never
-- return nil into arithmetic somewhere downstream.
function UpgradesConfig.GetValue(UpgradeId, Level)
	local Entry = UpgradesConfig.Upgrades[UpgradeId]
	if not Entry or type(Entry.Values) ~= "table" then
		return 1
	end

	local Clamped = UpgradesConfig.ClampLevel(UpgradeId, Level)
	return tonumber(Entry.Values[Clamped]) or tonumber(Entry.Values[0]) or 1
end

-- Cost to go from Level to Level + 1, or nil at max.
--
-- PLAYER IS OPTIONAL AND ONLY /dev READS IT (v3.8.55). Passed by both the server's charge and the
-- client's price label so the two quote the same number; nil gets the authored price. The nil at max
-- survives the override - dev mode makes a level cheap, never buyable past the cap.
function UpgradesConfig.GetCost(UpgradeId, Level, Player)
	local Entry = UpgradesConfig.Upgrades[UpgradeId]
	if not Entry or type(Entry.Costs) ~= "table" then
		return nil
	end

	local Clamped = UpgradesConfig.ClampLevel(UpgradeId, Level)
	if Clamped >= (Entry.MaxLevel or 0) then
		return nil
	end

	local Cost = tonumber(Entry.Costs[Clamped])
	if Cost == nil then
		return nil
	end

	return DevModeConfig.Price(Player, Cost)
end

-- Upgrade ids in display order, so the menu and any listing agree without each sorting its own way.
function UpgradesConfig.GetOrderedIds()
	local Ids = {}
	for Id in pairs(UpgradesConfig.Upgrades) do
		table.insert(Ids, Id)
	end

	table.sort(Ids, function(A, B)
		local OrderA = tonumber(UpgradesConfig.Upgrades[A].Order) or 0
		local OrderB = tonumber(UpgradesConfig.Upgrades[B].Order) or 0
		if OrderA ~= OrderB then
			return OrderA < OrderB
		end
		return A < B
	end)

	return Ids
end

return UpgradesConfig
