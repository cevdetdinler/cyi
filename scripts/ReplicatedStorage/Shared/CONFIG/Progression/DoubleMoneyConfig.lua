-- DoubleMoneyConfig.luau
--
-- The 2X Money gamepass: everything sold to the merchant pays twice.
--
-- Used by: Server.GAME.Merchant.MerchantService

local DoubleMoneyConfig = {}

DoubleMoneyConfig.Enabled = true

-- The MarketInfo.Passes key. Ownership is asked of PurchaseManager, never trusted from a client.
DoubleMoneyConfig.PassName = "DoubleMoney"

DoubleMoneyConfig.Multiplier = 2

return DoubleMoneyConfig
