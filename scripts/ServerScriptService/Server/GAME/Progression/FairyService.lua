-- FairyService.luau
-- The Fairy Hut, server side: owns the stock and does the actual planting and harvesting.
--
-- The fairies you SEE are cosmetic and live on the client. This decides what really happens, on a
-- timer, and tells the client which slot to fly to.
--
-- Planting goes through GardenService.Plant rather than reimplementing it, so slot validation and seed
-- spending stay in one place and cannot drift.
--
-- API:
--   FairyService.Start()
--   FairyService.GetState(Player) -> { Seeds, Stew, SeedItem, Actions }

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FairyConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("FairyConfig"))
local CropConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("CropConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))

local ServerRoot = script:FindFirstAncestor("Server")
local GameFolder = script:FindFirstAncestor("GAME")
local GameStore = require(ServerRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))

local FairyService = {}

local IsStarted = false
local DepositRemote = nil
local SelectRemote = nil
local ActionRemote = nil
local InFlight = {}

-- Resolved lazily: GardenService and InventoryService both reach across the GAME folder, so a
-- load-time require risks the cycle PlotService documents.
local CachedGarden, CachedInventory = nil, nil

local function GetGarden()
	if CachedGarden == nil then
		local M = GameFolder:FindFirstChild("Garden")
		M = M and M:FindFirstChild("GardenService")
		CachedGarden = M and require(M) or false
	end
	return CachedGarden or nil
end

local function GetInventory()
	if CachedInventory == nil then
		local M = GameFolder:FindFirstChild("Inventory")
		M = M and M:FindFirstChild("InventoryService")
		CachedInventory = M and require(M) or false
	end
	return CachedInventory or nil
end

local function GetState(Player)
	local State = GameStore.Get(Player, FairyConfig.StoreKey, 30)
	if type(State) ~= "table" then
		State = {}
	end
	-- Seeds is a POOL keyed by item: { WheatSeed = 12, PumpkinSeed = 3 }.
	--
	-- It was a single count plus an active SeedItem, which meant adding a different seed SWAPPED
	-- what was loaded and handed the old ones back - so clicking a card felt like picking a mode
	-- rather than putting seeds in a box. A pool is just whatever you put in.
	if type(State.Seeds) ~= "table" then
		State.Seeds = {}
	end
	State.Stew = tonumber(State.Stew) or 0
	State.Actions = tonumber(State.Actions) or 0
	return State
end

local function Save(Player, State)
	GameStore.Set(Player, FairyConfig.StoreKey, State)
end

-- Total across every seed type, which is what the cap and the gauge both use.
local function TotalSeeds(State)
	local Total = 0
	for _, Count in pairs(State.Seeds) do
		Total += math.max(0, tonumber(Count) or 0)
	end
	return Total
end

function FairyService.GetState(Player)
	return GetState(Player)
end

-- Which crop a seed grows. Derived from CropConfig rather than a second table here, so a new crop
-- needs no change in this file.
local function CropForSeed(SeedItem)
	for Name, Crop in pairs(CropConfig.Crops or {}) do
		if Crop.SeedItem == SeedItem then
			return Name, Crop
		end
	end
	return nil
end

-- Spends one action from the current bowl, opening a new one if needed.
--
-- Returns false when there is no stew left, which is what stops the whole loop - the fairies then idle
-- rather than working for free.
local function SpendAction(State)
	if State.Actions > 0 then
		State.Actions -= 1
		return true
	end

	if State.Stew <= 0 then
		return false
	end

	State.Stew -= 1
	local PerBowl = math.max(1, (tonumber(FairyConfig.CropsPerStew) or 8) * (tonumber(FairyConfig.ActionsPerCrop) or 2))
	State.Actions = PerBowl - 1
	return true
end

-- One tick of work for one player: harvest something ripe, else plant something.
--
-- Harvest FIRST, deliberately. A full garden with nothing to plant would otherwise stall forever while
-- ripe crops sat there, and clearing a slot is what makes room for the next seed.
local function Tick(Player)
	local Garden = GetGarden()
	if not Garden then
		return
	end

	local State = GetState(Player)
	local Slots = Garden.GetSlots(Player)
	if type(Slots) ~= "table" then
		return
	end

	-- HARVEST FIRST. A full garden of ripe crops would otherwise stall the loop forever, and clearing
	-- a slot is what makes room for the next seed.
	for Index, Slot in ipairs(Slots) do
		if Slot and Slot.Ready then
			if not SpendAction(State) then
				return
			end
			-- The RESULT is checked, not merely whether it errored. pcall returns true for a function
			-- that ran and returned false, so a refused harvest was spending a stew action and flying
			-- a fairy to a crop it never picked.
			local Ok, Result = pcall(function()
				return Garden.Harvest(Player, Index)
			end)
			if Ok and Result then
				State.Planting = nil
				Save(Player, State)
				-- Plant and Harvest do not push state themselves; the remote handlers do. Anything
				-- calling them directly has to push, or the change never reaches the client.
				pcall(Garden.PushState, Player)
				if ActionRemote then
					ActionRemote:FireClient(Player, "Harvest", Index)
				end
			end
			return
		end
	end

	-- PLANT whatever is in the pool.
	--
	-- Sorted and taken in order, so the hut works through one kind before starting the next rather
	-- than alternating unpredictably between them.
	local Names = {}
	for Name, Count in pairs(State.Seeds) do
		if (tonumber(Count) or 0) > 0 and CropForSeed(Name) then
			table.insert(Names, Name)
		end
	end
	table.sort(Names)

	local SeedItem = Names[1]
	if not SeedItem then
		return
	end
	local CropName = CropForSeed(SeedItem)

	for Index, Slot in ipairs(Slots) do
		if Slot and Slot.Empty then
			if not SpendAction(State) then
				return
			end

			-- SeedFromStock: the hut took the seed on deposit, so charging the inventory again would
			-- bill the player twice for one seed.
			local Ok, Result = pcall(function()
				return Garden.Plant(Player, Index, CropName, true)
			end)
			if Ok and Result then
				pcall(Garden.PushState, Player)
				local Left = (tonumber(State.Seeds[SeedItem]) or 0) - 1
				State.Seeds[SeedItem] = Left > 0 and Left or nil
				State.Planting = CropName
				Save(Player, State)
				if ActionRemote then
					ActionRemote:FireClient(Player, "Plant", Index)
				end
			end
			return
		end
	end
end

-- Moves seeds or stew from the player's inventory into the hut.
local function DoDeposit(Player, Kind, SeedItem)
	local function Finish(Ok, Why)
		return Ok, Why
	end

	local Inventory = GetInventory()
	if not Inventory then
		return Finish(false, "NoInventory")
	end

	local State = GetState(Player)

	if Kind == "Stew" then
		local Space = (tonumber(FairyConfig.MaxStew) or 5) - State.Stew
		if Space <= 0 then
			return Finish(false, "Full")
		end
		local Have = Inventory.GetAmount(Player, "MushroomStew")
		local Take = math.min(Space, Have)
		if Take <= 0 then
			return Finish(false, "None")
		end
		if not Inventory.SpendItem(Player, "MushroomStew", Take, { Source = "FairyHut" }) then
			return Finish(false, "None")
		end
		State.Stew += Take
		Save(Player, State)
		return Finish(true, Take)
	end

	-- SEEDS. Adds to a POOL rather than swapping an active type, so a card is "put one in" and never
	-- silently replaces what is already loaded.
	local Entry = ItemCatalog.Items[SeedItem]
	if not Entry or Entry.Class ~= "Seed" then
		return Finish(false, "NotASeed")
	end

	local Space = (tonumber(FairyConfig.MaxSeeds) or 30) - TotalSeeds(State)
	if Space <= 0 then
		return Finish(false, "Full")
	end

	-- One per press. The button reads "+1", so taking a whole stack would be a lie - and it lets the
	-- player mix kinds deliberately rather than filling the hut with the first seed they tap.
	local PerPress = math.max(1, math.floor(tonumber(FairyConfig.SeedsPerDeposit) or 1))
	local Have = Inventory.GetAmount(Player, SeedItem)
	local Take = math.min(Space, Have, PerPress)
	if Take <= 0 then
		return Finish(false, "None")
	end
	if not Inventory.SpendItem(Player, SeedItem, Take, { Source = "FairyHut" }) then
		return Finish(false, "None")
	end

	State.Seeds[SeedItem] = (tonumber(State.Seeds[SeedItem]) or 0) + Take
	Save(Player, State)
	return Finish(true, Take)
end

function FairyService.Start()
	if IsStarted or FairyConfig.Enabled == false then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Fairy")
	DepositRemote = Folder:WaitForChild("Deposit")
	ActionRemote = Folder:WaitForChild("Action")

	DepositRemote.OnServerEvent:Connect(function(Player, Kind, SeedItem)
		-- pcall returns (didNotError, firstReturn, secondReturn), so the real result and reason come
		-- back as the SECOND and THIRD values. Calling Deposit again to read the reason would deposit
		-- twice.
		local NoError, Succeeded, Reason = pcall(FairyService.Deposit, Player, Kind, SeedItem)
		if not NoError then
			Succeeded, Reason = false, "Default"
		end
		DepositRemote:FireClient(Player, Succeeded == true, tostring(Reason))
	end)

	-- Polled rather than scheduled per player: the work is tiny and a single loop cannot leak tasks
	-- when someone leaves mid-action.
	task.spawn(function()
		while true do
			task.wait(math.max(0.5, tonumber(FairyConfig.ActionIntervalSeconds) or 3))
			for _, Player in ipairs(Players:GetPlayers()) do
				pcall(Tick, Player)
			end
		end
	end)

	Players.PlayerRemoving:Connect(function(Player)
		InFlight[Player] = nil
	end)
end

-- Wraps the deposit so InFlight is cleared WHATEVER happens.
--
-- The guard used to be set inside the body, cleared by a Finish helper on each return path. When the
-- body threw - and it did, on a TotalSeeds that was never defined - Finish never ran, the flag stayed
-- set, and every click for the rest of the session came back "Busy". One error became a permanently
-- dead menu.
--
-- pcall here means an error can no longer strand the flag, and the reason still reaches the caller.
function FairyService.Deposit(Player, Kind, SeedItem)
	if InFlight[Player] then
		return false, "Busy"
	end

	InFlight[Player] = true
	local NoError, Ok, Why = pcall(DoDeposit, Player, Kind, SeedItem)
	InFlight[Player] = nil

	if not NoError then
		warn("[FairyHut] deposit errored: " .. tostring(Ok))
		return false, "Default"
	end
	return Ok, Why
end

return FairyService
