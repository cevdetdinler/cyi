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
local Achievements = require(ReplicatedStorage.Modules.Achievements)
Achievements = Achievements.Achievements

local OpenButton = Main:WaitForChild("Buttons"):WaitForChild("Hold"):WaitForChild("Hold1"):WaitForChild("Achievements")
MenuHandler.Buttonize(OpenButton.ActualButton,OpenButton)
local Tabs = {}

local Notif = OpenButton:WaitForChild("Notif")

MenuHandler.BindToInventoryHint(OpenButton.ActualButton,function()
	return {{
		Type = "Outlined",
		Text = "Achievements"
	}}
end)

local function GoToClaimable()
	if script.Parent.Visible and Notif.Visible then
		for _,v in pairs(Tabs) do
			if v.Button.Visible then
				local New =  Vector2.new(0,Inner.ScrollingFrame.CanvasPosition.Y + (v.AbsolutePosition.Y - Inner.ScrollingFrame.AbsolutePosition.Y) - v.AbsoluteSize.Y/2)
				TweenService:Create(Inner.ScrollingFrame,TweenInfo.new(.45),{
					CanvasPosition = New
				}):Play()
				break
			end
		end
	end
end

--Init

local DefaultData = {
	Stage = 1,
	Progress = 0
	
}

local function UpdateBar(Bar,Percent)
	local Clip = Bar:WaitForChild("Clip")
	local Fill = Clip:WaitForChild("Fill")
	Percent = math.clamp(Percent,0,1)
	local Over
	if Percent == 0 then
		Over = 0
	else
		Over = 1/Percent
	end

	Clip:TweenSize(UDim2.new(Percent, 0, 1, 0),Enum.EasingDirection.Out,Enum.EasingStyle.Back,.2,true)
	Fill:TweenSize(UDim2.new(Over, 0, 1, 0),Enum.EasingDirection.Out,Enum.EasingStyle.Back,.2,true)
end

local function SyncTab(Tab)
	local AchievementData = DataStore:Get("AchievementData")
	local Data = AchievementData[Tab.Name] or {
		Stage = 1,
		Progress = 0,
	}
	
	if not Achievements[Tab.Name].Stages[Data.Stage] then
		--This means its been fully completed!
		UpdateBar(Tab.Bar,1)
		Tab.Counter.Visible = false
		Tab.Bar.Visible = true
		Tab.DotHold.Visible = true
		Tab.Button.Visible = false
		Tab.Desc.Text = "Completed!"
		Tab.Hold.Visible = false
		return
	end
	
	local Needed = Achievements[Tab.Name].Stages[Data.Stage].Needed
	Tab.Counter.Text = Format.AddCommas(Data.Progress).."/"..Format.AddCommas(Needed)
	Tab.Desc.Text = Achievements[Tab.Name].Desc(
		Achievements[Tab.Name].Stages[Data.Stage],
		Data.Stage
	)
	local Percent = math.clamp(Data.Progress/Needed,0,1)
	UpdateBar(Tab.Bar,Percent)
	local StageCount = #Achievements[Tab.Name].Stages
	for i = 1,StageCount do
		local Dot = Tab.DotHold:FindFirstChild("Dot"..i)
		Dot.BackgroundColor3 = i<=Data.Stage and Color3.fromRGB(255, 167, 44) or Color3.fromRGB(255, 255, 255)
	end
	
	Tab.Hold.Position = Percent < 1 and UDim2.fromScale(.5,.6) or UDim2.fromScale(.5,.45)
	Tab.Counter.Visible = Percent < 1
	Tab.Bar.Visible = Percent < 1
	Tab.DotHold.Visible = Percent < 1
	Tab.Button.Visible = Percent == 1
	

	if Tab:GetAttribute("Stage") ~= Data.Stage then
		Tab:SetAttribute("Stage",Data.Stage)
		for _,v in pairs(Tab.Hold:GetChildren()) do
			if v:IsA("Frame") and v.Name ~= "Example" then
				v:Destroy()
			end
		end
		
		local TC = Tab
		for i,Count in pairs(Achievements[Tab.Name].Stages[Data.Stage].Rewards) do
			local Tab = TC.Hold.Example:Clone()
			Tab.Parent = TC.Hold
			Tab.Name = i
			Tab.Visible = true
			Tab.Header.Text = "x"..Format.AddCommas(Count)
			Tab.Inner.LayoutOrder = Count

			Tab.Inner.Icon.Image = ItemData.Items[i].Icon
			Tab.LayoutOrder = Count
			local Rarity = ItemData.Items[i].Rarity
			Tab.Inner.Icon.Image =  ItemData.Items[i].Icon
			Tab.Inner.Icon.Visible = true

			Tab.Inner.UIGradient.Color = ItemData.RarityGradients[Rarity].Gradient
			Tab.Inner.UIStroke.Color = ItemData.RarityGradients[Rarity].Color

			local Button = Tab.Inner.ActualButton
			MenuHandler.BindToInventoryHint(Button,function()
				local ID = ItemData.Items[i]
				local Rarity = ID.Rarity
				local ColorData = ItemData.RarityGradients[Rarity]
				local IsDecor = ID.IsDecoration and true or false

				local List = {
					{
						Type = "Outlined",
						Text = i
					},
					{
						Type = "Gradient",
						Color = ColorData.Gradient,
						OutlineColor = ColorData.Color,
						Text = Rarity
					},
					{
						Type = "Line",
					},
					{
						Type = "Plain",
						Text = ID.Desc
					},
				}


				return List

			end)
			Button.MouseEnter:Connect(function()
				SFX.Hover:Play()
				TweenService:Create(Tab.Inner.UIScale,TweenInfo.new(.1),{Scale = 1.1}):Play()
				TweenService:Create(Tab.Inner.Icon.UIScale,TweenInfo.new(.1),{Scale = 1.8}):Play()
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
				Notification:SpawnNotification("Complete this achievement!",2.5,Color3.fromRGB(255, 255, 255))
			end)
			Button.MouseButton1Click:Connect(function()
				SFX.Click:Play()
			end)
		end
	end 
end

local Hold = Inner:WaitForChild("ScrollingFrame"):WaitForChild("Hold")
local LastCount = 0
local function UpdateNotif()
	local AchievementData = DataStore:Get("AchievementData")
	
	local Total = 0
	local Completed = 0
	
	
	local Count = 0
	for _,Tab in pairs(Tabs) do
		local Data = AchievementData[Tab.Name] or {
			Stage = 1,
			Progress = 0,
		}
		
		Completed += Data.Stage - 1
		Total += #Achievements[Tab.Name].Stages
		if not Achievements[Tab.Name].Stages[Data.Stage] then
			Tab.Button.Visible = false
		else
			local Needed = Achievements[Tab.Name].Stages[Data.Stage].Needed
			local Percent = math.clamp(Data.Progress/Needed,0,1)
			Tab.Button.Visible = Percent == 1
		end

		
		if Tab.Button.Visible then
			Count += 1
		end
	end
	
	Inner.Completed.Text = "Completed "..Completed.."/"..Total
	
	Notif.Visible = Count > 0
	Notif.TextLabel.Text = Count
	
	if Count > LastCount and Count > 0 then
		Notification:SpawnNotification("You completed an achievement!",4,Color3.fromRGB(255, 192, 32))
	end
	
	LastCount = Count
end

for Name,Data in pairs(Achievements) do
	local Tab = Hold.Example:Clone()
	Tab.Parent = Hold
	Tab.Name = Name
	Tab.Title.Text = Name
	Tab.Visible = true
	Tab.Icon.Image = Data.Icon or "rbxassetid://15548560043"
	local Button = Tab.Button
	MenuHandler.Buttonize(Button.ActualButton,Button)
	Button.ActualButton.MouseButton1Click:Connect(function()
		Communication.CollectAchievement:FireServer(Name)
		local Start = tick()
		repeat wait() until not Button.Visible or tick() - Start > 2
		if not Button.Visible then
			GoToClaimable()
		end
	end)
	
	local StageCount = #Achievements[Tab.Name].Stages
	for i = 1,StageCount do
		local Dot = Tab.DotHold.Example:Clone()
		Dot.Parent = Tab.DotHold
		Dot.Name = "Dot"..i
		Dot.Visible = true	
		Dot.LayoutOrder = i
	end
	
	table.insert(Tabs,Tab)
	
	SyncTab(Tab)
end

DataStore:BindToUpdate("AchievementData"):Connect(function()
	if script.Parent.Visible then
		for _,v in pairs(Tabs) do
			SyncTab(v)
		end
	end
	
	UpdateNotif()
end)

script.Parent:GetPropertyChangedSignal("Visible"):Connect(function()
	for _,v in pairs(Tabs) do
		SyncTab(v)
	end
	
	UpdateNotif()
	
	GoToClaimable()
end)

UpdateNotif()