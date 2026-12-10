local module = {}


local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local LocalizationService = game:GetService("LocalizationService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Plr = Players.LocalPlayer
local ControlModule = require(Plr:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule"):WaitForChild("ControlModule"))
local PlayerGui = Plr:WaitForChild("PlayerGui")
local Main = PlayerGui:WaitForChild("Main")
local Communication = ReplicatedStorage:WaitForChild("Communication")

local Modules = ReplicatedStorage:WaitForChild("Modules")
local Notification = require(Modules:WaitForChild('Notification'))
local DataStore = require(ReplicatedStorage.Modules.Client.LocalDataStore):Get()
local Balancer = require(ReplicatedStorage.Modules.Balancer)
local FishData = require(ReplicatedStorage.Modules.FishData)


local Core = workspace:WaitForChild("Core")
local Folder = Core:WaitForChild("Fisherman")
local NPCs = Folder:WaitForChild("NPCs")

local function calculateLaunchVelocity(startPos, endPos, arc)
	local g = workspace.Gravity  -- Get the gravity in the workspace
	local displacement = endPos - startPos

	-- Horizontal displacement
	local horizontalDist = Vector3.new(displacement.X, 0, displacement.Z).Magnitude

	-- Calculate time to target based on desired arc height
	local maxHeight = math.max(startPos.Y, endPos.Y) + arc
	local verticalDisplacement = maxHeight - startPos.Y
	local timeToApex = math.sqrt(2 * verticalDisplacement / g)
	local totalTime = timeToApex + math.sqrt(2 * (maxHeight - endPos.Y) / g)

	-- Calculate initial velocities
	local horizontalVelocity = (displacement / totalTime)  -- Divide X and Z displacement by total time
	horizontalVelocity = Vector3.new(horizontalVelocity.X, 0, horizontalVelocity.Z)

	local verticalVelocity = g * timeToApex  -- Velocity required to reach the apex

	-- Combine horizontal and vertical velocities
	local initialVelocity = horizontalVelocity + Vector3.new(0, verticalVelocity, 0)
	return initialVelocity
end


local function OptimizeHumanoid(Humanoid:Humanoid)
	Humanoid:SetStateEnabled(Enum.HumanoidStateType.StrafingNoPhysics,false)
	Humanoid:SetStateEnabled(Enum.HumanoidStateType.Ragdoll,false)
	Humanoid:SetStateEnabled(Enum.HumanoidStateType.Climbing,false)
	Humanoid:SetStateEnabled(Enum.HumanoidStateType.GettingUp,false)
	Humanoid:SetStateEnabled(Enum.HumanoidStateType.Flying,false)
	Humanoid:SetStateEnabled(Enum.HumanoidStateType.Seated,false)
	Humanoid:SetStateEnabled(Enum.HumanoidStateType.Swimming,false)
	Humanoid:SetStateEnabled(Enum.HumanoidStateType.RunningNoPhysics,false)
	Humanoid:SetStateEnabled(Enum.HumanoidStateType.PlatformStanding,false)
end

local LastFullNotify = tick()

local function SpawnFisherman()
	local NPC = ReplicatedStorage.Assets.Fisherman:Clone()
	NPC.Parent = NPCs
	local Index = #NPCs:GetChildren()
	NPC.Name = "Fisherman_"..Index
	
	NPC:PivotTo(Folder.Spawn.CFrame)
	
	for _,v in pairs(NPC:GetDescendants()) do
		if v:IsA("BasePart") then
			v.CollisionGroup = "Character"
		end
	end
	
	local Root = NPC.PrimaryPart
	local Humanoid = NPC:WaitForChild("Humanoid")


	local a:Weld = NPC:FindFirstChild("RightHand"):WaitForChild("RightGrip")
	local m6d = Instance.new("Motor6D")
	m6d.Parent = NPC:FindFirstChild("RightHand")
	m6d.Name = "RightGrip"
	m6d.Part0 = a.Part0
	m6d.Part1 = a.Part1
	m6d.C0 = a.C0
	m6d.C1 = a.C1
	
	a:Destroy()
	
	OptimizeHumanoid(Humanoid)

	local Idle = Humanoid:LoadAnimation(ReplicatedStorage.Assets.Animations.Rod.Idle)
	local Catch = Humanoid:LoadAnimation(ReplicatedStorage.Assets.Animations.Rod.Catch)
	local Reeling = Humanoid:LoadAnimation(ReplicatedStorage.Assets.Animations.Rod.Reeling)
	local Shake = Humanoid:LoadAnimation(ReplicatedStorage.Assets.Animations.Rod.Shake)
	local Casting = Humanoid:LoadAnimation(ReplicatedStorage.Assets.Animations.Rod.Casting)
	local CastIdle = Humanoid:LoadAnimation(ReplicatedStorage.Assets.Animations.Rod.CastIdle)
	local Cast = Humanoid:LoadAnimation(ReplicatedStorage.Assets.Animations.Rod.Cast)

	Idle:Play()
	
	local Overhead = NPC:WaitForChild("Head"):WaitForChild("Overhead")

	local function GoTo(Pos,Timeout)
		if not Timeout then
			Timeout = 10
		end
		local Start = tick()
		repeat
			task.wait()
			Humanoid:MoveTo(Pos)
		until (Vector2.new(Root.Position.X,Root.Position.Z) - Vector2.new(Pos.X,Pos.Z)).Magnitude < 3 or tick() - Start >= Timeout
		
		if tick() - Start >= Timeout then
			Root:PivotTo(CFrame.new(Pos))
		end
	end
	
	local Inventory = {}
	
	local function SyncOverhead()
		local Carry = Balancer.GetBuff("FishermanCarry")
		local Carrying = #Inventory
		
		Overhead.Count.Text = Carrying.."/"..Carry
		
		if (NPC.PrimaryPart.Position - workspace.CurrentCamera.CFrame.Position).Magnitude < 150 then
			for _,v in pairs(Overhead.Hold:GetChildren()) do
				if v:IsA("Frame") and v.Name ~= "Example" then
					v:Destroy()
				end
			end
			
			for i,Data in pairs(Inventory) do
				local Tab = Overhead.Hold.Example:Clone()
				Tab.Visible = true
				Tab.Name = "Tab"..Index
				Tab.Parent = Overhead.Hold

				local Name = Data.Type
				local Info = FishData.Data[Name]
				if not Info then
					warn("No info for fish",Name)
					continue
				end

				Tab.Inner.Icon.Image = Info.Icon
				Tab.Inner.Title.Text = Name
				Tab.Inner.Weight.Text = FishData.FormatInfo(Name).Odds
				Tab.Inner.Lock.Visible = Data.Locked and true or false
				Tab.Inner.Border.Visible = Data.Craft ~= nil
				if Data.Craft then
					Tab.Inner.Border.Image = FishData.BorderImages[Data.Craft]
				end

				Tab.Inner.Background.BackgroundColor3 = Info.Color
				Tab.LayoutOrder = -Info.Odds
			end
		end	
	end

	--Storing logic in a loop, pcall later
	task.spawn(function()
		while task.wait() do
			--Get fish
			local Spot = Folder.Spawn["Spot"..Index]
			GoTo(Spot.WorldPosition)
			local NewCF = Spot.WorldCFrame - Spot.WorldPosition + Root.Position
			TweenService:Create(Root,TweenInfo.new(1),{CFrame = NewCF}):Play()
			task.wait(1)
			Idle:Stop()
			Casting:Play()
			task.wait(1)
			Cast:Play()
			Casting:Stop()
			CastIdle:Play()
			task.wait(3)
			Reeling:Play()
			CastIdle:Stop()
			task.wait(2)
			Reeling:Stop()
			Catch:Play()
			local Result = Communication.FishermanFish:InvokeServer(Index)
			if Result then
				for _,Data in pairs(Result) do
					table.insert(Inventory,Data)
					
					local BobberPos = NPC.PrimaryPart.Position + NPC.PrimaryPart.CFrame.LookVector*8
					local RP = RaycastParams.new()
					RP.FilterDescendantsInstances = {workspace.Ocean}
					RP.FilterType = Enum.RaycastFilterType.Include
					
					local Result = workspace:Raycast(BobberPos,Vector3.new(0,-20,0),RP)
					if Result then
						BobberPos = Vector3.new(BobberPos.X,Result.Position.Y,BobberPos.Z)
					end
					
					local Fish = FishData.FishModel(Data)
					Fish.Parent = workspace.Fish
					Fish.CFrame = CFrame.new(BobberPos)*CFrame.Angles(math.rad(math.random(0,360)),math.rad(math.random(0,360)),math.rad(math.random(0,360)))

					local StartPos = BobberPos
					local EndPos = Root.Position - Root.CFrame.LookVector*7

					local Arc = 25

					Fish.Anchored = false
					Fish.CanCollide = true
					Fish.CollisionGroup = "Character"
					Fish.Velocity = calculateLaunchVelocity(StartPos,EndPos,Arc)

					for _,v in pairs(script.TrailHold:GetChildren()) do
						local A1 = script.TrailHold.A1:Clone()
						local A2 = script.TrailHold.A2:Clone()

						local Trail = script.TrailHold.Trail:Clone()

						A1.Parent = Fish
						A2.Parent = Fish
						Trail.Parent = Fish

						Trail.Attachment0 = A1
						Trail.Attachment1 = A2
					end

					game:GetService("Debris"):AddItem(Fish,3.6)
				end
			end
			SyncOverhead()
			Idle:Play()
			task.wait(1)
			local Carry = Balancer.GetBuff("FishermanCarry")
			if #Inventory >= Carry then
				GoTo(Folder.Spawn.WalkTo.WorldPosition)
				GoTo(Folder.Spawn.Dropoff.WorldPosition)
				local Max = Balancer.GetBuff("FishermanCrateCapacity")
				local Owned = DataStore:Get("FishermanFish")
				local Count = 0
				for _,_ in pairs(Owned) do
					Count += 1
				end
				
				if Count + #Inventory > Max then
					repeat task.wait(3)
						Max = Balancer.GetBuff("FishermanCrateCapacity")
						Owned = DataStore:Get("FishermanFish")
						Count = 0
						for _,_ in pairs(Owned) do
							Count += 1
						end			
						
						if tick() - LastFullNotify >= 8*60 then
							LastFullNotify = tick()
							Notification:SpawnNotification("Your fisherman crate is full!",5,Color3.fromRGB(79, 158, 255),Plr,"Sparkles")
						end
					until Count + #Inventory <= Max
				end
				
				Inventory = {}
				Communication.FishermanUnloadFish:FireServer(Index)
				SyncOverhead()
				GoTo(Folder.Spawn.WalkTo.WorldPosition)
			end		
		end
	end)
end

local function SyncCount()
	local Count = Balancer.GetBuff("Fisherman")
	
	local Current = #NPCs:GetChildren()
	
	local Adding = Count - Current
	Adding = math.clamp(Adding,0,3)
	
	print("Spawning in",Adding,"fisherman")
	
	if Adding > 0 then
		for i = 1,Adding do
			SpawnFisherman()
		end
	end
end

DataStore:BindToUpdate("Upgrades"):Connect(SyncCount)
pcall(SyncCount)

return module
