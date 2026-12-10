-- CreativeModeController.luau
-- Client half of the /creative developer command.
--
--   /creative <username>        give that player unlimited everything for this session
--   /creative <username> off    take it back
--   /creative                   toggle it on yourself
--
-- Forwards the chat line and NOTHING ELSE. It checks nothing: CreativeModeService re-checks every
-- request, so firing the remote by hand gets exactly the same answer as typing the command.
--
-- IT DOES NOT SET THE STATE. The attribute that carries creative mode is written on the SERVER and
-- replicates down; a client that sets it on itself changes nothing, because every cost check that
-- reads it runs server-side in InventoryService.
--
-- The TextChatCommand instance is AUTHORED under TextChatService, matching the other debug commands.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local CreativeModeController = {}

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

function CreativeModeController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Command = TextChatService:WaitForChild("CreativeModeCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("CreativeModeController: TextChatService.CreativeModeCommand is missing - "
				.. "/creative will do nothing.")
			return
		end

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("CreativeMode")

		Command.Triggered:Connect(function(_TextSource, UnfilteredText)
			Remote:FireServer(ParseArgument(UnfilteredText))
		end)
	end)
end

return CreativeModeController
