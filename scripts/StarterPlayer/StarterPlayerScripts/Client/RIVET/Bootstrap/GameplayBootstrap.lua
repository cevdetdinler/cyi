-- GameplayBootstrap.client.lua
-- Main RIVET client bootstrap.
--
-- Responsibilities:
--   1. Start core client framework modules such as chat tweaks, input, data access, menus, and marketplace client helpers.
--   2. Start optional shared runtime systems gated by MasterConfig.
--   3. Keep startup explicit instead of scanning folders for modules to auto-run.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
	return
end

-- THE SOFT-SHUTDOWN WAITING ROOM STARTS NOTHING (1.13.44). A player arriving with IsTemporaryServer is
-- only passing through - SoftShutdownClient (a separate script) shows the restart screen and sends them
-- back in five seconds. Starting every client system here made each restart two full loads back to
-- back, the heaviest moment a weak device sees. See RivetBootstrap for the server half.
do
	local Ok, TeleportData = pcall(function()
		return game:GetService("TeleportService"):GetLocalPlayerTeleportData()
	end)
	if Ok and type(TeleportData) == "table" and TeleportData.IsTemporaryServer == true then
		return
	end
end

if LocalPlayer:GetAttribute("RivetClientBootstrapStarted") == true then
	return
end
LocalPlayer:SetAttribute("RivetClientBootstrapStarted", true)

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ConfigFolder = Shared:WaitForChild("CONFIG")
local ClientFolder = script.Parent.Parent

local MasterConfig = require(ConfigFolder:WaitForChild("Core"):WaitForChild("MasterConfig"))
local TextChatController = require(ClientFolder:WaitForChild("Systems"):WaitForChild("TextChatController"))
local InputService = require(ClientFolder:WaitForChild("Input"):WaitForChild("InputService"))
local TouchButtonManager = require(ClientFolder:WaitForChild("Input"):WaitForChild("TouchButtonManager"))
local PlayerDataClient = require(ClientFolder:WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local InventoryClient = require(ClientFolder:WaitForChild("Inventory"):WaitForChild("InventoryClient"))
local PurchaseController = require(ClientFolder:WaitForChild("Commerce"):WaitForChild("PurchaseController"))
local PlaylistController = require(ClientFolder:WaitForChild("Audio"):WaitForChild("PlaylistController"))
local RollStatsCache = require(ClientFolder:WaitForChild("Progression"):WaitForChild("RollStatsCache"))
local RollController = require(ClientFolder:WaitForChild("Progression"):WaitForChild("RollController"))
local UpgradeController = require(ClientFolder:WaitForChild("Progression"):WaitForChild("UpgradeController"))
local TaggedTextureAnimator = require(ClientFolder:WaitForChild("Visual"):WaitForChild("TaggedTextureAnimator"))
local HotbarPlus = require(ClientFolder:WaitForChild("UX"):WaitForChild("HotbarPlus"))
local MenuController = require(ClientFolder:WaitForChild("UX"):WaitForChild("MenuController"))
local TopBarController = require(ClientFolder:WaitForChild("UX"):WaitForChild("TopBarController"))
local TutorialController = require(ClientFolder:WaitForChild("UX"):WaitForChild("TutorialController"))
local PlatformUiScaler = require(ClientFolder:WaitForChild("UX"):WaitForChild("PlatformUiScaler"))

TextChatController.Start()
InputService.Start()

if MasterConfig.Systems.TouchButtons == true then
	TouchButtonManager.Start()
end

if MasterConfig.Systems.TaggedTextureAnimator == true then
	TaggedTextureAnimator.Start(MasterConfig.TaggedTextureAnimator)
end

if MasterConfig.Systems.HotbarPlus == true then
	HotbarPlus.Start(MasterConfig.HotbarPlus)
end

TopBarController.Start()
TutorialController.Start()
MenuController.Start()

-- After MenuController, which is what snapshots each menu's home position. Starting the scaler
-- first would let it read a menu that had not been registered yet.
if MasterConfig.Systems.PlatformUiScale == true then
	PlatformUiScaler.Start()
end
PlaylistController.Start()

if MasterConfig.Systems.PlayerData == true then
	PlayerDataClient.Start()
end

if MasterConfig.Systems.Inventory == true then
	InventoryClient.Start()
end

if MasterConfig.Systems.Purchases == true then
	PurchaseController.Start()
end

if MasterConfig.Systems.GlobalRollStats == true then
	RollStatsCache.Start()
end

if MasterConfig.Systems.Rolling == true or MasterConfig.Systems.RollAndUpgradeUI == true then
	RollController.Start({
		MountUI = MasterConfig.Systems.RollAndUpgradeUI == true,
	})
end

if MasterConfig.Systems.Upgrades == true or MasterConfig.Systems.RollAndUpgradeUI == true then
	UpgradeController.Start({
		MountUI = MasterConfig.Systems.RollAndUpgradeUI == true,
	})
end

if MasterConfig.Systems.PlayerSettings == true then
	require(Shared:WaitForChild("RIVET"):WaitForChild("Player"):WaitForChild("PlayerSettings"))
end

if MasterConfig.Systems.Boosts == true then
	require(Shared:WaitForChild("RIVET"):WaitForChild("Progression"):WaitForChild("Boosts"))
end

if MasterConfig.Systems.RuntimeConfig == true then
	require(Shared:WaitForChild("RIVET"):WaitForChild("Systems"):WaitForChild("RuntimeConfig"))
end

if MasterConfig.Systems.Drops == true then
	require(Shared:WaitForChild("RIVET"):WaitForChild("World"):WaitForChild("Drops"))
end
