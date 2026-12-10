-- ToolUpgradeService.luau
-- Buying tool levels. The server owns the cost, the cap and the spend entirely.
--
-- Serves EVERY station in ToolUpgradeConfig.Stations, keyed by tool, so a new tool needs no code here.
--
-- API:
--   ToolUpgradeService.Start()
--   ToolUpgradeService.GetLevel(Player, ToolName) -> number
--   ToolUpgradeService.Publish(Player, ToolName, Level)
--   ToolUpgradeService.PublishAll(Player)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GameFolder = script:FindFirstAncestor("GAME")
local Shared = ReplicatedStorage:WaitForChild("Shared")

-- Server-side RIVET, not Shared.
local RivetFolder = script:FindFirstAncestor("Server"):WaitForChild("RIVET")
local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local ToolUpgradeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("ToolUpgradeConfig"))
local InventoryService = require(GameFolder:WaitForChild("Inventory"):WaitForChild("InventoryService"))

local ToolUpgradeService = {}

local IsStarted = false

local function GetStation(ToolName)
	return (ToolUpgradeConfig.Stations or {})[ToolName]
end

-- Reads through GameStore rather than caching, so it cannot drift from what is actually saved.
function ToolUpgradeService.GetLevel(Player, ToolName)
	local Station = GetStation(ToolName)
	if not Station then
		return 1
	end

	-- WAITS for the profile.
	--
	-- This read had no timeout, so on join it returned nil before the profile had loaded and fell back
	-- to 1 - and Publish then stamped that 1 onto the player attribute, which is what
	-- ResourceNodeUtils.CanPlayerBreak reads. A player whose save said PickaxeLevel 3 was refused every
	-- gated node for the entire session, because nothing ever republished it.
	--
	-- "Published once the profile is available" below was only ever true by luck of timing: the axe
	-- usually won the race and the pickaxe usually lost it, which is exactly how it presented.
	local Level = tonumber(GameStore.Get(Player, Station.DataKey, 30))
	-- Profiles saved before this key existed come back nil, so floor at 1 rather than 0.
	return math.max(1, math.floor(Level or 1))
end

-- Mirrors a level onto the Player as an attribute.
--
-- ResourceNodeService needs levels to gate a chop, but requiring this service from there proved
-- fragile: the require sat behind a pcall and any failure fell back to level 1 SILENTLY, which is
-- exactly what blocked bamboo on a correct profile. An attribute needs no cross-module require and
-- is readable from anywhere on the server.
function ToolUpgradeService.Publish(Player, ToolName, Level)
	local Station = GetStation(ToolName)
	if not Station then
		return
	end

	Player:SetAttribute(Station.DataKey, Level or ToolUpgradeService.GetLevel(Player, ToolName))
end

-- Every station's level at once, each re-read from the store.
--
-- Publish is otherwise only reached on JOIN and on a successful upgrade, so ANYTHING that changes a
-- level behind this service's back leaves the mirrored attribute stale. /reset-data was exactly that:
-- it wiped AxeLevel to 1 in the profile while the attribute still read 2, and ResourceNodeService
-- gates a chop on the ATTRIBUTE - so a freshly reset player kept cutting bamboo with a level 1 axe.
--
-- Anything else that writes a level outside OnUpgrade needs to call this for the same reason.
function ToolUpgradeService.PublishAll(Player)
	for ToolName in pairs(ToolUpgradeConfig.Stations or {}) do
		ToolUpgradeService.Publish(Player, ToolName)
	end
end

local function OnUpgrade(Player, ToolName)
	if type(ToolName) ~= "string" then
		return { Ok = false, Reason = "BadRequest" }
	end

	local Station = GetStation(ToolName)
	if not Station then
		return { Ok = false, Reason = "NoSuchStation" }
	end

	local Level = ToolUpgradeService.GetLevel(Player, ToolName)
	local Max = math.max(1, tonumber(Station.MaxLevel) or 1)

	if Level >= Max then
		return { Ok = false, Reason = "MaxLevel", Level = Level }
	end

	-- Through the config accessor rather than the Costs table, so the price charged here is the same
	-- one ToolUpgradeController drew on the pad - /dev included. No price for this step means it is
	-- not purchasable, rather than free.
	local Cost = ToolUpgradeConfig.GetCost(ToolName, Level, Player)
	if type(Cost) ~= "number" then
		return { Ok = false, Reason = "NoCost", Level = Level }
	end

	local Currency = ToolUpgradeConfig.Currency or "Cash"
	if not InventoryService.SpendCurrency(Player, Currency, Cost) then
		return { Ok = false, Reason = "TooPoor", Level = Level }
	end

	Level += 1
	GameStore.Set(Player, Station.DataKey, Level)
	ToolUpgradeService.Publish(Player, ToolName, Level)

	return { Ok = true, Level = Level }
end

function ToolUpgradeService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if ToolUpgradeConfig.Enabled == false then
		return
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Tools = Communication:WaitForChild("GAME"):WaitForChild("Tools")
	local Remote = Tools:WaitForChild("UpgradeTool")

	-- Published once the profile is available, and for anyone already in.
	--
	-- Also republished on every SPAWN. GetLevel now waits for the profile, which fixes the join race on
	-- its own - but an attribute stamped wrong once was never corrected for the rest of the session,
	-- and a stale one silently refuses every gated node. Respawning is a cheap, obvious way out for a
	-- player who hits it, and it costs one store read.
	local function PublishWhenReady(Player)
		task.spawn(function()
			ToolUpgradeService.PublishAll(Player)
		end)

		Player.CharacterAdded:Connect(function()
			task.spawn(function()
				ToolUpgradeService.PublishAll(Player)
			end)
		end)
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		PublishWhenReady(Player)
	end
	Players.PlayerAdded:Connect(PublishWhenReady)

	Remote.OnServerInvoke = function(Player, ToolName)
		local Ok, Result = pcall(OnUpgrade, Player, ToolName)
		if Ok and type(Result) == "table" then
			return Result
		end
		return { Ok = false, Reason = "Error" }
	end
end

return ToolUpgradeService
