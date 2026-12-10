-- GameBootstrap (Server.GAME)
-- Server entrypoint for game-specific systems. Mirrors RivetBootstrap's model: each GAME
-- service is explicitly required and started here - no folder scanning. Add new GAME server
-- systems by requiring them below and calling .Start().

-- THE SERVER HALF OF PlayerSettings IS STARTED FROM HERE, AND THAT IS A WORKAROUND.
--
-- MasterConfig.Systems.PlayerSettings is only honoured on the CLIENT: GameplayBootstrap checks it
-- and requires the module, but RivetBootstrap - the server one - gates on PlayerData, Rolling,
-- Upgrades and Purchases and has no PlayerSettings branch at all. So with the flag on, the client
-- half loaded and the server half did not: the settings menu fired Communication.GAME.Settings.Update
-- into a remote nobody was listening on, every change was silently discarded, and GetSetting kept
-- answering from the unchanged profile. Measured in play on 2026-09-04, before this line existed.
--
-- Requiring it here installs the OnServerEvent handler, because the module does that at module scope.
--
-- THE REAL FIX IS ONE BRANCH IN RivetBootstrap.StartServerRuntime, next to the four already there.
-- That is a RIVET file, so it needs Marc's approval and has not been done. The flag is still read
-- here so it continues to mean something rather than being bypassed.
-- NOTHING STARTS IN THE SOFT-SHUTDOWN WAITING ROOM (v3.9.208). A reserved server with no owner is the
-- temporary server SoftShutdownManager parks players in for a few seconds during a restart - the same
-- test it and RivetBootstrap (1.13.44) use. Building islands and loading profiles there only to throw
-- them away five seconds later made every restart two full loads, and held each profile's session
-- lock for the real server to wait out.
if game.VIPServerId ~= "" and game.VIPServerOwnerId == 0 then
	return
end

local MasterConfig = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("MasterConfig"))

-- SHORTEN THE PROFILE HANDOFF ON A SERVER RESTART (v3.9.168). Config and the full reasoning are in
-- MasterConfig.ProfileTiming.
--
-- ProfileStore's defaults make a new server wait 5s and then 10s for a profile the OLD server has not
-- released yet - fifteen seconds of a player looking at a loading screen during every restart, which
-- is what Marc measured as about sixteen.
--
-- SetConstant IS A PUBLIC API ON THE LIBRARY, so this needs no RIVET edit. It is called FIRST, before
-- anything below can require the data layer and start loading profiles - a constant changed after a
-- load is in flight would not apply to it.
--
-- SESSION_STEAL IS LEFT ALONE at its 40s default. That is the real protection against a session that
-- is genuinely stuck; these two are only how often we ask.
do
	local Timing = MasterConfig.ProfileTiming
	if type(Timing) == "table" then
		local Ok, Err = pcall(function()
			local ProfileStore = require(script.Parent.Parent:WaitForChild("RIVET"):WaitForChild("Data")
				:WaitForChild("ProfileStore"))

			if tonumber(Timing.FirstLoadRepeat) then
				ProfileStore.SetConstant("FIRST_LOAD_REPEAT", tonumber(Timing.FirstLoadRepeat))
			end
			if tonumber(Timing.LoadRepeatPeriod) then
				ProfileStore.SetConstant("LOAD_REPEAT_PERIOD", tonumber(Timing.LoadRepeatPeriod))
			end
		end)

		if not Ok then
			-- Worth a warn rather than silence: failing here means restarts quietly stay slow, and the
			-- symptom (a long loading screen after a publish) points nowhere near this line.
			warn("[GameBootstrap] could not set ProfileStore load timing: " .. tostring(Err))
		end
	end
end

if MasterConfig.Systems.PlayerSettings == true then
	local PlayerSettings = require(game:GetService("ReplicatedStorage").Shared:WaitForChild("RIVET"):WaitForChild("Player"):WaitForChild("PlayerSettings"))

	-- POTATO MODE'S VALIDATOR IS REGISTERED FROM HERE RATHER THAN WRITTEN INTO RIVET.
	--
	-- PlayerSettings.ValidSettings is the whitelist that decides which setting names the client is
	-- allowed to store at all - a name with no entry is dropped without reply. The setting is this
	-- game's, so its validator is this game's too.
	--
	-- THE MODULE'S OWN HEADER ASKS FOR THIS. It calls the list "a KNOWN WART - this list is
	-- GAME-SPECIFIC but lives in RIVET", and names the fix: let the game supply its own entries. That
	-- is what this is, done in the GAME layer for one setting instead of as a framework change.
	--
	-- IT IS SAFE TO ADD LATE. The OnServerEvent handler indexes ValidSettings at FIRE time, not at
	-- require time, and PlayerSettings.ValidSettings is the very same table the handler closes over -
	-- so a key added here is live. This runs at server boot, long before a client can send anything.
	local DetailCullConfig = require(game:GetService("ReplicatedStorage").Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DetailCullConfig"))
	local PotatoSettingName = (DetailCullConfig.Potato and DetailCullConfig.Potato.SettingName) or "PotatoMode"

	PlayerSettings.ValidSettings[PotatoSettingName] = function(Input)
		return Input and true or false
	end

	-- v3.9.258: the once-ever marker for auto lite mode (DetailCullConfig.AutoLite). Boolean only,
	-- and it switches nothing by itself - the worst a client can do is opt itself out of the auto check.
	local AutoFlagName = (DetailCullConfig.AutoLite and DetailCullConfig.AutoLite.FlagSettingName) or "PotatoAuto"
	PlayerSettings.ValidSettings[AutoFlagName] = function(Input)
		return Input and true or false
	end
end

local InventoryFolder = script.Parent:WaitForChild("Inventory")
local TimedEffectService = require(InventoryFolder:WaitForChild("TimedEffectService"))
local InventoryService = require(InventoryFolder:WaitForChild("InventoryService"))
local ProducerService = require(InventoryFolder:WaitForChild("ProducerService"))
local PlotService = require(script.Parent:WaitForChild("World"):WaitForChild("PlotService"))
local IslandPermissionService = require(script.Parent:WaitForChild("World"):WaitForChild("IslandPermissionService"))
local FriendshipService = require(script.Parent:WaitForChild("World"):WaitForChild("FriendshipService"))
local FriendBoostService = require(script.Parent:WaitForChild("World"):WaitForChild("FriendBoostService"))
local LighthouseService = require(script.Parent:WaitForChild("World"):WaitForChild("LighthouseService"))
local MegaTreeService = require(script.Parent:WaitForChild("World"):WaitForChild("MegaTreeService"))
local MagicEventService = require(script.Parent:WaitForChild("World"):WaitForChild("MagicEventService"))
local MeteorEventService = require(script.Parent:WaitForChild("World"):WaitForChild("MeteorEventService"))
local RainbowNodeService = require(script.Parent:WaitForChild("Resources"):WaitForChild("RainbowNodeService"))
local ResourceNodeService = require(script.Parent:WaitForChild("Resources"):WaitForChild("ResourceNodeService"))
local ProcessingService = require(script.Parent:WaitForChild("Processing"):WaitForChild("ProcessingService"))
local OfflineEarningsService = require(script.Parent:WaitForChild("Progression"):WaitForChild("OfflineEarningsService"))
local GroupRewardService = require(script.Parent:WaitForChild("Progression"):WaitForChild("GroupRewardService"))
local FollowRewardService = require(script.Parent:WaitForChild("Progression"):WaitForChild("FollowRewardService"))
local ToolUpgradeService = require(script.Parent:WaitForChild("Tools"):WaitForChild("ToolUpgradeService"))
local MerchantService = require(script.Parent:WaitForChild("Merchant"):WaitForChild("MerchantService"))
local ItemSpawnService = require(script.Parent:WaitForChild("ItemSpawns"):WaitForChild("ItemSpawnService"))
local PowerService = require(script.Parent:WaitForChild("Powers"):WaitForChild("PowerService"))
local WorkerService = require(script.Parent:WaitForChild("Workers"):WaitForChild("WorkerService"))
local GoldFarmerService = require(script.Parent:WaitForChild("Workers"):WaitForChild("GoldFarmerService"))
local GardenService = require(script.Parent:WaitForChild("Garden"):WaitForChild("GardenService"))
local BeeHiveService = require(script.Parent:WaitForChild("World"):WaitForChild("BeeHiveService"))
local KitchenService = require(script.Parent:WaitForChild("Kitchen"):WaitForChild("KitchenService"))
local PlaceableService = require(script.Parent:WaitForChild("Placeables"):WaitForChild("PlaceableService"))
local DecorationService = require(script.Parent:WaitForChild("World"):WaitForChild("DecorationService"))
local ResetDataService = require(script.Parent:WaitForChild("Debug"):WaitForChild("ResetDataService"))
local SpawnPowerupsService = require(script.Parent:WaitForChild("Debug"):WaitForChild("SpawnPowerupsService"))
local GiveItemService = require(script.Parent:WaitForChild("Debug"):WaitForChild("GiveItemService"))
local GiveEnchantsService = require(script.Parent:WaitForChild("Debug"):WaitForChild("GiveEnchantsService"))
local GiftService = require(script.Parent:WaitForChild("Debug"):WaitForChild("GiftService"))
local ShowPathsService = require(script.Parent:WaitForChild("Debug"):WaitForChild("ShowPathsService"))
local DangerZoneDebugService = require(script.Parent:WaitForChild("Debug"):WaitForChild("DangerZoneDebugService"))
local ExpandIslandService = require(script.Parent:WaitForChild("Debug"):WaitForChild("ExpandIslandService"))
local MagicEventDebugService = require(script.Parent:WaitForChild("Debug"):WaitForChild("MagicEventDebugService"))
local MeteorEventDebugService = require(script.Parent:WaitForChild("Debug"):WaitForChild("MeteorEventDebugService"))
local RainbowDebugService = require(script.Parent:WaitForChild("Debug"):WaitForChild("RainbowDebugService"))
local DevModeService = require(script.Parent:WaitForChild("Debug"):WaitForChild("DevModeService"))
local CreativeModeService = require(script.Parent:WaitForChild("Debug"):WaitForChild("CreativeModeService"))
local TutorialService = require(script.Parent:WaitForChild("Progression"):WaitForChild("TutorialService"))
local TutorialDebugService = require(script.Parent:WaitForChild("Debug"):WaitForChild("TutorialDebugService"))
local UpgradesService = require(script.Parent:WaitForChild("Progression"):WaitForChild("UpgradesService"))
local FairyService = require(script.Parent:WaitForChild("Progression"):WaitForChild("FairyService"))
local RewardsService = require(script.Parent:WaitForChild("Progression"):WaitForChild("RewardsService"))
local CodeService = require(script.Parent:WaitForChild("Progression"):WaitForChild("CodeService"))
local UpdateLogService = require(script.Parent:WaitForChild("Progression"):WaitForChild("UpdateLogService"))
local LeaderboardService = require(script.Parent:WaitForChild("Progression"):WaitForChild("LeaderboardService"))
local AfkService = require(script.Parent:WaitForChild("Progression"):WaitForChild("AfkService"))
local MysteryShopService = require(script.Parent:WaitForChild("Shop"):WaitForChild("MysteryShopService"))
local LuckyPackService = require(script.Parent:WaitForChild("Shop"):WaitForChild("LuckyPackService"))
local StarterPackService = require(script.Parent:WaitForChild("Shop"):WaitForChild("StarterPackService"))
local BoostPackService = require(script.Parent:WaitForChild("Shop"):WaitForChild("BoostPackService"))
local EnchantmentService = require(script.Parent:WaitForChild("Shop"):WaitForChild("EnchantmentService"))
local BerryBushService = require(script.Parent:WaitForChild("Resources"):WaitForChild("BerryBushService"))
local EggService = require(script.Parent:WaitForChild("Pets"):WaitForChild("EggService"))
local PetService = require(script.Parent:WaitForChild("Pets"):WaitForChild("PetService"))
local FarmService = require(script.Parent:WaitForChild("Pets"):WaitForChild("FarmService"))
local FishingService = require(script.Parent:WaitForChild("Fishing"):WaitForChild("FishingService"))
local BoatService = require(script.Parent:WaitForChild("Boats"):WaitForChild("BoatService"))

-- EVERY Start() IS GUARDED, AND THAT IS NOT DEFENSIVENESS FOR ITS OWN SAKE.
--
-- These forty calls run in sequence with no protection, so a service that threw in Start took every
-- service BELOW it down with it - silently, because the error surfaced as one red line naming the
-- thrower and nothing explaining why the rest of the game was missing. MagicEventService sits at
-- position 10 and ResourceNodeService at 11, so a throw there meant no resource nodes were ever
-- tracked and nobody could equip a tool anywhere in the game.
--
-- Now a broken service costs you that service, warns with its own name, and the other thirty-nine
-- start normally.
local function SafeStart(Name, Service)
	if type(Service) ~= "table" or type(Service.Start) ~= "function" then
		warn(string.format("[GameBootstrap] %s has no Start() - skipped", Name))
		return
	end

	local Ok, Err = pcall(Service.Start)
	if not Ok then
		warn(string.format("[GameBootstrap] %s.Start() FAILED: %s", Name, tostring(Err)))
	end
end


SafeStart("TimedEffectService", TimedEffectService)
SafeStart("InventoryService", InventoryService)
SafeStart("ProducerService", ProducerService)
SafeStart("PlotService", PlotService)
SafeStart("IslandPermissionService", IslandPermissionService)
SafeStart("FriendshipService", FriendshipService)
SafeStart("FriendBoostService", FriendBoostService)
-- Caches the authored sky before anything else can swap it.
SafeStart("LighthouseService", LighthouseService)
SafeStart("MegaTreeService", MegaTreeService)
-- Independent of MegaTreeService despite the resemblance: one shared tree, one shared health pool.
SafeStart("MagicEventService", MagicEventService)
SafeStart("MeteorEventService", MeteorEventService)
SafeStart("RainbowNodeService", RainbowNodeService)
SafeStart("ResourceNodeService", ResourceNodeService)
-- BEFORE ProcessingService, and that order is load-bearing rather than cosmetic.
--
-- Both bind PlayerAdded, and handlers fire in the order they were connected. The offline pass has to
-- drain the saved processing queues and write back what is left BEFORE ProcessingService loads them and
-- starts the machines running - otherwise a player is paid for the queue and keeps it as well.
SafeStart("GroupRewardService", GroupRewardService)
SafeStart("FollowRewardService", FollowRewardService)
SafeStart("OfflineEarningsService", OfflineEarningsService)
SafeStart("ProcessingService", ProcessingService)
SafeStart("ToolUpgradeService", ToolUpgradeService)
SafeStart("MerchantService", MerchantService)
SafeStart("ItemSpawnService", ItemSpawnService)
SafeStart("PowerService", PowerService)
-- After ResourceNodeService: workers chop through its ChopNode entry point.
SafeStart("WorkerService", WorkerService)
SafeStart("GoldFarmerService", GoldFarmerService)
SafeStart("GardenService", GardenService)
-- After GardenService and ProducerService: a hive claim calls into both.
SafeStart("BeeHiveService", BeeHiveService)
SafeStart("KitchenService", KitchenService)
SafeStart("PlaceableService", PlaceableService)
-- After PlotService (decorations wait for the island) and WorkerService (whose collision group the
-- decorations join).
SafeStart("DecorationService", DecorationService)
-- LAST. /reset-data drives PlotService and WorkerService through their Unload/Load pairs, so both
-- must already be started before it can accept a request.
SafeStart("ResetDataService", ResetDataService)
SafeStart("SpawnPowerupsService", SpawnPowerupsService)
SafeStart("GiveItemService", GiveItemService)
SafeStart("GiveEnchantsService", GiveEnchantsService)
-- No ordering requirement of its own: it grants through PurchaseManager, which RivetBootstrap has
-- already started, and it reads nothing else.
SafeStart("GiftService", GiftService)
-- Only draws, so it has no ordering requirement of its own - but it clears any leftover drawing on
-- start, and the rigs it draws are spawned above.
SafeStart("ShowPathsService", ShowPathsService)
-- Same shape: only changes how the zones LOOK, and clears any left visible by a previous session on
-- start. After PlotService, so the tiles whose zones it sweeps are already in the world.
SafeStart("DangerZoneDebugService", DangerZoneDebugService)
SafeStart("ExpandIslandService", ExpandIslandService)
-- After MagicEventService: the command drives its window poll, which has to exist first.
SafeStart("MagicEventDebugService", MagicEventDebugService)
SafeStart("MeteorEventDebugService", MeteorEventDebugService)
SafeStart("RainbowDebugService", RainbowDebugService)
-- No ordering requirement: it writes one attribute and every price reads that attribute at the moment
-- it is quoted, so nothing has to be running yet for a later toggle to take effect.
SafeStart("DevModeService", DevModeService)
SafeStart("CreativeModeService", CreativeModeService)
SafeStart("TutorialService", TutorialService)

SafeStart("TutorialDebugService", TutorialDebugService)
SafeStart("UpgradesService", UpgradesService)
SafeStart("FairyService", FairyService)
-- After InventoryService: a claim grants through it, and a player already in the server on startup
-- would otherwise be able to press claim before it exists.
SafeStart("RewardsService", RewardsService)
-- THE LIKE GOAL, started separately from the reward tracks on purpose: RewardsService.Start returns
-- early when RewardsConfig.Enabled is false, and the like goal has nothing to do with the timed and
-- daily tracks. Config is MasterConfig.LikeRewards.
local LikesOk, LikesErr = pcall(RewardsService.StartLikeRewards)
if not LikesOk then
	warn("[GameBootstrap] like goal failed to start: " .. tostring(LikesErr))
end
-- After InventoryService: a redeemed code grants through it, and a player already in the server on
-- startup could otherwise type a code before it exists.
SafeStart("CodeService", CodeService)
-- No ordering requirement: it reads one config count and writes one profile key.
SafeStart("UpdateLogService", UpdateLogService)
SafeStart("MysteryShopService", MysteryShopService)
-- After InventoryService: a claimed step grants through it, and a player already in the server on
-- startup could otherwise press a free step before it exists.
SafeStart("LuckyPackService", LuckyPackService)
-- After InventoryService for the same reason: a claimed pack grants through it.
SafeStart("StarterPackService", StarterPackService)
SafeStart("BoostPackService", BoostPackService)
SafeStart("EnchantmentService", EnchantmentService)
SafeStart("BerryBushService", BerryBushService)
SafeStart("EggService", EggService)
SafeStart("PetService", PetService)
SafeStart("FarmService", FarmService)
SafeStart("FishingService", FishingService)
-- After PlotService: the beaching sweep raycasts against the island, which has to be in the world
-- before a boat can be judged to be sitting on it.
SafeStart("BoatService", BoatService)
-- LAST, and it is the only service here that starts a RIVET manager (LeaderboardManager, which
-- RivetBootstrap does not start). Its first refresh reads the world for tagged boards, so everything
-- that puts a plot tile into the world wants to have run first - PlotService above being the one
-- that matters.
SafeStart("LeaderboardService", LeaderboardService)
-- Anti-idle teleport, so a player who stops touching the controls is put back into this server rather
-- than dropped at twenty minutes. No ordering requirement: it owns one remote and Player.Idled.
SafeStart("AfkService", AfkService)
