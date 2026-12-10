-- PowerService.luau
-- Timed powers won from lucky blocks. The server owns the timer and the felling.
--
-- API:
--   PowerService.Start()
--   PowerService.Grant(Player, PowerName)
--   PowerService.IsActive(Player, PowerName) -> boolean
--   PowerService.UnloadPlayer(Player)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local GameFolder = script:FindFirstAncestor("GAME")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local PowerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PowerConfig"))
local ResourceNodeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))
local ResourceNodeService = require(GameFolder:WaitForChild("Resources"):WaitForChild("ResourceNodeService"))
local GameStore = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))

local PowerService = {}

local IsStarted = false
local StateRemote = nil

-- Player -> { [PowerName] = { ExpiresAt, NextHit } }
local Active = {}

-- Player -> { [FamilyName] = { Banked = { [Tier] = Seconds }, ActiveTier, ActiveExpiresAt } }
--
-- Potions that do the same thing pool their time here instead of each holding a timer that fights the
-- others for a shared attribute. See PowerConfig.Families.
local Families = {}

local function TierOf(Entry)
	return math.max(1, math.floor(tonumber(Entry.FamilyTier) or 1))
end

function PowerService.IsActive(Player, PowerName)
	local Definition = PowerConfig.Powers[PowerName]

	-- A family power is "active" when ITS TIER is the one running. A banked tier is paid for and
	-- waiting, not in effect.
	if Definition and Definition.Family then
		local Pools = Families[Player]
		local State = Pools and Pools[Definition.Family]
		return State ~= nil
			and State.ActiveTier == TierOf(Definition)
			and os.clock() < State.ActiveExpiresAt
	end

	local ForPlayer = Active[Player]
	local Entry = ForPlayer and ForPlayer[PowerName]
	return Entry ~= nil and os.clock() < Entry.ExpiresAt
end

-- IconKey names the power whose artwork the cell should wear, which is not always the cell's key: a
-- family cell is keyed on the family and wears the tier that is actually running.
local function Push(Player, PowerName, Seconds, IconKey)
	if StateRemote then
		StateRemote:FireClient(Player, PowerName, Seconds, IconKey)
	end
end

-- Effects that live on the PLAYER rather than in the world.
--
-- Stamped as attributes so any system can read them without a cross-module require - the same
-- approach the tool levels use, and for the same reason: a pcall'd require that fails silently costs
-- hours to find.
-- UpgradesService, resolved LAZILY: it requires InventoryService, which reaches back across the GAME
-- folder, so a load-time require would risk a cycle.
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

-- Recomputes the player's walk speed from scratch.
--
-- EVERY speed change goes through here. UpgradesService owns the property and folds the permanent
-- upgrade, the temporary multiplier and the flat bonus into one number; anything writing the Humanoid
-- directly gets thrown away by the next recompute.
local function RefreshWalkSpeed(Player)
	local Upgrades = GetUpgradesService()
	if Upgrades then
		Upgrades.Apply(Player, "WalkSpeed")
	end
end

-- ---------------------------------------------------------------------------------------------
-- Effect families: potions that do the same thing POOL THEIR TIME
-- ---------------------------------------------------------------------------------------------
--
-- Every power used to write the shared attributes DIRECTLY, so the last one applied won outright and
-- teardown nil'd whatever the flags of the power that ended happened to name. Measured: a 60 second
-- Strength I cut a Strength III from +300s to +60s; a Resource I turned a Resource III's "+1 every
-- hit" back into "every other hit"; and when either 60 second potion expired it wiped the attributes
-- entirely, leaving the 300 second potions still "running" with HUD timers and no effect at all.
--
-- A family is a pool of banked seconds per TIER. The strongest tier holding time is the one running,
-- weaker tiers are FROZEN while it does and resume the moment it ends, and the same tier drunk twice
-- simply adds. Nothing is ever spent for nothing and nothing is ever watered down.

-- The power that DEFINES a tier's strength. The pool banks tier NUMBERS, so the effect flags have to
-- be read back off a real power entry; cached because it is a scan.
local TierPowerCache = {}

local function GetTierPower(FamilyName, Tier)
	local Key = FamilyName .. "/" .. tostring(Tier)
	local Cached = TierPowerCache[Key]
	if Cached ~= nil then
		if Cached == false then
			return nil
		end
		return Cached, PowerConfig.Powers[Cached]
	end

	for PowerName, Entry in pairs(PowerConfig.Powers) do
		if Entry.Family == FamilyName and TierOf(Entry) == Tier then
			TierPowerCache[Key] = PowerName
			return PowerName, Entry
		end
	end

	TierPowerCache[Key] = false
	return nil
end

-- The whole pool: what is running plus everything waiting behind it. This is what the HUD shows, and
-- it is CONTINUOUS across a handover - only the strength changes when a weaker tier takes over.
local function FamilyRemaining(State, Now)
	local Total = 0
	if State.ActiveTier then
		Total += math.max(0, State.ActiveExpiresAt - Now)
	end
	for _, Seconds in pairs(State.Banked) do
		Total += math.max(0, Seconds)
	end
	return Total
end

-- The strongest banked tier, removed from the bank so the caller can start it running.
local function TakeStrongestBanked(State)
	local Best, BestSeconds = nil, 0
	for Tier, Seconds in pairs(State.Banked) do
		if Seconds > 0 and (Best == nil or Tier > Best) then
			Best, BestSeconds = Tier, Seconds
		end
	end
	if Best then
		State.Banked[Best] = nil
	end
	return Best, BestSeconds
end

local function AddFamilyTime(Player, FamilyName, Tier, Duration, Now)
	Families[Player] = Families[Player] or {}
	local State = Families[Player][FamilyName]
	if not State then
		State = { Banked = {}, ActiveTier = nil, ActiveExpiresAt = 0 }
		Families[Player][FamilyName] = State
	end

	if State.ActiveTier == nil or Now >= State.ActiveExpiresAt then
		-- Nothing running. This tier starts, and collects anything already banked at its own tier.
		State.ActiveTier = Tier
		State.ActiveExpiresAt = Now + Duration + (State.Banked[Tier] or 0)
		State.Banked[Tier] = nil
	elseif Tier == State.ActiveTier then
		-- The same thing again: pure extension, which is what a second bottle of the same potion has
		-- always done.
		State.ActiveExpiresAt += Duration
	elseif Tier > State.ActiveTier then
		-- STRONGER. It interrupts, and the weaker one's remaining time is BANKED rather than lost -
		-- it picks up again the moment this runs out.
		State.Banked[State.ActiveTier] = (State.Banked[State.ActiveTier] or 0)
			+ math.max(0, State.ActiveExpiresAt - Now)
		State.ActiveTier = Tier
		State.ActiveExpiresAt = Now + Duration + (State.Banked[Tier] or 0)
		State.Banked[Tier] = nil
	else
		-- Weaker than what is running: banked, to run afterwards at its own strength.
		State.Banked[Tier] = (State.Banked[Tier] or 0) + Duration
	end
end

-- ---------------------------------------------------------------------------------------------
-- Shared player attributes
-- ---------------------------------------------------------------------------------------------

-- Player attributes REPLICATE to every client, so only ever write a change.
local function SetAttributeIfChanged(Player, Name, Value)
	if Player:GetAttribute(Name) == Value then
		return false
	end
	Player:SetAttribute(Name, Value)
	return true
end

-- EVERY shared attribute, recomputed from EVERYTHING running.
--
-- This is the fix for powers breaking one another. Setup and teardown used to key off the flags of one
-- power, so a power ending tore down attributes another was still using - and five separate powers
-- grant one-hit chop, three grant the resource boost. Nothing writes these attributes any more except
-- this function, and it always writes the state of the whole player.
--
-- Called at CHANGE POINTS only - a grant, an expiry, a family handover, a teardown - never per frame.
-- Deadlines are absolute, and a pool's deadline is Now + Remaining, which is constant while it runs.
local function RefreshShared(Player)
	local Now = os.clock()
	local FrenzyUntil, BonusUntil = nil, nil
	local BonusAmount, BonusEvery = nil, nil
	local WorkerSpeed, Discount, WalkMultiplier, SpeedBonus = nil, nil, nil, nil
	local ProcessingSpeed = nil
	local EnchantPower = nil
	local FishingLuck = nil
	local PetPerk = nil

	local function Fold(Entry, Until)
		if Entry.OneHitChop then
			FrenzyUntil = math.max(FrenzyUntil or 0, Until)
		end
		if Entry.BonusResource then
			BonusUntil = math.max(BonusUntil or 0, Until)
			BonusAmount = math.max(BonusAmount or 0, tonumber(Entry.BonusResource) or 0)
			-- LOWEST Every wins, because every hit beats every other hit.
			local Every = math.max(1, math.floor(tonumber(Entry.BonusResourceEvery) or 1))
			BonusEvery = BonusEvery and math.min(BonusEvery, Every) or Every
		end
		if Entry.WorkerSpeedMultiplier then
			WorkerSpeed = math.max(WorkerSpeed or 0, tonumber(Entry.WorkerSpeedMultiplier) or 1)
		end
		if Entry.ProcessingSpeedMultiplier then
			ProcessingSpeed = math.max(ProcessingSpeed or 0, tonumber(Entry.ProcessingSpeedMultiplier) or 1)
		end
		if Entry.EnchantPowerMultiplier then
			EnchantPower = math.max(EnchantPower or 0, tonumber(Entry.EnchantPowerMultiplier) or 1)
		end
		if Entry.PetPerkMultiplier then
			PetPerk = math.max(PetPerk or 0, tonumber(Entry.PetPerkMultiplier) or 1)
		end
		if Entry.FishingLuckMultiplier then
			FishingLuck = math.max(FishingLuck or 0, tonumber(Entry.FishingLuckMultiplier) or 1)
		end
		if Entry.MerchantDiscount then
			Discount = math.max(Discount or 0, tonumber(Entry.MerchantDiscount) or 0)
		end
		if Entry.PlayerWalkSpeedMultiplier then
			WalkMultiplier = math.max(WalkMultiplier or 0, tonumber(Entry.PlayerWalkSpeedMultiplier) or 1)
		end
		if Entry.WalkSpeedBonus then
			SpeedBonus = math.max(SpeedBonus or 0, tonumber(Entry.WalkSpeedBonus) or 0)
		end
	end

	for PowerName, State in pairs(Active[Player] or {}) do
		local Entry = PowerConfig.Powers[PowerName]
		if Entry and State.ExpiresAt > Now then
			Fold(Entry, State.ExpiresAt)
		end
	end

	for FamilyName, State in pairs(Families[Player] or {}) do
		local Remaining = FamilyRemaining(State, Now)
		if State.ActiveTier and Remaining > 0 then
			local _, Entry = GetTierPower(FamilyName, State.ActiveTier)
			if Entry then
				-- THE WHOLE POOL as the window, the ACTIVE TIER as the strength.
				Fold(Entry, Now + Remaining)
			end
		end
	end

	SetAttributeIfChanged(Player, "FrenzyUntil", FrenzyUntil)
	SetAttributeIfChanged(Player, "BonusResourceUntil", BonusUntil)
	SetAttributeIfChanged(Player, "BonusResourceAmount", BonusAmount)
	SetAttributeIfChanged(Player, "BonusResourceEvery", BonusEvery)
	if BonusUntil == nil then
		-- The every-other-hit counter belongs to the boost, so it leaves with the last of them.
		SetAttributeIfChanged(Player, "BonusResourceCount", nil)
	end
	SetAttributeIfChanged(Player, "WorkerSpeedMultiplier", WorkerSpeed)
	-- Read by ProcessingService when it works out how long the next item takes. An attribute rather
	-- than a call, exactly like WorkerSpeedMultiplier, so a processor that is mid-item picks the change
	-- up on its next tick without anything having to notify it.
	SetAttributeIfChanged(Player, "ProcessingSpeedMultiplier", ProcessingSpeed)
	SetAttributeIfChanged(Player, "MerchantDiscount", Discount)
	-- Read by FishingService on every cast (the Fish Finder). Strongest running one wins.
	SetAttributeIfChanged(Player, "FishingLuckMultiplier", FishingLuck)
	-- PET BOOST (Autumn Heights Seed, v3.9.567). Read by EggConfig.GetPerkBonus on server and client; a player
	-- attribute, so it replicates and the shop's drawn discount matches what the server charges.
	SetAttributeIfChanged(Player, "PetPerkMultiplier", PetPerk)

	-- ENCHANTMENT BOOST (Mega Mushroom Seed). EnchantmentService.GetEffect reads it live for every
	-- chance-based effect; the one effect cached elsewhere - Speedy Boots' walk speed - is re-applied
	-- when it changes.
	if SetAttributeIfChanged(Player, "EnchantPowerMultiplier", EnchantPower) then
		pcall(function()
			local Module = game:GetService("ServerScriptService").Server.GAME.Shop:FindFirstChild("EnchantmentService")
			if Module then
				require(Module).RefreshSideEffects(Player)
			end
		end)
	end

	-- SPEED IS NEVER WRITTEN ONTO THE HUMANOID HERE. The permanent Walk Speed upgrade owns that
	-- property; these two attributes are inputs UpgradesService folds into the number it computes, so
	-- a power ending cannot wipe the upgrade and buying a level mid-power cannot cancel the power.
	local SpeedChanged = SetAttributeIfChanged(Player, "WalkSpeedMultiplier", WalkMultiplier)
	if SetAttributeIfChanged(Player, "PowerSpeedBonus", SpeedBonus) then
		SpeedChanged = true
	end
	if SpeedChanged then
		RefreshWalkSpeed(Player)
	end
end

-- One HUD cell per family, carrying the whole pool and wearing the running tier's artwork.
local function PushFamily(Player, FamilyName)
	local Pools = Families[Player]
	local State = Pools and Pools[FamilyName]
	if not State then
		Push(Player, FamilyName, 0)
		return
	end

	local Now = os.clock()
	local IconKey = State.ActiveTier and GetTierPower(FamilyName, State.ActiveTier) or nil
	Push(Player, FamilyName, FamilyRemaining(State, Now), IconKey)
end

-- The garden window is handed over at GRANT TIME and only then.
--
-- Crop growth is wall-clock and runs while the player is offline, so GardenService records its own
-- window on the profile rather than asking this module whether a power is up - this module's timers
-- are session state and die on rejoin. That makes it a ONE-SHOT: it must not be re-applied by the
-- attribute refresh, or every recompute would hand the garden another window it never earned.
local function ApplyGardenWindow(Player, PowerName, Entry, Seconds)
	if not Entry.GardenGrowthMultiplier or Seconds <= 0 then
		return
	end

	local GameFolder = script:FindFirstAncestor("GAME")
	local Garden = GameFolder and GameFolder:FindFirstChild("Garden")
	local Module = Garden and Garden:FindFirstChild("GardenService")
	if not Module then
		return
	end

	local Ok, GardenService = pcall(require, Module)
	if Ok and type(GardenService) == "table" and GardenService.AddGrowthBoost then
		-- WARNS on a false return rather than ignoring it. The item is already spent and the HUD timer
		-- is already running by this point, so a silent failure looks exactly like the boost working
		-- while doing nothing at all.
		if not GardenService.AddGrowthBoost(Player, Seconds, Entry.GardenGrowthMultiplier) then
			warn(string.format("PowerService: %s growth boost was refused for %s", PowerName, Player.Name))
		end
	else
		warn("PowerService: GardenService.AddGrowthBoost unavailable, growth boost not applied")
	end
end

-- Drops everything a player has running.
--
-- FOR /reset-data, which wipes the profile and rebuilds the island. A power is pure SESSION state - a
-- timer in this module plus a couple of attributes, with nothing written down - so the wipe walks
-- straight past it and a freshly reset player kept one-hit chopping their brand new island on the old
-- Frenzy, with the aura still on and the HUD still counting.
--
-- Same trap ResetDataService documents for the processors: wiping the SAVE does not stop anything
-- already RUNNING. Anything holding per-player runtime needs an explicit teardown.
-- SAVED AND RESTORED ACROSS SESSIONS.
--
-- Everything above runs on os.clock(), which is SERVER UPTIME - meaningless the moment the player is
-- on a different server, and reset to near zero on a fresh one. So the save converts to os.time(),
-- the wall clock, and the load converts back.
--
-- THE COUNTDOWN KEEPS RUNNING WHILE THEY ARE AWAY, which is the whole point: a five minute potion
-- drunk and then abandoned for half an hour is gone, not paused. Storing an absolute wall-clock
-- EXPIRY rather than a remaining duration is what makes that automatic - the time passes whether or
-- not anybody is watching.
local StoreKey = "ActiveBoosts"

local function SaveBoosts(Player)
	local Now = os.clock()
	local Wall = os.time()

	local Data = { Powers = {}, Families = {} }

	for PowerName, State in pairs(Active[Player] or {}) do
		local Remaining = (State.ExpiresAt or 0) - Now
		if Remaining > 0 then
			-- Rounded up, so a fraction of a second is never lost to the trip.
			Data.Powers[PowerName] = Wall + math.ceil(Remaining)
		end
	end

	for FamilyName, State in pairs(Families[Player] or {}) do
		local Remaining = (State.ActiveExpiresAt or 0) - Now
		local Entry = { Banked = {} }

		if State.ActiveTier and Remaining > 0 then
			Entry.ActiveTier = State.ActiveTier
			Entry.ActiveExpiresAt = Wall + math.ceil(Remaining)
		end

		-- Banked time is a DURATION, not an expiry: it is not running, so it does not burn down while
		-- they are away. A weaker potion interrupted by a stronger one should still be waiting on
		-- return, with the same seconds on it.
		for Tier, Seconds in pairs(State.Banked or {}) do
			if Seconds > 0 then
				-- Keys are stringified by the datastore, so they are written as strings to keep the shape
				-- identical before and after a save.
				Entry.Banked[tostring(Tier)] = Seconds
			end
		end

		if Entry.ActiveTier or next(Entry.Banked) then
			Data.Families[FamilyName] = Entry
		end
	end

	pcall(function()
		GameStore.Set(Player, StoreKey, Data)
	end)
end

local function LoadBoosts(Player)
	local Ok, Data = pcall(function()
		return GameStore.Get(Player, StoreKey, 30)
	end)

	if not Ok or type(Data) ~= "table" then
		return
	end

	local Now = os.clock()
	local Wall = os.time()

	for PowerName, ExpiresAtWall in pairs(Data.Powers or {}) do
		local Remaining = (tonumber(ExpiresAtWall) or 0) - Wall
		-- Anything that ran out while they were away simply does not come back.
		if Remaining > 0 and PowerConfig.Powers[PowerName] then
			Active[Player] = Active[Player] or {}
			Active[Player][PowerName] = { ExpiresAt = Now + Remaining, NextHit = 0 }
			Push(Player, PowerName, Remaining)
		end
	end

	for FamilyName, Entry in pairs(Data.Families or {}) do
		if type(Entry) == "table" then
			local State = { Banked = {}, ActiveTier = nil, ActiveExpiresAt = 0 }

			local Remaining = (tonumber(Entry.ActiveExpiresAt) or 0) - Wall
			if Entry.ActiveTier and Remaining > 0 then
				State.ActiveTier = Entry.ActiveTier
				State.ActiveExpiresAt = Now + Remaining
			end

			for Tier, Seconds in pairs(Entry.Banked or {}) do
				local N = tonumber(Tier)
				if N and (tonumber(Seconds) or 0) > 0 then
					State.Banked[N] = Seconds
				end
			end

			-- A pool whose active tier expired but which still has banked time starts the banked one,
			-- rather than being dropped: that time was earned and never ran.
			if State.ActiveTier == nil and next(State.Banked) then
				local BestTier, BestSeconds = nil, 0
				for Tier, Seconds in pairs(State.Banked) do
					if Tier > (BestTier or 0) then
						BestTier, BestSeconds = Tier, Seconds
					end
				end
				if BestTier then
					State.ActiveTier = BestTier
					State.ActiveExpiresAt = Now + BestSeconds
					State.Banked[BestTier] = nil
				end
			end

			if State.ActiveTier or next(State.Banked) then
				Families[Player] = Families[Player] or {}
				Families[Player][FamilyName] = State
				PushFamily(Player, FamilyName)
			end
		end
	end

	RefreshShared(Player)
end

-- Restores whatever was still running when they left.
--
-- Called from the bootstrap's player-added path rather than connected here, so it runs in a known
-- order relative to the profile load - GameStore.Get would otherwise race it.
function PowerService.LoadPlayer(Player)
	LoadBoosts(Player)
end

function PowerService.UnloadPlayer(Player)
	-- SAVED FIRST, while the tables are still populated. Everything below clears them.
	SaveBoosts(Player)

	local Powers = Active[Player]
	local Pools = Families[Player]
	Active[Player] = nil
	Families[Player] = nil

	if not Powers and not Pools then
		return
	end

	-- Zero seconds, which is the same message a natural expiry sends: the client tears down its own
	-- timer entry, blades and worn VFX off this alone. Skipping it leaves the aura riding the new
	-- character with a countdown that never ends.
	for PowerName in pairs(Powers or {}) do
		Push(Player, PowerName, 0)
	end
	for FamilyName in pairs(Pools or {}) do
		Push(Player, FamilyName, 0)
	end

	-- Nothing is running now, so this clears every shared attribute in one pass.
	RefreshShared(Player)
end

function PowerService.Grant(Player, PowerName)
	local Entry = PowerConfig.Powers[PowerName]
	if not Entry then
		return false
	end

	local Now = os.clock()
	local Duration = tonumber(Entry.DurationSeconds) or 30

	-- ALCHEMIST (enchantment, v3.9.224): potions last longer. Only potions - asked of PotionDrinkConfig,
	-- the game's one answer to "is this a potion" - so blades, quakes and Frenzy are untouched.
	pcall(function()
		local PotionDrinkConfig = require(game:GetService("ReplicatedStorage").Shared.CONFIG.Content.PotionDrinkConfig)
		if PotionDrinkConfig.IsPotion(PowerName) then
			local Module = game:GetService("ServerScriptService").Server.GAME.Shop:FindFirstChild("EnchantmentService")
			local Effect = Module and require(Module).GetEffect(Player, "Alchemist")
			if Effect then
				Duration *= math.max(1, tonumber(Effect.PotionDurationMultiplier) or 1)
			end
		end
	end)

	-- Handed over before anything else and only here, because it is a one-shot window on the profile
	-- rather than a modifier read live. See ApplyGardenWindow.
	ApplyGardenWindow(Player, PowerName, Entry, Duration)

	-- A POTION IN A FAMILY GOES INTO THE POOL, not into Active.
	--
	-- It has no timer of its own to hold: the family owns the time, decides which tier is running, and
	-- shows one HUD cell for the lot. Powers outside a family - the blades, the quake, Frenzy, the boss
	-- seed - are unchanged and keep their own entry, because each carries visuals and behaviour with
	-- its own lifetime.
	if Entry.Family then
		AddFamilyTime(Player, Entry.Family, TierOf(Entry), Duration, Now)
		RefreshShared(Player)
		PushFamily(Player, Entry.Family)
		return true
	end

	Active[Player] = Active[Player] or {}
	local Existing = Active[Player][PowerName]

	-- Winning the same power again EXTENDS it rather than restarting, so a second block mid-run is
	-- never worth less than the first.
	local Base = (Existing and Existing.ExpiresAt > Now) and Existing.ExpiresAt or Now
	Active[Player][PowerName] = {
		ExpiresAt = Base + Duration,
		NextHit = 0,
	}

	RefreshShared(Player)

	Push(Player, PowerName, Active[Player][PowerName].ExpiresAt - Now)
	return true
end

-- The spawn service, resolved lazily so Powers does not depend on ItemSpawns loading first.
-- WARNS on failure rather than silently doing nothing - a quiet fallback here would look like the
-- blades simply not hitting bombs.
local ItemSpawnModule = nil
local function GetItemSpawnService()
	if ItemSpawnModule then
		return ItemSpawnModule
	end

	local Ok, Module = pcall(function()
		return require(GameFolder:WaitForChild("ItemSpawns"):WaitForChild("ItemSpawnService"))
	end)

	if Ok and type(Module) == "table" then
		ItemSpawnModule = Module
	else
		warn("PowerService: ItemSpawnService could not be resolved, so blades cannot detonate bombs")
	end

	return ItemSpawnModule
end

-- Fells nodes around a player while Sawblades is up.
--
-- Chops through ResourceNodeService.ChopNode rather than felling directly, so the blades obey every
-- rule a normal swing does - tool tier gates included. A level 1 axe cannot clear bamboo just because
-- the player is holding a power.
-- Fells everything within reach of a player while a ground power is up.
--
-- Shared by Sawblades and Earthquake: both are "clear what is around me on a timer", and the only
-- differences are reach, rate and whether bombs go off. Keeping one implementation means a fix to the
-- chop path applies to both.
local function RunAreaClear(Player, Entry, State, Now, DetonateBombs)
	if Now < State.NextHit then
		return
	end
	State.NextHit = Now + (tonumber(Entry.HitIntervalSeconds) or 0.35)

	local Character = Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local Reach = tonumber(Entry.ReachStuds) or 6
	local Plot = Root.Position

	-- Walks the player's own plot rather than every node in the world, which would scale badly with
	-- players.
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Owned = Plots and Plots:FindFirstChild(Player.Name)
	local LandFolder = Owned and Owned:FindFirstChild("Land")
	if not LandFolder then
		return
	end

	-- Bombs the blades sweep past go off. Routed through the spawn service rather than felling
	-- here, so a blade-triggered blast behaves exactly like one the player walked into - same radius,
	-- same material multiplier, same cleanup.
	local Spawns = GetItemSpawnService()
	if Spawns and DetonateBombs then
		pcall(Spawns.DetonateNear, Player, Root.Position, Reach)

		-- Blades also chip away at lucky blocks. HitNear applies a HIT rather than opening it, so a
		-- block still takes its rolled number of strikes - the blades are just another way to land
		-- them, and the reward is rolled the same way whoever broke it.
		pcall(Spawns.HitNear, Player, Root.Position, Reach)
	end

	-- A single-target power chops ONE node. Blades and quakes physically sweep an area, so they
	-- clear everything in reach; a rocket hits one tree, and felling fifty studs off one impact made
	-- the visual a lie.
	local Single = Entry.SingleTarget == true
	local Candidates = {}

	for _, Descendant in ipairs(LandFolder:GetDescendants()) do
		if Descendant:IsA("Model") then
			local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Descendant)
			if NodeName and ResourceNodeUtils.IsInteractive(NodeName)
				and ResourceNodeUtils.IsLiveNodeInstance(Descendant) then
				local Ok, Position = pcall(function()
					return Descendant:GetPivot().Position
				end)

				if Ok then
					local Flat = Vector3.new(Position.X - Plot.X, 0, Position.Z - Plot.Z)
					if Flat.Magnitude <= Reach then
						Candidates[#Candidates + 1] = { Node = Descendant, Position = Position }
					end
				end
			end
		end
	end

	-- The node's OWN position is passed as the origin, not the player's.
	--
	-- ResolveChop runs its own distance check from whatever is given to the node, capped at that
	-- node's chop range - about 13 studs for wood. These powers reach much further, so passing the
	-- player's position had everything beyond 13 studs silently refused.
	local function Chop(Target)
		for _ = 1, math.max(1, math.floor(tonumber(Entry.HitsPerTick) or 1)) do
			pcall(ResourceNodeService.ChopNode, Player, Target.Node, Target.Position, {
				Source = "Power",
				-- Bypasses the per-player swing debounce, which exists to rate limit a HAND swing.
				-- The power's own interval is the limiter here.
				DebounceKey = "Power",
			})
		end
	end

	if Single then
		-- Nothing here. A single-target power fells through OnHitNode when its projectile lands, so
		-- the tree that falls is the one the player watched get hit. Felling on a timer as well would
		-- double the damage and drop trees nothing touched.
		return
	else
		for _, Target in ipairs(Candidates) do
			Chop(Target)
		end
	end
end

-- Chops the node a rocket actually landed on.
--
-- Single-target powers used to fell a node the SERVER picked at random while the client flew at a
-- different one, so a rocket visibly hit one tree and another fell across the plot. The client now
-- reports what it hit and this validates it - ownership, an active power, and range - rather than
-- trusting it.
local function OnHitNode(Player, Node, PowerName)
	if typeof(Node) ~= "Instance" or type(PowerName) ~= "string" then
		return
	end

	local Entry = PowerConfig.Powers[PowerName]
	if not Entry or Entry.SingleTarget ~= true then
		return
	end

	if not PowerService.IsActive(Player, PowerName) then
		return
	end

	local Character = Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root or not Node:IsDescendantOf(workspace) then
		return
	end

	-- Rate limited per player, so a client cannot report a hit every frame.
	local State = Active[Player] and Active[Player][PowerName]
	if not State then
		return
	end

	local Now = os.clock()
	if Now - (State.LastReport or 0) < ((tonumber(Entry.HitIntervalSeconds) or 0.5) * 0.6) then
		return
	end
	State.LastReport = Now

	local Ok, Position = pcall(function()
		return Node:GetPivot().Position
	end)
	-- RANGE AT LAUNCH, NOT AT LANDING (v3.9.406). The rocket is in the air for FlightSeconds while the
	-- player keeps walking, so measuring from where they stand when it LANDS threw away hits on trees that
	-- were in range when it was fired. The slack covers a full flight at run speed; ownership is still
	-- enforced by ChopNode.
	local Slack = 6 + (tonumber(Entry.FlightSeconds) or 0.9) * 32
	if not Ok or (Position - Root.Position).Magnitude > (tonumber(Entry.ReachStuds) or 50) + Slack then
		return
	end

	-- FELLED BY THE HIT (v3.9.406) [Marc: "sometimes the fireworks shoot at trees but nothing happens"].
	-- One chop per rocket, on a RANDOM tree each time, spread a volley across the plot one state apiece -
	-- trees take several - so almost nothing fell before it regrew. With FellOnHit the rocket takes the
	-- tree straight to its last state through the same one-hit path Frenzy uses, paying every state it
	-- skips (ResourceNodeService rolls the material per state), so it pays what chopping it down would.
	local Fell = Entry.FellOnHit == true
	for _ = 1, Fell and 1 or math.max(1, math.floor(tonumber(Entry.HitsPerTick) or 1)) do
		pcall(ResourceNodeService.ChopNode, Player, Node, Position, {
			Source = "Power",
			DebounceKey = "Power",
			Fell = Fell,
		})
	end
end

function PowerService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	StateRemote = Communication:WaitForChild("GAME"):WaitForChild("Powers"):WaitForChild("PowerState")
	local HitNodeRemote = Communication:WaitForChild("GAME"):WaitForChild("Powers"):WaitForChild("PowerHitNode")
	HitNodeRemote.OnServerEvent:Connect(OnHitNode)

	Players.PlayerRemoving:Connect(function(Player)
		-- SAVED BEFORE CLEARING. This connection is the normal way a player leaves - UnloadPlayer is
		-- only reached by /reset-data - so without this the save would have run for a data wipe and
		-- never for an actual departure, which is the one case it exists for.
		SaveBoosts(Player)

		Active[Player] = nil
		Families[Player] = nil
	end)

	-- RESTORED ON JOIN. Spawned per player rather than awaited: GameStore.Get blocks until the
	-- profile has loaded, and nothing else about joining should queue behind a boost timer.
	Players.PlayerAdded:Connect(function(Player)
		task.spawn(LoadBoosts, Player)
	end)

	-- And anyone already here when this started - the Studio case, and whoever joins in the same
	-- instant the server boots.
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(LoadBoosts, Player)
	end

	RunService.Heartbeat:Connect(function()
		local Now = os.clock()

		-- FAMILY POOLS: hand over from a tier that has run out to the strongest one still banked.
		--
		-- The pool's total is continuous across this, so the HUD countdown does not jump - only the
		-- strength and the icon change. The push is what swaps the artwork to the tier now running.
		for Player, Pools in pairs(Families) do
			if not Player.Parent then
				Families[Player] = nil
			else
				for FamilyName, State in pairs(Pools) do
					if State.ActiveTier and Now >= State.ActiveExpiresAt then
						local NextTier, Seconds = TakeStrongestBanked(State)
						if NextTier then
							State.ActiveTier = NextTier
							State.ActiveExpiresAt = Now + Seconds
							RefreshShared(Player)
							PushFamily(Player, FamilyName)
						else
							Pools[FamilyName] = nil
							RefreshShared(Player)
							Push(Player, FamilyName, 0)
						end
					end
				end
			end
		end

		for Player, Powers in pairs(Active) do
			if not Player.Parent then
				Active[Player] = nil
			else
				for PowerName, State in pairs(Powers) do
					if Now >= State.ExpiresAt then
						Powers[PowerName] = nil
						-- Recomputed from what is LEFT, never torn down by flag. Five powers grant
						-- one-hit chop and three grant the resource boost; keying teardown off the
						-- ending power's own flags is what used to kill the others.
						RefreshShared(Player)
						Push(Player, PowerName, 0)
					elseif PowerName == "Sawblades" then
						-- Blades set off bombs they sweep past.
						RunAreaClear(Player, PowerConfig.Powers[PowerName], State, Now, true)
					elseif PowerName == "Rockets" then
						-- Rockets hit trees, not bombs: a rocket setting off a 30 stud blast every
						-- 0.18s would clear the island in one pickup.
						RunAreaClear(Player, PowerConfig.Powers[PowerName], State, Now, false)
					elseif PowerName == "Earthquake" then
						-- The quake does NOT set off bombs: it is already clearing a 20 stud radius, and
						-- chaining a 30 stud blast off it would clear most of a plot in one pickup.
						RunAreaClear(Player, PowerConfig.Powers[PowerName], State, Now, false)
					end
				end
			end
		end
	end)
end

return PowerService
