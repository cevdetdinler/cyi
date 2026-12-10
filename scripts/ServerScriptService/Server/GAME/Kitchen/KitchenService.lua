-- KitchenService.luau
-- Cooking dishes at the station, and discovering recipes.
--
-- COOKING IS NEVER TICKED, the same as the garden: a slot stores the recipe and a StartedAt
-- timestamp, and how far along it is falls out of os.time() - StartedAt whenever anyone asks. So a
-- dish carries on cooking while the player is offline, with no code for it.
--
-- DISCOVERY is checked whenever the inventory changes and is PERMANENT once made. Cooking spends the
-- ingredients but never re-seals a recipe: it is knowledge, not stock.
--
-- SERVER AUTHORITATIVE. The client asks; this decides.
--
-- API:
--   KitchenService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RecipeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("RecipeConfig"))

local GameFolder = script:FindFirstAncestor("GAME")
local InventoryService = require(GameFolder:WaitForChild("Inventory"):WaitForChild("InventoryService"))

local RivetFolder = script.Parent.Parent.Parent:WaitForChild("RIVET")
local PlayerDataService = require(RivetFolder:WaitForChild("Data"):WaitForChild("PlayerDataService"))

-- Achievements go through a SHIM rather than the manager directly.
--
-- Requiring the manager at the top of a service puts it in that service's critical path, and
-- it runs code at module scope - so anything wrong in it takes this service down and the
-- bootstrap with it. The shim resolves lazily and swallows failures.
local Achievements = require(script:FindFirstAncestor("GAME"):WaitForChild("Progression"):WaitForChild("Achievements"))

local KitchenService = {}

local IsStarted = false
local StateRemote = nil

local function GetProfile(Player)
	local Profile = PlayerDataService.GetProfile(Player)
	if not Profile or not Profile.Data then
		return nil
	end

	-- Created on demand, so a profile saved before the kitchen existed gains these on first read
	-- rather than needing a template migration.
	if type(Profile.Data.KitchenSlots) ~= "table" then
		Profile.Data.KitchenSlots = {}
	end
	if type(Profile.Data.KnownRecipes) ~= "table" then
		Profile.Data.KnownRecipes = {}
	end
	return Profile.Data
end

local function Held(Player)
	return function(Item)
		return InventoryService.GetAmount(Player, Item) or 0
	end
end

-- What a slot looks like right now.
--
-- Progress is COMPUTED rather than stored, so there is one source of truth - the timestamp - and
-- nothing derived from it can go stale or disagree with itself.
local function DescribeSlot(Data, Index, Now)
	local Slot = Data.KitchenSlots[tostring(Index)]
	if type(Slot) ~= "table" or not Slot.Recipe then
		return { Index = Index, Empty = true }
	end

	local Recipe = RecipeConfig.Recipes[Slot.Recipe]
	if not Recipe then
		return { Index = Index, Empty = true }
	end

	local Elapsed = Now - (tonumber(Slot.StartedAt) or 0)
	return {
		Index = Index,
		Empty = false,
		Recipe = Slot.Recipe,
		StartedAt = Slot.StartedAt,
		CookSeconds = Recipe.CookSeconds,
		Progress = math.clamp(Elapsed / math.max(1, Recipe.CookSeconds), 0, 1),
	}
end

function KitchenService.GetState(Player)
	local Data = GetProfile(Player)
	if not Data then
		return { Slots = {}, Known = {} }
	end

	local Now = os.time()
	local Slots = {}
	for Index = 1, RecipeConfig.SlotCount do
		Slots[Index] = DescribeSlot(Data, Index, Now)
	end

	return { Slots = Slots, Known = Data.KnownRecipes }
end

-- Discovers anything the player can now afford, and returns the new names so the caller can announce
-- them.
function KitchenService.CheckDiscoveries(Player)
	local Data = GetProfile(Player)
	if not Data then
		return {}
	end

	local New = RecipeConfig.FindNewlyDiscovered(Data.KnownRecipes, Held(Player))
	for _, Name in ipairs(New) do
		Data.KnownRecipes[Name] = true
	end
	return New
end

function KitchenService.Cook(Player, Index, RecipeName)
	local Data = GetProfile(Player)
	if not Data then
		return false, "No data"
	end

	Index = math.floor(tonumber(Index) or 0)
	if Index < 1 or Index > RecipeConfig.SlotCount then
		return false, "Bad slot"
	end

	local Recipe = RecipeConfig.Recipes[RecipeName]
	if not Recipe then
		return false, "Unknown recipe"
	end

	-- Known, not merely affordable. A client asking for a recipe it has never discovered is refused.
	if not RecipeConfig.IsUnlocked(RecipeName, Data.KnownRecipes) then
		return false, "Recipe locked"
	end

	local Existing = Data.KitchenSlots[tostring(Index)]
	if type(Existing) == "table" and Existing.Recipe then
		return false, "Slot in use"
	end

	-- Everything is checked BEFORE anything is spent, so a recipe that is short of its last
	-- ingredient cannot consume the others.
	local Get = Held(Player)
	for _, Entry in ipairs(Recipe.Ingredients) do
		if Get(Entry.Item) < Entry.Amount then
			return false, "Missing ingredients"
		end
	end

	for _, Entry in ipairs(Recipe.Ingredients) do
		InventoryService.SpendItem(Player, Entry.Item, Entry.Amount, { Source = "Kitchen" })
	end

	Data.KitchenSlots[tostring(Index)] = {
		Recipe = RecipeName,
		StartedAt = os.time(),
	}

	return true
end

function KitchenService.Collect(Player, Index)
	local Data = GetProfile(Player)
	if not Data then
		return false, "No data"
	end

	Index = math.floor(tonumber(Index) or 0)
	local Slot = Data.KitchenSlots[tostring(Index)]
	if type(Slot) ~= "table" or not Slot.Recipe then
		return false, "Nothing cooking"
	end

	local Recipe = RecipeConfig.Recipes[Slot.Recipe]
	if not Recipe then
		Data.KitchenSlots[tostring(Index)] = nil
		return false, "Unknown recipe"
	end

	-- Recomputed here rather than trusted from the client, which is the whole point of the timestamp
	-- being authoritative.
	local Elapsed = os.time() - (tonumber(Slot.StartedAt) or 0)
	if Elapsed < Recipe.CookSeconds then
		return false, "Not ready"
	end

	local Amount = math.max(1, math.floor(tonumber(Recipe.OutputAmount) or 1))
	InventoryService.GrantItem(Player, Recipe.Output, Amount, { Source = "Kitchen" })

	-- One per DISH collected, however many portions it made.
	Achievements.Advance(Player, "DishesCooked", 1)

	-- Cleared AFTER the grant, so a failure part-way cannot lose the dish and the ingredients both.
	Data.KitchenSlots[tostring(Index)] = nil

	return true, Recipe.Output, Amount
end

function KitchenService.Push(Player)
	if StateRemote then
		StateRemote:FireClient(Player, KitchenService.GetState(Player), nil)
	end
end

function KitchenService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if RecipeConfig.Enabled == false then
		return
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Kitchen = Communication:WaitForChild("GAME"):WaitForChild("Kitchen")
	StateRemote = Kitchen:WaitForChild("KitchenState")

	Kitchen:WaitForChild("Cook").OnServerInvoke = function(Player, Index, RecipeName)
		local Ok, Reason = KitchenService.Cook(Player, Index, RecipeName)
		if Ok then
			KitchenService.Push(Player)
		end
		return Ok, Reason
	end

	Kitchen:WaitForChild("Collect").OnServerInvoke = function(Player, Index)
		local Ok, Item, Amount = KitchenService.Collect(Player, Index)
		if Ok then
			-- Collecting a dish can itself discover a recipe, since the dish may be an ingredient.
			local New = KitchenService.CheckDiscoveries(Player)
			if StateRemote then
				StateRemote:FireClient(Player, KitchenService.GetState(Player), New)
			end
		end
		return Ok, Item, Amount
	end

	local function Setup(Player)
		task.spawn(function()
			for _ = 1, 60 do
				if PlayerDataService.IsLoaded(Player) then
					break
				end
				task.wait(0.5)
			end

			-- Checked on join, so a player who bought ingredients last session is told what they
			-- learned rather than finding the cards silently open.
			local New = KitchenService.CheckDiscoveries(Player)
			if StateRemote then
				StateRemote:FireClient(Player, KitchenService.GetState(Player), New)
			end

			-- Polled rather than hooked to an inventory signal: discovery is cheap to test and this
			-- avoids depending on a signal that may not exist.
			while Player.Parent do
				task.wait(2)
				local Found = KitchenService.CheckDiscoveries(Player)
				if #Found > 0 and StateRemote then
					StateRemote:FireClient(Player, KitchenService.GetState(Player), Found)
				end
			end
		end)
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		Setup(Player)
	end
	Players.PlayerAdded:Connect(Setup)
end

return KitchenService
