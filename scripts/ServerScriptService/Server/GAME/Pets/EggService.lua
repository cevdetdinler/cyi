-- EggService.luau
-- Buying and hatching pet eggs (v3.9.317, rebuilt v3.9.331). Tuning: Shared.CONFIG.Content.EggConfig.
--
-- The ROLL happens here, never on the client: BuyEgg checks the egg's biome is open, spends the Gems, rolls
-- the pet, saves it, and returns the result for the client's hatch animation to show.
--
-- Pets are saved as { [PetId] = Count } on the profile (EggConfig.StoreKey) and mirrored onto the player as
-- the attribute EggConfig.OwnedAttribute ("Pet:Count,...") for whatever pet UI comes later.
--
-- API:
--   EggService.Start()
--   EggService.GetPets(Player) -> { [PetId] = Count }

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CONFIG = Shared:WaitForChild("CONFIG")
local EggConfig = require(CONFIG:WaitForChild("Content"):WaitForChild("EggConfig"))
local BiomeConfig = require(CONFIG:WaitForChild("World"):WaitForChild("BiomeConfig"))
local CreativeModeConfig = require(CONFIG:WaitForChild("Data"):WaitForChild("CreativeModeConfig"))

local ServerRoot = ServerScriptService:WaitForChild("Server")
local GameStore = require(ServerRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))

local EggService = {}

local IsStarted = false
local Busy = {} -- Player -> true while a buy is being handled (no double-spends)
local Generator = Random.new()

local function GetModule(Path)
	local Current = ServerRoot
	for _, Name in ipairs(Path) do
		Current = Current and Current:FindFirstChild(Name)
	end
	return Current and require(Current) or nil
end

-- An egg's biome is open if it is the first biome, or the biome before it has had its Mega Tree beaten -
-- the same rule the biome's plots use.
local function IsBiomeOpen(Player, Biome)
	-- CREATIVE MODE OPENS EVERY EGG (v3.9.465) [Marc: "/creative should unlock all the eggs"]. Gem prices are
	-- already free there; this lifts the biome lock too. EggOpenController makes the same bypass.
	if CreativeModeConfig.IsActive(Player) then
		return true
	end
	local Order = BiomeConfig.Order or {}
	local Index = table.find(Order, Biome)
	if not Index then
		return false
	end
	if Index == 1 then
		return true
	end
	local PlotService = GetModule({ "GAME", "World", "PlotService" })
	local Defeated = PlotService and PlotService.GetDefeatedMegaTrees(Player) or {}
	return Defeated[Order[Index - 1]] == true
end

function EggService.GetPets(Player)
	local Pets = GameStore.Get(Player, EggConfig.StoreKey, 10)
	return type(Pets) == "table" and Pets or {}
end

local function Publish(Player, Pets)
	local Parts = {}
	for PetId, Count in pairs(Pets) do
		table.insert(Parts, PetId .. ":" .. tostring(Count))
	end
	table.sort(Parts)
	Player:SetAttribute(EggConfig.OwnedAttribute, table.concat(Parts, ","))
end

-- PITY (v3.9.570 LIVE HOTFIX) - see EggConfig.Pity. Saved per egg on the profile, mirrored onto the player for
-- the egg menu's bar.
local Pity = EggConfig.Pity or {}

local function GetPity(Player)
	local Ok, Data = pcall(GameStore.Get, Player, Pity.DataKey or "EggPity", 5)
	return (Ok and type(Data) == "table") and table.clone(Data) or {}
end

local function PublishPity(Player, Data)
	local Parts = {}
	for EggId, Count in pairs(Data) do
		if (tonumber(Count) or 0) > 0 then
			table.insert(Parts, EggId .. ":" .. tostring(math.floor(tonumber(Count))))
		end
	end
	table.sort(Parts)
	Player:SetAttribute(Pity.Attribute or "EggPity", table.concat(Parts, ","))
end

-- Rolls Count pets and saves them all. Shared by the Gem buy and the Robux grant.
local function Hatch(Player, EggId, Count)
	local Rolled = {}
	local UsePity = EggConfig.HasPity and EggConfig.HasPity(EggId)
	local PityData = UsePity and GetPity(Player) or nil
	local Since = PityData and (tonumber(PityData[EggId]) or 0) or 0
	for _ = 1, Count do
		local PetId = EggConfig.Roll(EggId, Generator)
		if PityData then
			Since += 1
			local Info = PetId and EggConfig.Pets[PetId]
			local IsPity = Info ~= nil and Info.Rarity == Pity.Rarity
			-- The hatch that reaches the limit is forced to the pity rarity (the 50th, by default).
			if not IsPity and Since >= (tonumber(Pity.Hatches) or 50) then
				local Forced = EggConfig.RollPity(EggId, Generator)
				if Forced then
					PetId = Forced
					IsPity = true
				end
			end
			if IsPity then
				Since = 0
			end
		end
		if PetId and EggConfig.Pets[PetId] then
			table.insert(Rolled, PetId)
		end
	end
	if #Rolled == 0 then
		return nil
	end
	if PityData then
		PityData[EggId] = Since
		pcall(GameStore.Set, Player, Pity.DataKey or "EggPity", PityData)
		PublishPity(Player, PityData)
	end
	local Pets = table.clone(EggService.GetPets(Player))
	for _, PetId in ipairs(Rolled) do
		Pets[PetId] = (Pets[PetId] or 0) + 1
	end
	GameStore.Set(Player, EggConfig.StoreKey, Pets)
	Publish(Player, Pets)
	-- Each new pet also becomes its own entry (v3.9.342), which is what the pet menus use.
	local PetService = GetModule({ "GAME", "Pets", "PetService" })
	if PetService then
		PetService.AddPets(Player, Rolled)
	end
	return Rolled
end

-- ---------------------------------------------------------------------------------------------
-- THE FIRST EGG IS FREE (v3.9.425) - see EggConfig.FirstEgg. State lives on the profile ("" / Pending /
-- Hatched / Done) and is mirrored onto the player for the pet guide.
-- ---------------------------------------------------------------------------------------------
local FirstEgg = EggConfig.FirstEgg or {}

local function GetFirstEggState(Player)
	local Ok, State = pcall(GameStore.Get, Player, FirstEgg.DataKey or "FirstEgg", 5)
	return (Ok and type(State) == "string") and State or ""
end

local function SetFirstEggState(Player, State)
	pcall(GameStore.Set, Player, FirstEgg.DataKey or "FirstEgg", State)
	Player:SetAttribute(FirstEgg.Attribute or "FirstEggState", State ~= "" and State or nil)
end

-- ONE FUNNEL STEP, AT MOST ONCE PER PLAYER. A progression funnel counts players reaching each step, so a
-- repeat would inflate it - the profile list is the dedupe (written before the send, as FunnelAnalytics'
-- own Onboarding does). Also a custom event per step, which the Custom Events page graphs over time.
function EggService.LogFirstEggStep(Player, StepName)
	local Index = table.find(FirstEgg.FunnelSteps or {}, StepName)
	if not Index then
		return false
	end
	local Key = FirstEgg.FunnelKey or "FirstEggFunnel"
	local Ok, Logged = pcall(GameStore.Get, Player, Key, 5)
	Logged = (Ok and type(Logged) == "table") and table.clone(Logged) or {}
	if table.find(Logged, StepName) then
		return false
	end
	table.insert(Logged, StepName)
	pcall(GameStore.Set, Player, Key, Logged)
	local Analytics = GetModule({ "RIVET", "Analytics", "FunnelAnalytics" })
	if Analytics then
		Analytics.Funnel(Player, FirstEgg.FunnelName or "FirstEgg", Index, Index .. " " .. StepName)
		Analytics.Custom(Player, (FirstEgg.CustomEventPrefix or "FirstEgg_") .. StepName, 1)
	end
	return true
end

-- Called by PlotService when a plot is BOUGHT (never on join). Offers the free egg once, ever.
function EggService.OnPlotBought(Player, Coords)
	if FirstEgg.Enabled == false or Coords ~= FirstEgg.Plot then
		return
	end
	if GetFirstEggState(Player) ~= "" then
		return
	end
	SetFirstEggState(Player, "Pending")
	-- A fresh guide gets its instant dig (v3.9.510).
	pcall(GameStore.Set, Player, FirstEgg.QuickDigKey or "FirstEggQuickDig", false)
	EggService.LogFirstEggStep(Player, "UnlockedAnimalFarm")
end

function EggService.HasFreeEgg(Player)
	return FirstEgg.Enabled ~= false and GetFirstEggState(Player) == "Pending"
end

local function OnFirstEggStep(Player, StepName)
	if type(StepName) ~= "string" or not (FirstEgg.ClientSteps or {})[StepName] then
		return
	end
	local State = GetFirstEggState(Player)
	if State == "" or State == "Done" then
		return
	end
	-- Checked here, not taken on the client's word.
	if StepName == "EquippedPet" or StepName == "SentToFarm" then
		local PetService = GetModule({ "GAME", "Pets", "PetService" })
		local Place = StepName == "EquippedPet" and "Follow" or "Farm"
		if not (PetService and #PetService.GetPlaced(Player, Place) > 0) then
			return
		end
	elseif StepName == "PettedPet" then
		if (tonumber(Player:GetAttribute(EggConfig.HappyUntilAttribute)) or 0) <= workspace:GetServerTimeNow() then
			return
		end
	end
	if StepName ~= "OpenedEggMenu" and State ~= "Hatched" then
		return
	end
	-- SKIPPED (v3.9.452): only after the hatch (State is Hatched by now). Ends the guide for good and is
	-- counted as a custom event - it is not a step on the funnel's path.
	if StepName == "Skipped" then
		SetFirstEggState(Player, "Done")
		local Analytics = GetModule({ "RIVET", "Analytics", "FunnelAnalytics" })
		if Analytics then
			Analytics.Custom(Player, (FirstEgg.CustomEventPrefix or "FirstEgg_") .. "Skipped", 1)
		end
		return
	end
	EggService.LogFirstEggStep(Player, StepName)
	-- The guide's first farm dig lands at once rather than in 5 minutes (v3.9.426; instant since v3.9.506).
	-- ONCE PER GUIDE, ON ITS OWN SAVED FLAG (v3.9.510) [Marc: "the farm bit was a bit confusing and didn't work as
	-- intended" / "i clicked on the pet and it got removed from the farm"]. It used to ride on the analytics
	-- dedupe - only the first SentToFarm ever LOGGED got it - so a second run through the guide (or a funnel
	-- renamed under it) sent the pet off on a plain 5 minute dig and the guide gave up and pulled it back.
	if StepName == "SentToFarm" then
		local Key = FirstEgg.QuickDigKey or "FirstEggQuickDig"
		local Ok, Used = pcall(GameStore.Get, Player, Key, 5)
		if Ok and Used ~= true then
			local FarmService = GetModule({ "GAME", "Pets", "FarmService" })
			if FarmService and FarmService.QuickFirstDig and FarmService.QuickFirstDig(Player, FirstEgg.FirstDigSeconds or 0) then
				pcall(GameStore.Set, Player, Key, true)
			end
		end
	end
	if StepName == "Finished" then
		SetFirstEggState(Player, "Done")
	end
end

local function Buy(Player, EggId, Amount)
	local Egg = type(EggId) == "string" and EggConfig.Eggs[EggId]
	if not Egg then
		return { Ok = false, Error = "Unknown" }
	end
	-- THE FREE FIRST EGG (v3.9.425): one egg, whatever amount was asked for.
	local Free = EggId == FirstEgg.Egg and EggService.HasFreeEgg(Player)
	if Free then
		Amount = 1
	end
	-- ROBUX-ONLY EGGS (v3.9.382) are never sold for Gems - nor is any egg without a Gem price.
	if Egg.RobuxOnly or not tonumber(Egg.Price) or tonumber(Egg.Price) <= 0 then
		return { Ok = false, Error = "RobuxOnly" }
	end
	-- MULTI-HATCH (v3.9.335): only the amounts the menu offers; Price x Amount, no discount.
	Amount = math.floor(tonumber(Amount) or 1)
	if not table.find(EggConfig.BuyAmounts or { 1 }, Amount) then
		return { Ok = false, Error = "Unknown" }
	end
	if Busy[Player] then
		return { Ok = false, Error = "Busy" }
	end
	if not IsBiomeOpen(Player, Egg.Biome) then
		return { Ok = false, Error = "Locked", Biome = Egg.Biome }
	end

	Busy[Player] = true
	local Ok, Result = pcall(function()
		local Inventory = GetModule({ "GAME", "Inventory", "InventoryService" })
		local Price = Free and 0 or math.max(0, math.floor(tonumber(Egg.Price) or 0)) * Amount
		if not Inventory or (Price > 0 and not Inventory.SpendCurrency(Player, "Gems", Price)) then
			return { Ok = false, Error = "CannotAfford" }
		end

		local Rolled = Hatch(Player, EggId, Amount)
		if not Rolled then
			-- Should never happen; never keep Gems for nothing.
			if Price > 0 then
				Inventory.GrantCurrency(Player, "Gems", Price)
			end
			return { Ok = false, Error = "Unknown" }
		end
		if Free then
			SetFirstEggState(Player, "Hatched")
			EggService.LogFirstEggStep(Player, "HatchedFreeEgg")
			-- IT FOLLOWS YOU STRAIGHT AWAY (v3.9.506) [Marc: the pet tutorial "seems a lot of friction"]. The guide
			-- used to send the brand-new pet off to the farm and only put it on the player ten steps later,
			-- through Inventory > Pets > tap. Now it is following before the hatch animation ends.
			local PetService = GetModule({ "GAME", "Pets", "PetService" })
			if FirstEgg.FollowOnHatch ~= false and PetService and PetService.FollowNewest then
				pcall(PetService.FollowNewest, Player, Rolled[1])
			end
		end
		return { Ok = true, Egg = EggId, Pets = Rolled, Free = Free or nil }
	end)
	Busy[Player] = nil

	if not Ok then
		warn("[EggService] buy failed for " .. Player.Name .. ": " .. tostring(Result))
		return { Ok = false, Error = "Unknown" }
	end
	return Result
end

-- A ROBUX EGG (v3.9.335), reached only from ProductRewardHandler once the receipt is validated. The Robux
-- is already spent, so this never refuses: one egg, rolled, saved, and the client told to play the hatch.
-- Returns true once granted.
-- ONE PRODUCT, SEVERAL EGGS (v3.9.381). Every egg shares MarketInfo.Products.PetEgg, so the client tells
-- the server which egg it is about to buy (ChooseRobuxEgg) just before the prompt. Remembered in memory
-- AND saved on the profile, so a receipt that only arrives after a rejoin still pays the right egg.
local PendingKey = "PendingRobuxEgg"
local Pending = {} -- Player -> EggId

local function ChooseRobuxEgg(Player, EggId)
	local Egg = type(EggId) == "string" and EggConfig.Eggs[EggId]
	if not (Egg and Egg.RobuxProduct) then
		return { Ok = false, Error = "Unknown" }
	end
	if not IsBiomeOpen(Player, Egg.Biome) then
		return { Ok = false, Error = "Locked" }
	end
	Pending[Player] = EggId
	pcall(GameStore.Set, Player, PendingKey, EggId)
	return { Ok = true }
end

function EggService.GrantRobuxEgg(Player, ProductName)
	-- AN EGG'S OWN PRODUCTS (v3.9.382, e.g. the Puppy Egg's 1 and 3): the product says the egg and how many.
	local OwnEgg, OwnCount = nil, nil
	for Id, Egg in pairs(EggConfig.Eggs) do
		for _, Option in ipairs(Egg.RobuxOptions or {}) do
			if Option.Product == ProductName then
				OwnEgg, OwnCount = Id, math.max(1, math.floor(tonumber(Option.Count) or 1))
			end
		end
	end
	if OwnEgg then
		local Deadline = os.clock() + 30
		while Player.Parent and os.clock() < Deadline and type(GameStore.Get(Player, EggConfig.StoreKey, 1)) ~= "table" do
			task.wait(0.5)
		end
		local Rolled = Hatch(Player, OwnEgg, OwnCount)
		if not Rolled then
			return false
		end
		local Hatched = ReplicatedStorage.Communication.GAME.Pets:FindFirstChild("EggHatched")
		if Hatched then
			Hatched:FireClient(Player, OwnEgg, Rolled)
		end
		return true
	end

	local Matches = {}
	for Id, Egg in pairs(EggConfig.Eggs) do
		if Egg.RobuxProduct == ProductName then
			Matches[Id] = true
		end
	end
	if not next(Matches) then
		return false
	end
	-- The egg the player chose (memory, else the saved choice); if none is known, the first egg in biome
	-- order that uses this product (the cheapest), so a purchase never pays nothing.
	local Saved = nil
	pcall(function()
		Saved = GameStore.Get(Player, PendingKey, 5)
	end)
	local EggId = Pending[Player] or (type(Saved) == "string" and Saved ~= "" and Saved) or nil
	if not (EggId and Matches[EggId]) then
		EggId = nil
		for _, Biome in ipairs(BiomeConfig.Order or {}) do
			for Id in pairs(Matches) do
				if not EggId and EggConfig.Eggs[Id].Biome == Biome then
					EggId = Id
				end
			end
		end
		EggId = EggId or next(Matches)
	end
	Pending[Player] = nil
	pcall(GameStore.Set, Player, PendingKey, "")
	-- The profile may still be loading for a purchase made right after joining.
	local Deadline = os.clock() + 30
	while Player.Parent and os.clock() < Deadline and type(GameStore.Get(Player, EggConfig.StoreKey, 1)) ~= "table" do
		task.wait(0.5)
	end
	local Rolled = Hatch(Player, EggId, 1)
	if not Rolled then
		return false
	end
	local Hatched = ReplicatedStorage.Communication.GAME.Pets:FindFirstChild("EggHatched")
	if Hatched then
		Hatched:FireClient(Player, EggId, Rolled)
	end
	return true
end

-- /reset-data (v3.9.431): mirror the wiped save - no pets owned, no free egg / pet guide in progress.
function EggService.ResetPlayer(Player)
	Pending[Player] = nil
	Busy[Player] = nil
	Publish(Player, EggService.GetPets(Player))
	PublishPity(Player, GetPity(Player))
	local State = GetFirstEggState(Player)
	Player:SetAttribute(FirstEgg.Attribute or "FirstEggState", (State == "Pending" or State == "Hatched") and State or nil)
end

function EggService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Pets")
	Folder:WaitForChild("BuyEgg").OnServerInvoke = Buy
	Folder:WaitForChild("ChooseRobuxEgg").OnServerInvoke = ChooseRobuxEgg
	Folder:WaitForChild("FirstEggStep").OnServerEvent:Connect(OnFirstEggStep)
	game:GetService("Players").PlayerRemoving:Connect(function(Player)
		Pending[Player] = nil
	end)

	local function Load(Player)
		for _ = 1, 60 do
			if not Player.Parent then
				return
			end
			local Pets = GameStore.Get(Player, EggConfig.StoreKey, 1)
			if type(Pets) == "table" then
				Publish(Player, Pets)
				PublishPity(Player, GetPity(Player))
				-- An unfinished free egg / pet guide picks up where it left off (v3.9.425).
				local State = GetFirstEggState(Player)
				if State == "Pending" or State == "Hatched" then
					Player:SetAttribute(FirstEgg.Attribute or "FirstEggState", State)
				end
				return
			end
			task.wait(0.5)
		end
	end
	Players.PlayerAdded:Connect(function(Player)
		task.spawn(Load, Player)
	end)
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(Load, Player)
	end
	Players.PlayerRemoving:Connect(function(Player)
		Busy[Player] = nil
	end)
end

return EggService
