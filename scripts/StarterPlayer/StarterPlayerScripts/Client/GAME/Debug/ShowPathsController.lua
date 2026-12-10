-- ShowPathsController.lua
-- Client half of the /show-paths developer command.
--
-- Forwards the chat command to the server and NOTHING ELSE. It does not check who is allowed to run
-- it, because a client-side check is decoration - ShowPathsService re-checks every request, so firing
-- the remote by hand gets exactly the same answer as typing the command.
--
-- The TextChatCommand instance is AUTHORED under TextChatService, not created here. Building it at
-- runtime from the client would only exist for the client that built it, and from the server would
-- race the first message typed.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local ShowPathsConfig = require(ReplicatedStorage:WaitForChild("Shared")
	:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("ShowPathsConfig"))

local ShowPathsController = {}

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

	for _, Word in ipairs(ShowPathsConfig.OnWords or {}) do
		if Argument == Word then
			return true
		end
	end
	for _, Word in ipairs(ShowPathsConfig.OffWords or {}) do
		if Argument == Word then
			return false
		end
	end

	return nil
end

function ShowPathsController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if ShowPathsConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Command = TextChatService:WaitForChild("ShowPathsCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("ShowPathsController: TextChatService.ShowPathsCommand is missing - "
				.. tostring(ShowPathsConfig.PrimaryAlias) .. " will do nothing.")
			return
		end

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("ShowPaths")

		-- PER ISLAND (v3.9.210). Each word after the command is either an on/off word or the island to act
		-- on - "all", or a player's name/display name (prefix is enough). Nothing named = your own island.
		--   /show-paths            toggle your island      /show-paths off     everything off
		--   /show-paths krit       toggle their island     /show-paths all on  every island
		Command.Triggered:Connect(function(_TextSource, UnfilteredText)
			local State, Target = nil, nil
			for Word in string.gmatch(ParseArgument(UnfilteredText) or "", "%S+") do
				local AsState = ParseState(Word)
				if AsState ~= nil then
					State = AsState
				else
					Target = Word
				end
			end
			Remote:FireServer(State, Target)
		end)
	end)
end

return ShowPathsController
