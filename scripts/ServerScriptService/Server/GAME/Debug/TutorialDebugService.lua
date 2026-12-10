-- TutorialDebugService.luau
-- Server half of the /tutorial developer command.
--
-- IT OWNS NO TUTORIAL LOGIC. The client walks the steps; this only flips the server's in-memory
-- "is this player being onboarded" flag, which is what the event services read.
--
-- WHY IT EXISTS AT ALL: TutorialStep is deliberately monotonic, so a profile that has finished can
-- never re-enter the tutorial through any supported path. Without this, checking that events really
-- are suppressed during onboarding would mean wiping a save.
--
-- ACCESS IS CHECKED HERE, not in the controller: the client half only forwards a chat line, so firing
-- the remote by hand gets the same answer.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local SpawnPowerupsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("SpawnPowerupsConfig"))

local GameFolder = script:FindFirstAncestor("GAME")
local TutorialService = require(GameFolder:WaitForChild("Progression"):WaitForChild("TutorialService"))

local TutorialDebugService = {}

local IsStarted = false

-- Reuses the powerup command's allow list rather than adding a second one to keep in step.
--
-- AND ITS Enabled SWITCH WITH IT [v3.9.107] - see the note in ExpandIslandService. Borrowing the list
-- without the switch left this command running after SpawnPowerupsConfig.Enabled was turned off.
function TutorialDebugService.IsAllowed(Player)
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

-- Argument is whatever followed /tutorial. "off" and "stop" leave the tutorial; anything else - a
-- step number or a step id - enters it, because jumping to a step should behave like being on it.
function TutorialDebugService.Run(Player, Argument)
	local Allowed, Reason = TutorialDebugService.IsAllowed(Player)
	if not Allowed then
		return false, Reason
	end

	local Word = type(Argument) == "string" and Argument:lower() or ""
	local Leaving = Word == "" or Word == "off" or Word == "stop"

	TutorialService.DebugSetInTutorial(Player, not Leaving)

	return true, Leaving and "events back on" or "events suppressed"
end

function TutorialDebugService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("Tutorial")

	Remote.OnServerEvent:Connect(function(Player, Argument)
		local Ok, Message = TutorialDebugService.Run(Player, Argument)

		-- Answered either way. A command that silently does nothing is indistinguishable from a
		-- broken one.
		pcall(function()
			ToastsService:SpawnNotification(string.format("[tutorial] %s", tostring(Message)), 4, nil, Player)
		end)

		return Ok
	end)
end

return TutorialDebugService
