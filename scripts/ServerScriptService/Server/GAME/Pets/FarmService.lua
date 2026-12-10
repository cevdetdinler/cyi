-- FarmService.luau
-- The Animal Farm (v3.9.369). Pets the player has put on the farm (PetService place "Farm") each dig up a
-- reward every FarmConfig.DigSeconds. Rewards bank in Farm Storage until the player presses Collect All.
--
-- TIME: each farm pet has its own progress into its current dig, saved. Online, a loop adds the time
-- passed every few seconds. On joining, the time away is added too - capped at OfflineCapSeconds - so the
-- farm keeps working while they're gone, but a week away pays the same as three hours.
--
-- REWARDS (FarmConfig): Cash scaled to how far the PLAYER has got, materials and potions from biomes they
-- have opened, small Gems, and a rare jackpot (a Gem pile, or an enchantment they don't own yet - never a
-- Legendary). Rarer pets roll the lucky kinds more often; pets from later eggs dig bigger amounts.
--
-- CLIENT: FarmDug (RemoteEvent, to the owner) for each live dig - (Uid, Kind) - so the pet can show it;
-- the FarmStorage / FarmProgress attributes for the menu. FarmCollect (RemoteFunction) pays it all out.
--
-- API:
--   FarmService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local HttpService = game:GetService("HttpService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CONFIG = Shared:WaitForChild("CONFIG")
local FarmConfig = require(CONFIG:WaitForChild("Content"):WaitForChild("FarmConfig"))
local EggConfig = require(CONFIG:WaitForChild("Content"):WaitForChild("EggConfig"))
local EnchantmentConfig = require(CONFIG:WaitForChild("Content"):WaitForChild("EnchantmentConfig"))
local BiomeConfig = require(CONFIG:WaitForChild("World"):WaitForChild("BiomeConfig"))

local ServerRoot = ServerScriptService:WaitForChild("Server")
local GameStore = require(ServerRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))

local FarmService = {}

local DataKey = "FarmData"
local TickSeconds = 5
local MaxOnlineStep = 60 -- a stalled server can't bank more than this per tick

local IsStarted = false
local Ready = {} -- Player -> true once loaded
-- THE GUIDE'S FIRST DIG LOCK (v3.9.433): Player -> { Uids = { [uid] = true }, Until = os.clock() }. Set by
-- QuickFirstDig, cleared by the first dig landing (or the timeout). See FarmService.IsDigLocked.
local DigLock = {}
local DigLockSeconds = 60
local Busy = {}
local DigRemote = nil

local function GetModule(Path)
	local Current = ServerRoot
	for _, Name in ipairs(Path) do
		Current = Current and Current:FindFirstChild(Name)
	end
	local Ok, Loaded = pcall(function()
		return Current and require(Current)
	end)
	return Ok and Loaded or nil
end

-- ---------------------------------------------------------------------------------------------
-- Data
-- ---------------------------------------------------------------------------------------------

local function EmptyStorage()
	return { Cash = 0, Gems = 0, Items = {}, Enchants = {} }
end

local function GetData(Player)
	local Raw = GameStore.Get(Player, DataKey, 10)
	Raw = type(Raw) == "table" and Raw or {}
	local Storage = type(Raw.Storage) == "table" and Raw.Storage or {}
	local Data = {
		Progress = {},
		LastTick = tonumber(Raw.LastTick) or 0,
		Storage = {
			Cash = tonumber(Storage.Cash) or 0,
			Gems = tonumber(Storage.Gems) or 0,
			Items = {},
			Enchants = {},
		},
	}
	for Uid, Seconds in pairs(type(Raw.Progress) == "table" and Raw.Progress or {}) do
		Data.Progress[tostring(Uid)] = tonumber(Seconds) or 0
	end
	for Name, Count in pairs(type(Storage.Items) == "table" and Storage.Items or {}) do
		Data.Storage.Items[Name] = tonumber(Count) or 0
	end
	for _, Id in ipairs(type(Storage.Enchants) == "table" and Storage.Enchants or {}) do
		table.insert(Data.Storage.Enchants, Id)
	end
	return Data
end

local function StorageCount(Storage)
	local Count = (Storage.Cash > 0 and 1 or 0) + (Storage.Gems > 0 and 1 or 0) + #Storage.Enchants
	for _, N in pairs(Storage.Items) do
		if N > 0 then
			Count += 1
		end
	end
	return Count
end

local function Publish(Player, Data)
	Player:SetAttribute(FarmConfig.StorageAttribute, HttpService:JSONEncode(Data.Storage))
	Player:SetAttribute(FarmConfig.ProgressAttribute, HttpService:JSONEncode(Data.Progress))
end

local function Save(Player, Data)
	GameStore.Set(Player, DataKey, Data)
	Publish(Player, Data)
end

-- The pets on the player's farm right now: { { Uid = "12", Id = "Dog" } }.
local function FarmPets(Player)
	local List = {}
	local Raw = Player:GetAttribute(EggConfig.ListAttribute)
	if type(Raw) == "string" then
		for Item in Raw:gmatch("[^,]+") do
			local Uid, PetId, Place = Item:match("^(%d+):([^:]+):?(.*)$")
			if Uid and Place == "Farm" and EggConfig.Pets[PetId] then
				table.insert(List, { Uid = Uid, Id = PetId })
			end
		end
	end
	return List
end

-- ---------------------------------------------------------------------------------------------
-- Rolling a dig
-- ---------------------------------------------------------------------------------------------

-- 1 = Grasslands, 2 = Mystical Forest open, 3 = Autumn Heights open (capped at the reward tables' size).
local function Progress(Player)
	local Plots = GetModule({ "GAME", "World", "PlotService" })
	local Defeated = Plots and Plots.GetDefeatedMegaTrees and Plots.GetDefeatedMegaTrees(Player) or {}
	local Tier = 1
	for Index, Biome in ipairs(BiomeConfig.Order or {}) do
		if Index > 1 and Defeated[(BiomeConfig.Order)[Index - 1]] == true then
			Tier = Index
		end
	end
	return math.clamp(Tier, 1, #FarmConfig.CashByProgress)
end

-- Which egg (by biome order) a pet comes from - pets from later eggs dig bigger amounts.
local PetTier = {}
for _, Egg in pairs(EggConfig.Eggs) do
	-- An egg can set its farm tier outright (v3.9.382 - the Robux Puppy Egg digs like Autumn pets).
	local Tier = tonumber(Egg.FarmTier) or table.find(BiomeConfig.Order or {}, Egg.Biome) or 1
	for _, Entry in ipairs(Egg.Pets or {}) do
		PetTier[Entry.Pet] = math.max(PetTier[Entry.Pet] or 1, Tier)
	end
end

local function Between(Range, Scale)
	local Low = math.floor(Range[1] * Scale + 0.5)
	local High = math.max(Low, math.floor(Range[2] * Scale + 0.5))
	return math.random(Low, High)
end

-- Allowed: optional filter (Name -> boolean) - only what the player has unlocked (v3.9.450).
local function PickFrom(ListsByProgress, Tier, Allowed)
	local Pool = {}
	for Index = 1, math.min(Tier, #ListsByProgress) do
		for _, Name in ipairs(ListsByProgress[Index]) do
			if not Allowed or Allowed(Name) then
				table.insert(Pool, Name)
			end
		end
	end
	return #Pool > 0 and Pool[math.random(1, #Pool)] or nil
end

-- WHAT THIS PLAYER MAY DIG UP (v3.9.450) - see FarmConfig.MaterialsAlwaysAllowed. Read once per batch of
-- digs. MaterialsUnlocked is the game's own "obtained at least once" list (an array of item names);
-- PlotsUnlocked has been saved as an array and as a set over the life of the game, so both are read.
local function UnlockFilters(Player)
	local Materials = {}
	local Raw = GameStore.Get(Player, "MaterialsUnlocked", 5)
	for Key, Value in pairs(type(Raw) == "table" and Raw or {}) do
		if type(Value) == "string" then
			Materials[Value] = true
		elseif type(Key) == "string" and Value then
			Materials[Key] = true
		end
	end
	local Plots = {}
	local RawPlots = GameStore.Get(Player, "PlotsUnlocked", 5)
	for Key, Value in pairs(type(RawPlots) == "table" and RawPlots or {}) do
		if type(Value) == "string" then
			Plots[Value] = true
		elseif type(Key) == "string" and Value then
			Plots[Key] = true
		end
	end
	local Always = FarmConfig.MaterialsAlwaysAllowed or {}
	local NeedsPlot = FarmConfig.PotionRequiresPlot or {}
	return {
		Material = function(Name)
			return Always[Name] == true or Materials[Name] == true
		end,
		Potion = function(Name)
			local Plot = NeedsPlot[Name]
			return Plot == nil or Plots[Plot] == true
		end,
	}
end

local function PickEnchant(Player)
	local Enchants = GetModule({ "GAME", "Shop", "EnchantmentService" })
	local Pool = {}
	for Key, Entry in pairs(EnchantmentConfig.List or {}) do
		local Id = type(Key) == "string" and Key or Entry.Id
		if Id and FarmConfig.JackpotEnchantRarities[Entry.Rarity] then
			local Owned = Enchants and Enchants.GetCount and (tonumber(Enchants.GetCount(Player, Id)) or 0) or 0
			if Owned <= 0 then
				table.insert(Pool, Id)
			end
		end
	end
	return #Pool > 0 and Pool[math.random(1, #Pool)] or nil
end

-- One dig for one pet, added to Storage. Returns the kind dug ("Cash", "Gems", ...).
local function Dig(Player, PetId, Storage, Tier, Filters)
	local Info = EggConfig.Pets[PetId]
	local Luck = FarmConfig.RarityLuck[Info and Info.Rarity or "Common"] or 1
	local Scale = FarmConfig.EggTierAmount[PetTier[PetId] or 1] or 1

	local Total = 0
	local Weights = {}
	for Kind, Weight in pairs(FarmConfig.Rewards) do
		local W = Weight * (FarmConfig.LuckyKinds[Kind] and Luck or 1)
		Weights[Kind] = W
		Total += W
	end
	local Roll = math.random() * Total
	local Kind = "Cash"
	for K, W in pairs(Weights) do
		Roll -= W
		if Roll <= 0 then
			Kind = K
			break
		end
	end

	if Kind == "Cash" then
		Storage.Cash += Between(FarmConfig.CashByProgress[Tier], Scale)
	elseif Kind == "Gems" then
		Storage.Gems += Between(FarmConfig.GemsRange, Scale)
	elseif Kind == "Materials" then
		local Name = PickFrom(FarmConfig.MaterialsByProgress, Tier, Filters and Filters.Material)
		if Name then
			Storage.Items[Name] = (Storage.Items[Name] or 0) + Between(FarmConfig.MaterialRange, Scale)
		else
			-- Nothing unlocked to dig: Cash rather than an empty dig.
			Kind = "Cash"
			Storage.Cash += Between(FarmConfig.CashByProgress[Tier], Scale)
		end
	elseif Kind == "Potions" then
		local Name = PickFrom(FarmConfig.PotionsByProgress, Tier, Filters and Filters.Potion)
		if Name then
			Storage.Items[Name] = (Storage.Items[Name] or 0) + 1
		else
			Kind = "Cash"
			Storage.Cash += Between(FarmConfig.CashByProgress[Tier], Scale)
		end
	elseif Kind == "Jackpot" then
		local Enchant = math.random() < FarmConfig.JackpotEnchantChance and PickEnchant(Player) or nil
		-- Not already waiting in storage either.
		if Enchant and table.find(Storage.Enchants, Enchant) then
			Enchant = nil
		end
		if Enchant then
			table.insert(Storage.Enchants, Enchant)
		else
			Storage.Gems += Between(FarmConfig.JackpotGems, Scale)
		end
	end
	return Kind
end

-- Adds Seconds to every farm pet's dig and resolves the digs that complete. Live = fire FarmDug for each.
-- Returns how many digs happened.
-- MaxDigs (v3.9.439, the offline catch-up): stop after this many digs in total. Digs go round the pets one
-- at a time, so a cap is shared out evenly instead of the first pets taking them all; a pet still owed
-- digs when the cap hits keeps just under one dig of progress, not a pile.
local function Advance(Player, Data, Seconds, Live, MaxDigs)
	local Pets = FarmPets(Player)
	local OnFarm = {}
	local Into = {}
	local Digs = 0
	local Tier = nil
	local Filters = nil
	for _, Pet in ipairs(Pets) do
		OnFarm[Pet.Uid] = true
		Into[Pet.Uid] = (Data.Progress[Pet.Uid] or 0) + Seconds
	end
	local Again = true
	while Again and not (MaxDigs and Digs >= MaxDigs) do
		Again = false
		for _, Pet in ipairs(Pets) do
			if Into[Pet.Uid] >= FarmConfig.DigSeconds and not (MaxDigs and Digs >= MaxDigs) then
				Into[Pet.Uid] -= FarmConfig.DigSeconds
				-- The guide's first dig has landed: the pet may leave the farm again.
				DigLock[Player] = nil
				Tier = Tier or Progress(Player)
				Filters = Filters or UnlockFilters(Player)
				local Kind = Dig(Player, Pet.Id, Data.Storage, Tier, Filters)
				Digs += 1
				Again = true
				if Live and DigRemote then
					DigRemote:FireClient(Player, tonumber(Pet.Uid), Kind)
				end
			end
		end
	end
	for _, Pet in ipairs(Pets) do
		Data.Progress[Pet.Uid] = math.min(Into[Pet.Uid], FarmConfig.DigSeconds - 1)
	end
	-- A pet taken off the farm loses its part-dug progress.
	for Uid in pairs(Data.Progress) do
		if not OnFarm[Uid] then
			Data.Progress[Uid] = nil
		end
	end
	return Digs
end

-- ---------------------------------------------------------------------------------------------
-- Collecting
-- ---------------------------------------------------------------------------------------------

local function Collect(Player)
	if Busy[Player] or not Ready[Player] then
		return { Ok = false, Error = "Busy" }
	end
	Busy[Player] = true
	local Data = GetData(Player)
	local Storage = Data.Storage
	if StorageCount(Storage) == 0 then
		Busy[Player] = nil
		return { Ok = false, Error = "Empty" }
	end
	local Inventory = GetModule({ "GAME", "Inventory", "InventoryService" })
	local Enchants = GetModule({ "GAME", "Shop", "EnchantmentService" })
	local Paid = { Cash = 0, Gems = 0, Items = {}, Enchants = {} }
	-- Emptied first and saved, so a second click can't pay twice; then paid out.
	Data.Storage = EmptyStorage()
	Save(Player, Data)
	-- The guide's first-dig hold ends with the collecting (v3.9.510, see QuickFirstDig).
	DigLock[Player] = nil
	if Inventory then
		if Storage.Cash > 0 then
			-- A following Cash pet's perk applies to farm Cash. Worked out HERE (v3.9.374) and paid straight
			-- in, so the loot banner can show exactly what landed.
			local Amount = Storage.Cash
			local Perks = GetModule({ "GAME", "Pets", "PetPerkService" })
			if Perks and Perks.ApplyCash then
				Amount = Perks.ApplyCash(Player, Amount, { "Cash" })
			end
			Inventory.GrantCurrency(Player, "Cash", Amount)
			Paid.Cash = Amount
		end
		if Storage.Gems > 0 then
			Inventory.GrantCurrency(Player, "Gems", Storage.Gems)
			Paid.Gems = Storage.Gems
		end
		for Name, Count in pairs(Storage.Items) do
			if Count > 0 then
				Inventory.GrantItem(Player, Name, Count, { Source = "Farm" })
				Paid.Items[Name] = Count
			end
		end
	end
	for _, Id in ipairs(Storage.Enchants) do
		if Enchants and Enchants.GrantOwned then
			task.spawn(Enchants.GrantOwned, Player, Id)
			table.insert(Paid.Enchants, Id)
		end
	end
	Busy[Player] = nil
	return { Ok = true, Paid = Paid }
end

-- ---------------------------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------------------------

local function Load(Player)
	for _ = 1, 60 do
		if not Player.Parent then
			return
		end
		if type(GameStore.Get(Player, DataKey, 1)) == "table" and Player:GetAttribute(EggConfig.ListAttribute) ~= nil then
			break
		end
		task.wait(0.5)
	end
	if not Player.Parent then
		return
	end
	local Data = GetData(Player)
	local Now = os.time()
	local Away = Data.LastTick > 0 and math.clamp(Now - Data.LastTick, 0, FarmConfig.OfflineCapSeconds) or 0
	local Digs = Away > 0 and Advance(Player, Data, Away, false, FarmConfig.OfflineMaxDigs) or 0
	Data.LastTick = Now
	Save(Player, Data)
	Ready[Player] = true
	if Digs > 0 then
		task.delay(6, function()
			pcall(function()
				local Toasts = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
				Toasts:SpawnNotification("Your farm pets dug up " .. Digs .. " reward" .. (Digs == 1 and "" or "s") .. " while you were away!", 4, Color3.fromRGB(120, 220, 120), Player)
			end)
		end)
	end
end

local function Tick()
	local Now = os.time()
	for Player in pairs(Ready) do
		if Player.Parent and not Busy[Player] then
			local Data = GetData(Player)
			local Step = math.clamp(Now - (Data.LastTick > 0 and Data.LastTick or Now), 0, MaxOnlineStep)
			Data.LastTick = Now
			local HasPets = #FarmPets(Player) > 0
			if Step > 0 and (HasPets or next(Data.Progress)) then
				Advance(Player, Data, Step, true)
				Save(Player, Data)
			elseif Step > 0 then
				GameStore.Set(Player, DataKey, Data) -- keep LastTick fresh so offline time is measured right
			end
		end
	end
end

-- THE PET GUIDE'S FIRST DIG (v3.9.426): a dig takes DigSeconds (5 min), far too long to watch in a
-- tutorial, so when the free-egg guide sends the first pet to the farm its dig is moved to SecondsLeft
-- from done. Called once per player ever (EggService, behind the FirstEgg funnel dedupe). Never sets
-- progress backwards.
function FarmService.QuickFirstDig(Player, SecondsLeft)
	if not Ready[Player] then
		return false
	end
	local Pets = FarmPets(Player)
	if #Pets == 0 then
		return false
	end
	local Data = GetData(Player)
	local Left = math.max(0, tonumber(SecondsLeft) or 8)
	local Target = math.max(0, FarmConfig.DigSeconds - Left)
	local Uids = {}
	for _, Pet in ipairs(Pets) do
		Data.Progress[Pet.Uid] = math.max(Data.Progress[Pet.Uid] or 0, Target)
		Uids[tostring(Pet.Uid)] = true
	end
	Save(Player, Data)
	-- LOCKED ON THE FARM until this dig lands [Marc: "you should not be able to unequip your pet cuz it
	-- breaks the 10 second timer"]. Taking it off drops its part-dug progress (Advance), and the quick dig
	-- is once per player ever, so the guide's "watch it dig" would wait on a 5 minute dig instead.
	DigLock[Player] = { Uids = Uids, Until = os.clock() + DigLockSeconds }
	-- INSTANT (v3.9.506) [Marc: "farm should be instant dig"]: with no seconds left the dig happens right here,
	-- not on the next 5 s tick - the same Advance a tick runs, so it pays, fires FarmDug and lifts the lock.
	if Left <= 0 then
		Advance(Player, Data, 0, true)
		Save(Player, Data)
		-- HELD ON THE FARM UNTIL COLLECTED (v3.9.510) [Marc: "i clicked on the pet and it got removed from the
		-- farm"]. The dig landing lifts the lock (Advance), and an instant dig lands in the same breath - so a tap
		-- on the pet took it straight back off, which the 8 s dig had never allowed. Locked again here, until
		-- Collect (or DigLockSeconds), and the guide hands it back to its owner after collecting.
		DigLock[Player] = { Uids = Uids, Until = os.clock() + DigLockSeconds }
	end
	return true
end

-- True while this pet is held on the farm for the guide's first dig (PetService refuses to move it).
function FarmService.IsDigLocked(Player, Uid)
	local Lock = DigLock[Player]
	if not Lock then
		return false
	end
	if os.clock() > Lock.Until then
		DigLock[Player] = nil
		return false
	end
	return Lock.Uids[tostring(Uid)] == true
end

-- /reset-data (v3.9.431): mirror the wiped farm (empty storage, no digs in progress) onto the player.
function FarmService.ResetPlayer(Player)
	Busy[Player] = nil
	DigLock[Player] = nil
	local Data = GetData(Player)
	Data.LastTick = os.time()
	Save(Player, Data)
end

function FarmService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Pets")
	DigRemote = Folder:WaitForChild("FarmDug")
	Folder:WaitForChild("FarmCollect").OnServerInvoke = Collect

	Players.PlayerAdded:Connect(function(Player)
		task.spawn(Load, Player)
	end)
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(Load, Player)
	end
	Players.PlayerRemoving:Connect(function(Player)
		Ready[Player] = nil
		Busy[Player] = nil
		DigLock[Player] = nil
	end)

	task.spawn(function()
		while true do
			task.wait(TickSeconds)
			local Ok, Err = pcall(Tick)
			if not Ok then
				warn("[FarmService] " .. tostring(Err))
			end
		end
	end)
end

return FarmService
