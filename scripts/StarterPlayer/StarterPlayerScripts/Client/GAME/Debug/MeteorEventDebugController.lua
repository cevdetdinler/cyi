-- MeteorEventDebugController.luau
-- Client half of the /meteor-event developer command.
--
-- Forwards the chat line and NOTHING ELSE. It checks nothing: MeteorEventDebugService re-checks every
-- request, so firing the remote by hand gets exactly the same answer as typing the command.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local MeteorEventDebugController = {}

local IsStarted = false

-- Triggered hands over the whole typed line, alias included, so the argument is whatever follows the
-- first word. Split on whitespace rather than matching the alias, since the message arrives under
-- whichever alias was typed.
local function ParseArgument(Text)
	if type(Text) ~= "string" then
		return nil
	end

	local Argument = Text:match("^%s*%S+%s+(.*)$")
	if not Argument then
		return nil
	end

	Argument = Argument:match("^%s*(.-)%s*$")
	return Argument ~= "" and Argument or nil
end

function MeteorEventDebugController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Command = TextChatService:WaitForChild("MeteorEventCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("MeteorEventDebugController: TextChatService.MeteorEventCommand is missing - "
				.. "/meteor-event will do nothing.")
			return
		end

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("MeteorEvent")

		Command.Triggered:Connect(function(_TextSource, UnfilteredText)
			Remote:FireServer(ParseArgument(UnfilteredText))
		end)
	end)
end

return MeteorEventDebugController
