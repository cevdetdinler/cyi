-- Boosts.lua
-- Shared boost helpers and server runtime for active boost tracking.
--
-- Server:
--   require(Shared.RIVET.Progression.Boosts)
--   Boosts.GrantBoost(Player, BoostName, Amount?)
--   Boosts.UseBoost(Player, BoostName, Forced?)
--   Boosts.HasBoost(Player, BoostName)
--
-- Client:
--   Boosts.HasBoost(BoostName)
--   Boosts.GetBoostsOwned()

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local ServerScriptService = game:GetService("ServerScriptService")

local IsServer = RunService:IsServer()
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Communication = ReplicatedStorage:WaitForChild("Communication")

local Boosts = {}

local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))

local ValidBoosts = {
	"Lucky Potion",
	"Mutation Potion",
	"Cash Potion",
}

local BoostDurations = {
	["Lucky Potion"] = 15 * 60,
	["Mutation Potion"] = 12 * 60,
	["Cash Potion"] = 7 * 60,
}

Boosts.Durations = BoostDurations

if IsServer then
	-- RIVET may sync directly under ServerScriptService or wrapped (ServerScriptService.Server.RIVET).
	local RivetFolder = ServerScriptService:FindFirstChild("RIVET")
		or (ServerScriptService:FindFirstChild("Server") and ServerScriptService.Server:WaitForChild("RIVET"))
		or ServerScriptService:WaitForChild("RIVET")
	local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
	local InventoryManager = require(RivetFolder:WaitForChild("Inventory"):WaitForChild("InventoryManager"))
	local BoostsFolder = Communication:WaitForChild("GAME"):WaitForChild("Boosts")
	local ForceUse = BoostsFolder:WaitForChild("ForceUse")
	local HasBoostRemote = BoostsFolder:WaitForChild("HasBoost")

	workspace:GetAttributeChangedSignal("Time"):Connect(function()
		for _, Player in ipairs(Players:GetPlayers()) do
			local ActiveBoosts = GameStore.Get(Player, "ActiveBoosts") or {}
			local Changed = false

			for BoostName, DurationLeft in pairs(ActiveBoosts) do
				local NewDuration = (tonumber(DurationLeft) or 0) - 1
				Changed = true

				if NewDuration <= 0 then
					ActiveBoosts[BoostName] = nil
				else
					ActiveBoosts[BoostName] = NewDuration
				end
			end

			if Changed then
				GameStore.Set(Player, "ActiveBoosts", ActiveBoosts)
			end
		end
	end)

	function Boosts.GrantBoost(Player, BoostName, Amount)
		if not table.find(ValidBoosts, BoostName) then
			return
		end

		InventoryManager.GiveItem(Player, BoostName, Amount or 1)
	end

	function Boosts.UseBoost(Player, BoostName, Forced)
		if not table.find(ValidBoosts, BoostName) then
			return
		end

		local Info = ItemCatalog.Items[BoostName]
		local DurationToAdd = BoostDurations[(Info and Info.Key) or BoostName] or 180

		if not InventoryManager.HasItem(Player, BoostName, 1) and Forced ~= true then
			return
		end

		if Forced ~= true then
			InventoryManager.RemoveItem(Player, BoostName, 1)
		end

		local ActiveBoosts = GameStore.Get(Player, "ActiveBoosts") or {}
		ActiveBoosts[BoostName] = (ActiveBoosts[BoostName] or 0) + DurationToAdd
		GameStore.Set(Player, "ActiveBoosts", ActiveBoosts)
	end

	ForceUse.Event:Connect(function(Player, BoostName, Count)
		for _ = 1, Count or 1 do
			Boosts.UseBoost(Player, BoostName, true)
		end
	end)

	function Boosts.HasBoost(Player, BoostName)
		local ActiveBoosts = GameStore.Get(Player, "ActiveBoosts") or {}
		return ActiveBoosts[BoostName] ~= nil
	end

	HasBoostRemote.OnServerInvoke = function(Player, BoostName)
		return Boosts.HasBoost(Player, BoostName)
	end
else
	local PlayerDataProxy = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataProxy"))

	function Boosts.HasBoost(BoostName)
		local ActiveBoosts = PlayerDataProxy.Get("ActiveBoosts") or {}
		return ActiveBoosts[BoostName] ~= nil
	end

	function Boosts.GetBoostsOwned()
		local Owned = {}
		local Inventory = PlayerDataProxy.Get("Inventory") or {}
		local GenericInventory = type(Inventory.Generic) == "table" and Inventory.Generic or {}

		for _, BoostName in ipairs(ValidBoosts) do
			if (GenericInventory[BoostName] or 0) > 0 then
				Owned[BoostName] = true
			end
		end

		return Owned
	end
end

function Boosts.GetBoostsList()
	return ValidBoosts
end

return Boosts
