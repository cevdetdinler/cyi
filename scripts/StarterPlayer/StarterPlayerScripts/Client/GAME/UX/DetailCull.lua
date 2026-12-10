-- DetailCull.luau
-- "Is this close enough to be worth drawing?" - asked in one place by everything that culls by
-- distance. v3.9.31.
--
-- ONE RULE, NOT FOUR. The windmill spin, the chop highlight, the material pops and the worker sweep all
-- need the same answer, and writing it out per caller is what made the magic tree unbreakable in
-- v3.9.28 and cost a whole version to unpick. The distances themselves live in
-- CONFIG.World.DetailCullConfig.
--
-- MEASURED FROM THE CAMERA, NOT THE CHARACTER. What costs frame time is what is DRAWN, and the camera
-- is what decides that - a player who has panned out to look across the sea is rendering everything
-- out there whatever their feet are standing on. Falls back to the character when there is no camera.
--
-- API:
--   DetailCull.IsNear(Position, Radius) -> boolean
--   DetailCull.NpcRadius()              -> number, from the NPC Simulation Radius setting

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DetailCullConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DetailCullConfig"))
-- Read through SettingsApplyController, not PlayerSettings: POTATO MODE forces this setting to 1
-- without writing it into the profile, and only that module knows the effective value.
local SettingsApplyController = require(script.Parent:WaitForChild("SettingsApplyController"))

local DetailCull = {}

local LocalPlayer = Players.LocalPlayer

local function ViewPosition()
	local Camera = workspace.CurrentCamera
	if Camera then
		return Camera.CFrame.Position
	end

	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	return Root and Root.Position or nil
end

function DetailCull.IsNear(Position, Radius)
	-- DISABLED MEANS EVERYTHING DRAWS. A master switch that hid things would be a hard bug to find.
	if DetailCullConfig.Enabled == false then
		return true
	end

	if typeof(Position) ~= "Vector3" then
		return true
	end

	local From = ViewPosition()
	if not From then
		-- No camera and no character: mid-spawn. Draw it rather than blank the world for a frame.
		return true
	end

	Radius = tonumber(Radius) or DetailCullConfig.IslandRadius or 420

	-- Compared squared, so this never takes a square root. It runs per mill per frame and per drop.
	local Delta = Position - From
	return Delta:Dot(Delta) <= Radius * Radius
end

-- The radius the player has chosen for other people's workers.
function DetailCull.NpcRadius()
	local Level = tonumber(SettingsApplyController.GetSetting("NPCSimulationRadius"))
		or DetailCullConfig.NpcRadiusDefault or 2
	local Table = DetailCullConfig.NpcRadius or {}
	return tonumber(Table[Level]) or tonumber(Table[2]) or 300
end

return DetailCull
