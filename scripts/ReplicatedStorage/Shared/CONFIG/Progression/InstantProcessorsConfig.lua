-- InstantProcessorsConfig.luau
--
-- The Instant Processors gamepass: everything a player puts into a machine comes out immediately
-- rather than one item per interval.
--
-- Used by: Server.GAME.Processing.ProcessingService, Client.GAME.Processing.ProcessorPanelController
--
-- TWO WAYS TO SKIP THE WAIT LIVE HERE. The PASS below is permanent and applies to every machine. The
-- PRODUCT further down is a one-off on ONE machine, sold from the INSTANT frame on that machine's
-- panel. Both end in the same DrainQueue, so they cannot come to pay out differently.

local InstantProcessorsConfig = {}

InstantProcessorsConfig.Enabled = true

-- The MarketInfo.Passes key. Ownership is asked of PurchaseManager, never trusted from a client.
InstantProcessorsConfig.PassName = "InstantProcessors"

-- NOT ACTUALLY ZERO.
--
-- A queue that empties in one frame skips every state the client draws from - the spinning part, the
-- count ticking down, the panel - so a hundred logs would vanish with no sign anything happened. This
-- is small enough to read as instant and slow enough to animate.
--
-- It also keeps the loop yielding. A zero wait inside `while true` is a frame-long spin that would
-- hold the whole server thread until the queue drained.
InstantProcessorsConfig.SecondsPerItem = 0.05

-- A CEILING, NOT A REPLACEMENT. The pass takes whatever the machine's own rate is and caps it, so a
-- station already faster than this - a heavily upgraded sawmill - is left alone rather than being
-- slowed down by the thing the player paid to speed up.
InstantProcessorsConfig.AsCeiling = true

-- ---------------------------------------------------------------------------------------------
-- THE ONE-OFF PRODUCT (v3.9.25). The INSTANT frame beside a machine's panel.
-- ---------------------------------------------------------------------------------------------

-- The MarketInfo.Products key. 120 R$.
InstantProcessorsConfig.ProductName = "InstantProcess"

-- WHAT IT PAYS OUT: A FIXED AMOUNT OF THAT MACHINE'S OUTPUT. Nothing else.
--
-- It has NOTHING TO DO WITH THE INPUT, the queue, or what the player is holding (Marc, v3.9.26). Buy
-- it at the sawmill and 250 planks arrive, whether the machine is running, idle, or has never been
-- used. It spends no materials and it does not touch the queue.
--
-- The first version settled the machine's outstanding queue instead. That made the payout depend on
-- what the player happened to have going at the moment they pressed, which meant the amount on the
-- button changed second to second and could be nothing at all. A fixed number is what is being sold.

-- The profile key holding WHICH machine the prompt was opened from. A receipt carries only a product
-- id, so the coords are latched before the prompt and read back when it clears - the same shape as
-- MerchantBuyIntent.
InstantProcessorsConfig.IntentStoreKey = "InstantProcessIntent"

-- HOW MUCH EACH MACHINE HANDS OVER.
--
-- EVERY MACHINE SELLS IT NOW, LISTED OR NOT (v3.9.320) [Marc: "for future case when we add new
-- processors can you automatically add a gift UI for it, for other players to gift and for island
-- owners to instantly buy for themselves"]. A machine in ProcessingConfig.Panels that is NOT listed
-- here gets AutoWorkSeconds' worth of its own output (see GetAmount below) - so a new processor has its
-- INSTANT and GIFT INSTANT the moment it exists, with no edit here. A listed number OVERRIDES that, and
-- 0 switches a machine off. Every read goes through InstantProcessorsConfig.GetAmount, never this table.
--
-- THE MINE IS DELIBERATELY ABSENT (Marc). It is the one machine whose output is CASH rather than an
-- item, so an INSTANT there would be selling currency directly for Robux, which is a different
-- product with different consequences from selling a stack of materials.
--
-- THESE NUMBERS ARE THE PRICE OF THE PRODUCT IN GOODS, so they are the tuning that matters most here.
-- Every machine costs the same 120 R$, so the amounts are scaled against how expensive the output is
-- to make: 250 planks is one log each and seconds of work, while 15 potions is five honey apiece,
-- thirty seconds each, and a glass to fire it. Marc set the sawmill's 250; the rest are first values
-- derived from input cost and time, and are meant to be argued with.
InstantProcessorsConfig.Amounts = {
	["0,1"] = 250, -- Sawmill        Planks        1 log each, 0.9s
	["0,7"] = 100, -- Windmill       Flour         3 wheat each, 5s
	["-2,5"] = 80, -- Stonecutter    Brick         8 stone each, 5s
	["-2,7"] = 60, -- Smelter        IronBar       8 ore each, 10s, burns coal
	["1,11"] = 40, -- Glass Furnace  Glass         10 sandstone each, 10s
	["-3,6"] = 30, -- Kiln           Pot           5 brick each, 10s, burns an iron bar
	["0,4"] = 30, -- Banana Crate    BananaCrate   5 planks each, 3s, burns a banana
	["1,4"] = 25, -- Loom            Clothing      50 bamboo each, 15s
	["1,9"] = 25, -- Cauldron        MushroomStew  20 mushroom each, 15s
	["3,11"] = 15, -- Potion Station HoneyPotion   5 honey each, 30s, burns glass

	-- v3.9.320 - the Autumn Heights machines and the Cactus Spindel, which had shipped with no INSTANT
	-- at all. Listed rather than left to the rule so each has a number someone chose. The time rule
	-- gives the first three; Jam and Apple Juice SELL for real money (700 and 7,500 each), so they are
	-- held near the ~20k sell value the Glass and Pot stacks already carry - Apple Juice at the time
	-- rule (40) would be 300,000 Cash for 120 R$, which is the Mine's "selling currency" problem again.
	["2,14"] = 140, -- Birch Sawmill  BirchPlanks   5 birch logs each, 3s
	["-2,13"] = 100, -- Cactus Spindel Rope          5 cactus each, 4s
	["-2,15"] = 50, -- Copper Furnace CopperBar     7 ore each, 8s, burns coal
	["-2,17"] = 30, -- Jam Press      Jam           8 berries each, 6s - sells 700 (21k)
	["2,16"] = 3, -- Apple Juice Keg AppleCider   10 apple + 5 acorn + 3 glass, 10s - sells 7,500 (22.5k)
	["-2,19"] = 2, -- Copper Scrap   CopperScrap   3 copper bars + 3 birch planks, 12s - sells 6,250 (12.5k)
	["-2,22"] = 70, -- Acacia Sawmill AcaciaPlanks  10 acacia logs + 1 coal each, 3s (half the Birch Sawmill's
	-- 140: twice the logs a plank, plus fuel)
	["-5,24"] = 3, -- Gold Furnace   GoldBar       10 gold ore + 5 acacia planks + 5 coal + 5 copper ore, 14s -
	-- sells 5,000 (15k; v3.9.563, back to 3 now the bar is cheaper)
	["2,24"] = 1, -- Totem Kiln     GoldTotem     2 gold bars + 5 copper bars + 5 acacia planks + 3 coal, 18s -
	-- sells 20,000 (20k), in the band the other selling machines' INSTANTs sit in
}

-- THE RULE FOR A MACHINE THAT IS NOT LISTED (v3.9.320): this many seconds of its own work. Fitted to the
-- hand-set amounts above - Windmill 100 x 5s, Stonecutter 80 x 5s, Smelter 60 x 10s, Potion Station
-- 15 x 30s are all roughly 7 minutes - so a new machine lands in the same band without anyone pricing it.
-- Re-check a new machine whose output SELLS for a lot (see Jam / Apple Juice above): this rule counts
-- time, not value, and the fix is simply to list it.
InstantProcessorsConfig.AutoWorkSeconds = 420

-- Never sold, whatever the rule says. The Mine is also excluded automatically because its panel is
-- OutputCurrency (it makes Cash); it is listed here as well so the reason is in one place.
InstantProcessorsConfig.Excluded = {
	["-2,4"] = true, -- Mine: outputs Cash - an INSTANT would sell currency for Robux (Marc)
}

-- Rounds the rule's answer to a number that reads as chosen: 140, 55, 7.
local function Tidy(Amount)
	if Amount >= 100 then
		return math.floor(Amount / 10 + 0.5) * 10
	elseif Amount >= 20 then
		return math.floor(Amount / 5 + 0.5) * 5
	end
	return math.max(1, math.floor(Amount + 0.5))
end

-- Lazily, and pcall'd: ProcessingConfig requires nothing, but a config that cannot load must leave
-- the listed machines working rather than take every INSTANT down with it.
local CachedPanels = nil
local function GetPanels()
	if CachedPanels == nil then
		-- FindFirstChild, never an untimed WaitForChild: both configs are replicated with the place, and a
		-- wait that could never end would hang the panel or the receipt that asked.
		local Ok, Config = pcall(function()
			local World = script.Parent and script.Parent.Parent and script.Parent.Parent:FindFirstChild("World")
			local Module = World and World:FindFirstChild("ProcessingConfig")
			return Module and require(Module) or nil
		end)
		CachedPanels = (Ok and type(Config) == "table" and type(Config.Panels) == "table") and Config or false
	end
	return CachedPanels or nil
end

-- HOW MANY ITEMS THE INSTANT ON THIS MACHINE HANDS OVER, or 0 if it sells none. The ONE function every
-- reader uses (ProcessingService grants from it, ProcessorPanelController shows and gates from it), so
-- the server and the panel cannot disagree about a machine.
function InstantProcessorsConfig.GetAmount(Coords)
	if type(Coords) ~= "string" then
		return 0
	end
	local Listed = (InstantProcessorsConfig.Amounts or {})[Coords]
	if Listed ~= nil then
		return math.max(0, math.floor(tonumber(Listed) or 0))
	end
	if (InstantProcessorsConfig.Excluded or {})[Coords] then
		return 0
	end
	local Config = GetPanels()
	local Panel = Config and Config.Panels[Coords]
	if type(Panel) ~= "table" or Panel.OutputCurrency == true or Panel.Output == nil then
		return 0
	end
	local Seconds = tonumber(Panel.SecondsPerItem) or tonumber(Config.SecondsPerItem) or 0
	if Seconds <= 0 then
		return 0
	end
	return Tidy((tonumber(InstantProcessorsConfig.AutoWorkSeconds) or 420) / Seconds)
end

return InstantProcessorsConfig
