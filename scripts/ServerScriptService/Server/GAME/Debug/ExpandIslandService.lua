-- ExpandIslandService.luau
-- Server half of the /expand-island developer command.
--
-- Grants every plot in a biome at once, so the Mega Tree can be reached without making sixty-nine
-- purchases first. Gate 1 requires the whole biome owned before 3,7 opens, which is correct for a
-- player and hopeless for testing.
--
-- API:
--   ExpandIslandService.Start()
--   ExpandIslandService.Expand(Player, Argument?) -> boolean, ResultOrReason
--
-- IT OWNS NO PLOT LOGIC. Every plot goes out through PlotService.GrantPlot, so a commanded plot is the
-- same tile a bought one is - same template, placement, anchoring and saved unlock list.
--
-- ACCESS IS CHECKED HERE, not in the controller, matching SpawnPowerupsService: the client half only
-- forwards a chat line, so firing the remote by hand gets the same answer.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local BiomeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BiomeConfig"))
local SpawnPowerupsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("SpawnPowerupsConfig"))

local GameFolder = script:FindFirstAncestor("GAME")
local PlotService = require(GameFolder:WaitForChild("World"):WaitForChild("PlotService"))
local BiomeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("World"):WaitForChild("BiomeUtils"))

local ExpandIslandService = {}

local IsStarted = false
local InFlight = {}

-- Reuses the powerup command's allow list rather than adding a second one to keep in step. Both are
-- developer commands and should be available to exactly the same people.
--
-- AND ITS Enabled SWITCH WITH IT [v3.9.107]. Borrowing the list but not the switch meant
-- SpawnPowerupsConfig.Enabled = false turned off /spawn-powerups and left this one running - so the
-- one lever meant to kill the debug surface in an incident silently did not. Never a hole, because the
-- allow list below still held; a kill switch that does not kill is worth fixing anyway.
function ExpandIslandService.IsAllowed(Player)
	if SpawnPowerupsConfig.Enabled == false then
		return false, "Disabled"
	end

	if SpawnPowerupsConfig.StudioAlwaysAllowed ~= false and RunService:IsStudio() then
		return true
	end

	local Allowed = SpawnPowerupsConfig.AllowedUserIds
	if type(Allowed) == "table" and table.find(Allowed, Player.UserId) then
		return true
	end

	return false, "NotAllowed"
end

-- Argument handling:
--   (none)  grant the whole biome INCLUDING the Mega Tree plot - walk straight to the boss
--   gate    leave the Mega Tree plot out, so its pad is watchable as the gate opens
--   <biome> a biome name, for when there is more than one worth filling
--   tiles <x,y> <x,y> ...  grant exactly those tiles (v3.9.205). For reproducing a SPECIFIC island -
--           e.g. Stone tiles on the upper level with no ramp tile - which a whole-biome grant cannot.
--           No neighbour check, like the rest of this command.
--   all     EVERY plot in EVERY biome, in BiomeConfig.Order (v3.9.238, Marc: "a new expand command that
--           expands the whole island"). Also what /expand-all sends. Grasslands' Mega Tree plot included.
--   to <biome>  every biome in BiomeConfig.Order UP TO AND INCLUDING <biome>, its Mega Tree plot
--           included, and every EARLIER biome's Mega Tree marked beaten (v3.9.286).
--   mushroom    "to mystical forest" - what /expand-mushroom sends: the island as a player would have it
--           standing in front of the Mega Mushroom (Marc: "expands your island until the mushroom mega
--           tree").
--   autumn      "to autumn heights" - what /expand-autumn sends (v3.9.553): up to the Autumn Heights Mega Tree, the
--           Grasslands tree and the Mega Mushroom marked beaten (Marc: "an expand command that unlocks till the
--           autumn mega tree like the mushroom one").

-- THE ISLAND AS IT WOULD BE ON ARRIVAL AT A BOSS. Granting the plots alone would leave the profile in a
-- state no player can reach - the Mystical Forest owned while the Grasslands tree that opens it was
-- never beaten - so the earlier trees are recorded as beaten too, exactly as their kills would have.
--
-- The TARGET biome's own tree is deliberately NOT touched: the point is to fight it, and on a profile
-- that has never beaten it the kill is still a FIRST kill, cutscene and all. A profile that already
-- beat it keeps that (MarkMegaTreeDefeated only ever adds) - /reset-data first for a true first kill.
local function ExpandUpTo(Player, Target)
	local Order = BiomeConfig.Order or {}
	local TargetIndex = nil
	for Index, Name in ipairs(Order) do
		if Name:lower() == Target:lower() then
			TargetIndex = Index
			break
		end
	end
	if not TargetIndex then
		return false, "UnknownBiome"
	end

	InFlight[Player] = true
	local Granted, Seen = 0, 0
	for Index = 1, TargetIndex do
		local Name = Order[Index]
		for _, Coords in ipairs(BiomeUtils.GetPlotsInBiome(Name)) do
			if not Player.Parent then
				InFlight[Player] = nil
				return false, "Left"
			end
			if PlotService.GrantPlot(Player, Coords) then
				Granted += 1
			end
			Seen += 1
			if Seen % 5 == 0 then
				task.wait()
			end
		end
		-- Only biomes BEFORE the target, and only ones that actually have a tree.
		if Index < TargetIndex and (BiomeConfig.MegaTreePlots or {})[Name] then
			PlotService.MarkMegaTreeDefeated(Player, Name)
		end
	end
	InFlight[Player] = nil

	local TargetName = Order[TargetIndex]
	ToastsService:SpawnNotification(string.format("Expanded up to %s: %d new plots", TargetName, Granted), 4,
		Color3.fromRGB(60, 161, 255), Player)
	return true, Granted
end

function ExpandIslandService.Expand(Player, Argument)
	local Allowed, Reason = ExpandIslandService.IsAllowed(Player)
	if not Allowed then
		return false, Reason
	end

	-- One at a time per player: this places dozens of tiles, and two overlapping runs would fight over
	-- the same unlock list.
	if InFlight[Player] then
		return false, "Busy"
	end

	if not Player:GetAttribute("PlotLoaded") then
		return false, "NotLoaded"
	end

	Argument = type(Argument) == "string" and Argument:lower():match("^%s*(.-)%s*$") or ""

	local TileList = Argument:match("^tiles%s+(.+)$")
	if TileList then
		InFlight[Player] = true
		local Granted = 0
		for Coords in TileList:gmatch("(%-?%d+%s*,%s*%-?%d+)") do
			if PlotService.GrantPlot(Player, (Coords:gsub("%s", ""))) then
				Granted += 1
			end
		end
		InFlight[Player] = nil
		ToastsService:SpawnNotification(string.format("Granted %d tile(s)", Granted), 4,
			Color3.fromRGB(60, 161, 255), Player)
		return true, Granted
	end

	if Argument == "mushroom" then
		return ExpandUpTo(Player, "Mystical Forest")
	end
	if Argument == "autumn" then
		return ExpandUpTo(Player, "Autumn Heights")
	end
	local UpTo = Argument:match("^to%s+(.+)$")
	if UpTo then
		return ExpandUpTo(Player, UpTo)
	end

	-- THE WHOLE ISLAND. Biome by biome in order, so the grant reads the way the island is played; the
	-- two together cover every tile template (126 at v3.9.238). Same periodic yield as the biome path -
	-- this is nearly twice as many clones.
	if Argument == "all" then
		InFlight[Player] = true
		local Granted, Seen = 0, 0
		for _, Name in ipairs(BiomeConfig.Order or {}) do
			for _, Coords in ipairs(BiomeUtils.GetPlotsInBiome(Name)) do
				if not Player.Parent then
					InFlight[Player] = nil
					return false, "Left"
				end
				if PlotService.GrantPlot(Player, Coords) then
					Granted += 1
				end
				Seen += 1
				if Seen % 5 == 0 then
					task.wait()
				end
			end
		end
		InFlight[Player] = nil
		ToastsService:SpawnNotification(string.format("Expanded the whole island: %d new plots", Granted), 4,
			Color3.fromRGB(60, 161, 255), Player)
		return true, Granted
	end

	local StopShort = Argument == "gate"
	local Biome = BiomeConfig.Order and BiomeConfig.Order[1] or "Grasslands"

	-- A biome name, matched case-insensitively so "mystical forest" works.
	if Argument ~= "" and not StopShort then
		for _, Name in ipairs(BiomeConfig.Order or {}) do
			if Name:lower() == Argument then
				Biome = Name
				break
			end
		end
	end

	local MegaTreePlot = (BiomeConfig.MegaTreePlots or {})[Biome]
	local Plots = BiomeUtils.GetPlotsInBiome(Biome)
	if #Plots == 0 then
		return false, "NoPlots"
	end

	InFlight[Player] = true

	local Granted = 0
	for Index, Coords in ipairs(Plots) do
		if not (StopShort and Coords == MegaTreePlot) then
			if PlotService.GrantPlot(Player, Coords) then
				Granted += 1
			end
		end

		-- Yielded periodically. Cloning seventy tiles in one frame stalls the server long enough to be
		-- mistaken for a freeze, which is exactly the confusion this command is meant to avoid.
		if Index % 5 == 0 then
			task.wait()
		end
	end

	InFlight[Player] = nil

	local Message = string.format("Expanded %s: %d new plots%s", Biome, Granted,
		StopShort and " (Mega Tree plot left locked)" or "")
	ToastsService:SpawnNotification(Message, 4, Color3.fromRGB(60, 161, 255), Player)

	return true, Granted
end

function ExpandIslandService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("ExpandIsland")

	Remote.OnServerEvent:Connect(function(Player, Argument)
		local Ok, Result = ExpandIslandService.Expand(Player, Argument)
		if not Ok then
			warn(string.format("ExpandIslandService: refused for %s (%s)", Player.Name, tostring(Result)))
		end
	end)

	Players.PlayerRemoving:Connect(function(Player)
		InFlight[Player] = nil
	end)
end

return ExpandIslandService
