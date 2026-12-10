-- ProductRewardHandler.luau
-- Per-game adapter: grants premium dev-product rewards after PurchaseManager validates a receipt.
--
-- API
--   ProductRewardHandler.Apply(ProductName: string, Player: Player)
--     Called once per successfully purchased or gifted dev-product. Branch on ProductName and
--     grant the matching reward. This file is GAME-specific content and is expected to be
--     rewritten per game; RIVET ships it empty so a fresh game starts with no reward logic.
--
-- Example (uncomment and adapt; the requires are intentionally omitted until a reward needs them):
--   local ReplicatedStorage = game:GetService("ReplicatedStorage")
--   local Wallet = require(ReplicatedStorage.Shared.RIVET.Data.Wallet)
--   local FunnelAnalytics = require(script.Parent.Parent.Analytics.FunnelAnalytics)
--
--   function ProductRewardHandler.Apply(ProductName, Player)
--       if ProductName == "Gems_Small" then
--           local Amount = 100
--           local NewBalance = Wallet.IncrementCurrency(Player, "Gems", Amount)
--           FunnelAnalytics.Economy(Player, "Source", "Gems", Amount, NewBalance, "IAP", ProductName)
--       end
--   end

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local MerchantConfig =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MerchantConfig"))

-- The cash packs' amounts live with the shop card that advertises them, so the two cannot drift.
local ExclusiveShopConfig =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("ExclusiveShopConfig"))

-- The limited-time boost pack's variants, each with its own product.
local BoostPackConfig =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("BoostPackConfig"))

local ProductRewardHandler = {}

-- Required lazily rather than at the top of the file. This module is reached from PurchaseManager, which
-- RIVET starts early; requiring a GAME service up here would pull the whole merchant into that chain and
-- invert the dependency. Nothing is needed until a receipt actually lands.
local function GetMerchantService()
	local Server = ServerScriptService:FindFirstChild("Server")
	local Game = Server and Server:FindFirstChild("GAME")
	local Folder = Game and Game:FindFirstChild("Merchant")
	local Module = Folder and Folder:FindFirstChild("MerchantService")
	return Module and require(Module) or nil
end

local function GetLuckyPackService()
	local Server = ServerScriptService:FindFirstChild("Server")
	local Game = Server and Server:FindFirstChild("GAME")
	local Folder = Game and Game:FindFirstChild("Shop")
	local Module = Folder and Folder:FindFirstChild("LuckyPackService")
	return Module and require(Module) or nil
end

function ProductRewardHandler.Apply(ProductName, Player)
	if typeof(ProductName) ~= "string" or not Player then
		return
	end

	-- THE STARTER PACK, checked here for the same reason: it has nothing to do with the merchant, and
	-- the early return below on a missing MerchantService would swallow the receipt silently.
	if ProductName == "Starterpack" then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild("Shop")
		local Module = Folder and Folder:FindFirstChild("StarterPackService")
		if Module then
			require(Module).GrantPurchase(Player, ProductName)
		else
			warn("ProductRewardHandler: no StarterPackService for " .. ProductName)
		end
		return
	end

	-- INSTANT, from a processing machine's panel. Checked up here for the same reason as the two above:
	-- it has nothing to do with the merchant, and the early return on a missing MerchantService further
	-- down would swallow the receipt in silence.
	--
	-- WHICH machine is not in the product name - a receipt carries only an id - so ProcessingService
	-- reads the coords the player latched before the prompt, exactly like the merchant tiers.
	if ProductName == "InstantProcess" then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild("Processing")
		local Module = Folder and Folder:FindFirstChild("ProcessingService")
		if Module then
			require(Module).GrantInstant(Player)
		else
			warn("ProductRewardHandler: no ProcessingService for " .. ProductName)
		end
		return
	end

	-- THE BOOST PACK, the limited-time banner at the top of the screen.
	--
	-- Each variant has its OWN product, so the receipt names exactly what was bought and needs no intent.
	-- NOT gated on the window still being open: a player who pressed buy at 00:01 and confirmed at
	-- 00:00 has paid, and a Robux receipt is honoured whatever the banner is doing.
	local BoostVariant = BoostPackConfig.GetByProduct(ProductName)
	if BoostVariant then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild("Inventory")
		local Module = Folder and Folder:FindFirstChild("InventoryService")

		if not Module then
			warn("ProductRewardHandler: no InventoryService to pay the boost pack " .. ProductName)
			return
		end

		local Inventory = require(Module)
		for _, Reward in ipairs(BoostVariant.Contents) do
			Inventory.GrantReward(Player, Reward, "BoostPack")
		end

		-- ONE-TIME OFFERS: recorded as bought, so the banner never offers this pack to them again.
		local ShopFolder = Game and Game:FindFirstChild("Shop")
		local BoostModule = ShopFolder and ShopFolder:FindFirstChild("BoostPackService")
		if BoostModule then
			pcall(require(BoostModule).MarkBought, Player, BoostVariant.Id)
		end

		-- The same loot banner and fireworks the other packs use.
		local Communication = ReplicatedStorage:FindFirstChild("Communication")
		local RewardsFolder = Communication and Communication.GAME:FindFirstChild("Rewards")
		local Remote = RewardsFolder and RewardsFolder:FindFirstChild("Claimed")
		if Remote then
			Remote:FireClient(Player, nil, BoostVariant.Contents)
		end
		return
	end

	-- PET EGGS BOUGHT WITH ROBUX (v3.9.335). Any egg whose EggConfig entry names this product as its
	-- RobuxProduct; EggService rolls, saves and plays the hatch for the buyer.
	do
		local Shared = game:GetService("ReplicatedStorage"):FindFirstChild("Shared")
		local ConfigModule = Shared and Shared:FindFirstChild("CONFIG") and Shared.CONFIG:FindFirstChild("Content")
			and Shared.CONFIG.Content:FindFirstChild("EggConfig")
		local IsEggProduct = false
		if ConfigModule then
			for _, Egg in pairs(require(ConfigModule).Eggs) do
				if Egg.RobuxProduct == ProductName then
					IsEggProduct = true
				end
				-- An egg's own products (v3.9.382, e.g. the Puppy Egg's 1-egg and 3-egg).
				for _, Option in ipairs(Egg.RobuxOptions or {}) do
					if Option.Product == ProductName then
						IsEggProduct = true
					end
				end
			end
		end
		if IsEggProduct then
			local Server = ServerScriptService:FindFirstChild("Server")
			local Module = Server and Server.GAME:FindFirstChild("Pets") and Server.GAME.Pets:FindFirstChild("EggService")
			if not (Module and require(Module).GrantRobuxEgg(Player, ProductName)) then
				warn("ProductRewardHandler: could not grant egg " .. tostring(ProductName) .. " to " .. Player.Name)
			end
			return
		end
	end

	-- THE 4TH ENCHANTMENT SLOT. Its own product, so the receipt needs no intent.
	if ProductName == "EnchantSlot4" then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild("Shop")
		local Module = Folder and Folder:FindFirstChild("EnchantmentService")
		if Module then
			local Granted = require(Module).GrantSlot(Player, 4)
			if not Granted then
				warn("ProductRewardHandler: could not grant EnchantSlot4 to " .. Player.Name)
			end
		else
			warn("ProductRewardHandler: no EnchantmentService for " .. ProductName)
		end
		return
	end

	-- AN ANIMAL FARM SLOT (v3.9.369). One product bought repeatedly; each receipt unlocks the next slot.
	if ProductName == "FarmSlot" then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild("Pets")
		local Module = Folder and Folder:FindFirstChild("PetService")
		if Module then
			if not require(Module).GrantFarmSlot(Player) then
				warn("ProductRewardHandler: could not grant a FarmSlot to " .. Player.Name)
			end
		else
			warn("ProductRewardHandler: no PetService for " .. ProductName)
		end
		return
	end

	-- THE LOOT PACK. Checked up here with the other non-merchant products, because the early return on
	-- a missing MerchantService further down would swallow the receipt in silence.
	--
	-- (THE 4TH ENCHANTMENT SLOT sits just above it for the same reason - v3.9.230.)
	--
	-- A FIXED LIST, so there is nothing to roll and nothing a client could influence - what the shop
	-- card advertises is exactly what lands.
	if ProductName == "LootPack" then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild("Inventory")
		local Module = Folder and Folder:FindFirstChild("InventoryService")

		if not Module then
			warn("ProductRewardHandler: no InventoryService to pay the Loot Pack")
			return
		end

		local Rewards = ExclusiveShopConfig.GetLootPackContents()
		local Inventory = require(Module)

		for _, Reward in ipairs(Rewards) do
			Inventory.GrantReward(Player, Reward, "LootPack")
		end

		-- Shown through Rewards.Claimed, which is the remote RewardsController already listens on for
		-- both reward tracks - it takes a track and a LIST of rewards, plays the fireworks and puts the
		-- loot banner up. A pack should look like every other payout rather than items quietly appearing.
		--
		-- Track is nil: this did not come from a reward track, and the handler only uses it to know which
		-- panel to close.
		local Communication = ReplicatedStorage:FindFirstChild("Communication")
		local RewardsFolder = Communication and Communication.GAME:FindFirstChild("Rewards")
		local Remote = RewardsFolder and RewardsFolder:FindFirstChild("Claimed")
		if Remote then
			Remote:FireClient(Player, nil, Rewards)
		end
		return
	end

	-- THE OFFLINE EARNINGS 2X. Checked up here with the other non-merchant products, because the early
	-- return on a missing MerchantService further down would swallow the receipt in silence.
	--
	-- The service is still holding what it granted on join, so this pays that again rather than
	-- recomputing - by now the elapsed time has moved on and the stamp has been rewritten, so a fresh
	-- calculation would find nothing owed and the player would be charged for nothing.
	if ProductName == "OfflineDouble" then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild("Progression")
		local Module = Folder and Folder:FindFirstChild("OfflineEarningsService")

		if Module then
			require(Module).GrantDouble(Player)
		else
			warn("ProductRewardHandler: no OfflineEarningsService for " .. ProductName)
		end
		return
	end

	-- CASH PACKS. Checked up here with the other non-merchant products, because the early return on a
	-- missing MerchantService further down would swallow the receipt in silence.
	--
	-- The amount comes from ExclusiveShopConfig, which is the same table the shop card reads its title
	-- from - so what a player is shown and what they are paid can never drift apart.
	--
	-- Granted through InventoryService.GrantReward like every other payout, so the wallet, the save and
	-- the HUD all update exactly as they would from a merchant sale.
	local CashPack = ExclusiveShopConfig.GetCashPackByProduct(ProductName)
	if CashPack then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild("Inventory")
		local Module = Folder and Folder:FindFirstChild("InventoryService")

		if not Module then
			-- Loud, and NOT swallowed: this is real money. A receipt that cannot be honoured must be
			-- visible rather than quietly dropped.
			warn("ProductRewardHandler: no InventoryService to pay " .. ProductName)
			return
		end

		local Ok = require(Module).GrantReward(Player, {
			Type = "Currency",
			Name = "Cash",
			Amount = math.max(0, math.floor(tonumber(CashPack.Amount) or 0)),
		}, "CashPack")

		if not Ok then
			warn(string.format("ProductRewardHandler: %s paid out FALSE for %s", ProductName, Player.Name))
		end
		return
	end

	-- GEM PACKS (v3.9.515, approved by Marc): the cash packs' twin in the shop's GemRow, paid the same way in
	-- Gems. Amount from ExclusiveShopConfig.GemPacks, the table the card's title matches.
	local GemPack = ExclusiveShopConfig.GetGemPackByProduct and ExclusiveShopConfig.GetGemPackByProduct(ProductName)
	if GemPack then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild("Inventory")
		local Module = Folder and Folder:FindFirstChild("InventoryService")

		if not Module then
			warn("ProductRewardHandler: no InventoryService to pay " .. ProductName)
			return
		end

		local Ok = require(Module).GrantReward(Player, {
			Type = "Currency",
			Name = "Gems",
			Amount = math.max(0, math.floor(tonumber(GemPack.Amount) or 0)),
		}, "GemPack")

		if not Ok then
			warn(string.format("ProductRewardHandler: %s paid out FALSE for %s", ProductName, Player.Name))
		end
		return
	end

	-- LUCKY PACK, checked BEFORE the merchant service is fetched: a pack receipt has nothing to do
	-- with the merchant, and bailing out on a missing MerchantService below would silently swallow it.
	local Prefix = "LuckyPack_"
	if string.sub(ProductName, 1, #Prefix) == Prefix then
		local LuckyPack = GetLuckyPackService()
		if LuckyPack then
			LuckyPack.GrantPurchase(Player, ProductName)
		else
			warn("ProductRewardHandler: no LuckyPackService for " .. ProductName)
		end
		return
	end

	local Merchant = GetMerchantService()
	if not Merchant then
		return
	end

	-- BUY ONE, BY RARITY TIER. The five dev products that actually exist are tiers shared between
	-- items, so the product name says only what was PAID, never what to hand over - the item comes from
	-- the intent the player latched before the prompt, and MerchantService re-derives the tier from it
	-- before honouring it.
	--
	-- Checked first, and named Merchant_Tier<N> for a reason: anything starting Merchant_Buy_ is
	-- swallowed by the prefix branch below, which would call GrantPurchasedItem("Tier1"), miss the
	-- BuyStock lookup, and return in silence having taken the money.
	local BuyTier = MerchantConfig.GetTierForProduct(ProductName)
	if BuyTier then
		Merchant.GrantTierPurchase(Player, BuyTier)
		return
	end

	-- RESTOCK ALL: refills every shelf and resets the timer.
	if ProductName == MerchantConfig.RestockAllProduct then
		Merchant.GrantRestock(Player)
		return
	end

	-- Restock ONE item, from the SOLD! cover. Prefix matched rather than a name-per-item branch, so the
	-- real catalogue needs no edit here.
	local RestockPrefix = MerchantConfig.RestockProductPrefix
	if string.sub(ProductName, 1, #RestockPrefix) == RestockPrefix then
		Merchant.GrantSingleRestock(Player, string.sub(ProductName, #RestockPrefix + 1))
		return
	end

	-- Buy one with Robux, from a product dedicated to that ONE item. No such product is registered
	-- today - buying goes through the tier branch above - but the path is kept because a per-item
	-- product is strictly better when one exists, and it lands in the same GrantPurchasedItem, so the
	-- two ways of buying cannot come to behave differently.
	local BuyPrefix = MerchantConfig.BuyProductPrefix
	if string.sub(ProductName, 1, #BuyPrefix) == BuyPrefix then
		Merchant.GrantPurchasedItem(Player, string.sub(ProductName, #BuyPrefix + 1))
		return
	end
end

return ProductRewardHandler
