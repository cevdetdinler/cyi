-- DoubleResourcesConfig.luau
--
-- The 2X Resources gamepass: every material a node drops is doubled.
--
-- Used by: Server.GAME.Resources.ResourceNodeService

local DoubleResourcesConfig = {}

DoubleResourcesConfig.Enabled = true

-- The MarketInfo.Passes key. Ownership is asked of PurchaseManager, never trusted from a client.
DoubleResourcesConfig.PassName = "DoubleResources"

DoubleResourcesConfig.Multiplier = 2

-- STACKS WITH THE LUCKY DOUBLE AND WITH GOLD TREES, rather than replacing either.
--
-- They are three separate ideas - a pass you bought, a roll you got lucky on, and a tree the farmer
-- gilded - and a lucky chop on a gold tree while owning the pass should feel like all three. The same
-- reasoning the gold multiplier already uses for stacking on the bonus roll.
DoubleResourcesConfig.Stacks = true

return DoubleResourcesConfig
