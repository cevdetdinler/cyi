-- EnchantmentService.luau
-- Owns enchantments: buying them for Gems, unlocking slots, equipping, and answering "is this on?".
--
-- SAVED on the profile as EnchantmentData { Owned = { [Id] = Count }, Equipped = { Id, ... }, Slots }.
-- Stored as a COUNT so enchantments can stack later, but for now EnchantmentConfig.AllowDuplicates is
-- false: each is bought once. Only ONE of each kind can ever be equipped - Equipped holds distinct ids.
-- MIRRORED onto player attributes (EnchantmentConfig.*Attribute) so the client draws the shop and the
-- inventory without waiting on the profile - an unreplicated key costs nothing, and the attributes
-- change the instant a buy or equip lands.
--
-- Every effect asks through GetEffect(Player, Id), which returns that enchantment's Effect table only
-- while it is equipped. The effect code lives in each system (fishing, powers, processing, garden,
-- resource nodes, walk speed), not here.
--
-- REMOTES (Communication.GAME.Enchantments):
--   Buy     (RemoteFunction) (Id)        -> { Ok, Error? }   spend Gems, own it forever
--   Equip   (RemoteFunction) (Id)        -> { Ok, Error? }   toggles: equips into a free slot, or unequips
--   BuySlot (RemoteFunction) (Index)     -> { Ok, Error? }   unlock the next Cash slot
--   Effect  (RemoteEvent)    server->client (Kind, ...) visual feedback, e.g. ("Explosion", Position)
--
-- API:
--   EnchantmentService.Start()
--   EnchantmentService.IsEquipped(Player, Id) -> boolean
--   EnchantmentService.GetEffect(Player, Id) -> Effect table | nil
--   EnchantmentService.FireEffect(Player, Kind, ...)
--   EnchantmentService.GetData(Player) -> { Owned, Equipped, Slots } copy | nil   (creative mode backup)
--   EnchantmentService.SetData(Player, Raw) -> boolean                           (creative mode grant/restore)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local EnchantmentConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("EnchantmentConfig"))
-- The shop's rotation, re-derived here so a Gem buy is only allowed for what is on the shelf now.
local EnchantShopConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("EnchantShopConfig"))

local EnchantmentService = {}

local KEY = "EnchantmentData"
local IsStarted = false

-- Player -> { Owned = {}, Equipped = {}, Slots = n }. The live copy every lookup reads, so an effect
-- check on every hit never touches the profile.
local Cache = {}
-- Player -> true while a buy/equip is in flight, so a double click cannot spend twice.
local Busy = {}

local EffectRemote = nil

local function Lazy(Path)
	local Cached = nil
	return function()
		if Cached == nil then
			local Node = ServerScriptService
			for _, Name in ipairs(Path) do
				Node = Node and Node:FindFirstChild(Name)
			end
			Cached = Node and require(Node) or false
		end
		return Cached or nil
	end
end

local GetStore = Lazy({ "Server", "RIVET", "Data", "GameStore" })
local GetInventory = Lazy({ "Server", "GAME", "Inventory", "InventoryService" })
local GetUpgrades = Lazy({ "Server", "GAME", "Progression", "UpgradesService" })
local GetGarden = Lazy({ "Server", "GAME", "Garden", "GardenService" })

-- A saved value of any shape (nil on old profiles) cleaned into the current shape, dropping ids that
-- are no longer in the config so a removed enchantment cannot linger equipped.
local function Normalize(Raw)
	local Data = { Owned = {}, Equipped = {}, Slots = 1 }
	if type(Raw) ~= "table" then
		return Data
	end

	if type(Raw.Owned) == "table" then
		for Id, Owned in pairs(Raw.Owned) do
			-- STACKS (v3.9.231): a count per enchantment. An older save stored true for "owned", which is
			-- read as one copy.
			local Count = (Owned == true) and 1 or math.floor(tonumber(Owned) or 0)
			if Count > 0 and EnchantmentConfig.Get(Id) then
				Data.Owned[Id] = Count
			end
		end
	end

	local MaxSlots = #EnchantmentConfig.Slots
	Data.Slots = math.clamp(math.floor(tonumber(Raw.Slots) or 1), 1, MaxSlots)

	if type(Raw.Equipped) == "table" then
		for _, Id in ipairs(Raw.Equipped) do
			if Data.Owned[Id] and not table.find(Data.Equipped, Id) and #Data.Equipped < Data.Slots then
				table.insert(Data.Equipped, Id)
			end
		end
	end

	return Data
end

local function Publish(Player, Data)
	-- "Id:Count" pairs, so the client can draw the stack sizes.
	local Owned = {}
	for Id, Count in pairs(Data.Owned) do
		table.insert(Owned, Id .. ":" .. tostring(Count))
	end
	table.sort(Owned)
	Player:SetAttribute(EnchantmentConfig.OwnedAttribute, table.concat(Owned, ","))
	Player:SetAttribute(EnchantmentConfig.EquippedAttribute, table.concat(Data.Equipped, ","))
	Player:SetAttribute(EnchantmentConfig.SlotsAttribute, Data.Slots)
end

-- Systems that need a nudge when what is equipped changes, because they cache or push their state.
local function ApplySideEffects(Player)
	local Boots = EnchantmentService.GetEffect(Player, "SpeedyBoots")
	Player:SetAttribute("EnchantWalkSpeedMultiplier", Boots and (tonumber(Boots.WalkSpeedMultiplier) or 1) or nil)
	local Upgrades = GetUpgrades()
	if Upgrades then
		pcall(Upgrades.Apply, Player, "WalkSpeed")
	end

	-- The garden draws its growth from the boosts it pushes, so it has to be re-pushed.
	local Garden = GetGarden()
	if Garden and Garden.PushState then
		pcall(Garden.PushState, Player)
	end
end

local function Save(Player, Data)
	Cache[Player] = Data
	local Store = GetStore()
	if Store then
		Store.Set(Player, KEY, {
			Owned = table.clone(Data.Owned),
			Equipped = table.clone(Data.Equipped),
			Slots = Data.Slots,
		})
	end
	Publish(Player, Data)
	ApplySideEffects(Player)
end

local function Load(Player)
	local Store = GetStore()
	if not Store then
		return
	end

	-- NIL HAS TWO MEANINGS: "never had enchantments" (an old profile) and "the profile has not loaded".
	-- Treating the second as the first would cache an empty set, and the next save would write it over
	-- everything they own. So the profile is proven loaded first - Wallet is on every profile - and
	-- nothing is cached (every request refused) until it is.
	local Raw = nil
	local Loaded = false
	for _ = 1, 8 do
		if not Player.Parent then
			return
		end
		if Store.Get(Player, "Wallet", 15) ~= nil then
			Raw = Store.Get(Player, KEY, 1)
			Loaded = true
			break
		end
	end
	if not Loaded or not Player.Parent then
		warn("[EnchantmentService] profile never loaded for " .. Player.Name .. "; enchantments left off")
		return
	end

	local Data = Normalize(Raw)
	Cache[Player] = Data
	Publish(Player, Data)
	ApplySideEffects(Player)
end

function EnchantmentService.IsEquipped(Player, Id)
	local Data = Cache[Player]
	return Data ~= nil and table.find(Data.Equipped, Id) ~= nil
end

-- How many of an enchantment the player has (0 if none). For future combining/crafting.
function EnchantmentService.GetCount(Player, Id)
	local Data = Cache[Player]
	return Data and (Data.Owned[Id] or 0) or 0
end

function EnchantmentService.GetEffect(Player, Id)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return nil
	end
	if not EnchantmentService.IsEquipped(Player, Id) then
		return nil
	end
	local Entry = EnchantmentConfig.Get(Id)
	local Effect = Entry and Entry.Effect
	if not Effect then
		return nil
	end

	-- BOOSTED (v3.9.241) while a power grants EnchantPowerMultiplier - the Mega Mushroom Seed. A copy is
	-- returned, never the config table itself:
	--   *Chance / *Bonus      scaled straight: 0.2 -> 0.3 at 1.5x
	--   *Multiplier           only the BONUS part scales: 2 -> 2.5 at 1.5x, so 1 stays 1
	--   anything else         (counts, radii) unchanged
	local Boost = tonumber(Player:GetAttribute("EnchantPowerMultiplier")) or 1
	if Boost <= 1 then
		return Effect
	end
	local Boosted = {}
	for Key, Value in pairs(Effect) do
		if type(Value) == "number" and (Key:match("Chance$") or Key:match("Bonus$")) then
			Boosted[Key] = Value * Boost
		elseif type(Value) == "number" and Key:match("Multiplier$") then
			Boosted[Key] = 1 + (Value - 1) * Boost
		else
			Boosted[Key] = Value
		end
	end
	return Boosted
end

-- Re-applies the effects other systems cache (Speedy Boots' walk speed, the garden's growth). Called
-- by PowerService when the enchantment boost starts or ends.
function EnchantmentService.RefreshSideEffects(Player)
	if Cache[Player] then
		ApplySideEffects(Player)
	end
end

function EnchantmentService.FireEffect(Player, Kind, ...)
	if EffectRemote and typeof(Player) == "Instance" and Player:IsA("Player") then
		EffectRemote:FireClient(Player, Kind, ...)
	end
end

-- SHOP STOCK STATE (v3.9.260): what this player has bought from the Enchantments shop THIS restock,
-- saved as { Cycle, Bought }. A record from another cycle reads as empty, so a restock needs no sweep.
local function GetShopBought(Player, Cycle)
	local Store = GetStore()
	local State = Store and Store.Get(Player, EnchantShopConfig.StoreKey, 5) or nil
	if type(State) ~= "table" or State.Cycle ~= Cycle or type(State.Bought) ~= "table" then
		return {}
	end
	return table.clone(State.Bought)
end

-- Saves it and mirrors it onto the player as "<Cycle>|Id:n,Id:n" so the shop can count stock DOWN.
local function SetShopBought(Player, Cycle, Bought)
	local Store = GetStore()
	if Store then
		Store.Set(Player, EnchantShopConfig.StoreKey, { Cycle = Cycle, Bought = Bought })
	end
	local Parts = {}
	for Id, Count in pairs(Bought) do
		table.insert(Parts, Id .. ":" .. tostring(Count))
	end
	table.sort(Parts)
	Player:SetAttribute(EnchantShopConfig.BoughtAttribute, tostring(Cycle) .. "|" .. table.concat(Parts, ","))
end

local function Buy(Player, Id)
	local Data = Cache[Player]
	local Entry = type(Id) == "string" and EnchantmentConfig.Get(Id)
	if not Data or not Entry then
		return { Ok = false, Error = "Unknown" }
	end
	-- Duplicates are ON (EnchantmentConfig.AllowDuplicates): buying again adds a copy. If it is ever
	-- turned off, an owned enchantment is refused here.
	if not EnchantmentConfig.AllowDuplicates and (Data.Owned[Id] or 0) > 0 then
		return { Ok = false, Error = "Owned" }
	end
	if not EnchantShopConfig.IsOffered(Id, os.time()) then
		return { Ok = false, Error = "NotOffered" }
	end

	-- STOCK (v3.9.260): per player, per restock. The cycle is the one the offer belongs to - the current
	-- one, or the previous one inside the few seconds of grace IsOffered allows across a restock.
	local Now = os.time()
	local Cycle = EnchantShopConfig.GetCycle(Now)
	if not table.find(EnchantShopConfig.GetOffers(Cycle), Id) then
		Cycle -= 1
	end
	local Bought = GetShopBought(Player, Cycle)
	if (Bought[Id] or 0) >= EnchantShopConfig.GetStock(Id) then
		return { Ok = false, Error = "SoldOut" }
	end

	local Inventory = GetInventory()
	local Price = math.max(0, math.floor(tonumber(Entry.Price) or 0))
	if not Inventory or not Inventory.SpendCurrency(Player, "Gems", Price) then
		return { Ok = false, Error = "CannotAfford" }
	end

	Bought[Id] = (Bought[Id] or 0) + 1
	SetShopBought(Player, Cycle, Bought)

	local IsFirst = (Data.Owned[Id] or 0) <= 0
	Data.Owned[Id] = (Data.Owned[Id] or 0) + 1
	-- A FIRST copy goes straight into a free slot, so it does something without a trip to the inventory.
	if IsFirst and #Data.Equipped < Data.Slots and not table.find(Data.Equipped, Id) then
		table.insert(Data.Equipped, Id)
	end
	Save(Player, Data)
	return { Ok = true, Count = Data.Owned[Id] }
end

local function Equip(Player, Id)
	local Data = Cache[Player]
	if not Data or type(Id) ~= "string" or not Data.Owned[Id] then
		return { Ok = false, Error = "NotOwned" }
	end

	local Index = table.find(Data.Equipped, Id)
	if Index then
		table.remove(Data.Equipped, Index)
		Save(Player, Data)
		return { Ok = true, Equipped = false }
	end

	if #Data.Equipped >= Data.Slots then
		return { Ok = false, Error = "NoSlot" }
	end

	table.insert(Data.Equipped, Id)
	Save(Player, Data)
	return { Ok = true, Equipped = true }
end

-- Only the NEXT slot can be bought, in order, and only a Cash one. The Robux slot is sold through
-- its developer product once EnchantmentConfig.Slots has a ProductId.
local function BuySlot(Player, Index)
	local Data = Cache[Player]
	Index = tonumber(Index)
	if not Data or not Index then
		return { Ok = false, Error = "Unknown" }
	end
	if Index <= Data.Slots then
		return { Ok = false, Error = "Owned" }
	end
	if Index ~= Data.Slots + 1 then
		return { Ok = false, Error = "OutOfOrder" }
	end

	local Slot = EnchantmentConfig.Slots[Index]
	if not Slot or Slot.Unlock ~= "Cash" then
		return { Ok = false, Error = "NotForCash" }
	end

	local Inventory = GetInventory()
	local Cost = math.max(0, math.floor(tonumber(Slot.Cost) or 0))
	if not Inventory or not Inventory.SpendCurrency(Player, "Cash", Cost) then
		return { Ok = false, Error = "CannotAfford" }
	end

	Data.Slots = Index
	Save(Player, Data)
	return { Ok = true }
end

-- Every remote handler goes through here: one request per player at a time, and an error can never
-- leave the guard stuck on.
local function Guarded(Handler)
	return function(Player, ...)
		if Busy[Player] then
			return { Ok = false, Error = "Busy" }
		end
		Busy[Player] = true
		local Ok, Result = pcall(Handler, Player, ...)
		Busy[Player] = nil
		if not Ok then
			warn("[EnchantmentService] " .. tostring(Result))
			return { Ok = false, Error = "Failed" }
		end
		return Result
	end
end

-- A ROBUX SLOT, reached only from ProductRewardHandler once the receipt is validated. The Robux is
-- already spent, so this waits for the profile rather than refusing, and never takes a slot away.
function EnchantmentService.GrantSlot(Player, Index)
	Index = math.clamp(math.floor(tonumber(Index) or 0), 1, #EnchantmentConfig.Slots)
	local Deadline = os.clock() + 30
	while not Cache[Player] and Player.Parent and os.clock() < Deadline do
		task.wait(0.5)
	end
	local Data = Cache[Player]
	if not Data then
		return false
	end
	if Data.Slots < Index then
		Data.Slots = Index
		Save(Player, Data)
	end
	return true
end

-- A ROBUX PURCHASE, reached only from MerchantService once a tier receipt is validated. The Robux is
-- already spent, so this waits for the profile rather than refusing, and equips into a free slot like a
-- Gem buy. Returns true once owned (including if it already was).
function EnchantmentService.GrantOwned(Player, Id)
	if not EnchantmentConfig.Get(Id) then
		return false
	end
	local Deadline = os.clock() + 30
	while not Cache[Player] and Player.Parent and os.clock() < Deadline do
		task.wait(0.5)
	end
	local Data = Cache[Player]
	if not Data then
		return false
	end
	local IsFirst = (Data.Owned[Id] or 0) <= 0
	if not IsFirst and not EnchantmentConfig.AllowDuplicates then
		-- Already owned and duplicates are off: the Robux is spent, nothing more to give.
		return true
	end
	Data.Owned[Id] = (Data.Owned[Id] or 0) + 1
	if IsFirst and #Data.Equipped < Data.Slots and not table.find(Data.Equipped, Id) then
		table.insert(Data.Equipped, Id)
	end
	Save(Player, Data)
	return true
end

-- WHOLE-STATE READ AND WRITE, for /creative only (v3.9.237). Creative mode parks the real enchantments,
-- hands over every one, and puts the parked set back when it ends - and it has to go THROUGH here
-- rather than writing EnchantmentData itself, because this service answers every effect check from
-- Cache and would otherwise keep serving the old set (and write it back over the store on the next
-- equip).
--
-- GetData waits for the cache like GrantOwned - parking needs the real set. SetData does NOT wait:
--   joining   no cache yet -> the store is written now, and Load reads it (Load's read and its cache
--             write have no yield between them, so it cannot cache an older copy after this)
--   leaving   PlayerRemoving has already dropped the cache -> waiting would find nothing, skip the
--             write, and CreativeModeService would still clear its backup: creative kept for good
local function WaitForCache(Player)
	local Deadline = os.clock() + 30
	while not Cache[Player] and Player.Parent and os.clock() < Deadline do
		task.wait(0.5)
	end
	return Cache[Player]
end

function EnchantmentService.GetData(Player)
	local Data = WaitForCache(Player)
	if not Data then
		return nil
	end
	return { Owned = table.clone(Data.Owned), Equipped = table.clone(Data.Equipped), Slots = Data.Slots }
end

function EnchantmentService.SetData(Player, Raw)
	local Data = Normalize(Raw)
	if Cache[Player] then
		Save(Player, Data)
		return true
	end

	local Store = GetStore()
	if Store then
		Store.Set(Player, KEY, { Owned = Data.Owned, Equipped = Data.Equipped, Slots = Data.Slots })
		return true
	end
	return false
end

function EnchantmentService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Enchantments")
	Folder:WaitForChild("Buy").OnServerInvoke = Guarded(Buy)
	Folder:WaitForChild("Equip").OnServerInvoke = Guarded(Equip)
	Folder:WaitForChild("BuySlot").OnServerInvoke = Guarded(BuySlot)
	EffectRemote = Folder:WaitForChild("Effect")

	local function LoadAndPublish(Player)
		Load(Player)
		-- This restock's purchases, so the shop's stock counters are right from the first open.
		if Cache[Player] then
			local Cycle = EnchantShopConfig.GetCycle(os.time())
			local Bought = GetShopBought(Player, Cycle)
			local Parts = {}
			for Id, Count in pairs(Bought) do
				table.insert(Parts, Id .. ":" .. tostring(Count))
			end
			Player:SetAttribute(EnchantShopConfig.BoughtAttribute, tostring(Cycle) .. "|" .. table.concat(Parts, ","))
		end
	end

	Players.PlayerAdded:Connect(function(Player)
		task.spawn(LoadAndPublish, Player)
	end)
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(LoadAndPublish, Player)
	end
	Players.PlayerRemoving:Connect(function(Player)
		Cache[Player] = nil
		Busy[Player] = nil
	end)
end

return EnchantmentService
