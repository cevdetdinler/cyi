-- InventoryService.luau
-- GAME-layer backend inventory facade over RIVET Inventory/Wallet data.
--
-- API:
--   InventoryService.Start()
--   InventoryService.GetAmount(Player, ItemName) -> number
--   InventoryService.GrantItem(Player, ItemName, Amount, Options?) -> boolean, resultOrError
--   InventoryService.SpendItem(Player, ItemName, Amount, Options?) -> boolean, resultOrError
--   InventoryService.GrantCurrency(Player, CurrencyName, Amount) -> boolean, resultOrError
--   InventoryService.SpendCurrency(Player, CurrencyName, Amount) -> boolean, resultOrError
--   InventoryService.GrantReward(Player, Reward, Source?) -> boolean, resultOrError
--   InventoryService.GrantRewards(Player, Rewards, Source?) -> boolean, resultOrError
--   InventoryService.UseItem(Player, ItemName, MetaId?) -> boolean, resultOrError
--   InventoryService.OpenGift(Player, ItemName, MetaId?) -> boolean, resultOrError
--   InventoryService.CanAffordCost(Player, CostTable) -> boolean, error?
--   InventoryService.PayCost(Player, CostTable) -> boolean, resultOrError

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerRoot:WaitForChild("RIVET")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local Wallet = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("Wallet"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local GameInventoryConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Inventory"):WaitForChild("GameInventoryConfig"))
local TimedEffectService = require(script.Parent:WaitForChild("TimedEffectService"))
local PowerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PowerConfig"))
local CreativeModeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("CreativeModeConfig"))
local EnchantmentConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("EnchantmentConfig"))

-- PowerService is resolved LAZILY rather than required at the top.
--
-- PowerService pulls in ItemSpawnService and ResourceNodeService, which reach back into inventory on
-- the payout path. Requiring it at load time risks the same cycle ResourceNodeService documents, where
-- each module waits for the other and the server bootstrap never finishes.
--
-- By the time a player clicks an item in their inventory, everything is long since loaded.
local CachedPowerService = nil

local function GetPowerService()
	if CachedPowerService == nil then
		local GameFolder = script:FindFirstAncestor("GAME")
		local Powers = GameFolder and GameFolder:FindFirstChild("Powers")
		local Module = Powers and Powers:FindFirstChild("PowerService")
		CachedPowerService = Module and require(Module) or false
		if not CachedPowerService then
			warn("InventoryService: PowerService could not be resolved, so powers cannot be granted")
		end
	end

	return CachedPowerService or nil
end

local InventoryService = {}

local IsStarted = false
local RandomGenerator = Random.new()

local function DeepCopy(Value)
	if type(Value) ~= "table" then
		return Value
	end

	local Copy = {}
	for Key, NestedValue in pairs(Value) do
		Copy[Key] = DeepCopy(NestedValue)
	end

	return Copy
end

local function NormalizeAmount(Amount)
	local NumberAmount = math.floor(tonumber(Amount) or 0)
	local MaxAmount = tonumber(GameInventoryConfig.MaxTransactionAmount) or 999999999
	if NumberAmount <= 0 or NumberAmount > MaxAmount then
		return nil
	end

	return NumberAmount
end

local function GetItemDefinition(ItemName)
	if type(ItemName) ~= "string" or ItemName == "" then
		return nil
	end

	return ItemCatalog.Items[ItemName]
end

local function GetStackCap(ItemName)
	local ItemDefinition = GetItemDefinition(ItemName)
	local Cap = ItemDefinition and tonumber(ItemDefinition.MaxAmount)
	if not Cap then
		Cap = tonumber(GameInventoryConfig.DefaultStackCap) or 999999999
	end

	return math.max(0, Cap)
end

local function NormalizeInventory(Inventory)
	local Normalized = {
		Generic = {},
		Metas = {},
	}

	if type(Inventory) ~= "table" then
		return Normalized
	end

	-- Items taken out of the game are dropped here, so old saves shed them on their next write (v3.9.248).
	local Removed = GameInventoryConfig.RemovedItems or {}

	if type(Inventory.Generic) == "table" then
		for ItemName, Amount in pairs(Inventory.Generic) do
			if type(ItemName) == "string" and not Removed[ItemName] then
				local NumberAmount = math.floor(tonumber(Amount) or 0)
				if NumberAmount > 0 then
					Normalized.Generic[ItemName] = NumberAmount
				end
			end
		end
	end

	if type(Inventory.Metas) == "table" then
		for MetaId, MetaData in pairs(Inventory.Metas) do
			if type(MetaData) == "table" and type(MetaData[1]) == "string" then
				Normalized.Metas[tostring(MetaId)] = DeepCopy(MetaData)
			end
		end
	end

	return Normalized
end

local function GetInventory(Player, Timeout)
	return NormalizeInventory(GameStore.Get(Player, "Inventory", Timeout))
end

local function TryGetInventory(Player, Timeout)
	local Inventory = GameStore.Get(Player, "Inventory", Timeout)
	if type(Inventory) ~= "table" then
		return nil, "DataNotReady"
	end

	return NormalizeInventory(Inventory)
end

local function SetInventory(Player, Inventory)
	GameStore.Set(Player, "Inventory", NormalizeInventory(Inventory))
end

local function TryGetWallet(Player, Timeout)
	local WalletData = GameStore.Get(Player, "Wallet", Timeout)
	if type(WalletData) ~= "table" then
		return nil, "DataNotReady"
	end

	return WalletData
end

local function GetNextMetaId(Inventory)
	local MetaId = 0
	repeat
		MetaId += 1
	until Inventory.Metas[tostring(MetaId)] == nil

	return tostring(MetaId)
end

local function IsValidCurrency(CurrencyName)
	return type(CurrencyName) == "string"
		and CurrencyName ~= ""
		and GameInventoryConfig.Currencies[CurrencyName] ~= nil
end

local function BuildResponse(Ok, ResultOrError)
	if Ok then
		return {
			Ok = true,
			Rewards = ResultOrError,
		}
	end

	return {
		Ok = false,
		Error = tostring(ResultOrError or "Failed"),
	}
end

local function NormalizeCost(CostTable)
	local Normalized = {
		Items = {},
		Currencies = {},
	}

	if type(CostTable) ~= "table" then
		return Normalized
	end

	if type(CostTable.Items) == "table" or type(CostTable.Currencies) == "table" then
		for ItemName, Amount in pairs(CostTable.Items or {}) do
			Normalized.Items[ItemName] = Amount
		end
		for CurrencyName, Amount in pairs(CostTable.Currencies or {}) do
			Normalized.Currencies[CurrencyName] = Amount
		end
		return Normalized
	end

	for ItemName, Amount in pairs(CostTable) do
		Normalized.Items[ItemName] = Amount
	end

	return Normalized
end

local function ValidateRewardShape(Reward)
	if type(Reward) ~= "table" then
		return false, "InvalidReward"
	end

	local RewardType = Reward.Type
	if RewardType == "Item" or RewardType == "MetaItem" then
		if not GetItemDefinition(Reward.Name) then
			return false, "InvalidItem"
		end
	elseif RewardType == "Currency" then
		if not IsValidCurrency(Reward.Name) then
			return false, "InvalidCurrency"
		end
	elseif RewardType == "Effect" then
		if type(Reward.Name) ~= "string" or not GameInventoryConfig.Effects[Reward.Name] then
			return false, "InvalidEffect"
		end
	elseif RewardType == "Power" then
		-- Validated against PowerConfig, which is the only place a power is defined. A typo in an
		-- item's Use.PowerId is rejected here rather than silently consuming the item for nothing.
		if type(Reward.Name) ~= "string" or not PowerConfig.Powers[Reward.Name] then
			return false, "InvalidPower"
		end
	elseif RewardType == "Enchant" then
		-- AN ENCHANTMENT AS A REWARD (v3.9.400 - day 2 of the daily track pays Midas Touch). Named by its
		-- EnchantmentConfig id; one per entry, Amount ignored.
		if type(Reward.Name) ~= "string" or not EnchantmentConfig.Get(Reward.Name) then
			return false, "InvalidEnchant"
		end
	else
		return false, "InvalidRewardType"
	end

	if RewardType == "Item" or RewardType == "Currency" then
		if not NormalizeAmount(Reward.Amount) then
			return false, "InvalidAmount"
		end
	end

	if RewardType == "Effect" and Reward.Duration ~= nil and not NormalizeAmount(Reward.Duration) then
		return false, "InvalidDuration"
	end

	return true
end

local function ValidateRewardList(Player, Rewards)
	if type(Rewards) ~= "table" then
		return false, "InvalidRewards"
	end

	local Inventory, InventoryError = TryGetInventory(Player, 10)
	if not Inventory then
		return false, InventoryError
	end

	local ItemTotals = {}

	for _, Reward in ipairs(Rewards) do
		local Valid, ErrorMessage = ValidateRewardShape(Reward)
		if not Valid then
			return false, ErrorMessage
		end

		if Reward.Type == "Item" then
			local Amount = NormalizeAmount(Reward.Amount)
			ItemTotals[Reward.Name] = (ItemTotals[Reward.Name] or 0) + Amount
		end
	end

	-- CREATIVE MODE IS EXEMPT (v3.9.271) [Marc: claiming gifts, daily rewards and the lucky pack "does
	-- nothing" in the testing place - "this happens when I use /creative"]. Creative fills 72 items to
	-- exactly ResourceAmount (9,999), which IS the stack cap, so any reward paying one of them - day 1's
	-- Fertilizer x5, most lucky-pack steps - failed this check and the claim silently did nothing.
	-- Reproduced: /creative, then a daily and a lucky-pack claim were both refused. GrantItem clamps at the
	-- cap for a creative player instead; nothing is lost, because creative mode rolls everything back.
	local Creative = CreativeModeConfig.IsActive(Player)
	for ItemName, Amount in pairs(ItemTotals) do
		local CurrentAmount = Inventory.Generic[ItemName] or 0
		if not Creative and CurrentAmount + Amount > GetStackCap(ItemName) then
			return false, "StackCapReached"
		end
	end

	return true
end

-- Reward sources the Capybara's Cash perk does NOT boost: bought with Robux, redeemed codes, admin grants.
local UnboostedRewardSources = {
	CashPack = true,
	GemPack = true, -- v3.9.515
	BoostPack = true,
	LootPack = true,
	LuckyPack = true,
	Starterpack = true,
	Code = true,
	GiveCommand = true,
}

local function ApplyReward(Player, Reward, Source)
	if Reward.Type == "Item" then
		return InventoryService.GrantItem(Player, Reward.Name, Reward.Amount, {
			Source = Source,
		})
	elseif Reward.Type == "MetaItem" then
		return InventoryService.GrantItem(Player, Reward.Name, 1, {
			IsMeta = true,
			Meta = Reward.Meta or {},
			Source = Source,
		})
	elseif Reward.Type == "Currency" then
		-- A following CAPYBARA (Cash perk, v3.9.356) boosts EARNED Cash rewards - not purchases, codes or
		-- admin grants. The boosted amount is worked out here; the Reward table itself is never changed
		-- (some are shared config lists, which would compound every grant).
		local Amount = Reward.Amount
		if Reward.Name == "Cash" and not UnboostedRewardSources[Source] then
			pcall(function()
				local Module = game:GetService("ServerScriptService").Server.GAME.Pets:FindFirstChild("PetPerkService")
				if Module then
					Amount = require(Module).ApplyCash(Player, Amount, { "Cash" })
				end
			end)
		end
		return InventoryService.GrantCurrency(Player, Reward.Name, Amount)
	elseif Reward.Type == "Effect" then
		return TimedEffectService.Apply(Player, Reward.Name, Reward.Duration)
	elseif Reward.Type == "Enchant" then
		-- EnchantmentService.GrantOwned, the same grant the farm jackpot and the shop use: owned +1, and
		-- equipped straight away if a slot is free. Resolved lazily like every cross-service call here.
		local Granted = false
		pcall(function()
			local GameFolder = script:FindFirstAncestor("GAME")
			local Shop = GameFolder and GameFolder:FindFirstChild("Shop")
			local Module = Shop and Shop:FindFirstChild("EnchantmentService")
			Granted = Module and require(Module).GrantOwned(Player, Reward.Name) == true
		end)
		if not Granted then
			return false, "EnchantGrantFailed"
		end
		return true, {
			Type = "Enchant",
			Name = Reward.Name,
			Amount = 1,
		}
	elseif Reward.Type == "Power" then
		local Powers = GetPowerService()
		if not Powers then
			return false, "PowerServiceUnavailable"
		end

		-- Grant returns a plain boolean, unlike the other branches, so it is wrapped into the same
		-- shape every caller here expects.
		if not Powers.Grant(Player, Reward.Name) then
			return false, "InvalidPower"
		end

		local Entry = PowerConfig.Powers[Reward.Name]
		return true, {
			Type = "Power",
			Name = Reward.Name,
			Duration = tonumber(Entry and Entry.DurationSeconds) or 0,
		}
	end

	return false, "InvalidRewardType"
end

local function ChooseGiftRewards(GiftDefinition)
	local Rewards = {}

	for _, Reward in ipairs(GiftDefinition.Rewards or {}) do
		table.insert(Rewards, DeepCopy(Reward))
	end

	local Choices = GiftDefinition.Choices
	if type(Choices) ~= "table" or type(Choices.Entries) ~= "table" then
		return Rewards
	end

	local Count = math.max(0, math.floor(tonumber(Choices.Count) or 1))
	for _ = 1, Count do
		local TotalWeight = 0
		for _, Entry in ipairs(Choices.Entries) do
			TotalWeight += math.max(0, tonumber(Entry.Weight) or 0)
		end

		if TotalWeight <= 0 then
			break
		end

		local Roll = RandomGenerator:NextNumber(0, TotalWeight)
		local RunningWeight = 0
		for _, Entry in ipairs(Choices.Entries) do
			RunningWeight += math.max(0, tonumber(Entry.Weight) or 0)
			if Roll <= RunningWeight then
				table.insert(Rewards, DeepCopy(Entry.Reward))
				break
			end
		end
	end

	return Rewards
end

function InventoryService.GetAmount(Player, ItemName)
	if not GetItemDefinition(ItemName) then
		return 0
	end

	local Inventory = GetInventory(Player, 0)
	return Inventory.Generic[ItemName] or 0
end

function InventoryService.GrantItem(Player, ItemName, Amount, Options)
	local ItemDefinition = GetItemDefinition(ItemName)
	if not ItemDefinition then
		return false, "InvalidItem"
	end

	local GrantAmount = NormalizeAmount(Amount or 1)
	if not GrantAmount then
		return false, "InvalidAmount"
	end

	local Inventory, InventoryError = TryGetInventory(Player, 10)
	if not Inventory then
		return false, InventoryError
	end

	local IsMeta = type(Options) == "table" and Options.IsMeta == true

	if IsMeta then
		local CreatedMetas = {}
		for _ = 1, GrantAmount do
			local MetaId = GetNextMetaId(Inventory)
			Inventory.Metas[MetaId] = {
				[1] = ItemName,
				[2] = DeepCopy(Options.Meta or {}),
			}
			table.insert(CreatedMetas, MetaId)
		end

		SetInventory(Player, Inventory)
		return true, {
			Type = "MetaItem",
			Name = ItemName,
			Amount = GrantAmount,
			MetaIds = CreatedMetas,
		}
	end

	local CurrentAmount = Inventory.Generic[ItemName] or 0
	local Cap = GetStackCap(ItemName)
	if CurrentAmount + GrantAmount > Cap then
		-- Creative mode: STOP at the cap rather than refuse (v3.9.271, see ValidateRewardList). The grant
		-- reports success so the claim, quest or pack that triggered it goes through; the excess is simply
		-- not stored. Never lowers a stack that is somehow already above the cap.
		if CreativeModeConfig.IsActive(Player) then
			Inventory.Generic[ItemName] = math.max(CurrentAmount, Cap)
			SetInventory(Player, Inventory)
			return true, {
				Type = "Item",
				Name = ItemName,
				Amount = GrantAmount,
			}
		end

		return false, "StackCapReached"
	end

	Inventory.Generic[ItemName] = CurrentAmount + GrantAmount
	SetInventory(Player, Inventory)

	return true, {
		Type = "Item",
		Name = ItemName,
		Amount = GrantAmount,
	}
end

function InventoryService.SpendItem(Player, ItemName, Amount, Options)
	if not GetItemDefinition(ItemName) then
		return false, "InvalidItem"
	end

	local SpendAmount = NormalizeAmount(Amount or 1)
	if not SpendAmount then
		return false, "InvalidAmount"
	end

	-- CREATIVE MODE PAYS FOR NOTHING (v3.9.63).
	--
	-- Reported as a successful spend of exactly what was asked for, with the inventory left untouched -
	-- so every caller's success path runs normally and nothing downstream has to know this happened.
	-- The shape matches the real return below for the same reason.
	--
	-- AFTER the validation above, deliberately: an invalid item or a nonsense amount is still refused
	-- in creative mode, because those are bugs in the caller rather than costs to be waived.
	--
	-- A META ITEM IS STILL CONSUMED. Metas are unique instances - a specific gift with a specific
	-- payload, not a stack - so waiving one would leave it in the bag to be opened for ever, and every
	-- open would grant its rewards again. Only the countable half is free.
	if CreativeModeConfig.IsActive(Player)
		and not (type(Options) == "table" and Options.MetaId ~= nil) then

		return true, {
			Type = "Item",
			Name = ItemName,
			Amount = SpendAmount,
		}
	end

	local Inventory, InventoryError = TryGetInventory(Player, 10)
	if not Inventory then
		return false, InventoryError
	end

	local MetaId = nil
	if type(Options) == "table" then
		MetaId = Options.MetaId
	end

	if MetaId ~= nil then
		local MetaKey = tostring(MetaId)
		local MetaData = Inventory.Metas[MetaKey]
		if type(MetaData) ~= "table" or MetaData[1] ~= ItemName then
			return false, "MissingMetaItem"
		end

		Inventory.Metas[MetaKey] = nil
		SetInventory(Player, Inventory)
		return true, {
			Type = "MetaItem",
			Name = ItemName,
			Amount = 1,
			MetaId = MetaKey,
		}
	end

	local CurrentAmount = Inventory.Generic[ItemName] or 0
	if CurrentAmount < SpendAmount then
		return false, "NotEnoughItems"
	end

	local NewAmount = CurrentAmount - SpendAmount
	if NewAmount > 0 then
		Inventory.Generic[ItemName] = NewAmount
	else
		Inventory.Generic[ItemName] = nil
	end

	SetInventory(Player, Inventory)
	return true, {
		Type = "Item",
		Name = ItemName,
		Amount = SpendAmount,
	}
end

function InventoryService.GrantCurrency(Player, CurrencyName, Amount)
	if not IsValidCurrency(CurrencyName) then
		return false, "InvalidCurrency"
	end

	local WalletData, WalletError = TryGetWallet(Player, 10)
	if not WalletData then
		return false, WalletError
	end

	local GrantAmount = NormalizeAmount(Amount)
	if not GrantAmount then
		return false, "InvalidAmount"
	end

	local NewBalance = Wallet.IncrementCurrency(Player, CurrencyName, GrantAmount)
	return true, {
		Type = "Currency",
		Name = CurrencyName,
		Amount = GrantAmount,
		Balance = NewBalance,
	}
end

function InventoryService.SpendCurrency(Player, CurrencyName, Amount)
	if not IsValidCurrency(CurrencyName) then
		return false, "InvalidCurrency"
	end

	local SpendAmount = NormalizeAmount(Amount)
	if not SpendAmount then
		return false, "InvalidAmount"
	end

	-- CREATIVE MODE PAYS FOR NOTHING (v3.9.63). See the note in SpendItem.
	--
	-- CHECKED BEFORE THE WALLET IS READ, and the order is the point. Written the other way round this
	-- returned DataNotReady while a profile was still loading - so a purchase made in the join window
	-- failed even though creative mode had already decided it was free. Creative mode must not depend
	-- on a read it does not need.
	--
	-- THE BALANCE IS REPORTED UNCHANGED rather than as a fake huge number, because this value is what
	-- callers write into toasts and analytics. Their real balance is still their real balance - it is
	-- simply never decreased - which is what keeps the leaderboard and the achievements honest while
	-- this is on. Read with a ZERO timeout, purely for that report: a balance that is not there yet is
	-- reported as 0 rather than being allowed to fail the spend.
	if CreativeModeConfig.IsActive(Player) then
		local Snapshot = GameStore.Get(Player, "Wallet", 0)
		local Balance = 0
		if type(Snapshot) == "table" then
			Balance = math.max(0, tonumber(Snapshot[CurrencyName]) or 0)
		end

		return true, {
			Type = "Currency",
			Name = CurrencyName,
			Amount = SpendAmount,
			Balance = Balance,
		}
	end

	local WalletData, WalletError = TryGetWallet(Player, 10)
	if not WalletData then
		return false, WalletError
	end

	local Balance = math.max(0, tonumber(WalletData[CurrencyName]) or 0)
	if Balance < SpendAmount then
		return false, "NotEnoughCurrency"
	end


	local NewBalance = Wallet.IncrementCurrency(Player, CurrencyName, -SpendAmount)
	return true, {
		Type = "Currency",
		Name = CurrencyName,
		Amount = SpendAmount,
		Balance = NewBalance,
	}
end

function InventoryService.GrantReward(Player, Reward, Source)
	local Valid, ErrorMessage = ValidateRewardList(Player, { Reward })
	if not Valid then
		return false, ErrorMessage
	end

	return ApplyReward(Player, Reward, Source)
end

function InventoryService.GrantRewards(Player, Rewards, Source)
	local Valid, ErrorMessage = ValidateRewardList(Player, Rewards)
	if not Valid then
		return false, ErrorMessage
	end

	local GrantedRewards = {}
	for _, Reward in ipairs(Rewards) do
		local Ok, Result = ApplyReward(Player, Reward, Source)
		if not Ok then
			return false, Result
		end

		table.insert(GrantedRewards, Result)
	end

	return true, GrantedRewards
end

-- One-off actions an item can trigger on use, keyed by ActionId.
--
-- Resolved lazily inside the handler rather than required at the top: ItemSpawnService lives across
-- the GAME folder and requiring it here would risk the load-time cycle every other cross-service call
-- in this codebase takes care to avoid.
local ActionHandlers = {
	-- Calls in a temporary max-level worker. Resolved lazily, like every other cross-service call here.
	--
	-- Returns false on HutNotOwned, which is the one case worth refusing: with no hut there is nowhere
	-- for the worker to stand, and the refund path hands the item back rather than eating it.
	HireTemporaryWorker = function(Player, UseDefinition)
		local GameFolder = script:FindFirstAncestor("GAME")
		local Module = GameFolder and GameFolder:FindFirstChild("Workers")
		Module = Module and Module:FindFirstChild("WorkerService")
		if not Module then
			return false
		end

		local WorkerService = require(Module)
		local Ok, Why = WorkerService.HireTemporary(Player, nil, UseDefinition.Seconds)
		-- The REASON is passed back so the refusal can be explained. "You already have five" and "you
		-- have no hut" are different problems and the player can only fix one of them.
		return Ok == true, Why
	end,

	GildNearbyNodes = function(Player, UseDefinition)
		local Amount = math.max(1, math.floor(tonumber(UseDefinition.Amount) or 20))

		local Character = Player.Character
		local Root = Character and Character:FindFirstChild("HumanoidRootPart")
		if not Root then
			-- No character, no "nearest". Refusing rather than gilding an arbitrary twenty, so the potion
			-- is not consumed for a result the player never chose.
			return false
		end

		local GameWorld = workspace:FindFirstChild("GAME")
		local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
		local Plot = Plots and Plots:FindFirstChild(Player.Name)
		local Land = Plot and Plot:FindFirstChild("Land")
		if not Land then
			return false
		end

		local GameFolder = script:FindFirstAncestor("GAME")
		local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
		local ResourceNodeUtils = require(Shared.GAME.Resources.ResourceNodeUtils)
		local GoldFarmerConfig = require(Shared.CONFIG.World.GoldFarmerConfig)

		-- ONLY WHAT THE FARMER WOULD GILD, and only WHOLE nodes.
		--
		-- Sharing GildCategories rather than keeping a second list means a category added for the farmer
		-- works here too. A half-chopped node is skipped for the reason GoldFarmerService gives: the
		-- gold lands on a stump-in-progress and the sparkles have nowhere to sit.
		local Candidates = {}
		local Here = Vector3.new(Root.Position.X, 0, Root.Position.Z)

		for _, Descendant in ipairs(Land:GetDescendants()) do
			if Descendant:IsA("Model") and not Descendant:GetAttribute("IsGold") then
				local Name = ResourceNodeUtils.GetNodeNameFromInstance(Descendant)
				local Entry = Name and ResourceNodeUtils.GetEntry(Name)
				local State = tonumber(Descendant:GetAttribute("ResourceState")) or 0

				if Entry and Entry.Category
					and GoldFarmerConfig.GildCategories[Entry.Category]
					and State <= 0
				then
					local Ok, Pivot = pcall(function()
						return Descendant:GetPivot().Position
					end)
					if Ok then
						-- FLAT distance. A node up a slope is no further to walk to than one on the level,
						-- and height would otherwise decide which twenty a player gets.
						local Flat = Vector3.new(Pivot.X, 0, Pivot.Z)
						table.insert(Candidates, { Node = Descendant, Distance = (Flat - Here).Magnitude })
					end
				end
			end
		end

		if #Candidates == 0 then
			-- Nothing left to gild - every node already gold, or none on the island yet. The potion is not
			-- consumed, because it would do nothing.
			return false
		end

		table.sort(Candidates, function(A, B)
			return A.Distance < B.Distance
		end)

		-- NO CAP CHECK. MaxGoldTrees is the GOLD FARMER'S budget - how many he may keep gilded at once -
		-- and this is a Legendary potion the player drank. Deliberately allowed to push the total past
		-- it; see the note in GoldFarmerService about what that means for him.
		local Gilded = 0
		for Index = 1, math.min(Amount, #Candidates) do
			Candidates[Index].Node:SetAttribute("IsGold", true)
			Gilded += 1
		end

		return Gilded > 0
	end,

	SpawnLuckyBlocks = function(Player, UseDefinition)
		local GameFolder = script:FindFirstAncestor("GAME")
		local Module = GameFolder and GameFolder:FindFirstChild("ItemSpawns")
		Module = Module and Module:FindFirstChild("ItemSpawnService")
		if not Module then
			return false
		end

		local ItemSpawnService = require(Module)
		local Amount = math.max(1, math.floor(tonumber(UseDefinition.Amount) or 5))

		-- Where they fly FROM, so the client can throw them out of the player rather than have them
		-- blink into existence. Nil if the character is not loaded, which the client treats as "just
		-- appear" - the blocks still land either way.
		local Character = Player.Character
		local Root = Character and Character:FindFirstChild("HumanoidRootPart")
		local Origin = Root and Root.Position

		-- SpawnNamed one at a time rather than asking for five at once, because each placement has to
		-- avoid the ones already down - the spacing search only knows about what exists when it runs.
		--
		-- EACH FAILURE RETRIES WITH TIGHTER SPACING. Every block placed carves an 18 stud exclusion zone
		-- out of ground that is already only the ring between 8 and 20 studs from a node, so by the
		-- fourth or fifth the search was running out of room and returning NoSpace - which is why the
		-- last one or two of the five would simply never appear.
		--
		-- Clumped together beats missing entirely, so the gap is walked down rather than given up on.
		-- nil first, meaning the configured distance, so a roomy island still spaces them properly.
		local Gaps = { nil, 12, 8, 5 }
		local Spawned = 0
		for Index = 1, Amount do
			for Attempt = 1, #Gaps + 1 do
				-- The RETURNED ITEM is what counts, not whether the call errored. SpawnNamed reports
				-- failure by returning nil and a reason - "NoSpace", "NoPlot", "Disabled" - so a pcall
				-- around it succeeds even when nothing appeared.
				local Separation = Gaps[Attempt]
				local Ok, Item = pcall(function()
					return ItemSpawnService.SpawnNamed(Player, "LuckyBlock", nil, Separation, Origin, Index - 1)
				end)

				if Ok and Item then
					Spawned += 1
					break
				end
			end
		end

		-- Counted as a success if ANY landed. An island with no room for the fifth should not refund the
		-- whole button and take away the four that did appear.
		return Spawned > 0
	end,
}

function InventoryService.UseItem(Player, ItemName, MetaId)
	local ItemDefinition = GetItemDefinition(ItemName)
	if not ItemDefinition then
		return false, "InvalidItem"
	end

	local UseDefinition = ItemDefinition.Use
	if type(UseDefinition) ~= "table" then
		return false, "ItemNotUsable"
	end

	local Reward = nil
	if UseDefinition.Type == "Effect" then
		Reward = {
			Type = "Effect",
			Name = UseDefinition.EffectId,
			Duration = UseDefinition.Duration,
		}
	elseif UseDefinition.Type == "Power" then
		-- Duration is NOT passed: a power's length lives in PowerConfig, and PowerService extends an
		-- already-running one rather than restarting it.
		Reward = {
			Type = "Power",
			Name = UseDefinition.PowerId,
		}
	elseif UseDefinition.Type == "Action" then
		-- ACTIONS are one-off and do not go through the reward pipeline.
		--
		-- A reward is something added to the player - an item, currency, an effect. Spawning blocks on
		-- the island is none of those, so it is spent and dispatched here rather than being forced into
		-- a Reward shape that ValidateRewardList would then have to special-case.
		local Handler = ActionHandlers[UseDefinition.ActionId]
		if not Handler then
			return false, "UnknownAction"
		end

		local SpendOptions = MetaId ~= nil and { MetaId = MetaId } or nil
		local Spent, SpendResult = InventoryService.SpendItem(Player, ItemName, 1, SpendOptions)
		if not Spent then
			return false, SpendResult
		end

		-- Refunded if the action fails, since the item is already gone by this point. A Lucky Button
		-- that vanishes without spawning anything is worse than one that refuses.
		local NoError, Succeeded, Reason = pcall(Handler, Player, UseDefinition)
		if not NoError or Succeeded ~= true then
			InventoryService.GrantItem(Player, ItemName, 1, { Source = "ActionRefund" })
			-- The handler's own reason where it gave one, so the client can say something useful.
			return false, (NoError and Reason) or "ActionFailed"
		end

		return true, UseDefinition.ActionId
	else
		return false, "UnsupportedUse"
	end

	local Valid, ErrorMessage = ValidateRewardList(Player, { Reward })
	if not Valid then
		return false, ErrorMessage
	end

	local SpendOptions = MetaId ~= nil and { MetaId = MetaId } or nil
	local Spent, SpendResult = InventoryService.SpendItem(Player, ItemName, 1, SpendOptions)
	if not Spent then
		return false, SpendResult
	end

	-- TAKING A SIP achievement (v3.9.232): counted the moment a POTION leaves the bag, the same point the
	-- player sees it used. "Is this a potion" is PotionDrinkConfig's answer, like everywhere else.
	pcall(function()
		local PotionDrinkConfig = require(game:GetService("ReplicatedStorage").Shared.CONFIG.Content.PotionDrinkConfig)
		if PotionDrinkConfig.IsPotion(ItemName) then
			local Module = game:GetService("ServerScriptService").Server.GAME.Progression:FindFirstChild("Achievements")
			if Module then
				require(Module).Advance(Player, "PotionsUsed", 1)
			end
		end
	end)

	-- THE REWARD CAN LAND LATER THAN THE SPEND.
	--
	-- A potion is drunk over a couple of seconds, and the effect should start as the bottle empties -
	-- but the item has to leave the inventory on the CLICK, or the player watches a potion they have
	-- already used sitting in their bag.
	--
	-- Delayed HERE rather than by the client sending the request late, because the inventory is
	-- authoritative: a client that hid the item locally and then never sent the request would have
	-- desynced, and one that sent it late leaves the item spendable twice in the meantime.
	--
	-- Validation still runs NOW, so an effect that would be refused is refused before the item is taken.
	local Delay = tonumber(UseDefinition.ApplyDelay) or 0
	if Delay > 0 then
		task.delay(Delay, function()
			-- Left if they have gone: GrantReward on a departed player would write to a profile that is
			-- being saved, and the effect would be for nobody.
			if Player.Parent then
				InventoryService.GrantReward(Player, Reward, "UseItem")
			end
		end)

		-- Reported as a success straight away. The client is not waiting to be told the effect landed -
		-- it is playing the animation that covers the delay.
		return true, {
			Spent = SpendResult,
			Rewards = {},
		}
	end

	local Ok, Result = InventoryService.GrantReward(Player, Reward, "UseItem")
	if not Ok then
		InventoryService.GrantItem(Player, ItemName, 1)
		return false, Result
	end

	return true, {
		Spent = SpendResult,
		Rewards = { Result },
	}
end

function InventoryService.OpenGift(Player, ItemName, MetaId)
	local ItemDefinition = GetItemDefinition(ItemName)
	if not ItemDefinition then
		return false, "InvalidItem"
	end
	if ItemDefinition.ItemType ~= "Gift" then
		return false, "ItemNotGift"
	end

	local Inventory, InventoryError = TryGetInventory(Player, 10)
	if not Inventory then
		return false, InventoryError
	end

	local GiftId = ItemDefinition.GiftId or ItemName
	local GiftDefinition = GameInventoryConfig.Gifts[GiftId]
	local MetaPayload = nil

	if MetaId ~= nil then
		local MetaData = Inventory.Metas[tostring(MetaId)]
		if type(MetaData) ~= "table" or MetaData[1] ~= ItemName then
			return false, "MissingMetaItem"
		end

		MetaPayload = type(MetaData[2]) == "table" and MetaData[2] or nil
	end

	local Rewards = nil
	if MetaPayload and type(MetaPayload.Rewards) == "table" then
		Rewards = DeepCopy(MetaPayload.Rewards)
	elseif GiftDefinition then
		Rewards = ChooseGiftRewards(GiftDefinition)
	end

	if type(Rewards) ~= "table" or #Rewards == 0 then
		return false, "GiftHasNoRewards"
	end

	local Valid, ErrorMessage = ValidateRewardList(Player, Rewards)
	if not Valid then
		return false, ErrorMessage
	end

	local SpendOptions = MetaId ~= nil and { MetaId = MetaId } or nil
	local Spent, SpendResult = InventoryService.SpendItem(Player, ItemName, 1, SpendOptions)
	if not Spent then
		return false, SpendResult
	end

	local Ok, GrantedRewards = InventoryService.GrantRewards(Player, Rewards, "OpenGift")
	if not Ok then
		if MetaPayload then
			InventoryService.GrantItem(Player, ItemName, 1, {
				IsMeta = true,
				Meta = MetaPayload,
			})
		else
			InventoryService.GrantItem(Player, ItemName, 1)
		end
		return false, GrantedRewards
	end

	return true, {
		Spent = SpendResult,
		Rewards = GrantedRewards,
	}
end

function InventoryService.CanAffordCost(Player, CostTable)
	local Cost = NormalizeCost(CostTable)

	-- CREATIVE MODE AFFORDS EVERYTHING (v3.9.63).
	--
	-- Answered BEFORE the inventory is read, not after, because this is the check the UI asks to decide
	-- whether a pad, a recipe or an upgrade button is even offered. Letting it fall through to the real
	-- balances would grey out things creative mode is about to let them buy for nothing, and PayCost
	-- below runs this first - so a false here refuses the purchase no matter what the spends would do.
	if CreativeModeConfig.IsActive(Player) then
		return true
	end

	local Inventory, InventoryError = TryGetInventory(Player, 10)
	if not Inventory then
		return false, InventoryError
	end

	for ItemName, Amount in pairs(Cost.Items) do
		if not GetItemDefinition(ItemName) then
			return false, "InvalidItem"
		end
		local RequiredAmount = NormalizeAmount(Amount)
		if not RequiredAmount then
			return false, "InvalidAmount"
		end
		if (Inventory.Generic[ItemName] or 0) < RequiredAmount then
			return false, "NotEnoughItems"
		end
	end

	for CurrencyName, Amount in pairs(Cost.Currencies) do
		local WalletData, WalletError = TryGetWallet(Player, 10)
		if not WalletData then
			return false, WalletError
		end
		if not IsValidCurrency(CurrencyName) then
			return false, "InvalidCurrency"
		end
		local RequiredAmount = NormalizeAmount(Amount)
		if not RequiredAmount then
			return false, "InvalidAmount"
		end
		if math.max(0, tonumber(WalletData[CurrencyName]) or 0) < RequiredAmount then
			return false, "NotEnoughCurrency"
		end
	end

	return true
end

function InventoryService.PayCost(Player, CostTable)
	local CanAfford, ErrorMessage = InventoryService.CanAffordCost(Player, CostTable)
	if not CanAfford then
		return false, ErrorMessage
	end

	local Cost = NormalizeCost(CostTable)
	local Paid = {}

	for ItemName, Amount in pairs(Cost.Items) do
		local Ok, Result = InventoryService.SpendItem(Player, ItemName, Amount)
		if not Ok then
			return false, Result
		end
		table.insert(Paid, Result)
	end

	for CurrencyName, Amount in pairs(Cost.Currencies) do
		local Ok, Result = InventoryService.SpendCurrency(Player, CurrencyName, Amount)
		if not Ok then
			return false, Result
		end
		table.insert(Paid, Result)
	end

	return true, Paid
end

function InventoryService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local GameCommunication = Communication:WaitForChild("GAME")
	local InventoryFolder = GameCommunication:WaitForChild("Inventory")
	local UseItemRemote = InventoryFolder:WaitForChild("UseItem", 10)
	local OpenGiftRemote = InventoryFolder:WaitForChild("OpenGift", 10)

	if UseItemRemote and UseItemRemote:IsA("RemoteFunction") then
		UseItemRemote.OnServerInvoke = function(Player, ItemName, MetaId)
			return BuildResponse(InventoryService.UseItem(Player, ItemName, MetaId))
		end
	end

	if OpenGiftRemote and OpenGiftRemote:IsA("RemoteFunction") then
		OpenGiftRemote.OnServerInvoke = function(Player, ItemName, MetaId)
			return BuildResponse(InventoryService.OpenGift(Player, ItemName, MetaId))
		end
	end
end

return InventoryService
