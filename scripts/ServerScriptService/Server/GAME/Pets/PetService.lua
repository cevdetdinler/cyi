-- PetService.luau
-- Every pet a player owns, one entry each, and where it is (v3.9.342). Tuning: Shared.CONFIG.Content.EggConfig.
--
-- PLACES: a pet is following you ("Follow"), roaming the Animal Farm ("Farm"), or resting (no place). The
-- inventory puts pets in Follow, the farm menu puts them in Farm; a pet can only be in one, and each has a
-- limit (follow slots unlocked / EggConfig.FarmSlots). What following and roaming DO comes later.
--
-- SAVED under EggConfig.DataKey: { List = { { U = uid, Id = PetId, P = Place? } }, NextUid, FollowSlots,
-- Migrated }. The old { [PetId] = Count } store (EggConfig.StoreKey) is converted once, on first load, and is
-- still kept up to date by EggService for anything reading it.
--
-- MIRRORED for the client: EggConfig.ListAttribute "uid:PetId:Place,..." and EggConfig.FollowSlotsAttribute.
--
-- API:
--   PetService.Start()
--   PetService.AddPets(Player, { PetId, ... })
--   PetService.GetList(Player) -> { { U, Id, P } }
--   PetService.GetPlaced(Player, Place) -> { entry, ... }
--   PetService.GetData(Player) -> whole save copy | nil until loaded      (/creative backup, v3.9.384)
--   PetService.SetData(Player, Raw) -> boolean                          (/creative restore)
--   PetService.GrantOneOfEach(Player) -> number added                   (/creative grant)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local EggConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("EggConfig"))
local FarmConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("FarmConfig"))

local ServerRoot = ServerScriptService:WaitForChild("Server")
local GameStore = require(ServerRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))

local PetService = {}

local IsStarted = false
local Busy = {}
local Ready = {} -- Player -> true once loaded (and converted)

local function GetModule(Path)
	local Current = ServerRoot
	for _, Name in ipairs(Path) do
		Current = Current and Current:FindFirstChild(Name)
	end
	return Current and require(Current) or nil
end

local function DeepCopy(Data)
	local List = {}
	for _, Entry in ipairs(type(Data.List) == "table" and Data.List or {}) do
		table.insert(List, { U = Entry.U, Id = Entry.Id, P = Entry.P })
	end
	return {
		List = List,
		NextUid = tonumber(Data.NextUid) or 0,
		FollowSlots = math.max(1, tonumber(Data.FollowSlots) or 1),
		Migrated = Data.Migrated == true,
		PettingReadyAt = tonumber(Data.PettingReadyAt) or 0, -- os.time() when petting is next allowed
		-- Farm slots unlocked (v3.9.369): FarmConfig.FreeSlots to start, more bought with Robux.
		FarmSlots = math.clamp(tonumber(Data.FarmSlots) or FarmConfig.FreeSlots, FarmConfig.FreeSlots, FarmConfig.MaxSlots),
	}
end

local function GetData(Player)
	local Data = GameStore.Get(Player, EggConfig.DataKey, 10)
	return DeepCopy(type(Data) == "table" and Data or {})
end

-- Petting times go to the client in SERVER time (GetServerTimeNow), which the client can compare against;
-- the save keeps os.time().
local function PublishPetting(Player, Data)
	local Left = math.max(0, Data.PettingReadyAt - os.time())
	Player:SetAttribute(EggConfig.PettingReadyAttribute, workspace:GetServerTimeNow() + Left)
end

local function Publish(Player, Data)
	local Parts = {}
	for _, Entry in ipairs(Data.List) do
		table.insert(Parts, tostring(Entry.U) .. ":" .. tostring(Entry.Id) .. ":" .. tostring(Entry.P or ""))
	end
	Player:SetAttribute(EggConfig.ListAttribute, table.concat(Parts, ","))
	Player:SetAttribute(EggConfig.FollowSlotsAttribute, math.min(Data.FollowSlots, #EggConfig.FollowSlots))
	Player:SetAttribute(FarmConfig.SlotsAttribute, Data.FarmSlots)
	PublishPetting(Player, Data)
end

local function Save(Player, Data)
	GameStore.Set(Player, EggConfig.DataKey, Data)
	Publish(Player, Data)
end

local function Add(Data, PetId)
	Data.NextUid += 1
	table.insert(Data.List, { U = Data.NextUid, Id = PetId })
end

function PetService.GetList(Player)
	return GetData(Player).List
end

function PetService.GetPlaced(Player, Place)
	local Found = {}
	for _, Entry in ipairs(GetData(Player).List) do
		if Entry.P == Place then
			table.insert(Found, Entry)
		end
	end
	return Found
end

-- The one-time conversion of the old { [PetId] = Count } store into entries. On load, and now also on
-- the spot when a hatch finds the data unconverted (v3.9.431).
local function Migrate(Player, Data)
	local Counts = GameStore.Get(Player, EggConfig.StoreKey, 5)
	local Ids = {}
	for PetId in pairs(type(Counts) == "table" and Counts or {}) do
		table.insert(Ids, PetId)
	end
	table.sort(Ids)
	for _, PetId in ipairs(Ids) do
		if EggConfig.Pets[PetId] then
			for _ = 1, math.max(0, math.floor(tonumber(Counts[PetId]) or 0)) do
				Add(Data, PetId)
			end
		end
	end
	Data.Migrated = true
	Save(Player, Data)
end

function PetService.AddPets(Player, PetIds)
	local Data = GetData(Player)
	-- Not converted yet: the counts EggService just saved already include these, so converting turns them
	-- into entries - adding them as well would double them.
	--
	-- CONVERTED HERE, NOT LEFT FOR THE NEXT JOIN (v3.9.431) [Marc: "why can't i send the dog to the farm"].
	-- Only /reset-data (a wipe with no rejoin) reaches a hatch unconverted, and returning left the pet
	-- with no entry until a rejoin: the farm and inventory showed the old list, and every tap on it was
	-- refused "Unknown" - silently.
	if not Data.Migrated then
		Migrate(Player, Data)
		return
	end
	for _, PetId in ipairs(PetIds) do
		if EggConfig.Pets[PetId] then
			Add(Data, PetId)
		end
	end
	Save(Player, Data)
end

-- WHOLE-STATE READ AND WRITE, for /creative only (v3.9.384) - the same shape EnchantmentService has.
-- CreativeModeService parks the real pets with GetData, hands over one of every pet, and puts the
-- parked set back with SetData when creative ends (so pets hatched during creative go too, exactly
-- like items and currency).
--
-- GetData is nil until Load has finished: parking an unread set and restoring it later would wipe the
-- real pets, so creative skips pets entirely for a player who is not loaded yet.
function PetService.GetData(Player)
	if not Ready[Player] then
		return nil
	end
	return GetData(Player)
end

function PetService.SetData(Player, Raw)
	if type(Raw) ~= "table" then
		return false
	end
	Save(Player, DeepCopy(Raw))
	return true
end

-- One of every pet in EggConfig.Pets the player does not already have. Pets they own are left alone,
-- including where they are (following, farm).
function PetService.GrantOneOfEach(Player)
	local Data = GetData(Player)
	if not Data.Migrated then
		return 0
	end
	local Have = {}
	for _, Entry in ipairs(Data.List) do
		Have[Entry.Id] = true
	end
	local Missing = {}
	for PetId in pairs(EggConfig.Pets) do
		if not Have[PetId] then
			table.insert(Missing, PetId)
		end
	end
	table.sort(Missing)
	for _, PetId in ipairs(Missing) do
		Add(Data, PetId)
	end
	if #Missing > 0 then
		Save(Player, Data)
	end
	return #Missing
end

local function CountPlaced(Data, Place)
	local Count = 0
	for _, Entry in ipairs(Data.List) do
		if Entry.P == Place then
			Count += 1
		end
	end
	return Count
end

-- Place: "Follow", "Farm", or nil/"" to rest it. A pet already in the OTHER place has to be taken out there
-- first - that is what the blacked-out cards mean.
local function SetPlace(Player, Uid, Place)
	Uid = tonumber(Uid)
	if Place == "" then
		Place = nil
	end
	if not Uid or (Place ~= nil and not EggConfig.Places[Place]) then
		return { Ok = false, Error = "Unknown" }
	end
	if Busy[Player] or not Ready[Player] then
		return { Ok = false, Error = "Busy" }
	end
	Busy[Player] = true
	local Data = GetData(Player)
	local Entry = nil
	for _, E in ipairs(Data.List) do
		if E.U == Uid then
			Entry = E
		end
	end
	local Result
	if not Entry then
		Result = { Ok = false, Error = "Unknown" }
	elseif Entry.P == Place then
		Result = { Ok = true, Place = Place }
	elseif Place ~= nil and Entry.P ~= nil then
		Result = { Ok = false, Error = "InUse", Place = Entry.P }
	elseif Entry.P == "Farm" and (function()
		-- Held on the farm for the pet guide's first dig (v3.9.433, FarmService.IsDigLocked).
		local FarmService = GetModule({ "GAME", "Pets", "FarmService" })
		return FarmService and FarmService.IsDigLocked and FarmService.IsDigLocked(Player, Entry.U)
	end)() then
		Result = { Ok = false, Error = "FirstDig" }
	else
		local Limit = Place == "Follow" and math.min(Data.FollowSlots, #EggConfig.FollowSlots) or (Place == "Farm" and Data.FarmSlots or math.huge)
		if Place ~= nil and CountPlaced(Data, Place) >= Limit then
			Result = { Ok = false, Error = "Full", Place = Place }
		else
			Entry.P = Place
			Save(Player, Data)
			Result = { Ok = true, Place = Place }
		end
	end
	Busy[Player] = nil
	return Result
end

-- Follow slots are bought in order (the first is free).
-- THE FREE FIRST PET FOLLOWS AS IT HATCHES (v3.9.506, EggService). The newest pet of this kind, put on the
-- player through SetPlace - every rule a tap would meet still applies (a full follow row simply leaves it
-- resting). Returns SetPlace's result, or nil when there is no such pet.
function PetService.FollowNewest(Player, PetId)
	local Newest = nil
	for _, Entry in ipairs(GetData(Player).List) do
		if Entry.Id == PetId and (not Newest or Entry.U > Newest.U) then
			Newest = Entry
		end
	end
	if not Newest or Newest.P ~= nil then
		return nil
	end
	return SetPlace(Player, Newest.U, "Follow")
end

local function BuyFollowSlot(Player, Index)
	Index = tonumber(Index)
	if Busy[Player] or not Ready[Player] then
		return { Ok = false, Error = "Busy" }
	end
	local Data = GetData(Player)
	local Slot = Index and EggConfig.FollowSlots[Index]
	if not Slot then
		return { Ok = false, Error = "Unknown" }
	end
	if Index <= Data.FollowSlots then
		return { Ok = true }
	end
	if Index ~= Data.FollowSlots + 1 then
		return { Ok = false, Error = "OutOfOrder" }
	end
	if Slot.Unlock ~= "Cash" then
		return { Ok = false, Error = "NotForCash" }
	end
	Busy[Player] = true
	local Inventory = GetModule({ "GAME", "Inventory", "InventoryService" })
	local Paid = Inventory and Inventory.SpendCurrency(Player, "Cash", math.max(0, tonumber(Slot.Cost) or 0))
	local Result
	if Paid then
		Data.FollowSlots = Index
		Save(Player, Data)
		Result = { Ok = true }
	else
		Result = { Ok = false, Error = "CannotAfford" }
	end
	Busy[Player] = nil
	return Result
end

-- DELETING (v3.9.365): a list of uids from the inventory's delete mode. Only pets the player owns and that
-- are RESTING - one following them or roaming the farm has to be taken off first (the client blocks it
-- too). All-or-nothing: if any uid is not deletable, nothing is deleted. The old { [PetId] = Count } store
-- is kept in step.
local MaxDeletePerCall = 200

local function DeletePets(Player, Uids)
	if Busy[Player] or not Ready[Player] then
		return { Ok = false, Error = "Busy" }
	end
	if type(Uids) ~= "table" or #Uids == 0 or #Uids > MaxDeletePerCall then
		return { Ok = false, Error = "Unknown" }
	end
	local Wanted = {}
	for _, Uid in ipairs(Uids) do
		Uid = tonumber(Uid)
		if not Uid then
			return { Ok = false, Error = "Unknown" }
		end
		Wanted[Uid] = true
	end
	Busy[Player] = true
	local Data = GetData(Player)
	local Keep, Removed = {}, {}
	local Found = 0
	local Result = nil
	for _, Entry in ipairs(Data.List) do
		if Wanted[Entry.U] then
			Found += 1
			if Entry.P ~= nil then
				Result = { Ok = false, Error = "InUse" }
				break
			end
			table.insert(Removed, Entry.Id)
		else
			table.insert(Keep, Entry)
		end
	end
	local WantedCount = 0
	for _ in pairs(Wanted) do
		WantedCount += 1
	end
	if not Result and Found ~= WantedCount then
		Result = { Ok = false, Error = "Unknown" }
	end
	if not Result then
		Data.List = Keep
		Save(Player, Data)
		-- The old counts, in step.
		local Counts = GameStore.Get(Player, EggConfig.StoreKey, 5)
		if type(Counts) == "table" then
			local Copy = {}
			for PetId, Count in pairs(Counts) do
				Copy[PetId] = Count
			end
			for _, PetId in ipairs(Removed) do
				Copy[PetId] = math.max(0, (tonumber(Copy[PetId]) or 0) - 1)
				if Copy[PetId] == 0 then
					Copy[PetId] = nil
				end
			end
			GameStore.Set(Player, EggConfig.StoreKey, Copy)
			local Parts = {}
			for PetId, Count in pairs(Copy) do
				table.insert(Parts, PetId .. ":" .. tostring(Count))
			end
			table.sort(Parts)
			Player:SetAttribute(EggConfig.OwnedAttribute, table.concat(Parts, ","))
		end
		Result = { Ok = true, Deleted = #Removed }
	end
	Busy[Player] = nil
	return Result
end

-- PETTING (v3.9.349): one of your FOLLOWING pets, while petting is off cooldown. That pet turns Happy (its
-- perk +EggConfig.Petting.BoostBonus for BoostSeconds) and petting goes on cooldown for CooldownSeconds.
local HappyUntil = {} -- Player -> { Uid, Until (os.clock) }

local function PetPet(Player, Uid)
	Uid = tonumber(Uid)
	if not Uid or Busy[Player] or not Ready[Player] then
		return { Ok = false, Error = "Busy" }
	end
	local Settings = EggConfig.Petting
	Busy[Player] = true
	local Data = GetData(Player)
	local Result
	local Entry = nil
	for _, E in ipairs(Data.List) do
		if E.U == Uid then
			Entry = E
		end
	end
	if not Entry or Entry.P ~= "Follow" then
		Result = { Ok = false, Error = "Unknown" }
	elseif os.time() < Data.PettingReadyAt then
		Result = { Ok = false, Error = "Cooldown", Seconds = Data.PettingReadyAt - os.time() }
	else
		Data.PettingReadyAt = os.time() + Settings.CooldownSeconds
		Save(Player, Data)
		HappyUntil[Player] = { Uid = Uid, Until = os.clock() + Settings.BoostSeconds }
		Player:SetAttribute(EggConfig.HappyUidAttribute, Uid)
		Player:SetAttribute(EggConfig.HappyUntilAttribute, workspace:GetServerTimeNow() + Settings.BoostSeconds)
		local Stamp = HappyUntil[Player]
		task.delay(Settings.BoostSeconds, function()
			if HappyUntil[Player] == Stamp and Player.Parent then
				HappyUntil[Player] = nil
				Player:SetAttribute(EggConfig.HappyUidAttribute, nil)
				Player:SetAttribute(EggConfig.HappyUntilAttribute, nil)
			end
		end)
		Result = { Ok = true, Seconds = Settings.BoostSeconds, Cooldown = Settings.CooldownSeconds }
	end
	Busy[Player] = nil
	return Result
end

-- A FARM SLOT bought with Robux (v3.9.369) - called from ProductRewardHandler for FarmConfig.SlotProduct.
-- The Robux is already spent, so this waits for the player's data rather than refusing. Returns true once
-- granted; false only when every slot is already open (the menu never offers it then).
function PetService.GrantFarmSlot(Player)
	local Deadline = os.clock() + 30
	while not Ready[Player] and Player.Parent and os.clock() < Deadline do
		task.wait(0.5)
	end
	if not Ready[Player] then
		return false
	end
	local Data = GetData(Player)
	if Data.FarmSlots >= FarmConfig.MaxSlots then
		return false
	end
	Data.FarmSlots += 1
	Save(Player, Data)
	return true
end

-- A FARM SLOT bought with Cash (v3.9.371) - only the NEXT slot, and only if it is a Cash one.
local function BuyFarmSlot(Player, Index)
	Index = tonumber(Index)
	if Busy[Player] or not Ready[Player] then
		return { Ok = false, Error = "Busy" }
	end
	local Data = GetData(Player)
	local Slot = Index and FarmConfig.Slots[Index]
	if not Slot then
		return { Ok = false, Error = "Unknown" }
	end
	if Index <= Data.FarmSlots then
		return { Ok = true }
	end
	if Index ~= Data.FarmSlots + 1 then
		return { Ok = false, Error = "OutOfOrder" }
	end
	if Slot.Unlock ~= "Cash" then
		return { Ok = false, Error = "NotForCash" }
	end
	Busy[Player] = true
	local Inventory = GetModule({ "GAME", "Inventory", "InventoryService" })
	local Paid = Inventory and Inventory.SpendCurrency(Player, "Cash", math.max(0, tonumber(Slot.Cost) or 0))
	local Result
	if Paid then
		Data.FarmSlots = Index
		Save(Player, Data)
		Result = { Ok = true }
	else
		Result = { Ok = false, Error = "CannotAfford" }
	end
	Busy[Player] = nil
	return Result
end

-- How much a pet's perk is boosted right now (0 normally, BoostBonus while Happy). For the perks to use.
function PetService.GetHappyBonus(Player, Uid)
	local Happy = HappyUntil[Player]
	if Happy and Happy.Uid == tonumber(Uid) and os.clock() < Happy.Until then
		return EggConfig.Petting.BoostBonus
	end
	return 0
end

-- First load: the old counts become one entry per pet, once.
local function Load(Player)
	for _ = 1, 60 do
		if not Player.Parent then
			return
		end
		local Raw = GameStore.Get(Player, EggConfig.DataKey, 1)
		if type(Raw) == "table" then
			local Data = DeepCopy(Raw)
			if not Data.Migrated then
				Migrate(Player, Data)
			else
				Publish(Player, Data)
			end
			Ready[Player] = true
			return
		end
		task.wait(0.5)
	end
end

-- /reset-data (v3.9.431): the save was wiped in place with no rejoin, so load it again - otherwise the
-- PetList attribute keeps showing the pets from before the wipe (ResetDataService calls this).
function PetService.ResetPlayer(Player)
	Ready[Player] = nil
	Busy[Player] = nil
	HappyUntil[Player] = nil
	task.spawn(Load, Player)
end

function PetService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Pets")
	Folder:WaitForChild("SetPetPlace").OnServerInvoke = SetPlace
	Folder:WaitForChild("BuyFollowSlot").OnServerInvoke = BuyFollowSlot
	Folder:WaitForChild("PetPet").OnServerInvoke = PetPet
	Folder:WaitForChild("DeletePets").OnServerInvoke = DeletePets
	Folder:WaitForChild("BuyFarmSlot").OnServerInvoke = BuyFarmSlot

	Players.PlayerAdded:Connect(function(Player)
		task.spawn(Load, Player)
	end)
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(Load, Player)
	end
	Players.PlayerRemoving:Connect(function(Player)
		Busy[Player] = nil
		Ready[Player] = nil
		HappyUntil[Player] = nil
	end)
end

return PetService
