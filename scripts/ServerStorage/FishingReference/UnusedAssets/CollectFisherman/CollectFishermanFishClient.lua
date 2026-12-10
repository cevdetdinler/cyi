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
local Assets = ReplicatedStorage:WaitForChild("Assets")
local DataStore = require(ReplicatedStorage.Modules.Client.LocalDataStore):Get()
local ItemData = require(ReplicatedStorage.Modules.ItemData)
local Balancer = require(ReplicatedStorage.Modules.Balancer)
local SoundService = game:GetService("SoundService")
local Notification = require(ReplicatedStorage.Modules.Notification)
local FishData = require(ReplicatedStorage.Modules.FishData)
local DropModule = require(ReplicatedStorage.Modules.DropModule)


local SFX = SoundService:WaitForChild("SFX")

local PlayerGui = Plr:WaitForChild("PlayerGui")
local Main = PlayerGui:WaitForChild("Main")
local MenuHandler = require(Main:WaitForChild("MenuHandler"))

local Camera = workspace.CurrentCamera
local Util = require(ReplicatedStorage.Modules.Util)

local Inner = script.Parent:WaitForChild("Inner")
local FishHold = Inner:WaitForChild("Fish"):WaitForChild("Hold")


local LocalMarketModule = require(ReplicatedStorage.Modules.Client.LocalMarketModule)


local Collect = Inner:WaitForChild("Collect")
MenuHandler.Buttonize(Collect.ActualButton,Collect)
MenuHandler.ButtonColor(Collect,1)

Collect.ActualButton.MouseButton1Click:Connect(function()
	Communication.FishermanCollect:FireServer()
	MenuHandler.OpenUI("Inventory")
end)

local function Sync()
	if not script.Parent.Visible then return end
	
	for _,v in pairs(FishHold:GetChildren()) do
		if v:IsA("Frame") and v.Name ~= "Example" then
			v:Destroy()
		end
	end
	
	local Owned = DataStore:Get("FishermanFish")
	local Count = 0
	for Index,Data in pairs(Owned) do
		Count += 1
		local Tab = FishHold.Example:Clone()
		Tab.Visible = true
		Tab.Name = "Tab"..Index
		Tab.Parent = FishHold
		
		local Name = Data.Type
		local Info = FishData.Data[Name]
		
		Tab.Inner.Icon.Image = Info.Icon
		Tab.Inner.Title.Text = Name
		Tab.Inner.Weight.Text = FishData.FormatInfo(Name).Odds
		Tab.Inner.Lock.Visible = Data.Locked and true or false
		Tab.Inner.Border.Visible = Data.Craft ~= nil
		
		Tab.Inner.Background.BackgroundColor3 = Info.Color
		Tab.LayoutOrder = -Info.Odds
		Tab.Inner.Border.Visible = Data.Craft ~= nil
		if Data.Craft then
			Tab.Inner.Border.Image = FishData.BorderImages[Data.Craft]
		end
		
		local Button = Tab.Inner.ActualButton

		MenuHandler.BindToInventoryHint(Button,function()
			return FishData.FishHover(Data)
		end)

		Button.MouseEnter:Connect(function()
			SFX.Hover:Play()
			TweenService:Create(Tab.Inner.UIScale,TweenInfo.new(.1),{Scale = 1.1}):Play()
			TweenService:Create(Tab.Inner.Icon.UIScale,TweenInfo.new(.1),{Scale = 1.3}):Play()
		end)
		Button.MouseLeave:Connect(function()
			TweenService:Create(Tab.Inner.UIScale,TweenInfo.new(.1),{Scale = 1}):Play()
			TweenService:Create(Tab.Inner.Icon.UIScale,TweenInfo.new(.1),{Scale = 1}):Play()
		end)
		Button.MouseButton1Down:Connect(function()
			TweenService:Create(Tab.Inner.UIScale,TweenInfo.new(.1),{Scale = .9}):Play()
			
		end)
		Button.MouseButton1Up:Connect(function()
			TweenService:Create(Tab.Inner.UIScale,TweenInfo.new(.1),{Scale = 1}):Play()
		end)
		Button.MouseButton1Click:Connect(function()
			SFX.Click:Play()
		end)
		
	end
	
	script.Parent.Counter.Text = Count.."/"..Balancer.GetBuff("FishermanCrateCapacity")
end

local function SyncCrateCounter()
	local Button = workspace:WaitForChild("Core"):WaitForChild("Buttons"):WaitForChild("CollectFisherman")
	local Display = Button:WaitForChild("Attachment"):WaitForChild("BillboardGui"):WaitForChild("Count")
	
	local Max = Balancer.GetBuff("FishermanCrateCapacity")
	local Owned = DataStore:Get("FishermanFish")
	local Count = 0
	for _,_ in pairs(Owned) do
		Count += 1
	end
	
	Display.Text = Count.."/"..Max
end
DataStore:BindToUpdate("FishermanFish"):Connect(SyncCrateCounter)
pcall(SyncCrateCounter)

script.Parent:GetPropertyChangedSignal("Visible"):Connect(Sync)
DataStore:BindToUpdate("FishermanFish"):Connect(Sync)