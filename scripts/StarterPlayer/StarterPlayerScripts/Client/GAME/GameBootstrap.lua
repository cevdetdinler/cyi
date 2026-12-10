-- GameBootstrap (Client.GAME)
-- Client entrypoint for game-specific controllers. Mirrors RIVET's GameplayBootstrap model:
-- each GAME controller is explicitly required and started here - no folder scanning.

-- This script has RunContext = Client while living in StarterPlayerScripts, so Roblox runs it TWICE:
-- once for the template sitting in StarterPlayer, and once for the copy cloned into PlayerScripts. The
-- two copies are different Instances, so they get their OWN module instances - every controller's
-- IsStarted guard is bypassed and every event handler ends up connected twice. That is why one click on
-- the worker UPGRADE button bought two levels.
--
-- Only the PlayerScripts copy is the real one. Studio prints this exact warning at startup.
if script:IsDescendantOf(game:GetService("StarterPlayer")) then
	return
end

-- NOTHING STARTS IN THE SOFT-SHUTDOWN WAITING ROOM (v3.9.208) - the same check as RIVET's
-- GameplayBootstrap (1.13.44). The player is only there for five seconds before SoftShutdownClient
-- sends them back, and loading every controller there made each restart two full loads in a minute.
do
	local Ok, TeleportData = pcall(function()
		return game:GetService("TeleportService"):GetLocalPlayerTeleportData()
	end)
	if Ok and type(TeleportData) == "table" and TeleportData.IsTemporaryServer == true then
		return
	end
end

local WorldFolder = script.Parent:WaitForChild("World")
local ResourcesFolder = script.Parent:WaitForChild("Resources")
local InventoryFolder = script.Parent:WaitForChild("Inventory")
local MerchantFolder = script.Parent:WaitForChild("Merchant")
local ItemSpawnsFolder = script.Parent:WaitForChild("ItemSpawns")
local ProcessingFolder = script.Parent:WaitForChild("Processing")
local WorkersFolder = script.Parent:WaitForChild("Workers")
local DebugFolder = script.Parent:WaitForChild("Debug")

local PlotGuideController = require(WorldFolder:WaitForChild("PlotGuideController"))
local PlotExpansionController = require(WorldFolder:WaitForChild("PlotExpansionController"))
-- The owner's avatar circle over every island (v3.9.202).
local IslandAvatarController = require(WorldFolder:WaitForChild("IslandAvatarController"))
local ToolAnimator = require(ResourcesFolder:WaitForChild("ToolAnimator"))
local ResourceNodeController = require(ResourcesFolder:WaitForChild("ResourceNodeController"))
local ToolEquipController = require(ResourcesFolder:WaitForChild("ToolEquipController"))
local MaterialBarController = require(InventoryFolder:WaitForChild("MaterialBarController"))
local InventoryController = require(script.Parent:WaitForChild("Inventory"):WaitForChild("InventoryController"))
local InventoryHintController = require(script.Parent:WaitForChild("Inventory"):WaitForChild("InventoryHintController"))
local MerchantController = require(MerchantFolder:WaitForChild("MerchantController"))
local MerchantTeleportController = require(MerchantFolder:WaitForChild("MerchantTeleportController"))
local DecorShopController = require(script.Parent:WaitForChild("Shop"):WaitForChild("DecorShopController"))
local ItemSpawnController = require(ItemSpawnsFolder:WaitForChild("ItemSpawnController"))
local PowerController = require(script.Parent:WaitForChild("Powers"):WaitForChild("PowerController"))
local GalaxyToolsController = require(script.Parent:WaitForChild("Powers"):WaitForChild("GalaxyToolsController"))
local OceanController = require(script.Parent:WaitForChild("World"):WaitForChild("OceanController"))
local SwimController = require(script.Parent:WaitForChild("World"):WaitForChild("SwimController"))
local UnderwaterController = require(script.Parent:WaitForChild("World"):WaitForChild("UnderwaterController"))
local FishController = require(script.Parent:WaitForChild("World"):WaitForChild("FishController"))
local SeabedDecorController = require(script.Parent:WaitForChild("World"):WaitForChild("SeabedDecorController"))
local WindmillController = require(script.Parent:WaitForChild("World"):WaitForChild("WindmillController"))
local BeeController = require(script.Parent:WaitForChild("World"):WaitForChild("BeeController"))
local BeeHiveController = require(script.Parent:WaitForChild("World"):WaitForChild("BeeHiveController"))
local ProcessingController = require(ProcessingFolder:WaitForChild("ProcessingController"))
local ProcessorPanelController = require(script.Parent:WaitForChild("Processing"):WaitForChild("ProcessorPanelController"))
local ToolUpgradeController = require(script.Parent:WaitForChild("Tools"):WaitForChild("ToolUpgradeController"))
local WorkerMenuController = require(WorkersFolder:WaitForChild("WorkerMenuController"))
local GoldTreeController = require(script.Parent:WaitForChild("Workers"):WaitForChild("GoldTreeController"))
local RainbowTreeController = require(script.Parent:WaitForChild("Workers"):WaitForChild("RainbowTreeController"))
local WorkerCullController = require(WorkersFolder:WaitForChild("WorkerCullController"))
local LayoutController = require(script.Parent:WaitForChild("UX"):WaitForChild("LayoutController"))
local BillboardStrokeController = require(script.Parent:WaitForChild("UX"):WaitForChild("BillboardStrokeController"))
local HudPushController = require(script.Parent:WaitForChild("UX"):WaitForChild("HudPushController"))
local MenuState = require(script.Parent:WaitForChild("UX"):WaitForChild("MenuState"))
local GamepadCursorController = require(script.Parent:WaitForChild("UX"):WaitForChild("GamepadCursorController"))
local ConsoleActivateController = require(script.Parent:WaitForChild("UX"):WaitForChild("ConsoleActivateController"))
local CustomPromptController = require(script.Parent.Parent:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("CustomPromptController"))
local GardenController = require(script.Parent:WaitForChild("Garden"):WaitForChild("GardenController"))
local KitchenController = require(script.Parent:WaitForChild("Kitchen"):WaitForChild("KitchenController"))
local PlacementController = require(script.Parent:WaitForChild("Placeables"):WaitForChild("PlacementController"))
local PlaceableSpinController = require(script.Parent:WaitForChild("Placeables"):WaitForChild("PlaceableSpinController"))
local DrillEffectController = require(script.Parent:WaitForChild("Placeables"):WaitForChild("DrillEffectController"))
local PlaceableRocketController = require(script.Parent:WaitForChild("Placeables"):WaitForChild("PlaceableRocketController"))
local MenuExclusivity = require(script.Parent:WaitForChild("UX"):WaitForChild("MenuExclusivity"))
local SettingsApplyController = require(script.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))
local ParticleController = require(script.Parent:WaitForChild("UX"):WaitForChild("ParticleController"))
local SettingsMenuController = require(script.Parent:WaitForChild("UX"):WaitForChild("SettingsMenuController"))
local IslandPermissionController = require(script.Parent:WaitForChild("UX"):WaitForChild("IslandPermissionController"))
local FriendshipController = require(script.Parent:WaitForChild("UX"):WaitForChild("FriendshipController"))
local FriendBoostController = require(script.Parent:WaitForChild("UX"):WaitForChild("FriendBoostController"))
local AfkController = require(script.Parent:WaitForChild("UX"):WaitForChild("AfkController"))
local TransitionController = require(script.Parent:WaitForChild("UX"):WaitForChild("TransitionController"))
local AchievementRewardController = require(script.Parent:WaitForChild("Progression"):WaitForChild("AchievementRewardController"))
local AchievementMenuController = require(script.Parent:WaitForChild("Progression"):WaitForChild("AchievementMenuController"))
local UpgradesController = require(script.Parent:WaitForChild("Progression"):WaitForChild("UpgradesController"))
local RewardsController = require(script.Parent:WaitForChild("Progression"):WaitForChild("RewardsController"))
local FootstepController = require(script.Parent:WaitForChild("World"):WaitForChild("FootstepController"))
local FairyController = require(script.Parent:WaitForChild("World"):WaitForChild("FairyController"))
local FairyMenuController = require(script.Parent:WaitForChild("World"):WaitForChild("FairyMenuController"))
local ThankYouController = require(script.Parent:WaitForChild("Commerce"):WaitForChild("ThankYouController"))
local MysteryShopController = require(script.Parent:WaitForChild("Shop"):WaitForChild("MysteryShopController"))
local EnchantShopController = require(script.Parent:WaitForChild("Shop"):WaitForChild("EnchantShopController"))
local DialogueController = require(script.Parent:WaitForChild("Dialogue"):WaitForChild("DialogueController"))
local EnchantmentEffectController = require(script.Parent:WaitForChild("Effects"):WaitForChild("EnchantmentEffectController"))
local BerryBushController = require(script.Parent:WaitForChild("Resources"):WaitForChild("BerryBushController"))
local EggOpenController = require(script.Parent:WaitForChild("Pets"):WaitForChild("EggOpenController"))
local PetFollowController = require(script.Parent:WaitForChild("Pets"):WaitForChild("PetFollowController"))
local FarmMenuController = require(script.Parent:WaitForChild("Pets"):WaitForChild("FarmMenuController"))
local FarmPetsController = require(script.Parent:WaitForChild("Pets"):WaitForChild("FarmPetsController"))
local PetTutorialController = require(script.Parent:WaitForChild("Pets"):WaitForChild("PetTutorialController"))
local ExclusiveShopController = require(script.Parent:WaitForChild("Shop"):WaitForChild("ExclusiveShopController"))
local StarterPackController = require(script.Parent:WaitForChild("Shop"):WaitForChild("StarterPackController"))
local BoostPackController = require(script.Parent:WaitForChild("Shop"):WaitForChild("BoostPackController"))
local FishingController = require(script.Parent:WaitForChild("Fishing"):WaitForChild("FishingController"))
local PlotSignController = require(script.Parent:WaitForChild("World"):WaitForChild("PlotSignController"))
local IconPreloader = require(script.Parent:WaitForChild("UI"):WaitForChild("IconPreloader"))
local ResetDataController = require(DebugFolder:WaitForChild("ResetDataController"))
local SpawnPowerupsController = require(DebugFolder:WaitForChild("SpawnPowerupsController"))
local GiveItemController = require(DebugFolder:WaitForChild("GiveItemController"))
local GiveEnchantsController = require(DebugFolder:WaitForChild("GiveEnchantsController"))
local GiftController = require(DebugFolder:WaitForChild("GiftController"))
local ShowPathsController = require(DebugFolder:WaitForChild("ShowPathsController"))
local DangerZoneDebugController = require(DebugFolder:WaitForChild("DangerZoneDebugController"))
local ExpandIslandController = require(DebugFolder:WaitForChild("ExpandIslandController"))
local MagicEventDebugController = require(DebugFolder:WaitForChild("MagicEventDebugController"))
local MeteorEventDebugController = require(DebugFolder:WaitForChild("MeteorEventDebugController"))
local GroupRewardDebugController = require(DebugFolder:WaitForChild("GroupRewardDebugController"))
local RainbowDebugController = require(DebugFolder:WaitForChild("RainbowDebugController"))
local DevModeController = require(DebugFolder:WaitForChild("DevModeController"))
local CreativeModeController = require(DebugFolder:WaitForChild("CreativeModeController"))
local TutorialDebugController = require(DebugFolder:WaitForChild("TutorialDebugController"))
-- STARTED LAST among the world controllers, below. The tutorial drives PlotGuideController and reads
-- menus, so everything it points at has to exist before it begins looking.
local TutorialController = require(script.Parent:WaitForChild("Tutorial"):WaitForChild("TutorialController"))
local ReplayCutsceneController = require(DebugFolder:WaitForChild("ReplayCutsceneController"))

-- Before PlotExpansionController, which asks it to draw the moment a gated pad is stepped on.
-- ONE CONTROLLER MUST NOT BE ABLE TO KILL THE REST.
--
-- This file used to call every Start() bare. A single controller throwing - a missing require, a
-- renamed config key - stopped the script dead and every controller BELOW it silently never ran.
-- It happened three times in one week: the cash packs took out fifteen controllers including the
-- debug commands, and the loot pack took out creative mode. Each time the symptom was some unrelated
-- feature appearing broken, with the real error buried at the top of the log.
--
-- The server bootstrap has had this guard for a while; the client never got it.
local function SafeStart(Name, Controller)
	if type(Controller) ~= "table" or type(Controller.Start) ~= "function" then
		warn(string.format("[GameBootstrap] %s has no Start() - skipped", Name))
		return
	end

	local Ok, Err = pcall(Controller.Start)
	if not Ok then
		warn(string.format("[GameBootstrap] %s.Start() FAILED: %s", Name, tostring(Err)))
	end
end

SafeStart("PlotGuideController", PlotGuideController)
SafeStart("PlotExpansionController", PlotExpansionController)
SafeStart("IslandAvatarController", IslandAvatarController)
SafeStart("ToolAnimator", ToolAnimator)
SafeStart("ResourceNodeController", ResourceNodeController)
SafeStart("ToolEquipController", ToolEquipController)
SafeStart("MaterialBarController", MaterialBarController)
SafeStart("InventoryController", InventoryController)
SafeStart("InventoryHintController", InventoryHintController)
SafeStart("MerchantController", MerchantController)
SafeStart("MerchantTeleportController", MerchantTeleportController)
-- The Decor Shop pad on "-4,5" (v3.9.529). Opens DecorShopMenu the way the Merchant opens its own.
SafeStart("DecorShopController", DecorShopController)
SafeStart("ItemSpawnController", ItemSpawnController)
SafeStart("PowerController", PowerController)
SafeStart("GalaxyToolsController", GalaxyToolsController)
SafeStart("OceanController", OceanController)
-- After the ocean, though it does not depend on it: sea level is read from the AUTHORED part, which is
-- there from the start, not from the client plane OceanController clones.
SafeStart("SwimController", SwimController)
-- After SwimController only for readability - the two never talk. One owns where the body goes and
-- tests the ROOT against sea level; this owns what the screen looks like and tests the CAMERA.
SafeStart("UnderwaterController", UnderwaterController)
-- Order-free: it hooks the roster and then waits on each character's own stock footstep sound, so it
-- neither holds anything up nor cares what has started already.
SafeStart("FootstepController", FootstepController)
-- Waits for Workspace.OceanFloor on its own thread, so it never holds up the rest of this list.
SafeStart("FishController", FishController)
-- The same seabed, the same waiting thread, and no connection to the fish beyond both raycasting onto
-- Workspace.OceanFloor. Order between the two does not matter.
SafeStart("SeabedDecorController", SeabedDecorController)
SafeStart("WindmillController", WindmillController)
SafeStart("WorkerCullController", WorkerCullController)
SafeStart("BeeController", BeeController)
-- The hive's panel. Separate from BeeController, which is only the cosmetic bee: one draws server
-- state and the other never talks to the server at all.
SafeStart("BeeHiveController", BeeHiveController)
SafeStart("ProcessingController", ProcessingController)
SafeStart("ProcessorPanelController", ProcessorPanelController)
SafeStart("ToolUpgradeController", ToolUpgradeController)
SafeStart("WorkerMenuController", WorkerMenuController)
SafeStart("GoldTreeController", GoldTreeController)
SafeStart("RainbowTreeController", RainbowTreeController)
SafeStart("LayoutController", LayoutController)

-- After LayoutController, so the two passes cannot race over the same strokes on the first frame.
-- They do not overlap - LayoutController skips stud-sized billboards - but the ordering makes the
-- ownership readable rather than something to work out from two files.
SafeStart("BillboardStrokeController", BillboardStrokeController)

-- MenuState first: both of the next two read it, and it is what binds the Visible watchers.
-- HudPushController after LayoutController, which decides the profile and may have repositioned a
-- HUD frame for it - starting first would let the first push record an authored position as home.
SafeStart("MenuState", MenuState)
SafeStart("HudPushController", HudPushController)
SafeStart("GamepadCursorController", GamepadCursorController)

-- Order-independent on purpose: the processor panels and the hive Start earlier in this file and
-- register into a module-level table, which does not need Start to have run. Start only wires the
-- Heartbeat that picks a target.
SafeStart("ConsoleActivateController", ConsoleActivateController)

-- Without this a Custom-styled prompt renders NOTHING: Custom stops Roblox drawing its own,
-- and only this draws RIVET's.
SafeStart("CustomPromptController", CustomPromptController)

SafeStart("GardenController", GardenController)
SafeStart("KitchenController", KitchenController)
SafeStart("PlacementController", PlacementController)
-- Decorations (v3.9.461). DecorationController places; DecorationMenuController is the menu, HUD button
-- and prompt, the stand-in until Alex's real menu - the controller is the API that menu drives.
local DecorationController = require(script.Parent:WaitForChild("World"):WaitForChild("DecorationController"))
SafeStart("DecorationController", DecorationController)
local DecorationMenuController = require(script.Parent:WaitForChild("World"):WaitForChild("DecorationMenuController"))
SafeStart("DecorationMenuController", DecorationMenuController)
	local LighthouseController = require(script.Parent:WaitForChild("World"):WaitForChild("LighthouseController"))
	LighthouseController.Start()
	local MegaTreeController = require(script.Parent:WaitForChild("World"):WaitForChild("MegaTreeController"))
	MegaTreeController.Start()
	local OfflineEarningsController = require(script.Parent:WaitForChild("UX"):WaitForChild("OfflineEarningsController"))
	OfflineEarningsController.Start()

	local GroupChestController = require(script.Parent:WaitForChild("World"):WaitForChild("GroupChestController"))
local FollowChestController = require(script.Parent:WaitForChild("World"):WaitForChild("FollowChestController"))
	GroupChestController.Start()
	FollowChestController.Start()

	local MagicEventController = require(script.Parent:WaitForChild("World"):WaitForChild("MagicEventController"))
	MagicEventController.Start()
	local MeteorEventController = require(script.Parent:WaitForChild("World"):WaitForChild("MeteorEventController"))
	MeteorEventController.Start()
SafeStart("PlaceableSpinController", PlaceableSpinController)
SafeStart("DrillEffectController", DrillEffectController)
SafeStart("PlaceableRocketController", PlaceableRocketController)
SafeStart("MenuExclusivity", MenuExclusivity)
-- BEFORE the menu, and early in general: it owns the two SoundGroup volumes, so starting it late
-- means the first seconds of the session play at the authored volume rather than the saved one.
SafeStart("SettingsApplyController", SettingsApplyController)
-- Enforces the Particles setting on every emitter in the world, so the twenty-odd effect systems do
-- not each have to remember to check it. Started here, late, on purpose: it sweeps Workspace once,
-- and doing that after the world and the plots are built means the sweep sees them.
SafeStart("ParticleController", ParticleController)
-- After MenuExclusivity, like the other menu controllers: it binds to the menu's Visible property.
SafeStart("SettingsMenuController", SettingsMenuController)
SafeStart("IslandPermissionController", IslandPermissionController)
SafeStart("FriendshipController", FriendshipController)
SafeStart("FriendBoostController", FriendBoostController)
SafeStart("AchievementRewardController", AchievementRewardController)
SafeStart("AchievementMenuController", AchievementMenuController)
SafeStart("UpgradesController", UpgradesController)
-- After MenuExclusivity, like the other menu controllers: it binds to the menu's Visible property and
-- would otherwise miss the first close.
SafeStart("RewardsController", RewardsController)
SafeStart("FairyController", FairyController)
SafeStart("FairyMenuController", FairyMenuController)
SafeStart("ThankYouController", ThankYouController)
SafeStart("MysteryShopController", MysteryShopController)
SafeStart("DialogueController", DialogueController)
SafeStart("EnchantShopController", EnchantShopController)
SafeStart("EnchantmentEffectController", EnchantmentEffectController)
SafeStart("BerryBushController", BerryBushController)
SafeStart("EggOpenController", EggOpenController)
SafeStart("PetFollowController", PetFollowController)
SafeStart("FarmMenuController", FarmMenuController)
SafeStart("FarmPetsController", FarmPetsController)
-- The free first egg + pet guide (v3.9.425). After the egg and farm controllers it points at.
SafeStart("PetTutorialController", PetTutorialController)
SafeStart("ExclusiveShopController", ExclusiveShopController)
SafeStart("StarterPackController", StarterPackController)
SafeStart("BoostPackController", BoostPackController)
SafeStart("FishingController", FishingController)
-- After the shop, which is where the signs' art comes from. Not a dependency - it resolves the menu
-- itself and repaints once it has one - but a sign is a shop card planted in the world, and the two
-- read better next to each other.
SafeStart("PlotSignController", PlotSignController)
-- Anti-idle teleport. No ordering requirement of its own - it watches UserInputService and one remote,
-- and touches nothing else in this list.
SafeStart("AfkController", AfkController)
-- Warms Marc's travel wipe so the bubble grid is built before anything asks for it. No ordering
-- requirement: it waits for its own screen in its own thread.
SafeStart("TransitionController", TransitionController)
-- Last, and it does its work on its own thread: preloading must never delay anything above it.
SafeStart("IconPreloader", IconPreloader)
SafeStart("ResetDataController", ResetDataController)
SafeStart("SpawnPowerupsController", SpawnPowerupsController)
SafeStart("GiveItemController", GiveItemController)
SafeStart("GiveEnchantsController", GiveEnchantsController)
SafeStart("GiftController", GiftController)
SafeStart("ShowPathsController", ShowPathsController)
SafeStart("DangerZoneDebugController", DangerZoneDebugController)
SafeStart("ExpandIslandController", ExpandIslandController)
SafeStart("MagicEventDebugController", MagicEventDebugController)
SafeStart("MeteorEventDebugController", MeteorEventDebugController)
SafeStart("GroupRewardDebugController", GroupRewardDebugController)
SafeStart("RainbowDebugController", RainbowDebugController)
SafeStart("DevModeController", DevModeController)
SafeStart("CreativeModeController", CreativeModeController)
SafeStart("TutorialController", TutorialController)
SafeStart("TutorialDebugController", TutorialDebugController)
SafeStart("ReplayCutsceneController", ReplayCutsceneController)
-- After ToolEquipController, which it suppresses while the player is welded into a seat.
local BoatController = require(script.Parent:WaitForChild("Boats"):WaitForChild("BoatController"))
SafeStart("BoatController", BoatController)
-- After BoatController: the catalogue hands a freshly spawned boat straight to it via RequestSit.
local BoatMenuController = require(script.Parent:WaitForChild("Boats"):WaitForChild("BoatMenuController"))
SafeStart("BoatMenuController", BoatMenuController)

-- Once-per-session "Notify me" prompt for the next Roblox event (v3.9.253, mirrored from live in
-- v3.9.266). It waits out the loading screen, the tutorial and a minute of play on its own, so where it
-- starts here does not matter.
local EventRsvpController = require(script.Parent:WaitForChild("UX"):WaitForChild("EventRsvpController"))
SafeStart("EventRsvpController", EventRsvpController)

-- THE ROTATING CHAT TIPS (v3.9.160). Content and cadence are MasterConfig.ChatTips.
--
-- NOT SafeStart'd, because Notify is a utility rather than a controller - it has no Start, and giving
-- it one would have every module that requires it appear to be startable. Called directly and wrapped
-- for the same reason SafeStart wraps: an advert must never be able to take the bootstrap down.
--
-- LAST, and it waits out a full interval before its first line anyway, so it cannot land on top of the
-- loading screen or the tutorial's opening instruction.
local Notify = require(script.Parent:WaitForChild("UX"):WaitForChild("Notify"))
local TipsOk, TipsErr = pcall(Notify.StartChatTips)
if not TipsOk then
	warn("[GameBootstrap] chat tips failed to start: " .. tostring(TipsErr))
end
