local m6d
local Tool = script.Parent

print("Running!")


Tool.Equipped:Connect(function()
	local char = Tool.Parent
	local a:Weld = char:FindFirstChild("RightHand"):WaitForChild("RightGrip")
	m6d = Instance.new("Motor6D")
	m6d.Parent = char:FindFirstChild("RightHand")
	m6d.Name = "RightGrip"
	m6d.Part0 = a.Part0
	m6d.Part1 = a.Part1
	m6d.C0 = a.C0
	m6d.C1 = a.C1
	a:Destroy()
end)

Tool.Unequipped:Connect(function()
	m6d:Destroy()
end)

local Players = game:GetService("Players")
local Plr = Players.LocalPlayer

local Char = Plr.Character or Plr.CharacterAdded:Wait()
local Humanoid = Char:WaitForChild("Humanoid")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Root = Char:WaitForChild("HumanoidRootPart")

local Tracks = Humanoid:GetPlayingAnimationTracks()


local Animations = ReplicatedStorage:WaitForChild("Assets"):WaitForChild("Animations")
local RodAnims = Animations.Rod
for i,v in pairs(Tracks) do
	if RodAnims:FindFirstChild(v.Name) then
		v:Stop()
	end
end
local ContextActionService = game:GetService("ContextActionService")
local Communication = ReplicatedStorage:WaitForChild('Communication')
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local GuiService = game:GetService("GuiService")
local FishData = require(ReplicatedStorage.Modules.FishData)
local Balancer = require(ReplicatedStorage.Modules.Balancer)
local Format = require(ReplicatedStorage.Modules.Format)
local UpgradeManager = require(ReplicatedStorage.Modules.UpgradeManager)

local Keybinder = require(ReplicatedStorage.Modules.Client.Keybinder)

local Input = require(ReplicatedStorage.Modules.Client.Input)
local Notification = require(ReplicatedStorage.Modules.Notification)


local PlayerGui = Plr:WaitForChild("PlayerGui")
local Main = PlayerGui:WaitForChild("Main")
local Effects = PlayerGui:WaitForChild("Effects")

local PanicUI = Effects:WaitForChild("Panic")

local MenuHandler = require(Main:WaitForChild("MenuHandler"))

local ChargeUI = Main:WaitForChild("Charge")
ChargeUI.Visible = false
local ReelingUI = Main:WaitForChild("Reeling")
ReelingUI.Visible = false

local Tip = Tool:WaitForChild("Model"):WaitForChild("Main"):WaitForChild("Tip")
local DataStore = require(ReplicatedStorage.Modules.Client.LocalDataStore):Get()


local Idle = Humanoid:LoadAnimation(RodAnims.Idle)
local Casting = Humanoid:LoadAnimation(RodAnims.Casting)
local Cast = Humanoid:LoadAnimation(RodAnims.Cast)
local CastIdle = Humanoid:LoadAnimation(RodAnims.CastIdle)
local Shake = Humanoid:LoadAnimation(RodAnims.Shake)
local Reeling = Humanoid:LoadAnimation(RodAnims.Reeling)
local Catch = Humanoid:LoadAnimation(RodAnims.Catch)

local CastID = 0

local Equipped = false
Tool.Equipped:Connect(function()
	Idle:Play()
	Equipped = true
end)

local StartLock = false

Tool.Unequipped:Connect(function()
	Idle:Stop()
	Equipped = false
	CastID += 1
	
	local Tracks = Humanoid:GetPlayingAnimationTracks()
	for i,v in pairs(Tracks) do
		if RodAnims:FindFirstChild(v.Name) then
			v:Stop()
		end
	end
	for _,v in pairs(workspace.RunningVFX:GetChildren()) do
		if v.Name == "Bobber" then
			v:Destroy()
		end
	end
	ChargeUI.Visible = false
	ReelingUI.Visible = false
	PanicUI.Visible = false
	
	pcall(function()
		RunService:UnbindFromRenderStep("FishingRodSync")
	end)
	
	StartLock = false
end)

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
		Clip:TweenSize(UDim2.new(1, 0, Percent, 0),Enum.EasingDirection.Out,Enum.EasingStyle.Back,.2,true)
		Fill:TweenSize(UDim2.new(1, 0, Over, 0),Enum.EasingDirection.Out,Enum.EasingStyle.Back,.2,true)
	else
		Clip.Size = UDim2.new(1, 0, Percent, 0)
		Fill.Size = UDim2.new(1, 0, Over, 0)
	end
end

function Bezier(t, p0, p1, p2)
	local l1 = p0:lerp(p1, t)
	local l2 = p1:lerp(p2, t)
	local quad = l1:lerp(l2, t)
	return quad
end
function Lerp(a, b, t)
	return a + (b - a) * t
end


local Bobber


local function TryCast()
	if Equipped then
		if not StartLock then
			StartLock = true
			CastID += 1
			local MyCastID = CastID
			ChargeUI.Visible = true

			local function End()
				ChargeUI.Visible = false

				StartLock = false
				CastIdle:Stop()
			end

			local LuckUI = ChargeUI.Luck

			local Frequency = 2
			local StartTime = os.clock()

			local ManualRelease = false
			local Accuracy
			local Con = RunService.RenderStepped:Connect(function(DeltaTime)
				local TimeElapsed = (os.clock() - StartTime)/3

				Accuracy = (math.sin(2 * math.pi * Frequency * TimeElapsed - math.pi / 2) + 1) / 2
				
				if Accuracy >= 1 then
					StartTime = os.clock()
				end

				UpdateBar(ChargeUI,Accuracy,true)
				LuckUI.UIScale.Scale = .3 + Accuracy*.7
				local ACC = (math.round((Accuracy*10)*10)/10)
				LuckUI.Text = "x"..ACC.." Luck"
				LuckUI.Position = UDim2.fromScale(4.012,1-Accuracy)
				
				if ACC == 10 and _G.AutoFish then
					ManualRelease = true
				end
			end)

			Casting:Play()

			local ReleaseCon = Input.Released:Connect(function()
				ManualRelease = true
			end)
			
			repeat task.wait() until ManualRelease or (MyCastID ~= CastID)
			if MyCastID ~= CastID then return end
			if _G.AutoFish then
				Accuracy = 1
			end
			
			ReleaseCon:Disconnect()
			
			ChargeUI.Visible = false

			Casting:Stop()
			Cast:Play()
			CastIdle:Play()
			CastIdle.Looped = true
			Con:Disconnect()
			
			local CastSFX = script.Cast:Clone()
			CastSFX.Parent = Root
			CastSFX:Play()
			game:GetService("Debris"):AddItem(CastSFX,2)

			local LuckMult = (math.round((Accuracy*10)*10)/10)
			local LuckType = LuckMult == 10 and "Perfect" or LuckMult >= 8.5 and "Amazing" or LuckMult >= 6.5 and "Good" or LuckMult >= 4.5 and "Okay" or "Bad"

			local VFX = ReplicatedStorage.Assets.VFX.FishEffects:FindFirstChild(LuckType):Clone()
			VFX.Parent = workspace.RunningVFX
			VFX.CanCollide = false
			VFX.Massless = true
			VFX.Anchored = false
			VFX.CFrame = Root.CFrame
			TweenService:Create(VFX.BillboardGui,TweenInfo.new(.5),{StudsOffsetWorldSpace = Vector3.new(0,2,0)}):Play()
			TweenService:Create(VFX.BillboardGui.CanvasGroup,TweenInfo.new(.5),{Rotation = math.random(1,2) == 1 and -10 or 10}):Play()
			task.delay(.4,function()
				TweenService:Create(VFX.BillboardGui.CanvasGroup,TweenInfo.new(1),{GroupTransparency = 1}):Play()
			end)
			local W = Instance.new("Weld",VFX)
			W.Part0 = VFX
			W.Part1 = Root
			for _,v in pairs(VFX:GetDescendants()) do
				if v:IsA("ParticleEmitter") then
					v:Emit(v:GetAttribute("EmitCount") or 1)
				end
			end
			game:GetService("Debris"):AddItem(VFX,3)

			local RP = RaycastParams.new()
			RP.FilterDescendantsInstances = {workspace.RunningVFX,workspace.VolcanicLocations}
			RP.FilterType = Enum.RaycastFilterType.Exclude
			RP.CollisionGroup = "Character"
			local RayOrigin = Root.Position + Root.CFrame.LookVector * 15
			local Hit = workspace:Raycast(RayOrigin,Vector3.new(0,-20,0),RP)
			if not Hit or Hit.Instance ~= workspace:WaitForChild("Ocean"):WaitForChild("OceanTop") then --update this in future to have a collection service tag!
				Notification:SpawnNotification("Make sure there is water infront of you!",1)
				End()
				return
			end

			task.wait(Cast.Length*.45)
			if MyCastID ~= CastID then return end
			for _,v in pairs(workspace.RunningVFX:GetChildren()) do
				if v.Name == "Bobber" then
					v:Destroy()
				end
			end
			
			local Bobbers = {}
			local BobberLanded = false
			local MainBobber = nil
			for i = 1,Balancer.GetBuff("CastLines") do
				local Bobber = ReplicatedStorage.Assets.VFX.Bobber:Clone()
				if not MainBobber then
					MainBobber = Bobber
				end
				Bobber.Parent = workspace.RunningVFX
				Bobber.Position = Tip.WorldPosition

				local Offset = Vector3.new(math.random(10,40),0,math.random(10,40))/10
				Bobbers[Bobber] = Offset
				local Mesh
				print("1")
				local Bait = DataStore:Get("CurrentBait")
				print("got bait")
				if Bait ~= "" then
					Mesh = ReplicatedStorage.Assets.Bait:FindFirstChild(Bait):Clone()
					Mesh.Massless = true
					Mesh.CanCollide = false
					Mesh.Anchored = true
					Mesh.Parent = Bobber
					Mesh.CFrame = Bobber.CFrame * Mesh.Attach.CFrame
					Mesh.Name = "Bait"
				end

				local StartPos = Tip.WorldPosition
				local EndPos = Vector3.new(Hit.Position.X,0,Hit.Position.Z) + Vector3.new(0,.2,0) + Offset
				local MidPos = StartPos:Lerp(EndPos,.5) + Vector3.new(0,9,0)

				local Timer = 0
				local Con
				Con = RunService.RenderStepped:Connect(function(DT)
					Timer += DT*3
					local Pos = Bezier(math.min(Timer,1),StartPos,MidPos,EndPos)
					Bobber.Position = Pos

					Bobber.Ghost.Position = Tip.WorldPosition
					local M = (Tip.WorldPosition - Bobber.Position).Magnitude
					Bobber.RopeConstraint.Length = M+.5


					if Timer >= 1 then
						Con:Disconnect()
						Bobber:FindFirstChild("Sound"..math.random(1,2)):Play()
						Bobber.Position = EndPos
						BobberLanded = true
						for _,v in pairs(Bobber.VFXAttachment:GetChildren()) do
							if v:IsA("ParticleEmitter") then
								v:Emit(v:GetAttribute("EmitCount") or 1)
							end
						end
					end
				end)

			end
			
			RunService:BindToRenderStep("FishingRodSync",Enum.RenderPriority.Camera.Value-1,function()
				for Bobber,_ in pairs(Bobbers) do
					Bobber.Ghost.Position = Tip.WorldPosition
					local M = (Tip.WorldPosition - Bobber.Position).Magnitude
					if Reeling.IsPlaying then
						Bobber.RopeConstraint.Length = .1
					else
						Bobber.RopeConstraint.Length = M+.5
					end
					local Mesh = Bobber:FindFirstChild("Bait")
					if Mesh then
						Mesh.CFrame = Bobber.CFrame * Mesh.Attach.CFrame
					end
				end
				
			end)
			repeat task.wait() until BobberLanded or (MyCastID ~= CastID)
			if MyCastID ~= CastID then return end
			local WaitingFor = tick() + Balancer.GetBuff("FishingSpeed")

			local LastClickyTarget = tick()
			local LastTargetClick = tick()

			local Con = RunService.RenderStepped:Connect(function()
				if tick() - LastClickyTarget > .7 then
					LastClickyTarget = tick()


					local Target = Main.ClickyTarget:Clone()
					Target.Parent = Main
					Target.Visible = true
					Target.Name = "ActiveClickyTarget"
					Target.Position = UDim2.fromScale(.5 + math.random(-17,17)/100,.5 + math.random(-15,15)/100)
					Target.Size = UDim2.new()
					Target:TweenSize(UDim2.fromScale(.1,.1),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.2,true)
					MenuHandler.Sparkles(Target)

					local function Register()
						MenuHandler.Sparkles(Target)
						LastTargetClick = tick()
						Shake:Play()
						Target:TweenSize(UDim2.new(),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.1,true)
						game:GetService("Debris"):AddItem(Target,.1)
						WaitingFor-=.5
						game.SoundService.SFX.ClickTarget:Play()

						Communication.RegisterTargetClicked:FireServer()
					end
					
					if _G.AutoFish then
						local Level = UpgradeManager.GetAmount("AutoFish")
						local Dur = Level == 1 and .5 or Level == 2 and .35 or Level == 3 and .25
						task.delay(Dur,function()
							Register()
						end)
					end

					Target.MouseButton1Click:Connect(Register)

					task.delay(4,function()
						if Target and Target.Parent then
							Target:TweenSize(UDim2.new(),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,1,true)
							game:GetService("Debris"):AddItem(Target,1)
						end
					end)
				end
			end)


			repeat task.wait() until tick() > WaitingFor or (MyCastID ~= CastID)
			Con:Disconnect()
			for _,v in pairs(Main:GetChildren()) do
				if v.Name == "ActiveClickyTarget" then
					v:TweenSize(UDim2.new(),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.05,true)
					game:GetService("Debris"):AddItem(v,.05)
				end
			end

			if MyCastID ~= CastID then return end
	
			
			CastIdle:Stop()
			Reeling:Play()

			PanicUI.Visible = true

			ReelingUI.Visible = true
			task.spawn(function()
				while ReelingUI.Visible do
					TweenService:Create(ReelingUI,TweenInfo.new(.7,Enum.EasingStyle.Quad,Enum.EasingDirection.InOut),{Rotation = 2}):Play()
					task.wait(.7)
					TweenService:Create(ReelingUI,TweenInfo.new(.7,Enum.EasingStyle.Quad,Enum.EasingDirection.InOut),{Rotation = -2}):Play()
					task.wait(.7)
				end
			end)

			local Progress = .5

			local Shadow = ReplicatedStorage.Assets.VFX.FishShadow:Clone()
			Shadow.Parent = workspace.RunningVFX
			Shadow.Transparency = 1

			TweenService:Create(Shadow,TweenInfo.new(1),{Transparency = .6}):Play()
			local Pos = MainBobber.Position + Vector3.new(math.random(-8,8),-3,math.round(-8,8))
			Shadow.CFrame = CFrame.new(Pos,MainBobber.Position)
			local Dif = (MainBobber.Position-Pos).Unit
			local BobberPos = {}
			for bobber,_ in pairs(Bobbers) do
				BobberPos[bobber] = bobber.Position
			end
			
			local IdealStrength = FishData.GetWorldStrength(Plr:GetAttribute("CurrentWorld"))
			local Strength = Balancer.GetBuff("Strength")
			
			local Rate = Strength/IdealStrength
			
			local Difficulty = math.clamp(15-(Rate*13),2.5,15)
			print("Difficulty",Difficulty)
			print("Rate",Rate)
			print("Strength",Strength)
			print("Ideal",IdealStrength)

			local Con = RunService.RenderStepped:Connect(function(DT)
				
				Progress-=((DT/6)*Difficulty)

				Progress = math.clamp(Progress,0,1)

				PanicUI.ImageTransparency = math.clamp(.4 + ((Progress)*.6),0,1)
				local Gradient = ReelingUI.UIGradient
				local PosColor = Color3.fromRGB(53, 255, 53)
				local NegColor = Color3.fromRGB(128, 179, 255)

				local Seq = nil
				if Progress == 0 then
					Seq = ColorSequence.new({
						ColorSequenceKeypoint.new(0,NegColor),
						ColorSequenceKeypoint.new(1,NegColor)
					})
				elseif Progress == 1 then
					Seq = ColorSequence.new({
						ColorSequenceKeypoint.new(0,PosColor),
						ColorSequenceKeypoint.new(1,PosColor)
					})
				else
					local Pushed = math.clamp(Progress + .001,0,.999)
					Seq = ColorSequence.new({
						ColorSequenceKeypoint.new(0,PosColor),
						ColorSequenceKeypoint.new(Pushed-.001,PosColor),
						ColorSequenceKeypoint.new(Pushed,NegColor),
						ColorSequenceKeypoint.new(1,NegColor)
					})
				end

				Gradient.Color = Seq

				ReelingUI.Line.Position = UDim2.fromScale(.5,1-Progress)

				Shadow.Transparency = Lerp(1,.6,Progress)
				
				for Bobber,Offset in pairs(Bobbers) do
					Bobber.Position = BobberPos[Bobber] - Vector3.new(0,3*(1-Progress),0)
				end
				
				Shadow.CFrame = CFrame.new(MainBobber.Position - Dif*1.6,MainBobber.Position + Dif)
			end)

			local LastClick = 0
			local function DoClick()
				local Level = UpgradeManager.GetAmount("AutoFish")
				local Dur = Level == 1 and .05 or Level == 2 and .04 or Level == 3 and .03 or .06
				
				if tick() - LastClick > (_G.AutoFish and .06 or Dur) then
					LastClick = tick()
					Progress += .12

					MenuHandler.WarpFOV(72,.2)

					local Pulse = Effects.Pulse:Clone()
					Pulse.Name = "ActivePulse"
					Pulse.Parent = Effects
					Pulse.Size = UDim2.new()
					Pulse.Visible = true
					local Inset = GuiService:GetGuiInset()
					Pulse.Position = UDim2.fromOffset(Input.Position.X,Input.Position.Y + Inset.Y)
					Pulse:TweenSize(UDim2.fromScale(.11,.11),Enum.EasingDirection.Out,Enum.EasingStyle.Quad,.6,true)
					task.delay(.4,function()
						TweenService:Create(Pulse,TweenInfo.new(.2),{ImageTransparency = 1}):Play()
					end)

					game:GetService("Debris"):AddItem(Pulse,.6)
				end
			end
			local Con2 = Input.Clicked:Connect(function()
				DoClick()
			end)
			local Con3 = RunService.RenderStepped:Connect(function()
				if _G.AutoFish then
					DoClick()
				end
			end)

			repeat task.wait() until (Progress <= 0 or Progress >= 1) or (MyCastID ~= CastID)
			if MyCastID ~= CastID then return end
			if Progress >= 1 then
				local Caught = Communication.Fish:InvokeServer(MainBobber.Position,Accuracy)
				if Caught then
					for _,Result in pairs(Caught) do
						local Name = Result.Type
						local Info = FishData.Data[Name]
						local C = Info.Color
						local STR = math.floor(C.R*255)..", "..math.floor(C.G*255)..", "..math.floor(C.B*255)
						local DisplayInfo = FishData.FormatInfo(Name)
						local Weight = DisplayInfo.Weight
						local Odds = DisplayInfo.Odds

						if Result.Craft then
							local Color = Result.Craft == "Diamond" and Color3.fromRGB(87, 219, 255) or Result.Craft == "Golden" and Color3.fromRGB(255, 177, 52) or Result.Craft == "Molten" and Color3.fromRGB(255, 83, 3)
							local STR2 = math.floor(Color.R*255)..", "..math.floor(Color.G*255)..", "..math.floor(Color.B*255)
							Notification:SpawnNotification([[Caught a <font color="rgb(]]..STR2..[[)">]]..Result.Craft..[[</font> <font color="rgb(]]..STR..[[)">]]..Odds.." "..Name..[[</font> worth <font color="rgb(103, 255, 56)">]]..("$"..Format.ConvertNumber(Balancer.FishCost(Result)))..[[</font>!]],5,Color3.fromRGB(255, 255, 255),Plr,"Sparkles",{Type = "Fish",Fish = Name,New = Result.New and true or false})
						else
							Notification:SpawnNotification([[Caught a <font color="rgb(]]..STR..[[)">]]..Odds.." "..Name..[[</font> worth <font color="rgb(103, 255, 56)">]]..("$"..Format.ConvertNumber(Balancer.FishCost(Result)))..[[</font>!]],5,Color3.fromRGB(255, 255, 255),Plr,"Sparkles",{Type = "Fish",Fish = Name,New = Result.New and true or false})
						end
					end
				end
			end

			PanicUI.Visible = false
			Con:Disconnect()
			Con2:Disconnect()
			Con3:Disconnect()
			
			Reeling:Stop()
			Catch:Play()



			ReelingUI.Visible = false

			TweenService:Create(Shadow,TweenInfo.new(.3),{Transparency = 1}):Play()
			MainBobber.Bite:Play()
			for Bobber,_ in pairs(Bobbers) do
				task.spawn(function()
				TweenService:Create(Bobber,TweenInfo.new(.1,Enum.EasingStyle.Quad,Enum.EasingDirection.InOut),{
					Position = Bobber.Position - Vector3.new(0,2,0),
				}):Play()


				task.wait(.1)
				local NewPos = Root.Position + Root.CFrame.LookVector*5 + Root.CFrame.UpVector*4

				TweenService:Create(Bobber,TweenInfo.new(.2,Enum.EasingStyle.Linear),{Position = NewPos}):Play()
				game:GetService("Debris"):AddItem(Bobber,.2)
				end)
				
			end
			task.wait(.1)

			

			task.delay(.2*.999,function()
				RunService:UnbindFromRenderStep("FishingRodSync")
			end)

			task.wait(.5)

			End()
		end
	end
end

Input.Clicked:Connect(function()
	TryCast()
end)

RunService.RenderStepped:Connect(function()
	if _G.AutoFish then
		if not StartLock and Equipped then
			TryCast()
		end
	end
end)