-- TutorialDebugController.luau
-- /tutorial <step>  jumps the onboarding tutorial to a step, by number or by Id.
-- /tutorial off     stops it.
--
--   /tutorial 11          -- straight to "Unlock a stone plot"
--   /tutorial HireMiner   -- same thing by name
--   /tutorial off
--
-- CLIENT ONLY, AND DELIBERATELY UNGATED, which is the opposite of every other debug command here.
--
-- The others fire a remote because they change the world or the save; this one re-runs an overlay on
-- one screen. The server still owns TutorialStep and TutorialService.SetStep only ever moves it
-- FORWARD, so the worst a player can do with this is finish their own onboarding early - which the
-- Skip button already offers them in one tap, and which pays nothing.
--
-- Without it, testing step eleven means playing the first ten.

local TextChatService = game:GetService("TextChatService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local TutorialDebugController = {}

local IsStarted = false
local DebugRemote = nil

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

function TutorialDebugController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Command = TextChatService:WaitForChild("TutorialCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("TutorialDebugController: TextChatService.TutorialCommand is missing - /tutorial will do nothing.")
			return
		end

		local TutorialController = require(script.Parent.Parent:WaitForChild("Tutorial"):WaitForChild("TutorialController"))

		-- The server half. It does not walk steps - it flips the flag the event services read, so a
		-- jumped-to step behaves like really being in the tutorial (no meteors, no boss bar) instead of
		-- only looking like it on screen.
		local Communication = ReplicatedStorage:WaitForChild("Communication", 20)
		local GameFolder = Communication and Communication:FindFirstChild("GAME")
		local DebugFolder = GameFolder and GameFolder:FindFirstChild("Debug")
		DebugRemote = DebugFolder and DebugFolder:FindFirstChild("Tutorial")

		Command.Triggered:Connect(function(_TextSource, UnfilteredText)
			local Argument = ParseArgument(UnfilteredText)

			if DebugRemote then
				DebugRemote:FireServer(Argument)
			end

			if not Argument or Argument:lower() == "off" or Argument:lower() == "stop" then
				TutorialController.Stop()
				return
			end

			local Ok, Reason = TutorialController.Jump(Argument)
			if not Ok then
				warn("[Tutorial] " .. tostring(Reason) .. ": " .. tostring(Argument))
			end
		end)
	end)
end

return TutorialDebugController
