-- MagicEventDebugService.luau
-- Server half of the /magic-event developer command.
--
-- Spawns or ends the Magic Mega Tree event on demand, so the rise, the sky, the rumble, the kill and
-- the sink can be watched without waiting for the schedule.
--
-- IT OWNS NO EVENT LOGIC. Both paths set a flag that MagicEventService's own window poll reads, so a
-- commanded event runs down exactly the same code a scheduled one does. A debug command that raised
-- the island itself would be testing the debug command rather than the event.
--
-- ACCESS IS CHECKED HERE, not in the controller, matching ExpandIslandService: the client half only
-- forwards a chat line, so firing the remote by hand gets the same answer.
--
-- API:
--   MagicEventDebugService.Start()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local SpawnPowerupsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("SpawnPowerupsConfig"))

local GameFolder = script:FindFirstAncestor("GAME")
local MagicEventService = require(GameFolder:WaitForChild("World"):WaitForChild("MagicEventService"))

local MagicEventDebugService = {}

local IsStarted = false

-- Reuses the powerup command's allow list rather than adding a second one to keep in step, the same
-- call ExpandIslandService makes and for the same reason.
--
-- AND ITS Enabled SWITCH WITH IT [v3.9.107] - see the note in ExpandIslandService. Borrowing the list
-- without the switch left this command running after SpawnPowerupsConfig.Enabled was turned off.
function MagicEventDebugService.IsAllowed(Player)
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
--   (none) / spawn   raise the island and start a fresh fight now
--   stop / end       run the window-shut path, sinking it
function MagicEventDebugService.Run(Player, Argument)
	local Allowed, Reason = MagicEventDebugService.IsAllowed(Player)
	if not Allowed then
		return false, Reason
	end

	local Word = type(Argument) == "string" and Argument:lower() or ""

	if Word == "stop" or Word == "end" or Word == "despawn" then
		local Ok, Why = MagicEventService.DebugDespawn()
		return Ok, Ok and "Ending the event" or Why
	end

	local Ok, Why = MagicEventService.DebugSpawn()
	return Ok, Ok and "Spawning the event" or Why
end

function MagicEventDebugService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("MagicEvent")

	Remote.OnServerEvent:Connect(function(Player, Argument)
		local Ok, Message = MagicEventDebugService.Run(Player, Argument)

		-- Answered either way. A command that silently does nothing is indistinguishable from one that
		-- is broken, which is how ten minutes go missing.
		pcall(function()
			ToastsService:SpawnNotification(
				string.format("[magic-event] %s", tostring(Message)),
				4,
				nil,
				Player
			)
		end)

		if not Ok then
			warn(string.format("[MagicEventDebugService] %s -> %s", Player.Name, tostring(Message)))
		end
	end)
end

return MagicEventDebugService
