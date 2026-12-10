-- RainbowDebugController.luau
-- Client half of /rainbow. Forwards the keypress; the server re-checks access.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local RainbowDebugController = {}

local IsStarted = false

function RainbowDebugController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Command = TextChatService:WaitForChild("RainbowCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("RainbowDebugController: TextChatService.RainbowCommand is missing - /rainbow will do nothing.")
			return
		end

		local Remote = ReplicatedStorage:WaitForChild("Communication")
			:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("RainbowNodes")

		Command.Triggered:Connect(function()
			Remote:FireServer()
		end)
	end)
end

return RainbowDebugController
