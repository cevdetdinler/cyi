-- PlotExpansionConfig.luau
-- Per-game tunables for the GAME plot expansion system (grid, bounds, material costs, assets).
-- Current test pass uses free plot unlocks while the authored island layout is being wired.
--
-- Used by:
--   Shared.GAME.World.PlotExpansionUtils        (cost + coordinate helpers)
--   Server.GAME.World.PlotService               (authoritative unlocks / island loading)
--   Client.GAME.World.PlotExpansionController   (buy pads, price billboards, rise tween)

local PlotExpansionConfig = {}

-- GRID
PlotExpansionConfig.PlotSize = 30 -- studs per chunk edge; plot models must match this footprint
-- 5 -> 6 (v3.9.524) for the Savannah's -6,22, the first tile past the old west edge. abs(X), so this also
-- allows x = 6, but only a tile that EXISTS is ever offered.
-- 6 -> 8 (v3.9.526): the Savannah keeps stepping west a tile per row (-7,23, -8,24).
PlotExpansionConfig.MaxPlotX = 8 -- inclusive safety bound; asset existence is also validated
-- Raised from 9 when Mystical Forest was extended out to y=12. This is a SAFETY bound, not the map:
-- a plot outside it is silently unreachable - no buy pad, and the server refuses the purchase - so it
-- has to keep pace with the furthest authored plot or that terrain is dead.
--
-- 12 -> 20 (v3.9.244). The Forest's y=13 row (Spindel, Mega Mushroom) and Autumn Heights' y=14 row were
-- authored past 12 and were therefore invisible. 20 leaves room for Autumn Heights to grow north; a plot
-- still has to EXIST to be offered, so a higher bound adds nothing that is not built.
-- 20 -> 30 (v3.9.517) for Savannah, which starts at row 21.
PlotExpansionConfig.MaxPlotY = 30
PlotExpansionConfig.StartingPlots = { "0,0" } -- granted to fresh saves; "0,0" must always be present

-- COSTS
-- Authored per-coord costs. Key = "X,Y", value = { [MaterialName] = Amount }.
-- Material names must exist in Shared.CONFIG.Content.ItemCatalog.Items.
--
-- ORDERING RULE: never charge a material the player cannot produce yet. Planks come from the sawmill
-- on "0,1", so "0,1" is logs-only and every plank cost sits behind it. Break this and a plot becomes
-- unbuyable with nothing on screen explaining why.
--
-- A COST IS ALWAYS A FLAT MAP - { [Name] = Amount } - and Name may be a MATERIAL or a CURRENCY.
--
-- Do NOT write the { Items = {...}, Currencies = { Cash = n } } shape InventoryService.NormalizeCost
-- understands. Every consumer here - the pad's cost rows, FormatCostText, PlotService's deposit
-- ledger - iterates the table it is given, so that shape builds a row literally named "Currencies"
-- with a blank icon over a NaN total. Tried and reverted in v3.8.47.
--
-- CASH IS A RESERVED KEY instead (v3.8.47). Any key listed in CurrencyIcons below is paid out of the
-- WALLET rather than the bag, and inherits the whole deposit mechanic unchanged - the same fill, the
-- same banked partial progress, the same refund on settle. PlotExpansionUtils.SplitCost is the adapter
-- for the one place that needs the other shape, the final CanAffordCost / PayCost.
PlotExpansionConfig.FreePlotUnlocks = false -- set true to make every plot free again (test mode)
-- Every one of the 125 buyable coords is authored below, so nothing should ever reach the fallback
-- formula. Left false so a coord added to Assets.GAME.Plot without a cost here is priced by the curve
-- rather than silently handed out - a missing entry shows up as a wrong price, not as free land.
PlotExpansionConfig.FreeUnauthoredPlots = false

-- DEPOSIT FILL
-- A plot is filled rather than bought outright. Standing on its pad feeds materials in a chunk at a
-- time; whatever is put in is SAVED, so a player can part-fill a plot, go and gather, and come back.
-- The plot unlocks the moment every material is fully paid.
PlotExpansionConfig.DepositIntervalSeconds = 0.10 -- how often a standing player feeds the pad
PlotExpansionConfig.DepositPerTick = 1 -- units of ONE material per tick to start; one at a time so each icon reads

-- RAMP
-- A long fill accelerates. The first few units go in at the base rate so a small deposit still reads
-- as individual items, then each further unit shortens the interval, so a big fill builds into a
-- rush rather than plodding at one speed for twenty seconds. The pops follow automatically, since
-- one plays per delivery.
PlotExpansionConfig.DepositRampAfterUnits = 3 -- units delivered before the interval starts shrinking
PlotExpansionConfig.DepositRampFactor = 0.80 -- interval multiplier per unit past that; compounds
PlotExpansionConfig.DepositMinIntervalSeconds = 0.035 -- floor, so it never outruns what reads on screen

-- CHUNK RAMP (server-side, PlotService.OnDepositPlot)
-- The interval ramp above can only ever reach one unit per frame, so on its own the fill flattens off
-- at roughly 28 units a second and a big plot stays a fixed grind however long you stand there. Past
-- DepositChunkRampAfterUnits each tick starts carrying MORE, which is the part with no ceiling: the
-- longer a fill runs the bigger the chunks get, so it keeps building instead of levelling out.
-- Scaled from what is already banked on that plot, not from anything the client sends.
PlotExpansionConfig.DepositChunkRampAfterUnits = 8 -- units banked before the chunk starts growing
PlotExpansionConfig.DepositChunkRampEveryUnits = 6 -- further units banked per +1 on the chunk size
PlotExpansionConfig.DepositMaxPerTick = 20 -- ceiling on the chunk; keeps one tick from clearing a whole plot
-- Feeding requires STANDING ON the pad, not just being near it, so walking off stops the flow.
-- Measured against the pad's own footprint rather than a radius, so a bigger or smaller pad needs no
-- retuning here.
PlotExpansionConfig.DepositEdgeMargin = 1.5 -- studs of slack outside the pad's edge, so the very rim still counts
PlotExpansionConfig.DepositHeightTolerance = 8 -- studs above or below; stops a roof overhead counting as standing on it
PlotExpansionConfig.DepositPopSoundName = "Pop" -- played per chunk delivered; resolved under SoundService.SFX
-- PACING RULE: each early plot costs LESS than one full harvest of the trees you already own, so you
-- never have to sit through a 33s regrow cycle to afford the next step. A tree yields ~6 logs, so the
-- budget is roughly (trees owned x 6). Break this and the opening stalls on waiting, not on chopping.
--
-- ============================================================================================
-- THE FULL ISLAND, PRICED (v3.8.47). Read this before changing a number.
-- ============================================================================================
--
-- WHAT ORDERS THE GAME. Material access is gated on the NODE, not here:
--   Bamboo    Axe 2        Iron   Pickaxe 2      Mushroom  Axe 3       Sandstone  Pickaxe 3
--   Logs, Stone and Cactus need no tool level at all.
-- So ToolUpgradeConfig's four prices, not this table, decide WHEN a tier opens. This table decides
-- how much of it you have to bring back.
--
-- WHERE EACH MATERIAL PHYSICALLY IS (counted off the tagged nodes in Assets.GAME.Plot):
--   Logs      trees, everywhere within two plots of spawn
--   Stone     WEST only  - x -1..-3, y 3..6
--   Bamboo    EAST only  - x 1..5, y 3..7
--   Iron      WEST plateau - x -1..-3, y 6..9
--   Mushroom  FOREST EAST - x 0..5, y 8..12
--   Sandstone FOREST CENTRE - x -2..1, y 10..12
--   Cactus    FOREST WEST - x -3..-5, y 8..12 (no tool needed; the Forest's answer to Logs)
--
-- TERRACES. The island is three flat levels and a pad only offers a plot on its OWN level, so the
-- route is not free-form. Every climb inside Grasslands is one of three ramps: "-1,2" and "3,2" reach
-- the middle terrace, and "0,5" is the ONLY way onto the top plateau. Those four tiles plus the
-- Sawmill are the game's chokepoints, and they are therefore priced in PLANKS AND CASH ONLY - a
-- material cost on a chokepoint can strand a player who took the other branch.
--
-- BRANCHES MAY DEMAND THEIR OWN TIER. Off a chokepoint the route is known, so a cost may name what
-- that branch produces: the west strip charges Stone once "-3,4"'s rocks are behind it, the east
-- strip charges Bamboo, the plateau charges Brick and Clothing. Where a branch could be entered from
-- two directions the cost falls back to Planks, which every player always has.
--
-- MYSTICAL FOREST IS UNCONSTRAINED. Its gate is the Mega Tree, and "3,7" cannot be bought until every
-- other Grasslands plot is owned - so a player standing in the Forest owns every Grasslands machine
-- by construction. Forest costs may name Pot, Clothing and IronBar freely. Only the Forest's OWN
-- chains need care, and they are honoured: MushroomStew needs the Cauldron on "1,9" so it appears
-- from y=11, and Glass needs the Furnace on "1,11" so it appears only at y=12 on the east side.
--
-- SCALE (v3.8.47, second pass). The first pass priced plots in materials ALONE and the numbers it
-- needed to reach were absurd - 430 planks for one low-strip tile, 1,800 across the opening ring. A
-- plank is a felled tree carried to a saw, so a four-figure plank cost is an hour of one action.
--
-- Every plot now splits its price across CASH and one or two MATERIALS, which lets both halves be
-- small: the opening ring is ~380 planks, ~540 logs and ~4,000 Cash rather than 1,800 planks. Cash is
-- the part that scales into the tens of thousands late on, because cash is what income scales with;
-- material lines stay in the tens and low hundreds all game so a pad always reads as a short fill.
--
-- RAW LOGS ARE BACK IN THE EARLY COSTS alongside planks. Every opening plot asking for planks made
-- the first twenty minutes one loop - chop, walk to the saw, walk back - and a log line lets a plot be
-- paid straight off the axe. The alternating pattern is deliberate: it is what keeps the sawmill
-- feeling like a choice about WHEN to process rather than a toll on everything.
--
-- ============================================================================================
-- THE OPENING IS COMPRESSED TO A TWO MINUTE RUN AT STONE (v3.8.88). Read this before raising a
-- number back up.
-- ============================================================================================
--
-- Jimmy's note, and Marc agreed: a new player has to be standing on rock inside two or three
-- minutes. Under the v3.8.47 curve the nearest stone was ~294 logs of chopping away - about three
-- and a half minutes of FLAWLESS play and eight to fifteen for anyone learning the game.
--
-- THE STONE LANE is the six plots that route there, and it is the cheapest path off spawn by design:
--
--   "-1,0"  Logs 5     ->  "-1,1"  Logs 12   ->  "0,1"  Logs 10  (Sawmill)
--   "-1,2"  Planks 10  ->  "-1,3"  Planks 20 ->  "-2,3"  Planks 30   FOUR ROCK NODES
--                                                (or "-1,4" Planks 30, three)
--
-- 27 logs and 60 planks - 87 logs of chopping all in, against 294. Materials only: no cash line
-- anywhere on the lane, so the merchant is not on the critical path and the player never has to walk
-- the wrong way to be allowed to continue.
--
-- HALF THE COMPRESSION IS NOT IN THIS FILE. RegrowDelaySeconds went 30 -> 12 in
-- ResourceNodeCatalog at the same time, and the two are meant to be read together: prices alone
-- could not have done it, because with three trees on "0,0" a player cleared their whole island in
-- six seconds and then had nothing to swing at for twenty-seven. Cheaper plots do not help someone
-- who is standing still. Roughly 3x the logs a minute at spawn, ~1.3x by the bamboo tier.
--
-- THE CUT DECAYS OUTWARD, so the rest of the game keeps the shape it was priced into. Every band is
-- a share of what v3.8.47 authored:
--   the stone lane                          ~0.30x
--   the rest of the opening ring, y <= 2    ~0.35x   (both directions, so neither side is a cliff)
--   the west low strip, "-3,3".."-3,5"      ~0.45x
--   the x = -4 column                       ~0.65x
--   the Mine, "-1,5" and the Stonecutter    ~0.65x
--   everything from the plateau onward      UNTOUCHED
--
-- The east low strip and the bamboo band are deliberately NOT in that list. They are the Axe 2 tier
-- rather than the opening, and cutting them would re-time the tool gate the whole midgame hangs off.
-- The band that had to stay consistent is y <= 2, and both halves of it moved together.
PlotExpansionConfig.PlotCosts = {
	-- TUTORIAL. Paid in what the axe already gives you, before the merchant exists at all - so no cash
	-- line here: the wallet starts at zero and there is nowhere to earn any yet.
	["1,0"] = { Logs = 5 }, -- 2 trees owned, ~12 logs a harvest
	["-1,0"] = { Logs = 5 }, -- 5 trees owned, ~30 logs a harvest. ON THE STONE LANE
	["0,1"] = { Logs = 10 }, -- Sawmill. Logs only: this unlocks planks. ON THE STONE LANE
	["0,-1"] = { Logs = 8, Planks = 4 }, -- Merchant. First cost that needs the sawmill first

	-- OPENING RING (y <= 2). Alternating logs and planks with a small cash line, ~4,000 across the
	-- whole ring - which the timed reward track alone nearly covers in its first fifteen minutes.
	-- CASH IS ON ABOUT HALF THE PLOTS, NOT ALL OF THEM (v3.8.47, Marc's call after playing it). Every
	-- plot carrying a cash line meant a cash drought froze expansion in EVERY direction at once - there
	-- was nowhere to push while the wallet refilled. From here on the bands alternate, so whichever way
	-- a player turns there is a materials-only neighbour they can always work toward, and the cash plots
	-- read as the deliberate ones. Materials-only plots carry a slightly bigger pile to compensate.
	["1,1"] = { Logs = 8 },
	["-1,1"] = { Logs = 12 }, -- ON THE STONE LANE
	["2,0"] = { Planks = 6, Cash = 40 },
	["-2,0"] = { Logs = 15, Planks = 5 },
	["0,2"] = { Planks = 8},
	["1,2"] = { Logs = 18, Planks = 6 }, -- Worker Hut
	["2,1"] = { Planks = 10 },
	["-2,1"] = { Logs = 22, Planks = 7 },
	["2,2"] = { Planks = 12 },
	["-2,2"] = { Logs = 26, Planks = 9 },
	["-1,2"] = { Planks = 10 }, -- RAMP to the middle terrace. ON THE STONE LANE, cut hardest
	["3,0"] = { Logs = 30, Planks = 10 },
	["-3,1"] = { Planks = 14},
	["3,1"] = { Logs = 34, Planks = 11 },
	["-3,2"] = { Planks = 16},
	["3,2"] = { Logs = 26}, -- RAMP to the middle terrace
	["4,1"] = { Logs = 32, Planks = 13 },
	["4,2"] = { Planks = 18, Stone = 12 },

	-- WEST LOW STRIP. The stone approach. "-3,4" is the first plot with rocks on it, so nothing before
	-- it may ask for Stone and "-3,5" - which ramps to the Stonecutter - is the first that does.
	-- CASH CUT ~30% ACROSS THIS BAND AND THE MIDDLE TERRACE (v3.8.47, second look). It was priced
	-- against an assumed 300 Cash/min at the stone tier, and nothing in the game delivered that: stone,
	-- brick and coal were all unsellable, so unlocking a whole material moved income by ZERO and the
	-- band was still being paid for out of planks at 4. Brick now sells and the Mine runs 2.5x faster,
	-- which is the real fix; these numbers come down to meet them rather than doing the work alone.
	["-3,3"] = { Planks = 24 },
	["-3,4"] = { Logs = 45, Planks = 15 }, -- first Rock nodes on the LOW strip (3 of them)
	["-3,5"] = { Planks = 40, Stone = 18, Cash = 250 }, -- RAMP to the Stonecutter
	-- The x = -4 column is empty scenery and can be entered from either end, so it stays on planks.
	["-4,3"] = { Planks = 32, Stone = 30, Cash = 260 },
	["-4,4"] = { Planks = 70, Stone = 80, Cash = 150 },
	["-4,5"] = { Planks = 70, Stone = 60, Cash = 500 },
	["-4,6"] = { Brick = 40, Stone = 200, Cash = 4500 },
	["-4,7"] = { Brick = 60, IronOre = 120, Cash = 10000 }, -- borders the Forest cactus strip

	-- EAST LOW STRIP. The bamboo approach. x = 4 stays on planks because it is reachable straight off
	-- the opening ring; the x = 5 spur behind it is where Axe 2 starts paying for itself.
	["4,3"] = { Planks = 45, Stone = 35, Cash = 420 },
	["4,4"] = { Bamboo = 120, Planks = 140, Stone = 60 },
	["4,5"] = { Bamboo = 180, Brick = 8, Planks = 120, Cash = 400 },
	["4,6"] = { Bamboo = 200, Brick = 25, Cash = 4000 },
	["4,7"] = { Bamboo = 250, Brick = 40, Clothing = 6, Cash = 9000 }, -- borders the Forest
	["5,5"] = { Bamboo = 240, Planks = 110, Stone = 70, Cash = 600 },
	["5,6"] = { Bamboo = 260, Brick = 30, Cash = 5000 },
	["5,7"] = { Bamboo = 320, Brick = 45, Clothing = 8, Cash = 10000 },

	-- MIDDLE TERRACE, WEST. Stone and the machines that eat it.
	["-1,3"] = { Planks = 20 }, -- ON THE STONE LANE
	-- THE TWO PLOTS THE OPENING IS NOW BUILT TO REACH. "-2,3" carries FOUR Rock nodes and "-1,4"
	-- three, and they are the nearest stone to spawn in the game - everything above is priced so that
	-- one of these two is bought around the two minute mark.
	--
	-- "-1,4" CARRIED A 750 CASH LINE AND IT IS GONE. Cash comes from the merchant on "0,-1", which is
	-- in the opposite direction, so that one number forced a fresh player to buy a second plot, walk
	-- back across the island and sell ~190 planks before they were allowed to touch a rock. The whole
	-- lane is materials-only now: axe, saw, pad, repeat, with nothing else to learn first.
	["-1,4"] = { Planks = 30 }, -- Rock x3. ON THE STONE LANE
	["-2,3"] = { Planks = 30 }, -- Rock x4, the nearest stone in the game. ON THE STONE LANE
	-- Kept cheap for what it is: the Mine and the Stonecutter are the two plots that TURN ON this
	-- tier's income, so pricing them as if the player already had that income is the trap.
	["-2,4"] = { Planks = 45, Stone = 25, Cash = 650 }, -- Mine
	["-1,5"] = { Planks = 55, Stone = 36 },
	["-2,5"] = { Planks = 60, Stone = 50, Cash = 900 }, -- Stonecutter: brick

	-- MIDDLE TERRACE, EAST. Bamboo and the Loom. The Loom itself is planks-only - it is the machine
	-- that turns bamboo into anything, so charging bamboo for it would be a circle.
	["3,3"] = { Planks = 90 },
	["3,4"] = { Planks = 100},
	["2,3"] = { Planks = 115 },
	["2,4"] = { Planks = 75, Bamboo = 55 },
	["1,3"] = { Planks = 125 }, -- also reachable from "0,3" in the west
	["1,4"] = { Planks = 125 }, -- Loom, and the same rule as the Mine: it turns on the
	-- bamboo tier's income, so it is not priced as though you already had it.

	-- MIDDLE TERRACE, CENTRE. The spine both branches meet on, so planks only.
	["0,3"] = { Planks = 100 }, -- Golden Well
	["0,4"] = { Planks = 120, Cash = 1250 }, -- Banana Crate Crafter
	["0,5"] = { Planks = 135}, -- RAMP: the only way onto the plateau

	-- TOP PLATEAU. The last hour of Grasslands. "0,6" is the single gate onto it and is priced in
	-- planks for that reason; from there east runs on brick and bamboo, west on stone and iron.
	["0,6"] = { Planks = 180, Cash = 3000 }, -- Garden
	["0,7"] = { Planks = 130, Brick = 10 }, -- Windmill
	["1,6"] = { Planks = 140, Brick = 10}, -- the east plateau's own gate
	["1,5"] = { Brick = 5, Bamboo = 100 },
	["2,5"] = { Brick = 10, Bamboo = 120},
	["2,6"] = { Brick = 20, Bamboo = 150, Cash = 2000 }, -- Bee Plot
	["1,7"] = { Brick = 20, Clothing = 3, Cash = 3000 }, -- Cooking Station
	["2,7"] = { Brick = 25, Clothing = 4 },
	["3,5"] = { Bamboo = 200, Clothing = 4},
	["3,6"] = { Brick = 25, Clothing = 5 },
	["-1,6"] = { Planks = 160, Brick = 20}, -- the west plateau's own gate
	["-1,7"] = { Brick = 20, Stone = 160 }, -- first Iron nodes; needs Pickaxe 2
	["-2,6"] = { Brick = 25, Stone = 200 },
	["-2,7"] = { Brick = 35, IronOre = 50, Cash = 2500 }, -- Smelter
	["-3,6"] = { Brick = 35, IronOre = 70, Cash = 4200 }, -- Kiln
	["-3,7"] = { Brick = 30, IronOre = 100 },

	-- THE MEGA TREE. Last plot of the biome by rule, so every Grasslands machine is already standing
	-- and it can ask for the top of every chain at once. This is the wall the first biome builds to.
	["3,7"] = { Pot = 8, Clothing = 12, IronBar = 30, Cash = 20000 },

	-- ==========================================================================================
	-- MYSTICAL FOREST
	-- ==========================================================================================
	-- ENTRY ROW (y = 8). Paid entirely in Grasslands goods: the player arrives with every machine and
	-- nothing Forest-made yet, and Mushroom still needs Axe 3.
	["0,8"] = { Clothing = 5, Pot = 2 },
	["1,8"] = { Clothing = 6, Pot = 3},
	["2,8"] = { Clothing = 8, IronBar = 16},
	["3,8"] = { Clothing = 9, IronBar = 18},
	["-1,8"] = { Clothing = 6, Pot = 3 },
	["-2,8"] = { Clothing = 8, IronBar = 16 },
	["-3,8"] = { Clothing = 9, IronBar = 18 },

	-- y = 9. Still Grasslands goods. "1,9" is the Cauldron and "3,9" the Fairy Hut, so neither may ask
	-- for what it is about to produce.
	["0,9"] = { Pot = 4, IronBar = 22},
	["1,9"] = { Pot = 5, Clothing = 11, Cash = 10000 }, -- Cauldron: mushroom stew
	["2,9"] = { Pot = 5, IronBar = 25},
	["3,9"] = { Pot = 6, Clothing = 14, Cash = 15000 }, -- Fairy Hut
	["-1,9"] = { Pot = 4, IronBar = 22},
	["-2,9"] = { Pot = 5, IronBar = 25},
	["-3,9"] = { Pot = 6, Clothing = 14},

	-- y = 10. Mushroom arrives on the east, where the caps actually grow. The west column is the
	-- sandstone approach and has no mushrooms on it, so it stays on Grasslands goods one row longer.
	["0,10"] = { Mushroom = 150 },
	["1,10"] = { Mushroom = 220},
	["2,10"] = { Mushroom = 320 },
	["3,10"] = { Mushroom = 450},
	["-1,10"] = { Pot = 7, IronBar = 32 }, -- first Sandstone nodes
	["-2,10"] = { Pot = 8, IronBar = 38},
	["-3,10"] = { Pot = 9, Clothing = 18 }, -- first Cactus on the plateau

	-- y = 11. Mushroom Stew - the Cauldron on "1,9" is four plots behind by now - and Sandstone in the
	-- centre-west, which is Pickaxe 3's whole reason to exist. 20 mushrooms a bowl, so a stew cost is a
	-- mushroom cost with a walk to the Cauldron in the middle of it.
	["0,11"] = { MushroomStew = 10, Cash = 8000 },
	["1,11"] = { MushroomStew = 14 , Cash = 20000}, -- Glass Furnace
	["2,11"] = { MushroomStew = 18, Mushroom = 700, Cash = 12000 },
	["3,11"] = { MushroomStew = 24, Mushroom = 900, Cash = 25000 }, -- Potion Station
	["-1,11"] = { Sandstone = 75, Cash = 6000 },
	["-2,11"] = { Sandstone = 95, Cash = 9000},
	["-3,11"] = { Cactus = 70, Cash = 6000 },

	-- y = 12. The last row in the game. Glass only appears here and only east of centre, because the
	-- Furnace that makes it stands on "1,11" directly below.
	["0,12"] = { Sandstone = 120, MushroomStew = 28, Cash = 15000 },
	["1,12"] = { Glass = 8, Sandstone = 140, Cash = 18000},
	["2,12"] = { Glass = 10, Mushroom = 1600, Cash = 22000 },
	["3,12"] = { Glass = 15, MushroomStew = 45, Cash = 30000 }, -- top of the Forest east column
	["-1,12"] = { Sandstone = 160, Cash = 16000 },
	["-2,12"] = { Sandstone = 185, Cash = 20000},
	["-3,12"] = { Cactus = 115, Cash = 14000 },

	-- y = 13 (v3.9.237), the Forest's last row. One step past y = 12 on both halves: cash ~1.3-1.5x, and
	-- each tile asks for the material its own column grows (cactus west, sandstone centre, mushroom
	-- east) plus Glass, since every player this far has had the Furnace on "1,11" for two rows.
	["-5,13"] = { Cactus = 100, Rope = 15 },
	["-4,13"] = { Cactus = 230, Rope = 22 },
	["-3,13"] = { Cactus = 170, Glass = 6, Cash = 12000 },
	["-2,13"] = { Sandstone = 220, Glass = 15, Cash = 5000 }, -- Cactus Spindel: cactus -> rope
	["-1,13"] = { Sandstone = 200, Glass = 25 },
	["0,13"] = { Sandstone = 180, MushroomStew = 35, Cash = 12000 },
	["1,13"] = { Glass = 14, Sandstone = 200, Cash = 10000 },
	["2,13"] = { Glass = 16, Mushroom = 950, Cash = 12000 },

	-- THE MEGA MUSHROOM - the Forest's boss plot, the mirror of "3,7". Meant to be the LAST Forest plot
	-- (BiomeConfig.MegaTreePlots, set up with the MegaMushroom model), so like "3,7" it asks for the top
	-- of every Forest chain at once: the Furnace's Glass, the Cauldron's Stew, the Potion Station's
	-- Honey Potion. Rope (v3.9.238) too, now the Spindel on "-2,13" makes it.
	["3,13"] = { Glass = 25, MushroomStew = 30, HoneyPotion = 8, Rope = 40, Cash = 30000 },

	-- The east shore end of y = 13 (v3.9.245), one step past 4,12 / 5,12 on the mushroom side. These are
	-- Forest plots, so they must be owned before "3,13" opens.
	["4,13"] = { Mushroom = 700, Glass = 6, Cash = 12000 },
	["5,13"] = { Mushroom = 500, Cash = 10000 },

	-- ==========================================================================================
	-- AUTUMN 10% CHEAPER (v3.9.565) [Marc: "make the previous biome 10% easier ... so newer players can catch
	-- up quicker"]: every amount on every Autumn Heights tile (Biome attribute) x0.9, Cash to the nearest 100.
	-- AUTUMN HEIGHTS
	-- ==========================================================================================
	-- ENTRY ROW (y = 14, v3.9.245). Opens only once the Mega Mushroom has fallen, and Birch needs axe 5,
	-- so - exactly as the Forest's entry row was paid in Grasslands goods - this row is paid ENTIRELY in
	-- Forest goods (Rope, Glass, Stew, Sandstone, Mushroom, Cactus). Cash picks up just under the Forest's
	-- last row: the boss plot was 50,000, so a first Autumn plot sits around 20,000-40,000.
	-- Low shores (x = -5, -4, 4, 5) are the cheaper ends, the same shape as every row below.
	--
	-- NO CASH (v3.9.257). The entry row is paid in Forest MATERIALS only - the cash it used to ask
	-- (20,000-40,000) was folded into roughly 1.7-1.9x more of each material, so arriving in Autumn is
	-- about using the stockpile the Forest built rather than a cash wall stacked on top of Axe 5 /
	-- Pickaxe 4.
	-- Two plots keep some Cash (the Sawmill's and the far east of the plateau), and the low SHORE plots
	-- ask for Shells from fishing (v3.9.258) - a beach plot paid in beach finds. Shells drop on ~1 in 10
	-- catches, so 8-14 is a session or two at the dock, not a grind.
	["-5,14"] = { Cactus = 180, Rope = 36, Shell = 9 },
	["-4,14"] = { Rope = 50, Cactus = 108 },
	["-3,14"] = { Glass = 20, Rope = 36 },
	["-2,14"] = { Glass = 22, Sandstone = 342 },
	["-1,14"] = { Glass = 22, MushroomStew = 50 },
	["0,14"] = { Glass = 25, MushroomStew = 54 },
	["1,14"] = { Glass = 27, Sandstone = 378 },
	["2,14"] = { Glass = 22, Mushroom = 585 }, -- Birch Sawmill
	["3,14"] = { Glass = 23, Rope = 36, Cash = 21600 },
	["4,14"] = { Rope = 27, Mushroom = 2700, Shell = 11 },
	["5,14"] = { Mushroom = 2520, Shell = 13 },

	-- ROW 15 (v3.9.254): the first row paid in AUTUMN materials, raw ones. Each side asks for what it
	-- grows - west (copper) asks Copper Ore, east (birch) asks Birch Logs and the first Birch Planks from
	-- the Sawmill on "2,14", which is bought on row 14. Cash ~1.4x row 14. The Copper Furnace's own plot
	-- ("-2,15") asks only ore and Glass, so a player who went west first is never stuck needing planks.
	["-5,15"] = { CopperOre = 108, Rope = 18, Cash = 2700 },
	["-4,15"] = { CopperOre = 135, Cash = 21600 },
	["-3,15"] = { CopperOre = 45, Glass = 9},
	["-2,15"] = { CopperOre = 135, Glass = 23,}, -- Copper Furnace
	["-1,15"] = { BirchLogs = 162, BirchPlanks = 11 },
	["0,15"] = { BirchLogs = 180, BirchPlanks = 14, Cash = 2300 },
	["1,15"] = { BirchPlanks = 16, Glass = 11, Cash = 13500 },
	["2,15"] = { BirchLogs = 180, BirchPlanks = 18, Cash = 22500 },
	["3,15"] = { BirchPlanks = 20, Rope = 27, Cash = 29700 },
	["4,15"] = { BirchLogs = 144, Cash = 4500 },
	["5,15"] = { BirchLogs = 126, Cash = 2700 },

	-- ROW 16 (v3.9.254): paid in Autumn's PROCESSED materials - Copper Bars (Furnace, "-2,15") and Birch
	-- Planks (Sawmill, "2,14") - on both sides, so the two halves of the biome finally meet. Cash ~1.4x
	-- row 15. The Cider Keg's plot ("2,16") asks for its machine's Glass as well, never for Cider itself.
	["-5,16"] = { CopperBar = 5, CopperOre = 90, Cash = 27000 },
	["-4,16"] = { CopperBar = 7, Cash = 30600 },
	["-3,16"] = { CopperBar = 9, BirchPlanks = 41 },
	["-2,16"] = { CopperBar = 11, BirchPlanks = 54, Cash = 3600 },
	["-1,16"] = { BirchPlanks = 27, CopperBar = 7, Cash = 13500 },
	["0,16"] = { BirchPlanks = 29, CopperBar = 9, Cash = 22500 },
	["1,16"] = { BirchPlanks = 32, CopperBar = 11 },
	["2,16"] = { BirchPlanks = 36, CopperBar = 13, Glass = 14, Cash = 42300 }, -- Apple Cider Keg
	["3,16"] = { BirchPlanks = 36, CopperBar = 14, Cash = 45000 },
	-- The east end of row 16 (v3.9.262): the ramp plot and the shore, paid in shells and birch.
	["4,16"] = { BirchPlanks = 19, Shell = 12 },
	["5,16"] = { BirchLogs = 306, Shell = 14, Cash = 30600 },

	-- ROWS 17-18 (v3.9.262): the deep end of Autumn Heights. Copper Bars and Birch Planks keep climbing,
	-- and the biome's own finds join in - Berries on the bush plots, Acorns on the copper side, a little
	-- Apple Juice on the top plots, Shells on the shores. ONE IN THREE plots also asks Cash (8 of 24);
	-- the rest are materials only, so the climb is about what the island makes, not a cash wall.
	--
	-- HARDER (v3.9.263): every material ~1.4x and Cash ~1.25x over the first pass, which read as too easy
	-- for the deep end of the third biome. Two rows now ask about 840 Birch Planks.
	["-5,17"] = { CopperBar = 20, CopperOre = 243, Acorn = 5 },
	["-4,17"] = { CopperBar = 23, Acorn = 9 },
	["-3,17"] = { CopperBar = 25, BirchPlanks = 24, Cash = 18000 },
	["-2,17"] = { BirchPlanks = 32, CopperBar = 20, Berry = 63 },
	["-1,17"] = { BirchPlanks = 40, Berry = 83 },
	["0,17"] = { BirchPlanks = 44, CopperBar = 45 },
	["1,17"] = { BirchPlanks = 44, CopperBar = 25, AppleCider = 4, Cash = 9000 },
	["2,17"] = { BirchPlanks = 48, CopperBar = 45 },
	["3,17"] = { BirchPlanks = 48, Berry = 99, Acorn = 14 },
	["4,17"] = { BirchLogs = 477, Shell = 21 },
	["5,17"] = { BirchLogs = 513, BirchPlanks = 20 },
	["-5,18"] = { CopperBar = 29, CopperOre = 360, Acorn = 5 },
	["-4,18"] = { CopperBar = 32, Acorn = 11 },
	["-3,18"] = { BirchPlanks = 51, CopperBar = 29, Shell = 9 },
	["-2,18"] = { BirchPlanks = 56, CopperBar = 32, Cash = 138600 },
	["-1,18"] = { BirchPlanks = 56, Berry = 117, Cash = 85500 },
	["0,18"] = { BirchPlanks = 60, CopperBar = 35, AppleCider = 4, Cash = 90000 },
	["1,18"] = { BirchPlanks = 63, CopperBar = 39, Cash = 155700 },
	["2,18"] = { BirchPlanks = 63, CopperBar = 39, Berry = 126 },
	["3,18"] = { BirchPlanks = 71, CopperBar = 41, AppleCider = 4, Cash = 108000 },
	["4,18"] = { BirchPlanks = 135, Shell = 24, Cash = 63000 },
	["5,18"] = { BirchLogs = 558, BirchPlanks = 135 }, -- planks 550 -> 150 (v3.9.448; 550 was 2,750 logs' worth)

	-- ROW 19 (v3.9.434, rebalanced v3.9.438): the new last row of Autumn Heights. About 25% over row 18,
	-- the same step as row 17 -> 18. COPPER SCRAP (from the processor on -2,19) is in six of them - never on
	-- -2,19 itself; where scrap was added, the Cash ask came down so the total stays in line.
	["-5,19"] = { Acorn = 6, CopperBar = 36, CopperOre = 450 },
	["-4,19"] = { Acorn = 14, CopperBar = 40 },
	["-3,19"] = { BirchPlanks = 65, CopperBar = 36, Shell = 12 },
	["-2,19"] = { BirchPlanks = 70, Cash = 171000, CopperBar = 40 }, -- the Copper Scrap Processor's own tile: no scrap, or nobody could ever make any
	["-1,19"] = { Berry = 144, BirchPlanks = 70, CopperScrap = 2 },
	["0,19"] = { AppleCider = 5, BirchPlanks = 76, Cash = 99000, CopperScrap = 3 },
	["1,19"] = { BirchPlanks = 79, Cash = 126000, CopperBar = 49, CopperScrap = 3 },
	["2,19"] = { Berry = 158, BirchPlanks = 79, CopperScrap = 4 },
	["3,19"] = { AppleCider = 5, BirchPlanks = 89, Cash = 108000, CopperScrap = 5 },
	["4,19"] = { BirchPlanks = 171, Cash = 81000, Shell = 31 },
	["5,19"] = { BirchLogs = 702, BirchPlanks = 81, CopperScrap = 2 },

	-- ROW 20 (v3.9.515): row 19's tiles copied north, +25% on row 19 (same step). -2,20 can take scrap now -
	-- the processor stays on -2,19.
	["-5,20"] = { Acorn = 8, CopperBar = 45, CopperOre = 563 },
	["-4,20"] = { Acorn = 17, CopperBar = 50 },
	["-3,20"] = { BirchPlanks = 81, CopperBar = 45, Shell = 14 },
	["-2,20"] = { BirchPlanks = 88, Cash = 214200, CopperBar = 50, CopperScrap = 3 },
	-- THE AUTUMN HEIGHTS MEGA TREE (v3.9.516) - the biome's boss plot and last plot, so like "3,7" / "3,13"
	-- it asks for the top of every Autumn chain at once.
	["-1,20"] = { AppleCider = 7, BirchPlanks = 108, Cash = 225000, CopperBar = 63, CopperScrap = 7 },
	["0,20"] = { AppleCider = 5, BirchPlanks = 95, Cash = 124200, CopperScrap = 4 },
	["1,20"] = { BirchPlanks = 99, Cash = 157500, CopperBar = 61, CopperScrap = 4 },
	["2,20"] = { Berry = 198, BirchPlanks = 99, CopperScrap = 5 },
	["3,20"] = { AppleCider = 5, BirchPlanks = 112, Cash = 135000, CopperScrap = 5 },
	["4,20"] = { BirchPlanks = 214, Cash = 101700, Shell = 39 },
	["5,20"] = { BirchLogs = 878, BirchPlanks = 102, CopperScrap = 3 },

	-- SAVANNAH (v3.9.517). Opens after the Autumn Mega Tree.
	--
	-- ROW 21 (v3.9.522): ~15% over row 20, paid in AUTUMN goods only. Any row 21 tile can be the first one a
	-- player buys, and Acacia/Gold only grow on Savannah tiles, so asking for them here could leave the
	-- first plot unbuyable. Savannah materials start from row 22.
	["-5,21"] = { Acorn = 10, CopperBar = 58, CopperOre = 720 },
	["-4,21"] = { Acorn = 22, CopperBar = 63 },
	["-3,21"] = { BirchPlanks = 104, CopperBar = 58, Shell = 18 },
	["-2,21"] = { BirchPlanks = 130, CopperScrap = 6, Cash = 200000 },
	["-1,21"] = { Berry = 230, BirchPlanks = 113, CopperScrap = 4 },
	["0,21"] = { AppleCider = 7, BirchPlanks = 121, Cash = 160000, CopperScrap = 5 },
	["1,21"] = { BirchPlanks = 127, Cash = 200000, CopperBar = 78, CopperScrap = 5 },
	["2,21"] = { Berry = 253, BirchPlanks = 127, CopperScrap = 6 },
	["3,21"] = { AppleCider = 7, BirchPlanks = 143, Cash = 172000, CopperScrap = 7 },
	["4,21"] = { BirchPlanks = 274, Cash = 130000, Shell = 49 },
	["5,21"] = { BirchLogs = 1120, BirchPlanks = 130, CopperScrap = 4 },

	-- SAVANNAH BALANCE PASS (v3.9.560) [Marc: "balance the new savannah biome"]. Rows 22-25 re-costed so the
	-- Savannah asks for about as much WORK per tile as late Autumn did (row 20 wanted ~100-240 Birch Planks =
	-- 500-1,200 logs, plus Copper Scrap), climbing ~15% a row, and so every Savannah good is asked for only
	-- once a player can have made it:
	--   row 22  Acacia Logs + Gold Ore (no planks yet - the Acacia Sawmill IS on -2,22)
	--   row 23+ Acacia Planks
	--   row 25  Gold Bars (the Gold Furnace is on -5,24); no Gold Totems in plot costs yet
	-- A machine's own tile never asks for that machine's product. Autumn goods stay in every cost.

	-- ROW 22: entered from row 21, which grows Acacia (and Gold on the west end).
	["-6,22"] = { Acorn = 14, CopperBar = 80, GoldOre = 90 }, -- off the west edge, only reached from -5,22
	["-5,22"] = { Acorn = 12, CopperBar = 66, GoldOre = 60 },
	["-4,22"] = { CopperBar = 72, GoldOre = 75 },
	["-3,22"] = { AcaciaLogs = 180, BirchPlanks = 120, Shell = 20 },
	["-2,22"] = { AcaciaLogs = 210, BirchPlanks = 140, Cash = 210000 }, -- the Acacia Sawmill
	["-1,22"] = { AcaciaLogs = 225, Berry = 260, CopperScrap = 5 },
	["0,22"] = { AcaciaLogs = 240, AppleCider = 8, Cash = 180000 },
	["1,22"] = { AcaciaLogs = 255, Cash = 220000, CopperBar = 88 },
	["2,22"] = { AcaciaLogs = 270, Berry = 290, CopperScrap = 7 },
	["3,22"] = { AcaciaLogs = 285, AppleCider = 8, Cash = 195000 },
	["4,22"] = { AcaciaLogs = 315, BirchPlanks = 300, Shell = 55 },
	["5,22"] = { AcaciaLogs = 360, BirchLogs = 1250, CopperScrap = 5 },

	-- ROW 23: Acacia Planks join (10 logs + 1 coal each).
	["-7,23"] = { Acorn = 18, CopperBar = 106, GoldOre = 120 }, -- hand-built, only reached from -6,23
	["-6,23"] = { Acorn = 16, CopperBar = 92, GoldOre = 105 },
	["-5,23"] = { Acorn = 14, CopperBar = 76, GoldOre = 70 },
	["-4,23"] = { CopperBar = 83, GoldOre = 86 },
	["-3,23"] = { AcaciaPlanks = 10, GoldOre = 60, Shell = 23 },
	["-2,23"] = { AcaciaLogs = 240, AcaciaPlanks = 12, Cash = 240000 },
	["-1,23"] = { AcaciaLogs = 258, AcaciaPlanks = 12, CopperScrap = 6 },
	["0,23"] = { AcaciaLogs = 276, AppleCider = 9, Cash = 207000 },
	["1,23"] = { AcaciaPlanks = 16, Cash = 253000, CopperBar = 101 },
	["2,23"] = { AcaciaLogs = 310, AcaciaPlanks = 14, CopperScrap = 8 },
	["3,23"] = { AcaciaLogs = 327, AppleCider = 9, Cash = 224000 },
	["4,23"] = { AcaciaPlanks = 20, BirchPlanks = 345, Shell = 63 },
	["5,23"] = { AcaciaLogs = 414, BirchLogs = 1440, CopperScrap = 6 },

	-- ROW 24: the machine row (Gold Furnace -5,24, Totem Kiln 2,24). v3.9.561 [Marc: "make the later plots be
	-- v3.9.564 [Marc: "make the later ones cost more gold bars ... same with planks"]: Acacia Planks x1.5 on rows
	-- 24-25, Gold Bars x2 on row 25.
	-- more difficult material wise"]: materials ~1.6x the v3.9.560 pass, Cash unchanged.
	["-8,24"] = { Acorn = 30, CopperBar = 210, GoldOre = 260 }, -- only reached from -7,24
	["-7,24"] = { Acorn = 26, CopperBar = 185, GoldOre = 225 },
	["-6,24"] = { AcaciaPlanks = 40, CopperBar = 160, GoldOre = 200 },
	["-5,24"] = { Acorn = 22, CopperBar = 130, GoldOre = 200, Cash = 260000 }, -- the Gold Furnace
	["-4,24"] = { AcaciaPlanks = 45, CopperBar = 145, GoldOre = 165 },
	["-3,24"] = { AcaciaPlanks = 50, GoldOre = 150, Shell = 40 },
	["-2,24"] = { AcaciaLogs = 450, AcaciaPlanks = 50, Cash = 276000 },
	["-1,24"] = { AcaciaLogs = 480, AcaciaPlanks = 50, CopperScrap = 12 },
	["0,24"] = { AcaciaPlanks = 60, AppleCider = 16, Cash = 238000 },
	["1,24"] = { AcaciaLogs = 540, Cash = 291000, CopperBar = 180 },
	["2,24"] = { AcaciaPlanks = 65, GoldOre = 230, Cash = 300000 }, -- the Totem Kiln
	["3,24"] = { AcaciaLogs = 600, AcaciaPlanks = 60, Cash = 258000 },
	["4,24"] = { AcaciaPlanks = 75, BirchPlanks = 600, Shell = 110 },
	["5,24"] = { AcaciaLogs = 760, BirchLogs = 2500, CopperScrap = 12 },

	-- ROW 25: the last row. v3.9.561: materials ~2.2x the v3.9.560 pass, Cash unchanged. Gold Bars on most tiles,
	-- and GOLD TOTEMS on 1-3,25 (above the Totem Kiln) - the first plot costs to ask for them.
	["-8,25"] = { CopperBar = 260, GoldBar = 10, GoldOre = 320 },
	["-7,25"] = { CopperBar = 230, GoldBar = 10, GoldOre = 280 },
	["-6,25"] = { Acorn = 35, CopperBar = 200, GoldBar = 6, GoldOre = 240 },
	["-5,25"] = { CopperBar = 170, GoldBar = 8, GoldOre = 200 },
	["-4,25"] = { AcaciaPlanks = 70, CopperBar = 180, GoldBar = 6 },
	["-3,25"] = { AcaciaPlanks = 75, GoldBar = 8, Shell = 50 },
	["-2,25"] = { AcaciaLogs = 650, AcaciaPlanks = 75, GoldBar = 6, Cash = 317000 },
	["-1,25"] = { AcaciaPlanks = 85, CopperScrap = 15, GoldBar = 10 },
	["0,25"] = { AcaciaLogs = 720, AppleCider = 20, GoldBar = 6, Cash = 274000 },
	["1,25"] = { AcaciaPlanks = 90, Cash = 335000, GoldTotem = 1 },
	["2,25"] = { AcaciaLogs = 800, AcaciaPlanks = 85, GoldTotem = 1 },
	["3,25"] = { AcaciaPlanks = 100, Cash = 297000, GoldTotem = 2 },
	["4,25"] = { AcaciaPlanks = 105, BirchPlanks = 800, GoldBar = 8 },
	["5,25"] = { AcaciaLogs = 1000, BirchLogs = 3000, GoldBar = 12 },

	-- The two plateau tiles that hang off the ends of the top row.
	["-4,10"] = { Cactus = 140, Cash = 7000 },
	["4,10"] = { Mushroom = 260, Cash = 7000},

	-- FOREST WEST SHORE (low and middle terraces). Cactus needs no tool at all, which makes this strip
	-- the first thing a player can afford the moment the Mega Tree falls - the Forest's answer to Logs.
	["-4,8"] = { Clothing = 4 }, -- entered from Grasslands; no cactus in reach yet
	["-5,8"] = { Cactus = 22},
	["-4,9"] = { Cactus = 32 }, -- RAMP
	["-5,9"] = { Cactus = 45},
	["-5,10"] = { Cactus = 60 },
	["-5,11"] = { Cactus = 75, Cash = 5000},
	["-5,12"] = { Cactus = 90, Cash = 7000 },
	["-4,12"] = { Cactus = 105, Cash = 9000}, -- RAMP
	["-4,11"] = { Cactus = 120, Cash = 11000 }, -- RAMP up to "-3,11"

	-- FOREST EAST SHORE. The mirror of the west strip, but it runs along the mushroom side, so it
	-- switches from Grasslands goods to Mushroom once "5,10" puts caps within reach.
	["4,8"] = { Clothing = 4 },
	["5,8"] = { Bamboo = 150},
	["4,9"] = { Clothing = 5 }, -- RAMP
	["5,9"] = { Clothing = 7},
	["5,10"] = { Clothing = 10 },
	["5,11"] = { Mushroom = 500, Cash = 5000},
	["5,12"] = { Mushroom = 900, Cash = 7000 },
	["4,11"] = { Mushroom = 750, Cash = 11000}, -- RAMP up to "3,11"
	["4,12"] = { Mushroom = 1200, Cash = 9000 },
}

-- Fallback formula (curve ported 1:1 from Timber 2's Balancer:GetExpansionCost):
-- Amount = SmartRound(DefaultCostBase * (1 + M^2)) of DefaultCostMaterial, where M is the
-- coord magnitude * 1.5 pushed through the piecewise curve in PlotExpansionUtils.
PlotExpansionConfig.DefaultCostMaterial = "Logs"
PlotExpansionConfig.DefaultCostBase = 5

-- WHICH COST KEYS ARE CURRENCIES, and the artwork their row uses.
--
-- This table is the DEFINITION, not a lookup: PlotExpansionUtils.IsCurrency asks it whether a key is
-- paid from the wallet. Keeping the two together means a currency can never be added to a plot cost
-- without art for it, which is exactly how the first attempt drew a blank square.
--
-- The same coin the wallet bar, the merchant price tags and both tool stations use.
PlotExpansionConfig.CurrencyIcons = {
	Cash = "rbxassetid://94302028312083",
}

-- ASSETS (ReplicatedStorage.Assets.GAME)
PlotExpansionConfig.PlotModelName = "Plot" -- model containing unique tile models named by coord ("0,0", "1,0", ...)
PlotExpansionConfig.BuyPromptsName = "BuyPrompts" -- 4-pad walk-on prompt model (+X/-X/+Y/-Y)

-- WORLD (workspace.GAME.*)
PlotExpansionConfig.PlotsFolderName = "Plots" -- authored numbered slot parts + runtime player plot folders
PlotExpansionConfig.StarterSpawnName = "SpawnLocation" -- BasePart/SpawnLocation inside the player's cloned "0,0" tile
PlotExpansionConfig.PlayerSpawnHeight = 8 -- fallback studs above the "0,0" PrimaryPart if StarterSpawnName is missing
-- The character is held anchored on join until this probe finds ground under the spawn point, then
-- seated on whatever it hit. Cast from ABOVE the spawn rather than from the root, because the root is
-- the thing that may already have sunk into the floor by the time we look.
PlotExpansionConfig.SpawnGroundProbeHeight = 30 -- studs above the spawn point the probe starts from
PlotExpansionConfig.SpawnGroundProbeDepth = 200 -- studs it searches downward before giving up

-- TERRACES (v3.7.13)
-- The island is three FLAT LEVELS joined by ramps, and a buy pad may only point at a tile on the
-- SAME level as the tile it sits on. Without this a player stood on low ground beside a cliff was
-- offered the plot on TOP of the cliff, and could buy up the side of the island without ever
-- unlocking the ramp or the plot the ramp leads to.
--
-- LEVEL IS DERIVED, NOT AUTHORED. Measured across all 126 authored tiles, the top face of each land
-- slab lands on exactly one of three values - -15.6 (53 tiles), -3.6 (19) and +8.4 (54) - twelve
-- studs apart with NOTHING in between. There is no judgement call to make, so nothing is gained by
-- writing 126 numbers down where they can fall out of step with the geometry they describe.
--
-- RAMPS ARE AUTHORED, because they are NOT derivable. A ramp reads as a Union+Part pair climbing one
-- level, but height alone finds nothing: nearly every tile has a tree or a building rising 8+ studs
-- above its own ground. See Shared.GAME.World.PlotLevelUtils.
PlotExpansionConfig.LevelHeightStuds = 12 -- measured gap between terraces; also one ramp's rise
PlotExpansionConfig.LevelSnapTolerance = 4 -- studs a slab may miss an exact level by and still count
-- Attribute on a plot template in Assets.GAME.Plot naming the coord its ramp climbs to, e.g. "3,3"
-- on tile "3,2". The one exception to the same-level rule, and the sanctioned way up.
--
-- IT MUST NAME THE TILE THE RAMP PHYSICALLY CLIMBS ONTO, and nothing checks that for you. Five of
-- the twelve named a tile to the SIDE of the climb (v3.8.92): the ramp visibly ran one way and the
-- pad that lit up offered the plot beside it. Worst of them, "4,9" pointed at "3,9" across a 6-stud
-- step no player can walk up, while the flat join it actually leads to was refused.
--
-- The ramp platforms are corner-shaped, so several touch two upper tiles and reading the model in
-- Studio will not settle it. Measure instead - clone the tiles into workspace at their authored
-- positions and raycast: the centroid of this tile's own surface AT THE NEXT LEVEL UP names the
-- destination, and the edge whose ground is continuous within a couple of studs confirms it. Both
-- agreed on all twelve. Re-run it after moving any ramp, and re-run the reachability flood with it -
-- repointing a ramp can strand a whole terrace, and 126/126 must still be reachable from "0,0".
PlotExpansionConfig.RampAttributeName = "RampTo"

-- FEEL
PlotExpansionConfig.RiseTweenSeconds = 0.35 -- new-plot rise tween duration
PlotExpansionConfig.RiseTweenDepth = 40 -- studs the plot rises from
PlotExpansionConfig.BuyPadDebounceSeconds = 0.4
PlotExpansionConfig.BuyPromptRaycastHeight = 500 -- studs above each pad to start surface placement raycasts
PlotExpansionConfig.BuyPromptSurfaceOffset = 0.08 -- keeps the visual pad just above the hit surface

-- BUY PAD PLACEMENT (v1.8.9)
-- Pads answer one question: WHERE WOULD A PLAYER STANDING HERE ACTUALLY STAND? Everything below serves
-- that and nothing else. This replaced a name-driven system (BuyPromptMaxGroundRise plus a per-coord
-- BuyPromptGroundNames allowlist) that could not be made to work, because the part names that mattered
-- were Roblox defaults - "Part" and "Union" - which half the authored props also carry. Both keys are
-- gone; do not reintroduce a name list here.
--
-- The three things that were actually going wrong, all measured on the authored island:
--   1. The ray did not respect CanCollide, so pads landed on grass. All 246 grass/foliage parts on the
--      island are already CanCollide = false - the placement ray was the only thing treating them as
--      ground. RespectCanCollide alone fixes that whole class, with no names anywhere.
--   2. The visible ground is a MESH sitting about a stud above the Land slab. Where it did not quite
--      reach a pad's spot, a single ray fell through to the slab and the pad rendered under the lip.
--      Sampling the pad's whole footprint and taking the highest agreeing hit finds the lip.
--   3. The old 3-stud rise cutoff sat at the bottom edge of the flat-ground cluster. Measured across
--      every pad spot, the rise above the Land slab is BIMODAL with an empty band: 78 tiles at <=3
--      studs, NOTHING between 3 and 8, then 8 tiles at 11-13 (the plateau ramps) and the MegaTree alone
--      at 47. A ceiling in that empty band separates flat from raised ground with no ambiguity.
PlotExpansionConfig.BuyPromptWalkableCeiling = 14 -- studs above the Land slab a pad may still be placed on
PlotExpansionConfig.BuyPromptFootprintSamples = 3 -- N x N ray grid over the pad's own footprint
PlotExpansionConfig.BuyPromptMinFootprintSamples = 6 -- of those N*N, how many must agree before a surface counts
PlotExpansionConfig.BuyPromptSurfaceAgree = 2 -- studs two samples may differ by and still count as the same surface

-- LYING ON THE GROUND RATHER THAN LEVEL WITH THE WORLD (v3.9.3)
--
-- The placement above answers WHERE a pad goes; this answers WHICH WAY UP. Until now the answer was
-- always "flat", because only a height came back from the surface search and the pad kept whatever
-- rotation the ring gave it. On the terrace RAMPS that reads as a pad floating at a wrong angle over
-- sloped ground, which is what Marc reported.
--
-- The surface normal is now averaged over the same footprint samples that decide the height, and the
-- pad's UP axis is swung onto it. Its FACING is untouched - each pad points out along the edge it marks
-- and that must not change - so on flat ground the normal is world up and nothing moves at all.
PlotExpansionConfig.BuyPromptAlignToSlope = true
-- Past this the tilt is refused and the pad stays flat. A footprint ray that catches the vertical FACE
-- of a terrace reports a sideways normal, and obeying that would stand the pad on its edge; the ramps
-- themselves are far shallower than this, so the cap only ever rejects the pathological case.
PlotExpansionConfig.BuyPromptMaxTiltDegrees = 40
-- How far one footprint sample's tilt may differ from the pad's MIDDLE sample and still be counted
-- towards the average. Measured: the +X pad on tile "0,5" reads normals of 0 0 0 0 0 0 0 0 70 - eight
-- flat samples and a single corner ray catching a wall - and the raw mean of those leans a pad standing
-- on flat ground by 10 degrees. The height cluster cannot catch it, because a wall face beside the pad
-- is within two studs of the ground beside it.
PlotExpansionConfig.BuyPromptNormalAgreeDegrees = 20
PlotExpansionConfig.BuyPromptEdgeInset = 3 -- studs in from the Land slab's edge the pad ring sits
-- The slab is a bounding BOX and the visible land can stop well short of it - coastal tiles are cut
-- back to the shoreline. A pad that finds no ground at full reach is walked inward in steps of this
-- until it does, so a pad can never end up over open water. Reach itself is measured along the RING's
-- axes, not read off Slab.Size: tiles are authored at their own yaw, and "-3,3" has a 30x20 slab
-- turned 90 degrees to the ring, where the two disagree by 5 studs.
PlotExpansionConfig.BuyPromptInwardStep = 2 -- studs per inward step when a pad finds no ground
-- A tile MODEL replicates before its BaseParts do, and placement is driven from ChildAdded, so every
-- measurement used to be taken against a tile that was still arriving - which is why pads were wrong
-- most of the time and wrong DIFFERENTLY each reload. Placement now waits for the part count to reach
-- ExpectedParts, or to stop changing, before it measures anything.
PlotExpansionConfig.BuyPromptSettleSeconds = 5 -- how long to wait for a tile to finish replicating
-- CONTINUITY is what separates real raised ground from the two impostors in the 11-13 band. Every
-- genuine plateau surface is 14 studs across and covers a pad; the palm trunk on "-3,1" is 3.1 studs
-- and cannot. Only the Mystery Shop roof on "3,4" (9.3 studs) is wide enough to fool it, which is what
-- the authored anchor below is for.
--
-- THE ESCAPE HATCH. An optional folder inside an authored tile holding parts named +X/-X/+Y/-Y. Where
-- one exists that pad is placed on it verbatim and no detection runs at all. This is the supported way
-- to fix a tile the automatic rule gets wrong - drag a part, do not add a name to a config table.
PlotExpansionConfig.BuyPadAnchorsName = "BuyPadAnchors"
-- Names never treated as ground, matched on the part or any ancestor inside the tile. These are
-- COLLIDABLE, which is why they still need naming; foliage does not, and tagged resource nodes are
-- excluded automatically.
PlotExpansionConfig.BuyPromptIgnoreNames = { "VisualProcess", "Hitbox", "BuyPrompts" }

-- SLIDING A PAD OFF A RESOURCE NODE.
--
-- The ignore list and the node tags above keep a pad from riding UP on top of an ore. They say nothing
-- about whether there is room for it, so a pad authored at the tile-edge midpoint stayed there and the
-- ore grew through it. PlacePadOnSurface now slides a blocked pad along its own edge until its
-- footprint is clear. An artist anchor is never slid.
PlotExpansionConfig.BuyPromptSlideStep = 1 -- studs per attempt; both directions tried before it grows
PlotExpansionConfig.BuyPromptMaxSlide = 10 -- give up past this and keep the original spot
PlotExpansionConfig.BuyPromptSlideMargin = 1 -- keep this much slab beyond the pad's own edge
-- How far up from the slab the overlap box reaches. Tall enough to catch an ore standing on the tile,
-- short enough that a canopy or an overhang well above head height does not count as blocking.
PlotExpansionConfig.BuyPromptNodeClearHeight = 12

-- SLIDING A PAD OUT OF A RAMP (v3.9.32)
--
-- The same slide, asked the same question about a second thing. The node rule above is the WHOLE of
-- what "is there room here" used to mean, so anything blocking a pad that is not a tagged resource
-- node went unnoticed - and the terrace ramps are exactly that. Measured on all 131 authored tiles:
-- 15 pads had solid geometry standing through their own plate, 8 of them by ELEVEN studs, which is a
-- ramp wall rising through the middle of a buy button. That is Marc's "the plot buy buttons clip
-- inside of the ramps".
--
-- WHY THE HEIGHT SEARCH CANNOT SEE IT: FindPadSurfaceY takes the median of the first height that six
-- of nine samples agree on. Beside a ramp, six samples land on the low ground and three on the ramp,
-- so it answers "the low ground" - correctly, as a SURFACE - and the pad is placed flat on it with
-- the ramp still occupying a third of its footprint. Same trap as the ore: a HEIGHT answer being
-- asked to do a ROOM one.
--
-- The most any one point of the ground may stand above or fall away from the plate the pad lies on
-- before that spot is refused and the pad slides along its edge. MEASURED THROUGH THE TILTED PLATE,
-- so a pad correctly lying ON a ramp reads zero and never moves - only ground the pad is not on
-- counts. Symmetric, because both failures look wrong: buried is a pad inside the ramp, floating is
-- a pad overhanging its edge.
--
-- 1.5 IS MEASURED, NOT PICKED. Across the island the real defects start at 1.9 studs (a kerb) and run
-- to 11.6 (a ramp wall), while the widest harmless reading is a 1.01-stud lip that six pads sit on
-- quite happily. The empty band between them is where this sits, so no pad slides for a lip and every
-- genuine clip is caught: 18 of the 19 bad pads come out flush, the 19th ("2,4" +Y, 2.2 studs) has no
-- clear spot on its edge and is left exactly where it is today.
PlotExpansionConfig.BuyPromptMaxSurfaceStep = 1.5
PlotExpansionConfig.ExpandSoundName = "Expand" -- resolved recursively under SoundService.SFX; add the sound to SFX.GAME
-- Burst played on the pad when a plot is actually bought. Cloned from
-- ReplicatedStorage.Assets.GAME.<ExpandVfxFolderName>.<ExpandVfxName>, which is an Attachment of
-- ParticleEmitters, so it is parented to a throwaway holder part at the pad. Missing asset = skipped.
PlotExpansionConfig.ExpandVfxFolderName = "FX_Assets"
PlotExpansionConfig.ExpandVfxName = "Expand"
PlotExpansionConfig.ExpandVfxSeconds = 0.15 -- how long the emitters stay on; a burst, not a stream
PlotExpansionConfig.ExpandVfxHeight = 0.5 -- studs above the pad surface

-- Firework launched when a plot is actually bought, on top of the pad burst. The asset carries a
-- Trail and its own Fly and Explode sounds, so it is meant to RISE and then detonate rather than pop
-- in place - it is flown up and burst at the apex.
PlotExpansionConfig.FireworkVfxFolderName = "FX_Assets"
PlotExpansionConfig.FireworkVfxName = "Firework"
PlotExpansionConfig.FireworkStartHeight = 1 -- studs above the new tile it launches from
PlotExpansionConfig.FireworkLaunchStuds = 9 -- how high it climbs; kept low so the burst stays in view
PlotExpansionConfig.FireworkLaunchSeconds = 0.45 -- climb time; the Trail draws the streak
PlotExpansionConfig.FireworkBurstSeconds = 0.25 -- how long the emitters stay on at the apex
PlotExpansionConfig.FireworkFlySeconds = 0.5 -- the Fly sound is cut here rather than running its full length
-- Three rockets rather than one. Wider and more loosely staggered than the merchant's, because a
-- plot is bought once and can afford a bigger moment than a sale that repeats.
PlotExpansionConfig.FireworkCount = 3
PlotExpansionConfig.FireworkSpreadStuds = 7
PlotExpansionConfig.FireworkStaggerSeconds = 0.13
PlotExpansionConfig.FireworkHeightVariance = 0.3

-- UNLOCK BANNER
-- Plots worth announcing when bought. Key = "X,Y"; anything not listed unlocks silently, so this is
-- for plots that add a FUNCTION to the island rather than just more ground. Added one at a time as
-- each station's art and icon exist.
PlotExpansionConfig.NotablePlots = {
	["0,1"] = { Name = "Sawmill", Icon = "rbxassetid://79510589733693" },
	["0,-1"] = { Name = "Merchant", Icon = "rbxassetid://123628937688417" },
	["1,2"] = { Name = "Worker Hut", Icon = "rbxassetid://91481359943921" },
	["-2,4"] = { Name = "Mine", Icon = "rbxassetid://88484711339414" },
	["-2,5"] = { Name = "Stone Cutter", Icon = "rbxassetid://121930677935362" },
	["-2,7"] = { Name = "Smelter", Icon = "rbxassetid://81648143685788" },

	-- Coords found from the model each plot actually carries, not guessed: Well on 0,3 matches
	-- GoldFarmerConfig.WellCoords, Kiln/Loom are processing panels, and 2,6 is the one plot holding a
	-- Beehive.
	["0,3"] = { Name = "Golden Well", Icon = "rbxassetid://111518740897268" },
	["0,7"] = { Name = "Windmill", Icon = "rbxassetid://80429408843432" },
	["0,6"] = { Name = "Garden", Icon = "rbxassetid://137136279179527" },
	["2,6"] = { Name = "Bee Plot", Icon = "rbxassetid://91660146915923" },
	["-3,6"] = { Name = "Kiln", Icon = "rbxassetid://127525588101620" },
	["1,4"] = { Name = "Loom", Icon = "rbxassetid://73846454089494" },
	["1,7"] = { Name = "Cooking Station", Icon = "rbxassetid://128519907903762" },

	-- The Grasslands boss plot. It banners like any other notable plot; the BIOME banner is a separate
	-- thing that fires on first setting foot in Mystical Forest.
	["3,7"] = { Name = "Mega Tree", Icon = "rbxassetid://139379007981639" },

	-- MYSTICAL FOREST. Coords taken from what each plot actually HOLDS, not from the name sounding
	-- right: 3,11 is the Potion Station and 1,9 is the Cauldron, which are different machines on
	-- different plots and easy to transpose.
	["3,11"] = { Name = "Potion Station", Icon = "rbxassetid://140089735431621" },
	["1,11"] = { Name = "Glass Furnace", Icon = "rbxassetid://76655037305320" },
	["-2,13"] = { Name = "Cactus Spindel", Icon = "rbxassetid://140575587304840" },
	["2,14"] = { Name = "Birch Sawmill", Icon = "rbxassetid://122876163425321" },
	["-2,15"] = { Name = "Copper Furnace", Icon = "rbxassetid://131926698888095", Cash = 27000 },
	["2,16"] = { Name = "Apple Juice Keg", Icon = "rbxassetid://138395926586852", Cash = 42300 },
	["-2,17"] = { Name = "Jam Press", Icon = "rbxassetid://121195409565692" },
	["-2,22"] = { Name = "Acacia Sawmill", Icon = "rbxassetid://98230370023863" }, -- v3.9.528, the Savannah's first machine
	["-5,24"] = { Name = "Gold Furnace", Icon = "rbxassetid://76012776178324" }, -- v3.9.538
	["2,24"] = { Name = "Totem Kiln", Icon = "rbxassetid://102682877673155" }, -- v3.9.541
	["3,9"] = { Name = "Fairy Hut", Icon = "rbxassetid://74208118277738" },
}
PlotExpansionConfig.UnlockBannerTitle = "UNLOCKED"
-- Held back so the Expand sound from the pad touch is mostly done before the unlock cue lands, without
-- leaving a dead pause. Expand runs 0.10-1.38s, so 0.85 overlaps its last ~0.53s - still the decay
-- rather than the attack, which is what made the two read as one doubled sound.
-- The WHOLE announcement waits (banner, star burst and sound together) so audio and visual stay in
-- step. Raise toward 1.4 if the doubling comes back; set 0 to announce immediately.
PlotExpansionConfig.UnlockBannerDelay = 0.85
PlotExpansionConfig.UnlockBannerSeconds = 2.5 -- hold time before the banner fades
PlotExpansionConfig.UnlockSoundName = "AreaUnlock" -- resolved recursively under SoundService.SFX
PlotExpansionConfig.UnlockSparkleCount = 30 -- star burst on appear, via MenuController.Sparkles
PlotExpansionConfig.UnlockPopScale = 0.55 -- scale the banner springs up from, for the bubbly entrance

return PlotExpansionConfig