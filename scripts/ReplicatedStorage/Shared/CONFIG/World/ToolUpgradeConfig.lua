-- ToolUpgradeConfig.luau
-- Tool upgrade stations: what a level costs and what it unlocks.
--
-- Keyed by TOOL, so a new station is an entry here rather than another module and controller. The axe
-- and pickaxe stations are identical in behaviour and differ only in these values.
--
-- Node gating lives on the NODE (ResourceNodeCatalog.Nodes.<Name>.RequiredToolLevel / RequiredTool)
-- rather than a list here, so a new gated material is one line on that node.
--
-- THESE FOUR NUMBERS ORDER THE WHOLE GAME (v3.8.47). Bamboo, Iron, Mushroom and Sandstone are each
-- locked behind a tool level and nothing else, so the price of a level IS the length of the tier
-- before it. The intended shape, against roughly 120 cash/min at the start rising to 3,000 after the
-- Mega Tree:
--   Axe 2      2,500     ~30 min   Bamboo -> the Loom -> Clothing, the first real money
--   Pickaxe 2  15,000    ~65 min   Iron -> the Smelter -> the Kiln; the station stands on the plateau
--   Axe 3      40,000    ~3 h      Mushroom. Nothing in Grasslands needs it, so it is dead weight
--                                  until the Mega Tree falls - which is exactly the gate it is for.
--   Pickaxe 3  250,000   ~5 h 30   Sandstone -> Glass. The last gate in the game, and priced to be
--                                  reached AFTER a good share of the mushroom belt is bought out.
--
-- Costs are CASH ONLY and are charged straight out of the wallet by ToolUpgradeService. A material
-- cost here would need both that service and ToolUpgradeController's price label to learn the
-- { Items, Currencies } shape; the plot pads are where materials get asked for instead.
--
-- Used by:
--   Server.GAME.Tools.ToolUpgradeService
--   Client.GAME.Tools.ToolUpgradeController

local DevModeConfig = require(script.Parent.Parent:WaitForChild("Data"):WaitForChild("DevModeConfig"))

local ToolUpgradeConfig = {}

ToolUpgradeConfig.Enabled = true
ToolUpgradeConfig.Currency = "Cash"
ToolUpgradeConfig.OpenRange = 6

-- The only thing written onto the title label; everything about how it LOOKS is authored in Studio.
ToolUpgradeConfig.CostLabel = "COST"
ToolUpgradeConfig.MaxedLabel = "FULLY UPGRADED"

ToolUpgradeConfig.Stations = {
	Axe = {
		MenuName = "AxeUpgradeMenu",
		StationCoords = "3,1",
		PadName = "VisualUpgradeAxe1",
		-- The saved key holding this tool's level.
		DataKey = "AxeLevel",
		-- Four levels: 2 unlocks Bamboo, 3 unlocks the Mushrooms, 4 unlocks the Cacti.
		--
		-- THIS WAS 2 WHILE THREE NODES ALREADY ASKED FOR 3. Mushroom, Mushroom2 and Mushroom3 all carry
		-- RequiredToolLevel = 3 with RequiredTool = Axe, so every one of them was ungatherable by anybody -
		-- the gate was pointing at a level the station could not sell. Node gating lives on the node by
		-- design, which is what let the two drift apart silently: nothing cross-checks them.
		--
		-- RAISED TO 4 ALONGSIDE THE CACTI, and the same trap applies in reverse: never give a node a
		-- RequiredToolLevel this station cannot sell.
		--
		-- RAISED TO 5 FOR AUTUMN HEIGHTS (v3.9.243): level 5 unlocks the Birch Tree.
		-- RAISED TO 6 FOR THE SAVANNAH (v3.9.518): level 6 unlocks the Acacia Tree.
		MaxLevel = 6,
		-- Cost to reach the NEXT level, indexed by current level. Nothing at MaxLevel, so the button
		-- can read MAXED rather than advertising a price it cannot charge.
		Costs = {
			[1] = 2500, -- unlocks Bamboo. Sits just past the opening ring's ~3.4k of plot costs.
			[2] = 40000, -- unlocks the Mushrooms, which only exist in Mystical Forest.
			-- Unlocks the Cacti on the Forest's far shore.
			--
			-- 300,000, rather than continuing the axe's own 16x step - which would have been 640,000, well
			-- over half of the game's entire cash requirement for a single purchase. This sits just above
			-- the pickaxe's top tier, making it the most expensive thing in the game, and stays reachable
			-- inside the ~1.1m the whole game asks for.
			--
			-- The point of gating it at all: cactus was the only Forest material with no tool requirement,
			-- chopable with the axe you start with while Bamboo needed 2 and the Mushrooms needed 3.
			[3] = 300000,
			-- Unlocks the Birch Tree, Autumn Heights' wood (v3.9.243). The first gate of the THIRD biome, so
			-- it sits behind the Mega Mushroom the same way Axe 3 sat behind the Mega Tree.
			--
			-- 500,000: well past level 4's 300,000, but not the 16x step the early axe levels took - by
			-- now a player's income is in the thousands a minute, so this is a few hours of play, which is
			-- the length the header says a tool level is meant to buy.
			[4] = 500000,
			-- Unlocks the Acacia Tree, the Savannah's wood (v3.9.518). Behind the Autumn Mega Tree, as level 5
			-- sat behind the Mega Mushroom. 1,000,000: double level 5, a few hours at late-Autumn income.
			[5] = 1000000,
		},
		UpgradeSoundName = "Upgrade_X",
		UpgradeSparkleCount = 30,
		FireworkCount = 3,
		FireworkSpreadStuds = 6,
		FireworkStaggerSeconds = 0.12,
		FireworkHeightVariance = 0.3,
		FireworkStartHeight = 1,
		FireworkLaunchStuds = 9,
		FireworkLaunchSeconds = 0.45,
		FireworkBurstSeconds = 0.25,
		FireworkFlySeconds = 0.5,
	},

	Pickaxe = {
		MenuName = "PickaxeUpgradeMenu",
		StationCoords = "-1,6",
		PadName = "Visual",
		DataKey = "PickaxeLevel",
		-- Three levels: 2 unlocks Iron, 3 unlocks Sandstone.
		-- Level 4 (v3.9.250) unlocks Copper, Autumn Heights' ore.
		-- Level 5 (v3.9.519) unlocks Gold, the Savannah's ore.
		MaxLevel = 5,
		Costs = {
			[1] = 15000, -- unlocks Iron. The station stands on "-1,6", right where the ore starts.
			[2] = 250000, -- unlocks Sandstone, and with it Glass and the last row of plots.
			-- Unlocks Copper. Just under axe 5's 500,000, so a player arriving in Autumn Heights can take the
			-- axe first for the first Birch rows and the pickaxe a little later.
			[3] = 450000,
			-- Unlocks Gold (v3.9.519). Just under axe 6's 1,000,000, the same pairing as pickaxe 4 / axe 5.
			[4] = 900000,
		},
		UpgradeSoundName = "Upgrade_X",
		UpgradeSparkleCount = 30,
		FireworkCount = 3,
		FireworkSpreadStuds = 6,
		FireworkStaggerSeconds = 0.12,
		FireworkHeightVariance = 0.3,
		FireworkStartHeight = 1,
		FireworkLaunchStuds = 9,
		FireworkLaunchSeconds = 0.45,
		FireworkBurstSeconds = 0.25,
		FireworkFlySeconds = 0.5,
	},
}

-- Cost to go from Level to Level + 1, or nil where there is no next level.
--
-- ADDED IN v3.8.55 so /dev has one place to override. Both sides read the Costs table directly
-- before this - the service to charge, the controller to draw and to grey the button - which meant
-- an override would have had to be written twice and could then disagree, quoting a price the
-- station would not honour. One function, two callers, one answer.
--
-- Player is optional and only /dev reads it; nil gets the authored price.
function ToolUpgradeConfig.GetCost(ToolName, Level, Player)
	local Station = (ToolUpgradeConfig.Stations or {})[ToolName]
	if not Station then
		return nil
	end

	local Cost = (Station.Costs or {})[Level]
	if type(Cost) ~= "number" then
		-- No price for this step means it is not purchasable, rather than free. Preserved through dev
		-- mode: a station at MaxLevel stays maxed rather than becoming buyable for 5.
		return nil
	end

	return DevModeConfig.Price(Player, Cost)
end

return ToolUpgradeConfig
