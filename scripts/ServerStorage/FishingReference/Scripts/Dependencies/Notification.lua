local module = {}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local ItemData = require(ReplicatedStorage.Modules.ItemData)
local SoundService = game:GetService("SoundService")
local Format = require(ReplicatedStorage.Modules.Format)
local FishData = require(ReplicatedStorage.Modules.FishData)


local SFX = SoundService.SFX
local function Bezier(t, p0, p1, p2)
	local l1 = p0:lerp(p1, t)
	local l2 = p1:lerp(p2, t)
	local quad = l1:lerp(l2, t)
	return quad
end

local function BezierTween(UI,TI,P1,P2,P3)
	local Num = Instance.new("NumberValue")
	TweenService:Create(Num,TI,{Value = 1}):Play()
	local Connection = RunService.RenderStepped:Connect(function()
		UI.Position = Bezier(Num.Value,P1,P2,P3)
	end)
	task.delay(TI.Time,function()
		Connection:Disconnect()
		Num:Destroy()
		UI.Position = P3 --incase of lag spike :)
	end)
end

local EffectRunners = {
	["Sparkles"] = function(Notif)
		for i = 1,10 do
			local Sparkle = script.Shine:Clone()
			Sparkle.Parent = Notif
			Sparkle.Position = UDim2.fromScale(math.random(4,6)/10,math.random(2,8)/10)
			Sparkle.Rotation = math.random(0,360)
			Sparkle.Visible = true
			Sparkle.ZIndex = 12
			local TargetRotation = math.random(1,2) == 1 and Sparkle.Rotation + 170 or Sparkle.Rotation - 170
			local TargetPos = nil
			if Sparkle.Position.X.Scale < .5 then
				TargetPos = Sparkle.Position - UDim2.fromScale(.2,.1)
			else
				TargetPos = Sparkle.Position + UDim2.fromScale(.2,-.1)
			end
			
			local MidPos = Sparkle.Position:Lerp(TargetPos,.5) + UDim2.fromScale(0,-.6)
			
			BezierTween(
				Sparkle,
				TweenInfo.new(1,Enum.EasingStyle.Quad),
				Sparkle.Position,
				MidPos,
				TargetPos
			)
			TweenService:Create(Sparkle,TweenInfo.new(1),{ImageTransparency = 1}):Play()
			game:GetService("Debris"):AddItem(Sparkle,1)
		end
	end,
	["QuickShine"] = function(UI,Zindex)
		local Shine = script.ActualShine:Clone()
		Shine.Parent = UI
		Shine.ZIndex = Zindex or UI.ZIndex + 1
		if UI:FindFirstChild("UICorner") then
			Shine.UICorner.CornerRadius = UI.UICorner.CornerRadius
		end
		local s = Shine.Parent.AbsoluteSize
		local r = s.X/s.Y
		TweenService:Create(Shine.UIGradient,TweenInfo.new(.35,Enum.EasingStyle.Linear),{Offset = Vector2.new(0,6*r)}):Play()
		game:GetService("Debris"):AddItem(Shine,.35)
	end,
}

function module.RemoteEffect(Name,...)
	EffectRunners[Name](...)
end


local Queue = {}
local Active = {}
if RunService:IsClient() then
	local Player = Players.LocalPlayer
	local PlayerGui = Player:WaitForChild("PlayerGui")
	

	local NotificationUI = PlayerGui:WaitForChild("Main"):WaitForChild("NotificationHold")
	local MenuHandler
	task.spawn(function()
		MenuHandler = require(PlayerGui:WaitForChild("Main"):WaitForChild("MenuHandler"))		
	end)
	local function Run(message,duration, color, plr, effect,extra)
		duration*=.66
		local Notification = nil
		if not extra then
			Notification = NotificationUI.Example:Clone()
			Notification.Parent = NotificationUI
			Notification.Visible = true
		else
			if not extra.Type then --Still support old item notifications
				Notification = NotificationUI.AdvancedExample:Clone()
				Notification.Parent = NotificationUI
				SoundService.SFX.NotifWithItems:Play()
				for i,Count in pairs(items) do
					local Tab = Notification.Hold.Example:Clone()
					Tab.Parent = Notification.Hold
					Tab.Name = i
					Tab.Visible = true
					Tab.Header.Text = "x"..Format.AddCommas(Count)
					Tab.Inner.LayoutOrder = Count
					if not ItemData.Items[i] then
						warn("invalid thingy",i)
					end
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
						MenuHandler.OpenUI("Inventory")
					end)
					Button.MouseButton1Click:Connect(function()
						SFX.Click:Play()
					end)
				end

				Notification.Visible = true
			else
				local Type = extra.Type
				
				if Type == "Fish" then
					Notification = NotificationUI.FishExample:Clone()
					Notification.Parent = NotificationUI
					Notification.Visible = true
					Notification.New.Visible = extra.New and true or false
					Notification.Icon.Image = FishData.Data[extra.Fish].Icon
					local Con
					Con = RunService.RenderStepped:Connect(function(DT)
						if not Notification or not Notification:FindFirstChild("Sunburst") or not Notification.Parent then
							Con:Disconnect()
							return
						end
						Notification.Sunburst.Rotation += DT*80
						Notification.Icon.Rotation = math.sin(tick()*3)*5
					end)
				end
			end
			
		end

		Notification.TextLabel.Text = message
		Notification.TextLabel.TextColor3 = color
		Notification.TextLabel.Rotation = math.random(1,2) == 1 and -12 or 12
		TweenService:Create(Notification.UIScale, TweenInfo.new(.15, Enum.EasingStyle.Quad), {Scale = 1}):Play()
		TweenService:Create(Notification.TextLabel,TweenInfo.new(.5, Enum.EasingStyle.Elastic),{Rotation = 0}):Play()
		game:GetService("Debris"):AddItem(Notification,10)
		Active[Notification] = {
			Msg = message,
			Start = tick(),
			Dur = duration,
			Count = 0,
		}
		--added custom effects here! very cool yes!
		if effect then
			if EffectRunners[effect] then
				EffectRunners[effect](Notification)
			end
		end
		
		
		
		
	end
	
	RunService.RenderStepped:Connect(function(DT)
		for Notif,Data in pairs(Active) do
			local Dur = Data.Dur
			Dur/=math.clamp(#Queue,1,30)
			
			if tick() - Data.Start >= Dur then
				Active[Notif] = nil
				TweenService:Create(Notif.TextLabel, TweenInfo.new(.5, Enum.EasingStyle.Quad), {TextTransparency = 1}):Play()
				TweenService:Create(Notif.TextLabel.UIStroke, TweenInfo.new(.5, Enum.EasingStyle.Quad), {Transparency = 1}):Play()
				if Notif:FindFirstChild("Icon") then
					TweenService:Create(Notif.Icon, TweenInfo.new(.5, Enum.EasingStyle.Quad), {ImageTransparency = 1}):Play()
					TweenService:Create(Notif.Sunburst, TweenInfo.new(.5, Enum.EasingStyle.Quad), {ImageTransparency = 1}):Play()
				end
				task.delay(.5, function()
					Notif:Destroy()
				end)
			end
		end
		
		if #Queue == 0 then return end
		local Active = #NotificationUI:GetChildren() - 4
		if MenuHandler and MenuHandler.CurrentUI then 
			for index,Data in pairs(Queue) do
				if not Data[6] then
					if Active < 4 then
						table.remove(Queue,index)
						Run(table.unpack(Data))
					end
				end
			end
			return
		end
		if Active < 4 then
			local Cache = Queue[1]
			table.remove(Queue,1)
			Run(table.unpack(Cache))
		end
	end)
end

function module:SpawnNotification(message,duration, color, plr, effect,extra)
	duration = duration or 3
	color = color or Color3.fromRGB(255,255,255)
	
	if RunService:IsClient() then
		local NotifSound = SoundService.SFX.Notification:Clone()
		NotifSound.Parent = SoundService
		NotifSound:Play()
		
		game:GetService("Debris"):AddItem(NotifSound, 1.5)
		
		if #Queue < 50 then
			local FoundPreExisting = false
			if not extra then
				for Notif,Data in pairs(Active) do
					if not Notif:FindFirstChild("TextLabel") then
						continue
					end
					if Data.Msg == message and color == Notif.TextLabel.TextColor3 then
						Data.Count += 1
						Notif.TextLabel.Text = message.." (x"..Data.Count..")"
						Notif.UIScale.Scale = .8
						Data.Start = tick()
						TweenService:Create(Notif.UIScale, TweenInfo.new(.15, Enum.EasingStyle.Quad), {Scale = 1}):Play()
						FoundPreExisting = true
					end
				end
			end
			if not FoundPreExisting then
				table.insert(Queue,{
					message,duration,color,plr,effect,extra
				})
			end
		else
			warn("Notification queue exhausted")
			Queue = {}
		end
	else
		if plr then
			ReplicatedStorage.Communication.SpawnNotification:FireClient(plr, message, duration, color,effect,extra)
		end
	end
end

if RunService:IsClient() then
	ReplicatedStorage.Communication.SpawnNotification.OnClientEvent:Connect(function(message, duration, color,effect,extra)
		module:SpawnNotification(message, duration, color,Players.LocalPlayer,effect,extra)
	end)
	ReplicatedStorage.Communication.LocalNotification.Event:Connect(function(message, duration, color,effect,extra)
		module:SpawnNotification(message, duration, color,Players.LocalPlayer,effect,extra)
	end)
end


return module
