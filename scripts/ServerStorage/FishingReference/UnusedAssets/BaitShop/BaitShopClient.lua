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

local Inner = script.Parent:WaitForChild("Inner")
local SoundService = game:GetService("SoundService")
local SFX = SoundService:WaitForChild("SFX")

local TweenService = game:GetService("TweenService")
local PlayerGui = Plr:WaitForChild("PlayerGui")
local Main = PlayerGui:WaitForChild("Main")
local MenuHandler = require(Main:WaitForChild("MenuHandler"))
local ItemData = require(Modules:WaitForChild("ItemData"))
local Notification = require(Modules:WaitForChild("Notification"))
local InventoryUtil = require(Client:WaitForChild("InventoryUtil"))
local LocalMarketModule = require(Client:WaitForChild("LocalMarketModule"))

local Inner = script.Parent.Inner

local LastSlot = nil
local Hold = Inner:WaitForChild("Hold") 

local function SyncShop()
	for _,v in pairs(Hold:GetChildren()) do
		if v:IsA("Frame") and v.Name ~= "Example" then
			v:Destroy()
		end
	end

	for Item,Info in pairs(ItemData.Items) do
		if Info.Type ~= "Bait" then continue end
		local Tab = Hold.Example:Clone()
		Tab.Name = Item
		Tab.Visible = true
		Tab.Icon.Image = Info.Icon
		Tab.Title.Text = Item
		Tab.Parent = Hold
		Tab.LayoutOrder = Info.Cost
		
		local Rarity = Info.Rarity
		local RarityData = ItemData.RarityGradients[Rarity]
		
		Tab.UIGradient.Color = RarityData.Gradient
		Tab.UIStroke.Color = RarityData.Color
		

		local BuyOne = Tab.One
		local BuyTen = Tab.Ten

		MenuHandler.Buttonize(BuyOne.ActualButton,BuyOne)
		MenuHandler.Buttonize(BuyTen.ActualButton,BuyTen)

		Tab.GemCost.Text = Format.ConvertNumber(Info.Cost)
		MenuHandler.ButtonColor(BuyOne,3)
		MenuHandler.ButtonColor(BuyTen,3)	
		
		BuyOne.ActualButton.MouseButton1Click:Connect(function()
			local Gems = DataStore:Get("Gems")
			if Gems >= Info.Cost then
				Communication.BuyBait:FireServer(Item,1)
				Notification:SpawnNotification("Purchased!",2.5,Color3.fromRGB(255, 255, 255))
			else
				Notification:SpawnNotification("Not enough gems!",2.5,Color3.fromRGB(255, 64, 64))
			end
		end)
		BuyTen.ActualButton.MouseButton1Click:Connect(function()
			local Gems = DataStore:Get("Gems")
			if Gems >= Info.Cost*10 then
				Communication.BuyBait:FireServer(Item,2)
				Notification:SpawnNotification("Purchased!",2.5,Color3.fromRGB(255, 255, 255))
			else
				Notification:SpawnNotification("Not enough gems!",2.5,Color3.fromRGB(255, 64, 64))
			end
		end)
	
		MenuHandler.Buttonize(Tab.Icon.ActualButton,Tab.Icon)
		MenuHandler.BindToInventoryHint(Tab.Icon.ActualButton,function()
			local List = {
				{
					Type = "Outlined",
					Text = Item
				},
				{
					Type = "Gradient",
					Text = Rarity,
					Color = RarityData.Gradient,
					OutlineColor = RarityData.Color
				},
				{
					Type = "Line"
				},
				{
					Type = "ImageValue",
					Icon = "rbxassetid://92304678987050",
					Text = Format.AddCommas(Info.LuckMult).."x"
				},
				{
					Type = "ImageValue",
					Icon = "rbxassetid://94672708726246",
					Text = Format.AddCommas(Info.SpeedMult).."x"
				}
			}
			return List
		end)
	end
end

local function SyncInfo()
	--Syncs whether or not you can afford it and also how many you own
	if not script.Parent.Visible then return end
	
	for _,v in pairs(Hold:GetChildren()) do
		if v:IsA("Frame") and v.Name ~= "Example" then
			local Item = v.Name
			local Info = ItemData.Items[Item]
			
			local Cost = Info.Cost
			
			local BuyOne = v.One
			local BuyTen = v.Ten


			local Gems = DataStore:Get("Gems")
			
			MenuHandler.ButtonColor(BuyOne,Gems >= Cost and 3 or 2)
			MenuHandler.ButtonColor(BuyTen,Gems >= Cost*10 and 3 or 2)
			
		 	v.Owned.Text = "x"..Format.AddCommas(InventoryUtil.GetAmount(Item))
		end
	end
end

script.Parent:GetPropertyChangedSignal("Visible"):Connect(SyncInfo)
DataStore:BindToUpdate('Inventory'):Connect(SyncInfo)
DataStore:BindToUpdate('Gems'):Connect(SyncInfo)

SyncShop()