-- GardenService.luau
-- Planting and harvesting the eight garden beds.
--
-- GROWTH IS NEVER TICKED. A slot stores the crop and a PlantedAt wall-clock timestamp; how grown it
-- is falls out of os.time() - PlantedAt whenever anyone asks. Nothing runs while the player is
-- offline, and the arithmetic is identical whether they were away ten seconds or ten days.
--
-- Ticking a counter would silently lose every second spent offline, and no amount of saving would
-- recover it.
--
-- SERVER AUTHORITATIVE. The client asks to plant or harvest; this decides. A client cannot conjure a
-- crop, harvest early, or plant a seed it does not own.
--
-- API:
--   GardenService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CropConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("CropConfig"))

local GameFolder = script:FindFirstAncestor("GAME")
local RivetFolder = script.Parent.Parent.Parent:FindFirstChild("RIVET")

local PlayerDataService = require(RivetFolder:WaitForChild("Data"):WaitForChild("PlayerDataService"))
local InventoryService = require(GameFolder:WaitForChild("Inventory"):WaitForChild("InventoryService"))

-- Required directly rather than lazily: TimedEffectService pulls in only its config and the state
-- store, so it cannot reach back into the garden and there is no bootstrap cycle to dodge.
local TimedEffectService = require(GameFolder:WaitForChild("Inventory"):WaitForChild("TimedEffectService"))

-- Achievements go through a SHIM rather than the manager directly.
--
-- Requiring the manager at the top of a service puts it in that service's critical path, and
-- it runs code at module scope - so anything wrong in it takes this service down and the
-- bootstrap with it. The shim resolves lazily and swallows failures.
local Achievements = require(script:FindFirstAncestor("GAME"):WaitForChild("Progression"):WaitForChild("Achievements"))

local GardenService = {}

local IsStarted = false
local StateRemote = nil

local function GetState(Player)
	if not PlayerDataService then
		return nil
	end
	local Profile = PlayerDataService.GetProfile(Player)
	if not Profile or not Profile.Data then
		return nil
	end

	-- Created on demand rather than needing a template migration: a profile saved before the garden
	-- existed simply gains an empty table the first time it is read.
	if type(Profile.Data.GardenSlots) ~= "table" then
		Profile.Data.GardenSlots = {}
	end
	return Profile.Data.GardenSlots
end

-- What a slot looks like right now.
--
-- Returned rather than stored, so there is one source of truth: the timestamp. Anything derived from
-- it - progress, stage, readiness - is computed here and never saved, which means it cannot go stale
-- or disagree with itself.
local function DescribeSlot(State, Index, Now, Boosts)
	local Slot = State[tostring(Index)]
	if type(Slot) ~= "table" or not Slot.Crop then
		return { Index = Index, Empty = true }
	end

	local Crop = CropConfig.Crops[Slot.Crop]
	if not Crop then
		return { Index = Index, Empty = true }
	end

	local Progress = CropConfig.GetProgress(Slot.PlantedAt, Crop.GrowSeconds, Now, Boosts)
	return {
		Index = Index,
		Empty = false,
		Crop = Slot.Crop,
		PlantedAt = Slot.PlantedAt,
		GrowSeconds = Crop.GrowSeconds,
		Progress = Progress,
		Ready = Progress >= 1,
		Stage = CropConfig.GetStage(Progress, Crop.StageCount),
	}
end

-- Pushes a player's slots to their client.
--
-- Sent as the raw state - crop and timestamp - rather than a countdown, so the client computes its
-- own progress every frame instead of the server streaming a number eight times a second.
--
-- The boost windows go as a SEPARATE argument, not as a key on the slots table. Slots is an array of
-- eight, and a table carrying both numeric and string keys does not survive a remote: the string key
-- is dropped. That is exactly what happened - the client computed unboosted progress off a nil while
-- the server's own harvest check was boosted, so a crop was ready earlier than the bar would admit.
-- Pushes the whole garden to the client so it redraws.
--
-- PUBLIC because Plant and Harvest do not call it themselves - the remote handlers do, right after
-- invoking them. Anything that plants WITHOUT going through those handlers, like the Fairy Hut, has to
-- push for itself or the crop exists in the save and never appears in the world or the menu.
function GardenService.PushState(Player)
	if not StateRemote then
		return
	end
	StateRemote:FireClient(Player, GardenService.GetSlots(Player), GardenService.GetGrowthBoosts(Player))
end

local function PushState(Player)
	GardenService.PushState(Player)
end

-- UpgradesService, resolved LAZILY to avoid a load-time cycle through InventoryService.
local CachedUpgradesService = nil

local function GetUpgradesService()
	if CachedUpgradesService == nil then
		local GameFolder = script:FindFirstAncestor("GAME")
		local Progression = GameFolder and GameFolder:FindFirstChild("Progression")
		local Module = Progression and Progression:FindFirstChild("UpgradesService")
		CachedUpgradesService = Module and require(Module) or false
	end

	return CachedUpgradesService or nil
end

-- The player's growth-boost windows, as { StartedAt, EndsAt, Multiplier } in wall-clock time.
--
-- Stored on the PROFILE rather than held in memory with the power, because growth itself is wall-clock
-- and offline: a crop that grew through a boosted stretch has to still show that credit after a
-- rejoin. PowerService's own timer is session state and would be gone.
local function GetBoosts(Player)
	if not PlayerDataService then
		return nil
	end
	local Profile = PlayerDataService.GetProfile(Player)
	if not Profile or not Profile.Data then
		return nil
	end

	if type(Profile.Data.GardenBoosts) ~= "table" then
		Profile.Data.GardenBoosts = {}
	end
	return Profile.Data.GardenBoosts
end

-- Drops windows that can no longer affect anything.
--
-- A window only matters while some planted crop overlaps it, so anything that ended before the OLDEST
-- PlantedAt is dead weight. Without this the list would grow forever on a long-lived profile.
local function PruneBoosts(State, Boosts)
	if type(Boosts) ~= "table" then
		return
	end

	local Oldest = nil
	for Index = 1, CropConfig.SlotCount do
		local Slot = State and State[tostring(Index)]
		if type(Slot) == "table" and Slot.Crop then
			local Planted = tonumber(Slot.PlantedAt) or 0
			if Planted > 0 and (not Oldest or Planted < Oldest) then
				Oldest = Planted
			end
		end
	end

	local Now = os.time()
	for Index = #Boosts, 1, -1 do
		local Window = Boosts[Index]
		local Ends = type(Window) == "table" and tonumber(Window.EndsAt) or 0
		-- An empty garden keeps only windows still running: nothing planted can be owed past credit.
		local Cutoff = Oldest or Now
		if Ends <= Cutoff then
			table.remove(Boosts, Index)
		end
	end
end

-- Starts or extends a growth boost. Called by PowerService when the matching power is granted.
function GardenService.AddGrowthBoost(Player, Seconds, Multiplier)
	local Duration = tonumber(Seconds) or 0
	local Rate = tonumber(Multiplier) or 1
	if Duration <= 0 or Rate <= 1 then
		return false
	end

	local Boosts = GetBoosts(Player)
	if not Boosts then
		return false
	end

	local Now = os.time()

	-- An already-running window at the same rate is EXTENDED rather than a second one appended, so
	-- two overlapping windows can never both credit the same seconds.
	--
	-- SET, not added to. PowerService extends its own ExpiresAt BEFORE calling here, so Seconds is the
	-- new TOTAL remaining, not the amount being added. Adding it to a window that still had that
	-- remainder on it counted the overlap twice - a second can used with 20s left ran for 70s, not 50.
	for _, Window in ipairs(Boosts) do
		if type(Window) == "table"
			and (tonumber(Window.Multiplier) or 1) == Rate
			and (tonumber(Window.EndsAt) or 0) > Now
		then
			Window.EndsAt = Now + Duration
			PruneBoosts(GetState(Player), Boosts)
			PushState(Player)
			return true
		end
	end

	table.insert(Boosts, {
		StartedAt = Now,
		EndsAt = Now + Duration,
		Multiplier = Rate,
	})

	PruneBoosts(GetState(Player), Boosts)
	-- Pushed immediately: the client recomputes progress every frame from what it was last sent, so
	-- without this the crops would not visibly speed up until the next plant or harvest.
	PushState(Player)
	return true
end

-- The player's growth-boost windows, plus the permanent Crop Growth Speed upgrade.
--
-- The upgrade is expressed as a window that STARTED AT THE DAWN OF TIME and never ends, so it flows
-- through exactly the same arithmetic the Watering Can does rather than needing a second path.
--
-- A window rather than a plain multiplier for a reason: multiplying total elapsed time would
-- retroactively speed up growth that already happened, so a crop could jump most of the way to ripe
-- the instant the upgrade was bought. The overlap maths credits only the stretch it actually covers.
-- Super Seeds' tuning while equipped, else nil. Lazy for the same load-order reason as the upgrades.
local function GetSuperSeeds(Player)
	local Ok, Effect = pcall(function()
		local Module = game:GetService("ServerScriptService").Server.GAME.Shop:FindFirstChild("EnchantmentService")
		return Module and require(Module).GetEffect(Player, "SuperSeeds")
	end)
	return Ok and Effect or nil
end

local function GetBoostsFor(Player)
	local Stored = GetBoosts(Player)
	local Upgrades = GetUpgradesService()
	local Multiplier = Upgrades and tonumber(Upgrades.GetValue(Player, "CropGrowthSpeed")) or 1

	-- SUPER SEEDS (enchantment, v3.9.224). Its own permanent window, so it ADDS to the upgrade and any
	-- fertiliser window rather than replacing them - GetGrownSeconds sums every window's bonus.
	local Seeds = GetSuperSeeds(Player)
	local SeedsBonus = Seeds and (tonumber(Seeds.GrowthBonus) or 0) or 0

	if (not Multiplier or Multiplier <= 1) and SeedsBonus <= 0 then
		return Stored
	end

	-- Copied rather than appended to the saved list: these entries are derived and must never be
	-- written back to the profile.
	local Combined = {}
	if type(Stored) == "table" then
		for Index, Window in ipairs(Stored) do
			Combined[Index] = Window
		end
	end

	if Multiplier and Multiplier > 1 then
		table.insert(Combined, {
			StartedAt = 0,
			EndsAt = math.huge,
			Multiplier = Multiplier,
		})
	end

	if SeedsBonus > 0 then
		table.insert(Combined, {
			StartedAt = 0,
			EndsAt = math.huge,
			Multiplier = 1 + SeedsBonus,
		})
	end

	return Combined
end

function GardenService.GetSlots(Player)
	local State = GetState(Player)
	if not State then
		return {}
	end

	local Boosts = GetBoostsFor(Player)
	local Now = os.time()
	local Slots = {}
	for Index = 1, CropConfig.SlotCount do
		Slots[Index] = DescribeSlot(State, Index, Now, Boosts)
	end

	-- A PURE array. Nothing else may be hung off this table - see PushState.
	return Slots
end

-- The boost windows, sent alongside the slots so the client can compute the same progress the server
-- does. Public because PushState needs it and it is the client's only source for them.
--
-- Includes the derived upgrade window, or the client would compute unboosted progress and disagree
-- with the server's own harvest check.
function GardenService.GetGrowthBoosts(Player)
	return GetBoostsFor(Player) or {}
end

-- SeedFromStock is for the Fairy Hut, which already took the seed into its own stock when it was
-- deposited. Charging the inventory again here would bill the player twice for one seed.
--
-- Passed as a flag rather than given its own function, so every other check - bad slot, unknown crop,
-- slot in use - stays in exactly one place.
function GardenService.Plant(Player, Index, CropName, SeedFromStock)
	local State = GetState(Player)
	if not State then
		return false, "No data"
	end

	Index = math.floor(tonumber(Index) or 0)
	if Index < 1 or Index > CropConfig.SlotCount then
		return false, "Bad slot"
	end

	local Crop = CropConfig.Crops[CropName]
	if not Crop then
		return false, "Unknown crop"
	end

	-- Occupied slots are refused rather than overwritten: planting over a nearly-grown crop would
	-- destroy it silently, and the player would have no idea why it vanished.
	local Existing = State[tostring(Index)]
	if type(Existing) == "table" and Existing.Crop then
		return false, "Slot in use"
	end

	-- The seed is checked and taken through the inventory service, so a client claiming to own one
	-- proves nothing.
	-- Spent through the inventory service, so a client claiming to own a seed proves nothing - and
	-- the same path that handles every other spend handles this one.
	if not SeedFromStock and not InventoryService.SpendItem(Player, Crop.SeedItem, 1, { Source = "Garden" }) then
		return false, "No seeds"
	end

	State[tostring(Index)] = {
		Crop = CropName,
		PlantedAt = os.time(),
	}

	return true
end

function GardenService.Harvest(Player, Index)
	local State = GetState(Player)
	if not State then
		return false, "No data"
	end

	Index = math.floor(tonumber(Index) or 0)
	local Slot = State[tostring(Index)]
	if type(Slot) ~= "table" or not Slot.Crop then
		return false, "Nothing planted"
	end

	local Crop = CropConfig.Crops[Slot.Crop]
	if not Crop then
		State[tostring(Index)] = nil
		return false, "Unknown crop"
	end

	-- Readiness is recomputed here rather than trusted from the client, which is the whole point of
	-- keeping the timestamp authoritative. Boosts are included, or a crop the player can SEE is ready
	-- would be refused at the moment they picked it.
	local Progress = CropConfig.GetProgress(Slot.PlantedAt, Crop.GrowSeconds, os.time(), GetBoostsFor(Player))
	if Progress < 1 then
		return false, "Not ready"
	end

	local Amount = math.max(1, math.floor(tonumber(Crop.HarvestAmount) or 1))

	-- YIELD BOOSTS. Read at the instant the crop is picked, which is the only moment yield means
	-- anything - unlike growth speed, which has to be credited over the stretch it covered
	-- (AddGrowthBoost above).
	--
	-- This is the ONLY place a crop's amount is decided, so it is the only place a yield boost has to
	-- be applied. Node, worker and fishing yields are deliberately untouched: this boosts the GARDEN.
	--
	-- NOTHING SETS CropYieldMultiplier YET, so this currently multiplies by 1 every time. It is left
	-- in as the seam the planned HONEY POTION plugs into: that potion needs a GameInventoryConfig
	-- Effects entry and a Use block on its item, and this line is what makes it actually pay out.
	-- Delete it if that potion is ever abandoned rather than leaving it to rot.
	--
	-- Floored, then clamped to at least the base amount. A multiplier below 1 has no business
	-- existing, but if one ever appears in an effect it must not be able to make a harvest pay LESS
	-- than picking the crop unboosted would have.
	local YieldMultiplier = TimedEffectService.GetMultiplier(Player, "CropYieldMultiplier")
	Amount = math.max(Amount, math.floor(Amount * (tonumber(YieldMultiplier) or 1)))

	-- SUPER SEEDS: a chance to double the harvest, on top of any yield potion.
	local Seeds = GetSuperSeeds(Player)
	local DoubleChance = Seeds and (tonumber(Seeds.DoubleChance) or 0) or 0
	if DoubleChance > 0 and math.random() < DoubleChance then
		Amount *= 2
	end

	InventoryService.GrantItem(Player, Crop.HarvestItem, Amount, { Source = "Garden" })

	-- Counted per CROP harvested, not per item: pulling one plant that yields three strawberries is
	-- one harvest, which is what the achievement's name promises.
	Achievements.Advance(Player, "CropsHarvested", 1)

	if Crop.ReturnsSeed then
		InventoryService.GrantItem(Player, Crop.SeedItem, 1, { Source = "Garden" })
	end

	-- Cleared AFTER the grant, so a failure part-way cannot lose the crop and the reward both.
	State[tostring(Index)] = nil

	return true, Crop.HarvestItem, Amount
end


function GardenService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if CropConfig.Enabled == false then
		return
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Garden = Communication:WaitForChild("GAME"):WaitForChild("Garden")

	StateRemote = Garden:WaitForChild("GardenState")

	Garden:WaitForChild("Plant").OnServerInvoke = function(Player, Index, CropName)
		local Ok, Reason = GardenService.Plant(Player, Index, CropName)
		if Ok then
			PushState(Player)
		end
		return Ok, Reason
	end

	Garden:WaitForChild("Harvest").OnServerInvoke = function(Player, Index)
		local Ok, Item, Amount = GardenService.Harvest(Player, Index)
		if Ok then
			PushState(Player)
		end
		return Ok, Item, Amount
	end

	-- Pushed on join once the profile is loaded, so a returning player sees crops that grew while
	-- they were away rather than an empty garden until they plant something.
	local function Setup(Player)
		task.spawn(function()
			for _ = 1, 60 do
				if PlayerDataService.IsLoaded(Player) then
					PushState(Player)
					return
				end
				task.wait(0.5)
			end
		end)
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		Setup(Player)
	end
	Players.PlayerAdded:Connect(Setup)
end

return GardenService
