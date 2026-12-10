-- MeteorEventDebugService.luau
-- Server half of the /meteor-event developer command.
--
-- IT OWNS NO EVENT LOGIC. Both paths set a flag MeteorEventService's own window poll reads, so a
-- commanded shower runs down exactly the same code a scheduled one does. A debug command that started
-- the event itself would be testing the debug command rather than the event.
--
-- ACCESS IS CHECKED HERE, not in the controller: the client half only forwards a chat line, so firing
-- the remote by hand gets the same answer.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local SpawnPowerupsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("SpawnPowerupsConfig"))

local GameFolder = script:FindFirstAncestor("GAME")
local MeteorEventService = require(GameFolder:WaitForChild("World"):WaitForChild("MeteorEventService"))

local MeteorEventDebugService = {}

local IsStarted = false

-- Reuses the powerup command's allow list rather than adding a second one to keep in step.
--
-- AND ITS Enabled SWITCH WITH IT [v3.9.107] - see the note in ExpandIslandService. Borrowing the list
-- without the switch left this command running after SpawnPowerupsConfig.Enabled was turned off.
function MeteorEventDebugService.IsAllowed(Player)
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

function MeteorEventDebugService.Run(Player, Argument)
	local Allowed, Reason = MeteorEventDebugService.IsAllowed(Player)
	if not Allowed then
		return false, Reason
	end

	local Word = type(Argument) == "string" and Argument:lower() or ""

	if Word == "stop" or Word == "end" or Word == "despawn" then
		local Ok, Why = MeteorEventService.DebugDespawn()
		return Ok, Ok and "Ending the shower" or Why
	end

	local Ok, Why = MeteorEventService.DebugSpawn()
	return Ok, Ok and "Starting the shower" or Why
end

function MeteorEventDebugService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("MeteorEvent")

	Remote.OnServerEvent:Connect(function(Player, Argument)
		local Ok, Message = MeteorEventDebugService.Run(Player, Argument)

		-- Answered either way. A command that silently does nothing is indistinguishable from a broken
		-- one, which is how ten minutes go missing.
		pcall(function()
			ToastsService:SpawnNotification(string.format("[meteor-event] %s", tostring(Message)), 4, nil, Player)
		end)

		if not Ok then
			warn(string.format("[MeteorEventDebugService] %s -> %s", Player.Name, tostring(Message)))
		end
	end)
end

return MeteorEventDebugService
