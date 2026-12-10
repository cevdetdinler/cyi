-- DevModeController.luau
-- Client half of the /dev developer command.
--
-- Forwards the chat line and NOTHING ELSE. It checks nothing: DevModeService re-checks every
-- request, so firing the remote by hand gets exactly the same answer as typing the command.
--
-- IT DOES NOT SET THE STATE. The attribute that carries dev mode is written on the SERVER and
-- replicates down; a client that sets it on itself changes nothing the server can see, so the most
-- an exploiter gets out of this file is a price label that lies to them while the server charges
-- the real amount.
--
-- The TextChatCommand instance is AUTHORED under TextChatService, matching the other debug commands.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local DevModeController = {}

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

function DevModeController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Command = TextChatService:WaitForChild("DevModeCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("DevModeController: TextChatService.DevModeCommand is missing - "
				.. "/dev will do nothing.")
			return
		end

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("DevMode")

		Command.Triggered:Connect(function(_TextSource, UnfilteredText)
			Remote:FireServer(ParseArgument(UnfilteredText))
		end)
	end)
end

return DevModeController
