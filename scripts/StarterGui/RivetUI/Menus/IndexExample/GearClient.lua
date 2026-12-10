local ReplicatedFirst = game:GetService("ReplicatedFirst")
local Players = game:GetService("Players")
local Plr = Players.LocalPlayer
local RunService = game:GetService("RunService")


local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Modules = ReplicatedStorage:WaitForChild("Modules")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")

local Format = require(Modules:WaitForChild("Format"))

local Communication = ReplicatedStorage:WaitForChild("Communication")
local DataStore = require(ReplicatedStorage.Modules.Client.LocalDataStore):Get()
local ItemData = require(ReplicatedStorage.Modules.ItemData)
local Balancer = require(ReplicatedStorage.Modules.Balancer)
local SoundService = game:GetService("SoundService")
local Notification = require(ReplicatedStorage.Modules.Notification)
local Input = require(ReplicatedStorage.Modules.Client.Input)
local LocalMarketModule = require(ReplicatedStorage.Modules.Client.LocalMarketModule)
local UserInputService = game:GetService("UserInputService")
local InventoryUtil = require(ReplicatedStorage.Modules.Client.InventoryUtil)


local SFX = SoundService:WaitForChild("SFX")

local PlayerGui = Plr:WaitForChild("PlayerGui")
local Main = PlayerGui:WaitForChild("Main")
local MenuHandler = require(Main:WaitForChild("MenuHandler"))

local Camera = workspace.CurrentCamera


local Inner = script.Parent:WaitForChild("Inner")

local Hold = Inner:WaitForChild("ScrollingFrame"):WaitForChild("Hold")
for Name,Data in pairs(ItemData.Items) do
	if not Data.IsGear then continue end
	local Tab = Hold.Example:Clone()
	Tab.Parent = Hold
	Tab.Name = Name
	Tab.LayoutOrder = Data.Cost
	Tab.Rarity.Text = Data.Rarity
	
	local RarityData = ItemData.RarityGradients[Data.Rarity]
	Tab.UIGradient.Color = RarityData.Gradient
	Tab.UIStroke.Color = RarityData.Color
	Tab.Rarity.UIGradient.Color = RarityData.Gradient
	Tab.Rarity.UIStroke.Color = RarityData.Color
	Tab.Visible = true
	Tab.Title.Text = Name
	Tab.Desc.Text = Data.Desc
	Tab.Icon.Image = Data.Icon
	Tab.Locked.Info.Text = "Rebirth "..Data.Rebirth.." Required"
	local Buy = Tab:WaitForChild("Buy")
	MenuHandler.Buttonize(Buy.ActualButton,Buy)
	Buy.TextLabel.Text = "$"..Format.AddCommas(Data.Cost)
	
	Buy.ActualButton.MouseButton1Click:Connect(function()
		if InventoryUtil.HasItem(Name,1) then
			Notification:SpawnNotification("You own this!",4,Color3.fromRGB(255, 255, 255))
		else
			if DataStore:Get("Rebirth") < Data.Rebirth then
				Notification:SpawnNotification("Locked",4,Color3.fromRGB(255, 255, 255))
				return
			end
			if DataStore:Get("Cash") >= Data.Cost then
				Communication.BuyGear:FireServer(Name)
			else
				local Product = Balancer.GetCashProduct(Data.Cost,DataStore:Get("Rebirth"))
				LocalMarketModule.PromptProduct(Product)
			end
		end
	end)
end

local function SyncWeapons()
	for _,Tab in pairs(Hold:GetChildren()) do
		if Tab:IsA("Frame") and Tab.Name ~= "Example" then
			local Name = Tab.Name
		
			local Buy = Tab:WaitForChild("Buy")
			
			local Has = InventoryUtil.HasItem(Name,1)
			
			local Cash = DataStore:Get("Cash")
			local Data = ItemData.Items[Name]
			
			local Rebirth = DataStore:Get("Rebirth")
			Tab.Locked.Visible = Rebirth < Data.Rebirth			
			
			MenuHandler.ButtonColor(Buy,((Cash >= Data.Cost) and not Has) and 1 or 2)
			if Has then
				Buy.TextLabel.Text = "Owned"
			else
				Buy.TextLabel.Text = "$"..Format.AddCommas(Data.Cost)
			end
		end
	end
end

DataStore:BindToUpdate("Inventory"):Connect(SyncWeapons)
DataStore:BindToUpdate("Cash"):Connect(SyncWeapons)
DataStore:BindToUpdate("Rebirth"):Connect(SyncWeapons)
pcall(SyncWeapons)