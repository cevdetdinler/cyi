-- RivetBootstrap.server.lua
-- Main server bootstrap for RIVET framework systems.
--
-- Responsibilities:
--   1. Start framework data if MasterConfig enables PlayerData.
--   2. Start long-lived RIVET managers behind MasterConfig system flags.
--   3. Keep per-player hooks explicit and small.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- THE SOFT-SHUTDOWN WAITING ROOM STARTS NOTHING (1.13.44).
--
-- SoftShutdownManager parks every player in a RESERVED server of this same place for a few seconds and
-- then sends them back. It is the only thing that reserves servers, and it already identifies one this
-- way (VIPServerId set, VIPServerOwnerId 0). Starting the framework there loaded every player's profile
-- - taking its session lock, which the real server then had to wait out - only for them to leave five
-- seconds later, so each restart cost two full loads. The clients leave on their own
-- (SoftShutdownClient), so the server has nothing to do.
--
-- IF ANOTHER FEATURE EVER RESERVES SERVERS, this check has to tell the two apart first.
if game.VIPServerId ~= "" and game.VIPServerOwnerId == 0 then
	return
end

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ConfigFolder = Shared:WaitForChild("CONFIG")
local MasterConfig = require(ConfigFolder:WaitForChild("Core"):WaitForChild("MasterConfig"))
local PlayerDataTemplate = require(ConfigFolder:WaitForChild("Data"):WaitForChild("PlayerDataTemplate"))

local RivetFolder = script.Parent
local PlayerDataService = require(RivetFolder:WaitForChild("Data"):WaitForChild("PlayerDataService"))
local RollManager = require(RivetFolder:WaitForChild("Progression"):WaitForChild("RollManager"))
local UpgradeManager = require(RivetFolder:WaitForChild("Progression"):WaitForChild("UpgradeManager"))

local function StartPlayerRuntime(Player)
	-- Wire per-player RIVET systems here.
end

local function StartServerRuntime()
	if MasterConfig.Systems.PlayerData == true then
		PlayerDataService.Start({
			ProfileTemplate = PlayerDataTemplate.Template,
			ReplicatedKeys = PlayerDataTemplate.ReplicatedKeys,
			ForceSyncKeys = PlayerDataTemplate.ForceSyncKeys,
		})
	end

	if MasterConfig.Systems.Rolling == true then
		RollManager.Start()
	end

	if MasterConfig.Systems.Upgrades == true then
		UpgradeManager.Start()
	end

	-- Dev-product receipts, gamepass and subscription ownership.
	--
	-- REQUIRED LAZILY, INSIDE THE FLAG, unlike the managers above. PurchaseManager resolves
	-- Communication.GAME.Purchases at MODULE scope, so requiring it without that folder is an infinite
	-- WaitForChild yield - and required at the top of this file it would hang the whole bootstrap
	-- before PlayerData ever started. Behind the flag, a game that has not set commerce up never
	-- touches the module at all.
	--
	-- WITHOUT THIS NOTHING GRANTS. PurchaseManager.Start is what assigns
	-- MarketplaceService.ProcessReceipt; with it unassigned Roblox charges the player and holds the
	-- receipt pending for ever.
	if MasterConfig.Systems.Purchases == true then
		local PurchaseManager = require(RivetFolder:WaitForChild("Commerce"):WaitForChild("PurchaseManager"))
		PurchaseManager.Start()
	end
end

StartServerRuntime()

Players.PlayerAdded:Connect(StartPlayerRuntime)

for _, Player in ipairs(Players:GetPlayers()) do
	task.spawn(StartPlayerRuntime, Player)
end
