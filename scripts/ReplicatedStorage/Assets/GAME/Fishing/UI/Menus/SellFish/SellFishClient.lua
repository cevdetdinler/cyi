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


local Sell = Inner:WaitForChild("Sell")
MenuHandler.Buttonize(Sell.ActualButton,Sell)
MenuHandler.ButtonColor(Sell,1)

Sell.ActualButton.MouseButton1Click:Connect(function()
	Communication.SellAll:FireServer()
	MenuHandler.CloseUI(script.Parent)
end)

Communication.VisualizeFishSelling.OnClientEvent:Connect(function(List,TargetPos)
	game.SoundService.SFX.BetterCoins:Play()
	for i,v in pairs(List) do
		task.wait(.05)
		local Fish = FishData.FishModel(v)
		Fish.Parent = workspace.RunningVFX
		Fish.Anchored = true
		Fish.CanCollide = false
		
		Fish.Size/=30
		TweenService:Create(Fish,TweenInfo.new(.2),{Size = Fish.Size*30,Orientation = Vector3.new(math.random(-360,360),math.random(-360,360),math.random(-360,360))}):Play()
		
		local Root = Plr.Character.PrimaryPart
		
		local OP = Root.Position
		local Speed = math.random(20,30)/10
		local C
		local T = 0
		C = RunService.RenderStepped:Connect(function(DT)
			T+=DT*Speed
			local Bend = CFrame.new(OP,TargetPos)
			Bend = Bend.Position+ Bend.UpVector*10 - Bend.LookVector*5

			Fish.Position = Util.quadraticBezier(T,OP,Bend,TargetPos)

			if T>= 1 then
				C:Disconnect()
				C = nil
				Fish:Destroy()
			end
		end)
	end
end)

local function Sync()
	if not script.Parent.Visible then return end
	
	for _,v in pairs(FishHold:GetChildren()) do
		if v:IsA("Frame") and v.Name ~= "Example" then
			v:Destroy()
		end
	end
	
	local Owned = DataStore:Get("Fish")

	for Index,Data in pairs(Owned) do
		local Tab = FishHold.Example:Clone()
		Tab.Visible = true
		Tab.Name = "Tab"..Index
		Tab.Parent = FishHold
		
		local Name = Data.Type
		local Info = FishData.Data[Name]
		
		Tab.Inner.Icon.Image = Info.Icon
		Tab.Inner.Price.Text = "$"..Format.ConvertNumber(Balancer.FishCost(Data))
		Tab.Inner.Weight.Text = FishData.FormatInfo(Name).Odds
		Tab.Inner.Lock.Visible = Data.Locked and true or false
		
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
end

script.Parent:GetPropertyChangedSignal("Visible"):Connect(Sync)
DataStore:BindToUpdate("Fish"):Connect(Sync)