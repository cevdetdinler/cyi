-- ShowPathsService.lua
-- Server half of the /show-paths developer command.
--
-- Flips the workspace attribute Shared.GAME.Workers.PathAgent reads when it draws, so every rig picks
-- the change up on its NEXT route rather than needing a restart or a per-service hook. Turning it off
-- also clears the folder, or the last route each rig drew would hang over the island for ever.
--
-- SERVER-SIDE ON PURPOSE, even though this only draws: the parts have to exist on the server to be
-- seen by everyone, and the gate belongs where the other two commands keep theirs.
--
-- ACCESS IS CHECKED HERE, NOT IN THE CONTROLLER. The client half only forwards a chat command; firing
-- the remote by hand gets the same answer as typing it.
--
-- API:
--   ShowPathsService.Start()
--   ShowPathsService.Set(Player, Enabled?, Target?) -> boolean Ok, boolean|string StateOrReason
--
-- PER ISLAND (v3.9.210, Marc: "make the show path specific for an island"). Target:
--   nil        the caller's OWN island
--   "all"      every island - the old workspace-wide switch
--   <name>     the island of the player whose Name or DisplayName starts with it (case-insensitive)
-- The island switch is the same attribute set on the PLOT FOLDER; PathAgent draws a rig when any of its
-- ancestors carries it, into PathAgentVisuals.<plot name>. "off" with no target turns EVERYTHING off.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ShowPathsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("ShowPathsConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local ShowPathsService = {}

local IsStarted = false
local LastUseClock = {}

function ShowPathsService.IsAllowed(Player)
	if ShowPathsConfig.Enabled == false then
		return false, "Disabled"
	end

	if ShowPathsConfig.StudioAlwaysAllowed ~= false and RunService:IsStudio() then
		return true
	end

	local Allowed = ShowPathsConfig.AllowedUserIds
	if type(Allowed) == "table" and table.find(Allowed, Player.UserId) then
		return true
	end

	return false, "NotAllowed"
end

local function ClearDrawings(SubName)
	local Folder = workspace:FindFirstChild(ShowPathsConfig.FolderName or "PathAgentVisuals")
	if not Folder then
		return
	end
	if SubName then
		local Sub = Folder:FindFirstChild(SubName)
		if Sub then
			Sub:Destroy()
		end
	else
		Folder:Destroy()
	end
end

local function GetPlots()
	local GameWorld = workspace:FindFirstChild("GAME")
	return GameWorld and GameWorld:FindFirstChild("Plots")
end

-- The island a Target names, and the owner's display name for the toast.
local function ResolveIsland(Player, Target)
	local Plots = GetPlots()
	if not Plots then
		return nil
	end
	if Target == nil or Target == "" or Target == "me" then
		return Plots:FindFirstChild(Player.Name), Player.DisplayName
	end
	Target = string.lower(Target)
	for _, Other in ipairs(Players:GetPlayers()) do
		if string.sub(string.lower(Other.Name), 1, #Target) == Target
			or string.sub(string.lower(Other.DisplayName), 1, #Target) == Target then
			return Plots:FindFirstChild(Other.Name), Other.DisplayName
		end
	end
	return nil
end

local function Toast(Player, Message, Colour)
	ToastsService:SpawnNotification(Message, ShowPathsConfig.ToastSeconds or 3, Colour, Player)
end

-- Enabled nil means TOGGLE, which is what a bare "/show-paths" sends.
function ShowPathsService.Set(Player, Enabled, Target)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false, "BadPlayer"
	end

	local Allowed, DeniedReason = ShowPathsService.IsAllowed(Player)
	if not Allowed then
		return false, DeniedReason
	end

	local Now = os.clock()
	local Last = LastUseClock[Player]
	if Last and Now - Last < (tonumber(ShowPathsConfig.DebounceSeconds) or 0.5) then
		return false, "Debounced"
	end
	LastUseClock[Player] = Now

	local Attribute = ShowPathsConfig.Attribute or "PathAgentVisualize"
	local OnMessage = ShowPathsConfig.ToastOnMessage or "Worker paths: ON"
	local OffMessage = ShowPathsConfig.ToastOffMessage or "Worker paths: OFF"

	-- "off" with no island named: everything off, every island, the workspace switch, all drawings.
	if Enabled == false and (Target == nil or Target == "") then
		workspace:SetAttribute(Attribute, false)
		local Plots = GetPlots()
		for _, Plot in ipairs(Plots and Plots:GetChildren() or {}) do
			if Plot:GetAttribute(Attribute) ~= nil then
				Plot:SetAttribute(Attribute, nil)
			end
		end
		ClearDrawings()
		Toast(Player, OffMessage .. " (all islands)", ShowPathsConfig.ToastOffColor)
		return true, false
	end

	-- EVERY ISLAND - the original behaviour.
	if Target == "all" then
		local State = Enabled
		if State == nil then
			State = not (workspace:GetAttribute(Attribute) == true)
		end
		workspace:SetAttribute(Attribute, State)
		if not State then
			ClearDrawings("_All")
		end
		Toast(Player, (State and OnMessage or OffMessage) .. " (all islands)",
			State and ShowPathsConfig.ToastOnColor or ShowPathsConfig.ToastOffColor)
		return true, State
	end

	-- ONE ISLAND.
	local Plot, OwnerName = ResolveIsland(Player, Target)
	if not Plot then
		Toast(Player, "No island found for " .. tostring(Target or Player.Name), ShowPathsConfig.ToastDeniedColor)
		return false, "NoIsland"
	end

	local State = Enabled
	if State == nil then
		State = not (Plot:GetAttribute(Attribute) == true)
	end
	Plot:SetAttribute(Attribute, State or nil)

	-- Cleared on the way OFF only. On the way on, each rig draws itself when it next routes.
	if not State then
		ClearDrawings(Plot.Name)
	end

	if ShowPathsConfig.LogToOutput ~= false then
		print(("ShowPathsService: %s set worker path drawing %s for %s's island")
			:format(Player.Name, State and "ON" or "OFF", Plot.Name))
	end

	Toast(Player, (State and OnMessage or OffMessage) .. " (" .. tostring(OwnerName) .. "'s island)",
		State and ShowPathsConfig.ToastOnColor or ShowPathsConfig.ToastOffColor)

	return true, State
end

function ShowPathsService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	-- Never left on across a server start: drawing is a debugging state, and a fresh server that came up
	-- covered in neon would be baffling.
	workspace:SetAttribute(ShowPathsConfig.Attribute or "PathAgentVisualize", false)
	ClearDrawings()

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local DebugCommunication = Communication:WaitForChild("GAME"):WaitForChild("Debug")
	local Remote = DebugCommunication:WaitForChild("ShowPaths")

	Remote.OnServerEvent:Connect(function(Player, Requested, Target)
		-- Only ever nil or a boolean reaches Set; anything else a client sends is treated as a toggle.
		local Enabled = nil
		if typeof(Requested) == "boolean" then
			Enabled = Requested
		end
		-- A short plain string, or nothing.
		if type(Target) ~= "string" or #Target > 40 then
			Target = nil
		end

		local Success, Reason = ShowPathsService.Set(Player, Enabled, Target)

		-- Only a REFUSED request says so. A debounced one is the player's own second press.
		if not Success and Reason == "NotAllowed" then
			ToastsService:SpawnNotification(
				ShowPathsConfig.ToastDeniedMessage or "You can't use that command",
				ShowPathsConfig.ToastSeconds or 3,
				ShowPathsConfig.ToastDeniedColor,
				Player
			)
		end
	end)

	Players.PlayerRemoving:Connect(function(Player)
		LastUseClock[Player] = nil
	end)
end

return ShowPathsService
