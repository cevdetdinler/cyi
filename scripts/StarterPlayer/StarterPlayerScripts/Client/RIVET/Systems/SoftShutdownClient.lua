-- SoftShutdownClient.client.lua
-- Shows the restart UI and handles the teleport round-trip during soft shutdown.

local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MasterConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("MasterConfig"))

if MasterConfig.Systems.SoftShutdown ~= true then
	return
end

local StartRemote = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("SoftShutdown"):WaitForChild("Start")
local CreateSoftShutdownGui = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("SoftShutdownGuiFactory"))

TeleportService.LocalPlayerArrivedFromTeleport:Connect(function(Gui, Data)
	if Data and Data.IsTemporaryServer then
		Gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui", 10 ^ 99)
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, false)
		task.wait(5)
		TeleportService:Teleport(Data.PlaceId, Players.LocalPlayer, nil, Gui)
	else
		if Gui and Gui.Name == "SoftShutdownGui" then
			Gui:Destroy()
		end
	end
end)

StartRemote.OnClientEvent:Connect(function()
	local Gui, Background = CreateSoftShutdownGui()
	Background.BackgroundTransparency = 0.5
	Gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	task.wait(1)

	local Start = tick()
	local Time = 0.3
	while tick() - Start < Time do
		local Ratio = (tick() - Start) / Time
		Background.BackgroundTransparency = 0.5 * (1 - Ratio)
		RunService.RenderStepped:Wait()
	end
	Background.BackgroundTransparency = 0
end)
