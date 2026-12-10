-- SpawnPowerupsController.lua
-- Client half of the /spawn-powerups developer command.
--
-- Forwards the chat command to the server and NOTHING ELSE. It does not check who is allowed to run
-- it, and it does not validate the item name, because a client-side check is decoration -
-- SpawnPowerupsService re-checks every request, so firing the remote by hand gets exactly the same
-- answer as typing the command.
--
-- The TextChatCommand instance is AUTHORED under TextChatService, not created here. Building it at
-- runtime from the client would only exist for the client that built it, and building it from the
-- server would race the first message typed.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local SpawnPowerupsConfig = require(ReplicatedStorage:WaitForChild("Shared")
	:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("SpawnPowerupsConfig"))

local SpawnPowerupsController = {}

local IsStarted = false

-- Triggered hands over the WHOLE typed line, alias included, so the argument is whatever is left after
-- the first word. Split on the first run of whitespace rather than matching the configured aliases:
-- the message arrives under whichever alias was typed, and a mismatch between config and the authored
-- instance would otherwise silently swallow the argument.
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

function SpawnPowerupsController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if SpawnPowerupsConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Command = TextChatService:WaitForChild("SpawnPowerupsCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("SpawnPowerupsController: TextChatService.SpawnPowerupsCommand is missing - "
				.. SpawnPowerupsConfig.PrimaryAlias .. " will do nothing.")
			return
		end

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local SpawnRemote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("SpawnPowerups")

		Command.Triggered:Connect(function(_TextSource, UnfilteredText)
			SpawnRemote:FireServer(ParseArgument(UnfilteredText))
		end)
	end)
end

return SpawnPowerupsController
