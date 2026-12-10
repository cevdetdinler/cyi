local module = {}
local Plr = game.Players.LocalPlayer
local PlayerGui = Plr:WaitForChild("PlayerGui")

local SFX = game:GetService("SoundService"):WaitForChild("SFX")

local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")

local OriginalMenuSizes = {}
local OriginalMenuPositions = {}

local Main = PlayerGui:WaitForChild("Main")
local Menus = Main:WaitForChild("Menus")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Animator = require(script:WaitForChild("Animator"))

local Modules = ReplicatedStorage:WaitForChild("Modules")
local Communication = ReplicatedStorage:WaitForChild("Communication")
--local Dialogue = require(script.Parent:WaitForChild("Dialogue"))
local DataStore = require(Modules:WaitForChild("Client"):WaitForChild("LocalDataStore")):Init()
local Format = require(Modules:WaitForChild("Format"))
local InputModule = require(Modules:WaitForChild("Client"):WaitForChild("Input"))
local Camera = workspace.CurrentCamera
local InventoryHint = script.Parent:WaitForChild("InventoryHint")
local Keybinder = require(ReplicatedStorage.Modules.Client.Keybinder)
local ContextActionService = game:GetService("ContextActionService")
local GamepadService = game:GetService("GamepadService")
local Balancer = require(ReplicatedStorage.Modules.Balancer)
local LocalMarketModule = require(ReplicatedStorage.Modules.Client.LocalMarketModule)
local Notification = require(ReplicatedStorage.Modules.Notification)
local MarketInfo = require(ReplicatedStorage.Modules.MarketInfo)
local UpgradeManager = require(ReplicatedStorage.Modules.UpgradeManager)
local ItemData = require(ReplicatedStorage.Modules.ItemData)
local InventoryUtil = require(ReplicatedStorage.Modules.Client.InventoryUtil)

--Mobile Compatability


--Hint
do
	local HintTarget = nil
	local CurrentFunction = nil
	
	local function Sync(Result)
		for _,v in pairs(InventoryHint.Hold:GetChildren()) do
			if not v:IsA("UIListLayout") and v.Visible then
				v:Destroy()
			end
		end
		InventoryHint.Hold.Size = UDim2.fromScale(.95,1)
		local Width = 0
		for Index,Data in pairs(Result) do
			local Type = Data.Type
			local Element = InventoryHint.Hold:FindFirstChild("Example"..Type):Clone()
			Element.Parent = InventoryHint.Hold
			Element.LayoutOrder = Index

			if Type ~= "Line" and Type ~= "ImageValue" and Type ~= "Block" and Type ~= "EggPets" and Type ~= "ItemList"  then
				Element.Text = Data.Text
				if Element.TextBounds.X >= Width then
					Width = Element.TextBounds.X
				end
			end
			if Type == "Plain" then
				Element.TextColor3 = Data.Color or  Color3.fromRGB(40, 40, 40)
				Element.TextScaled = false
				Element.TextSize = InventoryHint.Background.UIStroke.Thickness*8
				repeat
					Element.Size += UDim2.new(0,0,0,1)
				until Element.TextFits or Element.Size.Y.Offset >= 350
				if Element.TextBounds.X >= Width then
					Width = Element.TextBounds.X
				end
			end
			if Type == "Outlined" then
				Element.TextColor3 = Data.Color or  Color3.fromRGB(255, 255, 255)
				Element.UIStroke.Color = Data.OutlineColor or Color3.fromRGB(29, 54, 62)
			end
			if Type == "ImageValue" then
				Element.TextLabel.TextColor3 = Data.Color or  Color3.fromRGB(255, 255, 255)
				Element.TextLabel.UIStroke.Color = Data.OutlineColor or Color3.fromRGB(29, 54, 62)
				Element.Icon.Image = Data.Icon or ""
				Element.TextLabel.Text = Data.Text
					
				local TextSize = Element.TextLabel.TextBounds.X
				Element.TextLabel.Size = UDim2.new(0,TextSize,1,0)
				if TextSize >= Width then
					Width = TextSize
				end
			end
			if Type == "Block" then
				Element.Frame.TextLabel.TextColor3 = Data.TextColor or  Color3.fromRGB(255, 255, 255)
				Element.Frame.TextLabel.UIStroke.Color = Data.OutlineColor or Color3.fromRGB(29, 54, 62)
				Element.Frame.UIStroke.Color = Data.OutlineColor or Color3.fromRGB(29, 54, 62)
				Element.Frame.UIGradient.Color = Data.Gradient
				Element.Frame.TextLabel.Text = Data.Text
			end
			if Type == "Gradient" then
				Element.UIGradient.Color = Data.Color
				Element.UIStroke.Color = Data.OutlineColor
			end
			if Type == "Line" then
				if Element.Line.AbsoluteSize.X >= Width then
					Width = Element.Line.AbsoluteSize.X
				end
			end

			Element.Visible = true
		end

		InventoryHint.Background.Size = UDim2.new(.1,Width,.2,InventoryHint.Hold.UIListLayout.AbsoluteContentSize.Y)
		InventoryHint.Hold.Size = UDim2.new(.1,Width*.9,1,0)
		local Dif = Width - (Width*.9)
		InventoryHint.Hold.Position = UDim2.new(0,Dif/2,0,0)
	end
	
	function module.BindToInventoryHint(Detect,F)
		
		Detect.MouseEnter:Connect(function()
			CurrentFunction = F
			SFX.Hover:Play()
			HintTarget = Detect
			local Result = F()

			--Load data~!
			Sync(Result)
		end)
		Detect.MouseLeave:Connect(function()
			if HintTarget == Detect then
				HintTarget = nil
				CurrentFunction = nil
			end
		end)
		Detect.Destroying:Connect(function()
			if HintTarget == Detect then
				HintTarget = nil
				CurrentFunction = nil
			end
		end)
	end
	
	InputModule.Released:Connect(function()
		HintTarget = nil
		CurrentFunction = nil
	end)
	
	function module.TryHintSync(Button)
		if Button == HintTarget and CurrentFunction then
			local Result = CurrentFunction()
			Sync(Result)
		end
	end

	game:GetService("RunService").RenderStepped:Connect(function()
		if HintTarget then
			InventoryHint.Visible = true
			local Pos = UDim2.new(.02,InputModule.Position.X,.04,InputModule.Position.Y)
			 
			if Pos.Y.Offset + InventoryHint.Background.AbsoluteSize.Y > Camera.ViewportSize.Y then
				Pos = UDim2.new(.02,InputModule.Position.X,.04,InputModule.Position.Y - InventoryHint.Background.AbsoluteSize.Y)				
			end
			if Pos.X.Offset + InventoryHint.Background.AbsoluteSize.X > Camera.ViewportSize.X then
				Pos = UDim2.new(-.02,InputModule.Position.X - InventoryHint.Background.AbsoluteSize.X,.04,InputModule.Position.Y)
			end
			InventoryHint.Position = Pos
		else
			InventoryHint.Visible = false
		end
	end)
end

local function UpdateBar(Bar,Percent,Instant)
	local Clip = Bar:WaitForChild("Clip")
	local Fill = Clip:WaitForChild("Fill")
	Percent = math.clamp(Percent,0,1)
	local Over
	if Percent == 0 then
		Over = 0
	else
		Over = 1/Percent
	end

	if not Instant then
		Clip:TweenSize(UDim2.new(Percent, 0, 1, 0),Enum.EasingDirection.Out,Enum.EasingStyle.Back,.2,true)
		Fill:TweenSize(UDim2.new(Over, 0, 1, 0),Enum.EasingDirection.Out,Enum.EasingStyle.Back,.2,true)
	else
		Clip.Size = UDim2.new(Percent, 0, 1, 0)
		Fill.Size = UDim2.new(Over, 0, 1, 0)
	end
end



local Rand = Random.new()
local Left = Main:WaitForChild("Left")
for _,v in pairs(Left.Currencies:GetChildren()) do
	local Name = v.Name
	if v:FindFirstChild("Inner") then
		v = v.Inner
	end
	if v:IsA("Frame") then
		local FakeValue = Instance.new("IntValue")
		FakeValue.Value = 0
		--v.Display.Text = Format.ConvertNumber(math.round(FakeValue.Value))
		
		FakeValue.Changed:Connect(function()
			v.Display.Text = Format.ConvertNumber(math.round(FakeValue.Value))
			
			TweenService:Create(v.UIScale,TweenInfo.new(.1),{Scale = 1.04}):Play()
			task.delay(.1,function()
				TweenService:Create(v.UIScale,TweenInfo.new(.1),{Scale = 1}):Play()
			end)
		end)
		
		local Old = DataStore:Get(Name)
		local function Upd(New)
			v.Display.Text = Format.ConvertNumber(New)
			
			local Diff = New - Old
			Old = New
			if math.abs(Diff) > 1 then
				local Text = "+" .. Format.ConvertNumber(Diff)
				if Diff < 0 then
					Text = "-" .. Format.ConvertNumber(math.abs(Diff))
				end
			
				TweenService:Create(v.UIScale,TweenInfo.new(.1,Enum.EasingStyle.Quad,Enum.EasingDirection.InOut),{Scale = 1.15}):Play()
				task.delay(.1,function()
					TweenService:Create(v.UIScale,TweenInfo.new(.1,Enum.EasingStyle.Quad,Enum.EasingDirection.InOut),{Scale = 1}):Play()
				end)
			
				local Clone = v.Display:Clone()
				Clone.Name = "TextAnimation"
				Clone.Text = Text
				Clone.Parent = v
				local TI = TweenInfo.new(0.5, Enum.EasingStyle.Exponential, Enum.EasingDirection.Out)
				TweenService:Create(
					Clone,
					TI,
					{
						Position = Clone.Position + UDim2.fromScale(Rand:NextNumber(-0.3, 0.3), Rand:NextNumber(0.75, 1.35));
						Rotation = Rand:NextNumber(-25, 25);
					}
				):Play()

				task.delay(TI.Time - 0.1, function()
					local TI = TweenInfo.new(0.1, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
					TweenService:Create(
						Clone,
						TI,
						{
							TextTransparency = 1;
						}
					):Play()
					TweenService:Create(
						Clone.UIStroke,
						TI,
						{
							Transparency = 1;
						}
					):Play()
				end)
				game:GetService("Debris"):AddItem(Clone, TI.Time)
			end		
		end
		DataStore:BindToUpdate(Name):Connect(Upd)
		
		Upd(DataStore:Get(Name))
	end
end



--local Buttons = Main:WaitForChild("Buttons")

local function ScaleButtons()
	local IsMobile = InputModule.Platform == "Mobile"
	
--	Buttons.Size = IsMobile and UDim2.fromScale(.3,.3) or UDim2.fromScale(.225,.225)
--	Main.BottomButtons.Size = IsMobile and UDim2.fromScale(.4,.15) or UDim2.fromScale(.1,.1)
	--Main.Right.Size = IsMobile and UDim2.fromScale(.14,.55) or UDim2.fromScale(.075,.4)
end


PlayerGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor

local function Sync()
	
	--[[
	local Offset = PlayerGui.Loading.AbsolutePosition.X
	if PlayerGui.CurrentScreenOrientation == Enum.ScreenOrientation.LandscapeRight then
		Buttons.Position = UDim2.fromScale(Buttons.Position.X.Scale,Buttons.Position.Y.Scale)
		Right.Position = UDim2.new(Right.Position.X.Scale,-Offset,Right.Position.Y.Scale,0)
		MobileCurrency.Position = UDim2.new(Right.Position.X.Scale,-Offset,Right.Position.Y.Scale,0)
	else
		Buttons.Position = UDim2.new(Buttons.Position.X.Scale,Offset,Buttons.Position.Y.Scale)
		Right.Position = UDim2.new(Right.Position.X.Scale,0,Right.Position.Y.Scale,0)
		MobileCurrency.Position = UDim2.new(Right.Position.X.Scale,0,Right.Position.Y.Scale,0)
	end]]
end

RunService.RenderStepped:Connect(function()
	PlayerGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor
end)

PlayerGui:GetPropertyChangedSignal("CurrentScreenOrientation"):Connect(Sync)
Sync()

ScaleButtons()
InputModule.PlatformChanged:Connect(ScaleButtons)

local Fixes = {
	["MissionLog"] = "Mission Log",
	["PetShop"] = "Pet Shop",
	["LandShop"] = "Land Shop"
}

local Current = nil
local function OnHover(Text)
	Current = Text
	if Fixes[Text] then
		Text = Fixes[Text]
	end
end

local function OnHoverEnd(Text)
	if Current ~= Text then return end
end

local function ProcessButton(Target)
	local Button:TextButton = Target.ActualButton
	local Icon = Target.Icon


	Button.MouseEnter:Connect(function()
		SFX.Hover:Play()
		TweenService:Create(Target.UIScale,TweenInfo.new(.1),{Scale = 1.1}):Play()
		TweenService:Create(Icon,TweenInfo.new(.1),{Rotation = math.random(1,2) == 1 and -7 or 7}):Play()
		OnHover(Target.Name)
	end)
	Button.MouseLeave:Connect(function()
		TweenService:Create(Target.UIScale,TweenInfo.new(.1),{Scale = 1}):Play()
		TweenService:Create(Icon,TweenInfo.new(.1),{Rotation = 0}):Play()
		OnHoverEnd(Target.Name)
	end)
	Button.MouseButton1Down:Connect(function()
		TweenService:Create(Target.UIScale,TweenInfo.new(.1),{Scale = .9}):Play()
	end)
	Button.MouseButton1Up:Connect(function()
		TweenService:Create(Target.UIScale,TweenInfo.new(.1),{Scale = 1}):Play()
	end)
	
	local function Register()
		SFX.Click:Play()
		if MarketInfo.Products[Target.Name] then
			LocalMarketModule.PromptProduct(Target.Name)
			return
		end
		
		if Menus:FindFirstChild(Target.Name) then
			module.ToggleUI(Target.Name)
		elseif Target.Name == "Invite" then
			game:GetService("SocialService"):PromptGameInvite(Plr)
		elseif Target.Name == "SkipToFront" then
			LocalMarketModule.PromptProduct("SkipToFront")
		end
	end
	
	Button.MouseButton1Click:Connect(Register)
	
	if Target.Name == "Pets" then
		Keybinder.BindImageToKeybind(Target.Bind,{Enum.KeyCode.DPadUp})
		ContextActionService:BindAction("Button"..Target.Name,function(_,State)
			if State == Enum.UserInputState.Begin then
				Register()
			end

		end,false,Enum.KeyCode.DPadUp)
	elseif Target.Name == "Inventory" then
		Keybinder.BindImageToKeybind(Target.Bind,{Enum.KeyCode.DPadDown})
		ContextActionService:BindAction("Button"..Target.Name,function(_,State)
			if State == Enum.UserInputState.Begin then
				Register()
			end

		end,false,Enum.KeyCode.DPadDown)
	end
end



function module.WarpFOV(FOV,Time,Sustain)
	if not Sustain then
		Sustain = 0
	end
	local Camera = workspace.CurrentCamera
	TweenService:Create(Camera,TweenInfo.new(Time/2,Enum.EasingStyle.Quad,Enum.EasingDirection.InOut),{FieldOfView = FOV}):Play()
	task.delay(Time/2 + Sustain,function()
		if math.round(Camera.FieldOfView) == math.round(FOV) then
			TweenService:Create(Camera,TweenInfo.new(Time/2,Enum.EasingStyle.Quad,Enum.EasingDirection.InOut),{FieldOfView = 70}):Play()
		end
	end)
end
function module.ShakeOnHover(Detect,Object,Angle)
	local Default = Object.Rotation
	Detect.MouseEnter:Connect(function()
		TweenService:Create(Object,TweenInfo.new(.2),{Rotation = Angle}):Play()
	end)
	Detect.MouseLeave:Connect(function()
		TweenService:Create(Object,TweenInfo.new(.2),{Rotation = Default}):Play()
	end)
end

function module.Buttonize(Detect,Object,Scale)
	if Object:IsA("UIScale") then
		local OriginalSize = Object.Scale
		local IsHovering = false
		Detect.MouseEnter:Connect(function()
			local IsHovering = true
			SFX.Hover:Play()
			TweenService:Create(Object,TweenInfo.new(.1,Enum.EasingStyle.Back,Enum.EasingDirection.Out),{Scale = OriginalSize*(Scale or 1.1)}):Play()
		end)
		Detect.MouseLeave:Connect(function()
			local IsHovering = false
			TweenService:Create(Object,TweenInfo.new(.1,Enum.EasingStyle.Back,Enum.EasingDirection.Out),{Scale = OriginalSize}):Play()
		end)
		Detect.MouseButton1Click:Connect(function()
			SFX.Click:Play()
			TweenService:Create(Object,TweenInfo.new(.1,Enum.EasingStyle.Back,Enum.EasingDirection.Out),{Scale = OriginalSize*.9}):Play()
			task.wait(.1)
			if IsHovering then
				TweenService:Create(Object,TweenInfo.new(.1,Enum.EasingStyle.Back,Enum.EasingDirection.Out),{Scale = OriginalSize*(Scale or 1.1)}):Play()
			else
				TweenService:Create(Object,TweenInfo.new(.1,Enum.EasingStyle.Back,Enum.EasingDirection.Out),{Scale = OriginalSize}):Play()
			end
		end)
	else
		local OriginalSize = Object.Size
		local IsHovering = false
		Detect.MouseEnter:Connect(function()
			IsHovering = true
			SFX.Hover:Play()
			Object:TweenSize(UDim2.new(OriginalSize.X.Scale*(Scale or 1.1),0,OriginalSize.Y.Scale*(Scale or 1.1),0),Enum.EasingDirection.Out,Enum.EasingStyle.Back,.1,true)
		end)
		Detect.MouseLeave:Connect(function()
			IsHovering = false
			Object:TweenSize(OriginalSize,Enum.EasingDirection.Out,Enum.EasingStyle.Back,.1,true)
		end)
		Detect.MouseButton1Click:Connect(function()
			SFX.Click:Play()
			Object:TweenSize(UDim2.new(OriginalSize.X.Scale*.9,0,OriginalSize.Y.Scale*.9,0),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.1,true)
			task.wait(.1)
			if IsHovering then
				Object:TweenSize(UDim2.new(OriginalSize.X.Scale*(Scale or 1.1),0,OriginalSize.Y.Scale*(Scale or 1.1),0),Enum.EasingDirection.Out,Enum.EasingStyle.Back,.1,true)
			else
				Object:TweenSize(UDim2.new(OriginalSize.X.Scale*(1),0,OriginalSize.Y.Scale*(1),0),Enum.EasingDirection.Out,Enum.EasingStyle.Back,.1,true)
			end
		end)
	end
end
local MobilePushed = false

function module.CloseUI(UI,IsReacting)
	if not IsReacting then
		SFX.Slide_Out:Play()
	end
	if typeof(UI) == "string" then
		UI = Menus:FindFirstChild(UI)
	end
	local DesiredPosition = OriginalMenuPositions[UI] + UDim2.new(0,0,1,0)

	UI:TweenPosition(DesiredPosition,Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.1,true)
	TweenService:Create(workspace.CurrentCamera,TweenInfo.new(.1),{FieldOfView = 70}):Play()
	TweenService:Create(game.Lighting.Blur,TweenInfo.new(.1),{Size = 0}):Play()
	game:GetService("Players").LocalPlayer.CameraMinZoomDistance = 0
	if UI:FindFirstChild("Close") then
		ContextActionService:UnbindAction("ConsoleUIClose")
	end
	module.CurrentUI = nil
	task.delay(.1,function()
		if UI.Position == DesiredPosition then
			UI.Visible = false
			UI.Position = OriginalMenuPositions[UI] - UDim2.new(0,0,1,0)
		end
	end)
	

end

module.CurrentUI = nil
function module.OpenUI(UI)
	if not Main.Enabled then
		repeat wait() until Main.Enabled
	end
	SFX.Slide_In:Play()
	if typeof(UI) == "string" then
		UI = Menus:FindFirstChild(UI)
	end
	for _,v in pairs(Menus:GetChildren()) do
		if v ~= UI and v.Visible then
			module.CloseUI(v,true)
		end
	end
	if UI:FindFirstChild("Close") then
		ContextActionService:BindAction("ConsoleUIClose",function(_,Type)
			if Type ~= Enum.UserInputState.Begin then return end
			
			module.CloseUI(UI)
		end,false,Enum.KeyCode.ButtonB)
	end
	game:GetService("Players").LocalPlayer.CameraMinZoomDistance = 1
	UI.Visible = true
	UI.Position = OriginalMenuPositions[UI]

	local Size = OriginalMenuSizes[UI]
	UI.Size = UDim2.fromScale(Size.X.Scale*1,Size.Y.Scale*1)

	
	UI:TweenPosition(OriginalMenuPositions[UI] + UDim2.fromScale(0,-.05),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.05,true)
	if not UI:GetAttribute("NoBlur") then
		TweenService:Create(workspace.CurrentCamera,TweenInfo.new(.1),{FieldOfView = 75}):Play()
		TweenService:Create(game.Lighting.Blur,TweenInfo.new(.1),{Size = 10}):Play()
	end
	task.delay(.05,function()
		--due to floating point errors everything gets rounded
		
		if math.round(UI.Position.Y.Scale*100)/100 ~= math.round((OriginalMenuPositions[UI].Y.Scale - .05)*100)/100 then return end
		if InputModule.Platform == "Console" then
			GamepadService:EnableGamepadCursor(UI)
		end
		UI:TweenPosition(OriginalMenuPositions[UI],Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.05,true)
	end)
	module.CurrentUI = UI
end

function module.ToggleUI(UI)
	if typeof(UI) == "string" then
		UI = Menus:FindFirstChild(UI)
	end
	if UI.Visible then
		module.CloseUI(UI)
	else
		module.OpenUI(UI)
	end
end

local States = {
	[1] = {
		ColorSequence.new({ColorSequenceKeypoint.new(0,Color3.fromRGB(143,236,22)),
			ColorSequenceKeypoint.new(1,Color3.fromRGB(174,254,63))}),
		Color3.fromRGB(25, 130, 2)
	},
	[2] = {
		ColorSequence.new({ColorSequenceKeypoint.new(0,Color3.fromRGB(132, 132, 132)),
			ColorSequenceKeypoint.new(1,Color3.fromRGB(203, 203, 203))}),
		Color3.fromRGB(84, 84, 84)
	},
	[3] = {
		ColorSequence.new({ColorSequenceKeypoint.new(0,Color3.fromRGB(255, 179, 0)),
			ColorSequenceKeypoint.new(1,Color3.fromRGB(245, 254, 69))}),
		Color3.fromRGB(176, 72, 0)
	},
	[4] = {
		ColorSequence.new({ColorSequenceKeypoint.new(0,Color3.fromRGB(172, 28, 255)),
			ColorSequenceKeypoint.new(1,Color3.fromRGB(230, 134, 254))}),
		Color3.fromRGB(122, 27, 189)
	},
	[5] = {
		ColorSequence.new({ColorSequenceKeypoint.new(0,Color3.fromRGB(216, 57, 57)),
			ColorSequenceKeypoint.new(1,Color3.fromRGB(254, 55, 134))}),
		Color3.fromRGB(156, 25, 45)
	},
	[6] = {
		ColorSequence.new({ColorSequenceKeypoint.new(0,Color3.fromRGB(60, 161, 255)),
			ColorSequenceKeypoint.new(1,Color3.fromRGB(75, 224, 254))}),
		Color3.fromRGB(23, 92, 156)
	},
}

function module.ButtonColor(Button,State)
	if typeof(State) == "boolean" then
		State = State and 1 or 2
	end
	local Info = States[State]
	Button.UIGradient.Color = Info[1] 
	Button.UIStroke.Color = Info[2]
	for _,v in pairs(Button:GetChildren()) do
		if v:IsA("TextLabel") then
			local TL = v
			TL.TextColor3 = Info[2]
			if TL:FindFirstChild("UIStroke") then
				TL.TextColor3 = Color3.fromRGB(255,255,255)
				TL.UIStroke.Color = Info[2]
			end
		end
	end
end

for _,v in pairs(Menus:GetChildren()) do
	v.Visible = false
	OriginalMenuPositions[v] = v.Position
	OriginalMenuSizes[v] = v.Size

	if v:FindFirstChild("Close") then
		module.Buttonize(v.Close,v.Close)
		
		local KeybindTab = script.Keybind:Clone()
		KeybindTab.Parent = v.Close
		KeybindTab.ZIndex = v.Close.ZIndex + 1
		Keybinder.BindImageToKeybind(KeybindTab,{
			Enum.KeyCode.ButtonB
		})
		
		v.Close.MouseButton1Click:Connect(function()
			module.CloseUI(v)
		end)
	end
end

local Shines = {}
function module.Shine(UIObject,Zindex)
	local Shine = script.Shine:Clone()
	Shine.Parent = UIObject
	Shine.ZIndex = Zindex or UIObject.ZIndex + 1
	if UIObject:FindFirstChild("UICorner") then
		Shine.UICorner.CornerRadius = UIObject.UICorner.CornerRadius
	end
	table.insert(Shines,Shine)
end

task.spawn(function()
	while task.wait(.5) do
		for _,v in pairs(Shines) do
			local s = v.Parent.AbsoluteSize
			local r = s.X/s.Y
			TweenService:Create(v.UIGradient,TweenInfo.new(2,Enum.EasingStyle.Linear),{Offset = Vector2.new(0,6*r)}):Play()
		end
		task.wait(2)
		for _,v in pairs(Shines) do
			local s = v.Parent.AbsoluteSize
			local r = s.X/s.Y
			v.UIGradient.Offset = Vector2.new(0,-r*2)
		end
	end
end)

--Tools :)


--Other user interface stuff



--Random utility functions
local RunService = game:GetService("RunService")
local confettiID = 0
function module.Confetti(IsGems)
	local Confetti
	if IsGems then
		Confetti = ReplicatedStorage.Assets.VFX.GemConfetti:Clone()
		game:GetService("SoundService").SFX.Bonus:Play()
	else
		Confetti = ReplicatedStorage.Assets.VFX.Confetti:Clone()
		game:GetService("SoundService").SFX.Fireworks:Play()
	end
	Confetti.Parent = workspace
	confettiID+=1
	local myID = confettiID
	RunService:BindToRenderStep("confettiupdate"..myID, Enum.RenderPriority.Camera.Value + 1, function()
		Confetti.CFrame = workspace.CurrentCamera.CFrame
	end)

	for i,v in pairs(Confetti:GetDescendants()) do
		if v:IsA("ParticleEmitter") then
			v.Enabled = true
		end
	end
	task.delay(.8,function()
		for i,v in pairs(Confetti:GetDescendants()) do
			if v:IsA("ParticleEmitter") then
				v.Enabled = false
			end
		end
		task.delay(1,function()
			RunService:UnbindFromRenderStep("confettiupdate"..myID)
			Confetti:Destroy()
		end)
	end)
end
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

module.BezierTween = BezierTween

function module.ShinyStars(UI,Rate,Scale,Dependent)
	if not Rate then
		Rate = 1
	end
	if not Scale then
		Scale = .1
	end
	
	task.spawn(function()
		while task.wait(Rate) do
			if not Dependent.Visible then continue end
			local Star = script.ShinyStar:Clone()
			Star.Parent = UI
			Star.ZIndex = UI.ZIndex + 1
			Star.Position = UDim2.fromScale(math.random(0,100)/100,math.random(0,100)/100)
			Star.Rotation = math.random(0,360)
			Star.Size = UDim2.new()
			Star.Visible = true
			game:GetService("Debris"):AddItem(Star,2)
			Star:TweenSize(UDim2.fromScale(Scale,Scale),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,2,true)
			task.delay(1.7,function()
				TweenService:Create(Star,TweenInfo.new(.3),{ImageTransparency = 1}):Play()
			end)
		end
	end)
end



function module.Sparkles(UI,Count)
	if not Count then
		Count = 10
	end
	for i = 1,Count do
		local Sparkle = script.Sparkle:Clone()
		Sparkle.Parent = UI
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
end

for _,Tab in pairs(Main:WaitForChild("Buttons").Hold:GetChildren()) do
	if Tab:IsA("Frame") then
		for _,Target in pairs(Tab:GetChildren()) do
			if not Target:IsA("Frame") or string.find(Target.Name,"StarterPack") then continue end
			ProcessButton(Target)
		end
	end
end

Communication.LeveledUp.OnClientEvent:Connect(function(Level)
	local LevelUpUI = Plr.PlayerGui.Main.LevelUp
	LevelUpUI.Visible = true
	LevelUpUI.Size = UDim2.new()
	LevelUpUI:TweenSize(UDim2.fromScale(.7,.07),Enum.EasingDirection.Out,Enum.EasingStyle.Elastic,.5,true)
	LevelUpUI.Rotation = -20
	TweenService:Create(LevelUpUI,TweenInfo.new(1,Enum.EasingStyle.Elastic),{Rotation = 0}):Play()
	LevelUpUI.Level.Visible = false
	LevelUpUI.Level.Text = Level
	module.Sparkles(LevelUpUI)
	task.wait(1)
	LevelUpUI.Level.Size = UDim2.new()
	LevelUpUI.Level.Visible = true
	LevelUpUI.Level:TweenSize(UDim2.fromScale(0.7,1.8),Enum.EasingDirection.Out,Enum.EasingStyle.Elastic,2,true)
	module.Sparkles(LevelUpUI.Level)
	task.wait(3)
	LevelUpUI.Level:TweenSize(UDim2.new(),Enum.EasingDirection.Out,Enum.EasingStyle.Linear,.5,true)
	task.wait(.5)
	LevelUpUI:TweenSize(UDim2.new(),Enum.EasingDirection.Out,Enum.EasingStyle.Linear,.5,true)
	task.wait(.5)
	LevelUpUI.Visible = false
end)

--Game specific stuff

do
	local Display = Main:WaitForChild("LevelBar"):WaitForChild("BaitDisplay")
	
	local function Sync()
		local Bait = DataStore:Get("CurrentBait")
		
		if Bait == "" then
			Display.Visible = false
		else
			Display.Visible = true
			local Info = ItemData.Items[Bait]
			Display.Image = Info.Icon
			Display.TextLabel.Text = Format.AddCommas(InventoryUtil.GetAmount(Bait))
		end
	end
	
	DataStore:BindToUpdate("CurrentBait"):Connect(Sync)
	DataStore:BindToUpdate("Inventory"):Connect(Sync)
	
	pcall(Sync)
end

do
	local v = Main:WaitForChild("LevelBar"):WaitForChild("AutoFish")
	local Name = v.Name
	
	module.Buttonize(v.ActualButton,v)
	local Enabled = false

	local function Sync()
		if Enabled then
			v.ImageColor3 = Color3.fromRGB(120, 255, 47)
			v.TextLabel.UIStroke.Color = Color3.fromRGB(16, 70, 8)
		else
			v.ImageColor3 = Color3.fromRGB(255, 49, 104)
			v.TextLabel.UIStroke.Color = Color3.fromRGB(103, 27, 27)
		end
	end

	Sync()

	local function Register()
		Enabled = not Enabled
		_G[Name] = Enabled
		Sync()
		module.Sparkles(v)
		Communication.AutoStatusChanged:Fire(Name,Enabled)
	end

	if v.Name == "AutoFish" then
		Keybinder.BindImageToKeybind(v.Bind,{Enum.KeyCode.DPadRight})
		ContextActionService:BindAction(v.Name,function(_,State)
			if State == Enum.UserInputState.Begin then
				Register()
			end

		end,false,Enum.KeyCode.DPadRight)
	end


	Communication.ForceAutoStatus.Event:Connect(function(Got,T)
		if Name == Got then
			Enabled = T
			_G[Name] = Enabled
			Sync()
			Communication.AutoStatusChanged:Fire(Name,Enabled)
		end
	end)
	
	local function SyncUnlocked()
		v.Visible = UpgradeManager.GetAmount("AutoFish") > 0
	end
	
	SyncUnlocked()
	UpgradeManager.Changed:Connect(SyncUnlocked)

	v.ActualButton.MouseButton1Click:Connect(Register)

	Communication.AutoStatusChanged:Fire(Name,Enabled)
end


local BottomRight = Main:WaitForChild("BottomRight")

for _,Target in pairs(BottomRight:GetChildren()) do
	if Target:IsA("Frame") then
		ProcessButton(Target)
	end
end


warn("Menuhandler initialized",debug.traceback(),script:GetFullName(),RunService:IsServer())

return module