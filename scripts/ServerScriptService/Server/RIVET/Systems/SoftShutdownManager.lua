-- SoftShutdownManager.lua
-- Performs a soft shutdown by moving players through a reserved server.

local Players = game:GetService("Players")
local TeleportService = game:GetService("TeleportService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Communication = ReplicatedStorage:WaitForChild("Communication")
local GameCommunication = Communication:WaitForChild("GAME"):WaitForChild("SoftShutdown")
local StartRemote = GameCommunication:WaitForChild("Start")

local CreateSoftShutdownGui = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("SoftShutdownGuiFactory"))

local SoftShutdownManager = {}

function SoftShutdownManager.Start()
	if game.VIPServerId ~= "" and game.VIPServerOwnerId == 0 then
		return
	end

	game:BindToClose(function()
		if #Players:GetPlayers() == 0 or game.JobId == "" then
			return
		end

		StartRemote:FireAllClients(true)
		task.wait(2)

		local ReservedServerCode = TeleportService:ReserveServer(game.PlaceId)
		local ScreenGui = CreateSoftShutdownGui()

		local function TeleportPlayer(Player)
			TeleportService:TeleportToPrivateServer(
				game.PlaceId,
				ReservedServerCode,
				{ Player },
				nil,
				{ IsTemporaryServer = true, PlaceId = game.PlaceId },
				ScreenGui
			)
		end

		for _, Player in ipairs(Players:GetPlayers()) do
			TeleportPlayer(Player)
		end

		Players.PlayerAdded:Connect(TeleportPlayer)
		while #Players:GetPlayers() > 0 do
			task.wait()
		end
	end)
end

return SoftShutdownManager
