-- DangerZoneDebugController.lua
-- Client half of the /danger-zone-debug developer command.
--
-- Forwards the chat command to the server and NOTHING ELSE. It does not check who is allowed to run
-- it, because a client-side check is decoration - DangerZoneDebugService re-checks every request, so
-- firing the remote by hand gets exactly the same answer as typing the command.
--
-- The TextChatCommand instance is AUTHORED under TextChatService, not created here. Building it at
-- runtime from the client would only exist for the client that built it, and from the server would
-- race the first message typed.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local DangerZoneDebugConfig = require(ReplicatedStorage:WaitForChild("Shared")
	:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("DangerZoneDebugConfig"))

local DangerZoneDebugController = {}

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
	return Argument ~= "" and string.lower(Argument) or nil
end

-- nil means TOGGLE. An unrecognised word is also a toggle rather than an error: the command's whole
-- job is one bit, and refusing to flip it over a typo would be worse than flipping it.
local function ParseState(Argument)
	if not Argument then
		return nil
	end

	for _, Word in ipairs(DangerZoneDebugConfig.OnWords or {}) do
		if Argument == Word then
			return true
		end
	end
	for _, Word in ipairs(DangerZoneDebugConfig.OffWords or {}) do
		if Argument == Word then
			return false
		end
	end

	return nil
end

function DangerZoneDebugController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if DangerZoneDebugConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Command = TextChatService:WaitForChild("DangerZoneDebugCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("DangerZoneDebugController: TextChatService.DangerZoneDebugCommand is missing - "
				.. tostring(DangerZoneDebugConfig.PrimaryAlias) .. " will do nothing.")
			return
		end

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("DangerZoneDebug")

		Command.Triggered:Connect(function(_TextSource, UnfilteredText)
			Remote:FireServer(ParseState(ParseArgument(UnfilteredText)))
		end)
	end)
end

return DangerZoneDebugController
