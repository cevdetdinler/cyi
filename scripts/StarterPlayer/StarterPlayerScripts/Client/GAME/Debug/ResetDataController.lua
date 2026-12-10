-- ResetDataController.lua
-- Client half of the /reset-data developer command.
--
-- Forwards the chat command to the server and NOTHING ELSE. It does not check who is allowed to run
-- it, because a client-side check is decoration - ResetDataService re-checks every request, so firing
-- the remote by hand gets exactly the same answer as typing the command.
--
-- The TextChatCommand instance is AUTHORED under TextChatService, not created here. Building it at
-- runtime from the client would only exist for the client that built it, and building it from the
-- server would race the first message typed.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local ResetDataConfig = require(ReplicatedStorage:WaitForChild("Shared")
	:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("ResetDataConfig"))

local ResetDataController = {}

local IsStarted = false

function ResetDataController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if ResetDataConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Command = TextChatService:WaitForChild("ResetDataCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("ResetDataController: TextChatService.ResetDataCommand is missing - "
				.. ResetDataConfig.PrimaryAlias .. " will do nothing.")
			return
		end

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local ResetRemote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("ResetData")

		Command.Triggered:Connect(function()
			ResetRemote:FireServer()
		end)
	end)
end

return ResetDataController
