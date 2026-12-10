-- GroupRewardDebugController.luau
-- Client half of the /group-daily developer command.
--
-- Forwards the keypress and nothing else. GroupRewardService re-checks access on every request, so
-- firing the remote by hand gets exactly the same answer as typing the command.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local GroupRewardDebugController = {}

local IsStarted = false

function GroupRewardDebugController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Command = TextChatService:WaitForChild("GroupDailyCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("GroupRewardDebugController: TextChatService.GroupDailyCommand is missing - "
				.. "/group-daily will do nothing.")
			return
		end

		local Remote = ReplicatedStorage:WaitForChild("Communication")
			:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("GroupReward")

		Command.Triggered:Connect(function()
			Remote:FireServer()
		end)
	end)
end

return GroupRewardDebugController
