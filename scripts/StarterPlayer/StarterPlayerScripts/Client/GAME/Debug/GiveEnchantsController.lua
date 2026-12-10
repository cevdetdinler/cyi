-- GiveEnchantsController.luau
-- Client half of the /enchants developer command. Forwards and decides nothing: access and granting
-- live on the server (GiveEnchantsService).
--
-- API:
--   GiveEnchantsController.Start()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local GiveEnchantsController = {}

local IsStarted = false

function GiveEnchantsController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Command = TextChatService:WaitForChild("GiveEnchantsCommand", 10)
		if not Command or not Command:IsA("TextChatCommand") then
			warn("GiveEnchantsController: TextChatService.GiveEnchantsCommand is missing - /enchants will do nothing.")
			return
		end

		local Remote = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("GiveEnchants")
		Command.Triggered:Connect(function()
			Remote:FireServer()
		end)
	end)
end

return GiveEnchantsController
