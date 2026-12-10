local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Modules = ReplicatedStorage:WaitForChild("Modules")
local Client = Modules:WaitForChild("Client")
local LocalizationService = game:GetService("LocalizationService")


local DataStore = require(Client:WaitForChild("LocalDataStore")):Get()
local Format = require(Modules:WaitForChild("Format"))

local Communication = ReplicatedStorage:WaitForChild("Communication")
local Plr = Players.LocalPlayer

local SoundService = game:GetService("SoundService")
local SFX = SoundService:WaitForChild("SFX")

local TweenService = game:GetService("TweenService")
local PlayerGui = Plr:WaitForChild("PlayerGui")
local Main = PlayerGui:WaitForChild("Main")
local MenuHandler = require(Main:WaitForChild("MenuHandler"))

local Inner = script.Parent:WaitForChild("Inner")

local Yes = Inner:WaitForChild("Continue")
local No = Inner:WaitForChild("Cancel")

MenuHandler.ButtonColor(Yes,4)
MenuHandler.ButtonColor(No,2)

MenuHandler.Buttonize(Yes.ActualButton,Yes)
MenuHandler.Buttonize(No.ActualButton,No)



local Callback = Instance.new("BindableEvent")

Yes.ActualButton.MouseButton1Click:Connect(function()
	Callback:Fire(true)
end)
No.ActualButton.MouseButton1Click:Connect(function()
	Callback:Fire(false)
end)


Communication.Confirmation.OnInvoke = function(Text,UI)
	Inner.Content.Text = Text
	MenuHandler.OpenUI(script.Parent)
	local Response = Callback.Event:Wait()
	if UI then
		MenuHandler.OpenUI(UI)
	else
		MenuHandler.CloseUI(script.Parent)
	end
	return Response
end