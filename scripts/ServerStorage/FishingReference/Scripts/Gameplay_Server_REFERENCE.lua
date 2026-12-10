local ServerStorage = game:GetService("ServerStorage")
local Players = game:GetService("Players")
local ServerScriptService = game:GetService("ServerScriptService")
local PolicyService = game:GetService("PolicyService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Modules = ReplicatedStorage:WaitForChild("Modules")

local TJimStore = require(ServerScriptService.TJimStore)
local Communication = ReplicatedStorage:WaitForChild("Communication")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Timer = require(ReplicatedStorage.Modules.Timer)
local Balancer = require(ReplicatedStorage.Modules.Balancer)
local SyncedTime = require(ServerScriptService.SyncedTime)
local MarketModule = require(ServerScriptService.MarketModule)
local AnimLoader = require(ReplicatedStorage.Modules.AnimLoader)
local BadgeModule = require(ServerScriptService.BadgeModule)
local Funnel = require(ServerScriptService.Funnel)
local FishData = require(ReplicatedStorage.Modules.FishData)
local BI = require(ReplicatedStorage.Modules.BI)
local BoatManager = require(ServerScriptService.BoatManager)
local InventoryManager = require(ServerStorage.Modules.InventoryManager)
local ItemData = require(ReplicatedStorage.Modules.ItemData)
local UpgradeInfo = require(ReplicatedStorage.Modules.UpgradeInfo)
local QuestManager = require(ServerStorage.Modules.QuestManager)
local DropModule = require(ReplicatedStorage.Modules.DropModule)
local NPCQuestManager = require(ServerStorage.Modules.NPCQuestManager)
local BoostModule = require(ReplicatedStorage.Modules.BoostModule)
local AchievementManager = require(ServerStorage.Modules.AchievementManager)
local MerchantInfo = require(ReplicatedStorage.Modules.MerchantInfo)
local Notification = require(ReplicatedStorage.Modules.Notification)
local UpgradeManager = require(ReplicatedStorage.Modules.UpgradeManager)
local Format = require(ReplicatedStorage.Modules.Format)


local Debounces = {}
local Cache = {}

local function CheckDebounce(Plr,Key,Interval)
	if not Debounces[Plr] then
		Debounces[Plr] = {}
	end
	if not Debounces[Plr][Key] then
		Debounces[Plr][Key] = tick()
		return true
	else
		if tick() - Debounces[Plr][Key] >= Interval then
			Debounces[Plr][Key] = tick()
			return true
		end
	end
	
	return false
end

Players.PlayerAdded:Connect(function(Plr)
	print("Player added",Plr)
	Cache[Plr] = {
		FishermanCarry = {}
	}

	local function RefreshCurrentRod()
		local Char = Plr.Character


		local CurrentRod = nil
		local Rods = TJimStore.Get(Plr,"Rods")
		for _,v in pairs(Rods) do
			if v.Equipped then
				CurrentRod = v.Type
				break
			end
		end
		
		if not CurrentRod then
			warn("Somehow",Plr.Name,"has no fishing rod!")
			return
		end
		
		if Plr.Character:FindFirstChild("Fishing Rod") then
			Plr.Character:FindFirstChild("Fishing Rod"):Destroy()
		end
		
		if Plr.Backpack:FindFirstChild("Fishing Rod") then
			Plr.Backpack:FindFirstChild("Fishing Rod"):Destroy()
		end
		
		local Tool = Instance.new("Tool")
		Tool.RequiresHandle = false
		Tool.CanBeDropped = false
		Tool.Name = "Fishing Rod"
		
		local Model = ReplicatedStorage.Assets.Rods:FindFirstChild(CurrentRod):Clone()
		Model.Parent = Tool
		Model.Name = "Model"
		
		local Handle = Instance.new("Part",Tool)
		Handle.Name = "Handle"
		Handle.Size = Vector3.new(.1,.1,.1)
		Handle.Transparency = 1
		Handle.CanCollide = false
		Handle.Massless = true
		Handle.CFrame = Model.PrimaryPart.Handle.WorldCFrame
		
		local WS = Instance.new("WeldConstraint",Handle)
		WS.Part0 = Handle
		WS.Part1 = Model.PrimaryPart
		
		for _,v in pairs(Model:GetDescendants()) do
			if v:IsA("BasePart") then
				v.CanCollide = false
				v.Massless = true
			end
		end
		
		Tool.Parent = Plr.Backpack	
		
		local RodRunner = script.RodRunner:Clone()
		RodRunner.Parent = Tool
		RodRunner.Enabled = true
	end
		

	Plr.CharacterAdded:Connect(function(Char)
		RefreshCurrentRod()
		
		task.wait()
		
		for _,v in pairs(Char:GetDescendants()) do
			if v:IsA("BasePart") then
				v.CollisionGroup = "Character"
			end
		end
		
		Char:WaitForChild("Humanoid").WalkSpeed = Balancer.GetBuff("WalkSpeed",Plr)
	end)

	TJimStore.BindToUpdate(Plr,"Rods"):Connect(RefreshCurrentRod)

	BadgeModule.Give(Plr,3404959075897390)
end)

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

Communication.RegisterTargetClicked.OnServerEvent:Connect(function(Plr)
	QuestManager.AdvanceLevelQuest(Plr,"ClickTargets",1)
end)

Communication.FishermanUnloadFish.OnServerEvent:Connect(function(Plr,Index)
	local FishermanCount = Balancer.GetBuff("Fisherman",Plr)
	if FishermanCount == 0 then return end
	Index = math.clamp(Index,1,FishermanCount)
	
	if #Cache[Plr].FishermanCarry[Index] > 0 then
		local List = Cache[Plr].FishermanCarry[Index]
		
		local Max = Balancer.GetBuff("FishermanCrateCapacity",Plr)
		local Owned = TJimStore.Get(Plr,"FishermanFish")
		local Count = 0
		for _,_ in pairs(Owned) do
			Count += 1
		end
		
		if Count + #List > Max then return end
		
		Cache[Plr].FishermanCarry[Index] = {}
		
		if UpgradeManager.GetAmount(Plr,"FishermanAuto") > 0 then
			local SellList = {}

			for i,v in pairs(List) do
				local Value = Balancer.FishCost(v,Plr)
				local Cash = BI.new(TJimStore.Get(Plr,"Cash"))
				local New = Cash + BI.new(Value)
				
				TJimStore.Set(Plr,"Cash",tostring(New))
			end
		else
			local Inv = TJimStore.Get(Plr,"FishermanFish")
			for _,Data in pairs(List) do
				local Hash = 0
				repeat
					Hash += 1
				until not Inv[tostring(Hash)]
				Inv[tostring(Hash)] = Data
			end

			TJimStore.Set(Plr,"FishermanFish",Inv)
		end
		
	
	end
end)

Communication.FishermanCollect.OnServerEvent:Connect(function(Plr)
	local Fishes = TJimStore.Get(Plr,"FishermanFish")
	local Has = false
	for _,_ in pairs(Fishes) do
		Has = true
		break
	end
	
	if Has then
		TJimStore.Set(Plr,"FishermanFish",{})
		
		local Inv = TJimStore.Get(Plr,"Fish")
		for _,Data in pairs(Fishes) do
			local Hash = 0
			repeat
				Hash += 1
			until not Inv[tostring(Hash)]
			Inv[tostring(Hash)] = Data
		end

		TJimStore.Set(Plr,"Fish",Inv)
		Notification:SpawnNotification("Collected fish!",3,Color3.fromRGB(145, 255, 85),Plr,"Sparkles")
	end
end)

Communication.FishermanFish.OnServerInvoke = function(Plr,Index)
	local FishermanCount = Balancer.GetBuff("Fisherman",Plr)
	if FishermanCount == 0 then return end
	Index = math.clamp(Index,1,FishermanCount)
	
	local DebounceKey = "Fisherman_"..Index
	
	if not CheckDebounce(Plr,DebounceKey,5) then return end
	
	local GoldenChance = Balancer.GetBuff("GoldenChance",Plr)
	local DiamondChance = Balancer.GetBuff("DiamondChance",Plr)

	local Caught = {}

	local Casts = 1 --Could always add this as some op endgame upgrade idk

	for i = 1,Casts do
		local Luck = 1 -- Calculate base luck here

		Luck+=Balancer.GetBuff("FishermanLuck",Plr)

		local Name = FishData.Draw("World2",Luck)

		local RNG = Random.new()
		local Craft = nil
		if RNG:NextNumber(0,100) <= DiamondChance then
			Craft = "Diamond"
		elseif RNG:NextNumber(0,100) <= GoldenChance then
			Craft = "Golden"
		end
		
		
		
		local Obj = FishData.MakeFish(Name)
		Obj.Craft = Craft

		if not Cache[Plr].FishermanCarry[Index] then
			Cache[Plr].FishermanCarry[Index] = {}
		end
		table.insert(Cache[Plr].FishermanCarry[Index],Obj)
		table.insert(Caught,Obj)
	end

	return Caught 
end

Communication.Fish.OnServerInvoke = function(Plr,BobberPos,Accuracy)
	local Casts = Balancer.GetBuff("CastLines",Plr)
	Accuracy = math.clamp(Accuracy,0,1)

	local Char = Plr.Character
	local Root = Char.PrimaryPart

	if (BobberPos - Root.Position).Magnitude > 45 then
		return nil
	end

	local GoldenChance = Balancer.GetBuff("GoldenChance",Plr)
	local DiamondChance = Balancer.GetBuff("DiamondChance",Plr)
	local TreasureChance = Balancer.GetBuff("TreasureChance",Plr)
	local DynamiteChance = Balancer.GetBuff("DynamiteChance",Plr)

	local Caught = {}

	local RNG = Random.new()
	
	local function RollFish(Normal)
		local Bait = nil
		
		if Normal then
			Bait = TJimStore.Get(Plr,"CurrentBait")
			if Bait ~= "" then
				local Has = InventoryManager.GetAmount(Plr,Bait)
				if Has <= 0 then
					Bait = nil
				else
					InventoryManager.RemoveItem(Plr,Bait,1)
					QuestManager.AdvanceLevelQuest(Plr,"UseBait",1)
					AchievementManager.Advance(Plr,"Bait galore",1)
				end
				if Has <= 1 then
					TJimStore.Set(Plr,"CurrentBait","")
				end
			else
				Bait = nil
			end
		end
		
		
		local Luck = 1 -- Calculate base luck here
		if Bait then
			local LuckIncrease = ItemData.Items[Bait].LuckMult
			LuckIncrease *= Balancer.GetBuff("BaitBuff",Plr)
			Luck += LuckIncrease
		end

		Luck+=Balancer.GetBuff("Luck",Plr)
		Luck*=(Accuracy+.3)

		local Name = FishData.Draw(Plr:GetAttribute("CurrentWorld"),Luck)

		local Craft = nil
		if RNG:NextNumber(0,100) <= DiamondChance then
			Craft = "Diamond"
		elseif RNG:NextNumber(0,100) <= GoldenChance then
			Craft = "Golden"
		end
		
		local InMoltenZone = false
		for _,v in pairs(workspace.VolcanicLocations:GetChildren()) do
			if (BobberPos - v.Position).Magnitude < v.Size.Y/2 then
				if v:GetAttribute("Enabled") then
					InMoltenZone = true
				end
			end
		end
		
		if InMoltenZone then
			Craft = "Molten"
		end

		if Normal then
			local GemChance = Balancer.GetBuff("GemChance",Plr)
			if RNG:NextNumber(0,100) <= GemChance then
				DropModule.Emit("Gems",10,20,Plr.Character.PrimaryPart.Position,Plr)
			end

		end


		local Obj = FishData.MakeFish(Name)
		Obj.Craft = Craft
		
		return Obj
	end

	if UpgradeManager.GetAmount(Plr,"Enchanting") > 0 then
		local EnchantmentStarChance = Balancer.GetBuff("EnchantmentStarChance",Plr)
		
		if RNG:NextNumber(0,100) <= EnchantmentStarChance then
			Notification:SpawnNotification("You found an Enchantment Star!",4,Color3.fromRGB(167, 78, 255),Plr,"Sparkles")
			InventoryManager.GetAmount(Plr,"Enchantment Star",1)
		end
	end

	if RNG:NextNumber(0,100) <= DynamiteChance then
		Notification:SpawnNotification("You found a dynamite!",4,Color3.fromRGB(255, 32, 32),Plr,"Sparkles")
		Communication.RenderDynamite:FireClient(Plr,BobberPos)
		for i = 1,math.random(4,8) do
			local Obj = RollFish(false)

			local Fish = FishData.FishModel(Obj)
			Fish.Parent = workspace.Fish
			Fish.CFrame = CFrame.new(BobberPos)*CFrame.Angles(math.rad(math.random(0,360)),math.rad(math.random(0,360)),math.rad(math.random(0,360)))
			Fish:SetNetworkOwner(nil)

			local StartPos = BobberPos
			local EndPos = Root.Position - Root.CFrame.LookVector*7

			local Arc = 12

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

			local Inv = TJimStore.Get(Plr,"Fish")
			local Hash = 0
			repeat
				Hash += 1
			until not Inv[tostring(Hash)]
			Inv[tostring(Hash)] = Obj
			table.insert(Caught,Obj)
			TJimStore.Set(Plr,"Fish",Inv)
		end
	
	end

	if RNG:NextNumber(0,100) <= TreasureChance then
		Notification:SpawnNotification("You found a treasure chest!",4,Color3.fromRGB(255, 212, 41),Plr,"Sparkles")

		do
			InventoryManager.GiveItem(Plr,"Basic Treasure",1)

			local Chest = ReplicatedStorage.Assets.VFX.Chest:Clone()
			Chest.Parent = workspace.Fish
			Chest.CFrame = CFrame.new(BobberPos)*CFrame.Angles(math.rad(math.random(0,360)),math.rad(math.random(0,360)),math.rad(math.random(0,360)))

			local StartPos = BobberPos
			local EndPos = Root.Position - Root.CFrame.LookVector*7

			local Arc = 12

			Chest.Anchored = false
			Chest.CanCollide = true
			Chest.CollisionGroup = "Character"
			Chest.Velocity = calculateLaunchVelocity(StartPos,EndPos,Arc)
			Chest:SetNetworkOwner(nil)




			for _,v in pairs(script.TrailHold:GetChildren()) do
				local A1 = script.TrailHold.A1:Clone()
				local A2 = script.TrailHold.A2:Clone()

				local Trail = script.TrailHold.Trail:Clone()

				A1.Parent = Chest
				A2.Parent = Chest
				Trail.Parent = Chest

				Trail.Attachment0 = A1
				Trail.Attachment1 = A2
			end


			game:GetService("Debris"):AddItem(Chest,3.6)
		end
	end
	
	for i = 1,Casts do
		--Register bait usage
		local Obj = RollFish(true)

		local Fish = FishData.FishModel(Obj)
		Fish.Parent = workspace.Fish
		Fish.CFrame = CFrame.new(BobberPos)*CFrame.Angles(math.rad(math.random(0,360)),math.rad(math.random(0,360)),math.rad(math.random(0,360)))
		Fish:SetNetworkOwner(nil)

		local StartPos = BobberPos
		local EndPos = Root.Position - Root.CFrame.LookVector*7

		local Arc = 12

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



		QuestManager.AdvanceLevelQuest(Plr,"CatchFish",1)
		AchievementManager.Advance(Plr,"Fishy Business",1)

		local Inv = TJimStore.Get(Plr,"Fish")
		local Index = TJimStore.Get(Plr,"Index")
		local New = true
		if table.find(Index,Obj.Type) then
			New = false
		end
		local Hash = 0
		repeat
			Hash += 1
		until not Inv[tostring(Hash)]
		Inv[tostring(Hash)] = Obj
		TJimStore.Set(Plr,"Fish",Inv)
		Obj.New = New
		table.insert(Caught,Obj)
		
		game:GetService("Debris"):AddItem(Fish,3.6)
	end

	
	return Caught 
end

Communication.SellAll.OnServerEvent:Connect(function(Plr)
	local Fish = TJimStore.Get(Plr,"Fish")

	local List = {}

	for i,v in pairs(Fish) do
		if not v.Locked then
			local Value = Balancer.FishCost(v,Plr)
			Fish[i] = nil
			v.Value = Balancer.FishCost(v,Plr)
			table.insert(List,v)
		end
	end
	
	if #List > 0 then
		TJimStore.Set(Plr,"Fish",Fish)
		--local Cash = BI.new(TJimStore.Get(Plr,"Cash"))
		--local New = Cash + BI.new(Value)
		
		--TJimStore.Set(Plr,"Cash",tostring(New))
		
		local LM,Closest = math.huge,nil
		for _,v in pairs(workspace.Core.Buttons:GetChildren()) do
			if v.Name == "SellFish" then
				local M = (v.Position - Plr.Character.PrimaryPart.Position).Magnitude
				if M <= LM then
					LM = M
					Closest = v.Position
				end
			end
 		end
		
		Communication.VisualizeFishSelling:FireClient(Plr,List,Closest)
		task.wait(.4)
		for i,v in pairs(List) do
			task.wait(.05)
			DropModule.Emit("Cash",3,BI.new(v.Value),Closest,Plr)
		end
	end

end)

Communication.DeleteFish.OnServerEvent:Connect(function(Plr,Hash)
	local Fish = TJimStore.Get(Plr,"Fish")
	if Fish[Hash] and not Fish[Hash].Locked then
		local Fish = TJimStore.Get(Plr,"Fish")
		Fish[Hash] = nil
		TJimStore.Set(Plr,"Fish",Fish)
		print("Deleted Fish :c")
	end
end)

local ValidMainUpgrades = {
	"Luck",
	"Strength"
}

Communication.BuyMainUpgrade.OnServerEvent:Connect(function(Plr,Upgrade)
	if not table.find(ValidMainUpgrades,Upgrade) then return end
	
	local Key = Upgrade.."Upgrade"
	
	if InventoryManager.HasItem(Plr,"Skillpoint",1) then
		InventoryManager.RemoveItem(Plr,"Skillpoint",1)
		
		TJimStore.Increment(Plr,Key,1)
	end
end)

Communication.CraftFish.OnServerEvent:Connect(function(Plr,Hash)
	local Fish = TJimStore.Get(Plr,"Fish")
	local Data = Fish[Hash]
	local Needed = 3

	local Available = FishData.AvailableForSize(Data,Fish)
	if #Available >= Needed then
		local Others = FishData.AvailableForSize(Data,Fish,Hash)
		for i = 1,Needed-1 do
			Fish[Others[i]] = nil
		end

		Fish[Hash].Size = FishData.GetNextSize(Data.Size)

		TJimStore.Set(Plr,"Fish",Fish)
		QuestManager.AdvanceLevelQuest(Plr,"CraftFish",Needed)

	end
end)

Communication.LockFish.OnServerEvent:Connect(function(Plr,Hash)
	local Fish = TJimStore.Get(Plr,"Fish")
	if Fish[Hash] then
		print("Locked/Unlocked fish")
		Fish[Hash].Locked =  not Fish[Hash].Locked
		TJimStore.Set(Plr,"Fish",Fish)
	end
end)

Communication.SetCurrentWorld.OnServerEvent:Connect(function(Plr,Index)
	if not workspace.FishingRegions:FindFirstChild(Index) then return end

	Plr:SetAttribute("CurrentWorld",Index)

end)

local function RegisterMerchantPurchase(Plr,Item)
	local Time = workspace:GetAttribute("Time")
	local Loot = MerchantInfo.GetLoot(Time)
	local Slot = MerchantInfo.ToTimeSlot(Time)
	local Info = TJimStore.Get(Plr,"MerchantInfo")

	if Info.Slot ~= Slot then
		Info.Slot = Slot
		Info.Bought = {}
	end

	if not Info.Bought[Item] then
		Info.Bought[Item] = true
	end

	TJimStore.Set(Plr,"MerchantInfo",Info)
end

Communication.BuyFromMerchant.OnServerEvent:Connect(function(Plr,Item)
	local Time = workspace:GetAttribute("Time")
	local Loot = MerchantInfo.GetLoot(Time)
	local Slot = MerchantInfo.ToTimeSlot(Time)
	local Info = TJimStore.Get(Plr,"MerchantInfo")

	if Info.Slot == Slot and Info.Bought[Item] then
		return
	end
	print("Current loot on server is",Loot)
	if table.find(Loot,Item) then
		local SaleInfo = MerchantInfo.List[Item]
		local Gems = TJimStore.Get(Plr,"Gems")
		if Gems >= SaleInfo.Cost then
			TJimStore.Increment(Plr,"Gems",-SaleInfo.Cost)
			InventoryManager.GiveItem(Plr,Item,1)
			RegisterMerchantPurchase(Plr,Item)
		end
	else
		warn(Plr.Name,"attempted to purchase an invalid merchant item",Item)
	end
end)

Communication.SetBait.OnServerEvent:Connect(function(Plr,Bait)
	if not Bait then
		if TJimStore.Get(Plr,"CurrentBait") ~= "" then
			TJimStore.Set(Plr,"CurrentBait","")
		end
	else
		if InventoryManager.HasItem(Plr,Bait,1) then
			local Info = ItemData.Items[Bait]
			if Info.Type == "Bait" then
				TJimStore.Set(Plr,"CurrentBait",Bait)
			end
		end
	end
end)

Communication.EquipFish.OnServerEvent:Connect(function(Plr,Hash)
	local Fish = TJimStore.Get(Plr,"Fish")
	local Data = Fish[Hash]
	
	local FishName = Data.Type
	

	local Tool = Instance.new("Tool")
	Tool.RequiresHandle = false
	Tool.CanBeDropped = false
	Tool.Name = "Fish"

	local Model = ReplicatedStorage.Assets.Fish:FindFirstChild(FishName):Clone()
	Model.Parent = Tool
	Model.Name = "Model"
	Tool:SetAttribute("Type",FishName)

	local Handle = Instance.new("Part",Tool)
	Handle.Name = "Handle"
	Handle.Size = Vector3.new(.1,.1,.1)
	Handle.Transparency = 1
	Handle.CanCollide = false
	Handle.Massless = true
	Handle.CFrame = Model.CFrame

	local WS = Instance.new("WeldConstraint",Handle)
	WS.Part0 = Handle
	WS.Part1 = Model

	Model.CanCollide = false
	Model.Massless = true


	Tool.Parent = Plr.Backpack	
end)

Communication.Upgrade.OnServerEvent:Connect(function(Plr)
	local Index = TJimStore.Get(Plr,"Upgrades")

	local Info = UpgradeInfo.Default[Index+1]

	if BI.new(TJimStore.Get(Plr,"Cash")) >= BI.new(Info.Cost) then
		local New = BI.new(TJimStore.Get(Plr,"Cash")) - BI.new(Info.Cost)
		TJimStore.Set(Plr,"Cash",tostring(New))
		
		TJimStore.Increment(Plr,"Upgrades",1)
	end
end)

Communication.SetEquippedRod.OnServerEvent:Connect(function(Plr,Hash)
	local Rods = TJimStore.Get(Plr,"Rods")
	if not Rods[Hash] then return end
	for Hash2,Data in pairs(Rods) do
		Data.Equipped = Hash2 == Hash
	end
	TJimStore.Set(Plr,"Rods",Rods)
end)

Communication.BuyBait.OnServerEvent:Connect(function(Plr,Bait,PurchaseType)
	local Count = PurchaseType == 1 and 1 or 20
	
	local Info = ItemData.Items[Bait]
	
	local Gems = TJimStore.Get(Plr,"Gems")
	local Cost = Info.Cost*Count
	
	if Gems >= Cost then
		TJimStore.Increment(Plr,"Gems",-Cost)
		InventoryManager.GiveItem(Plr,Bait,Count)
	else
		warn(Plr.Name,"cannot afford bait")
	end
end)

local Enchantments = require(ReplicatedStorage.Modules.Enchantments)
local LootTables = require(ReplicatedStorage.Modules.LootTables)

Communication.EnchantRod.OnServerInvoke = function(Plr,Hash)
	local Rods = TJimStore.Get(Plr,"Rods")
	
	local Rod = Rods[Hash]
	
	if InventoryManager.GetAmount(Plr,"Enchantment Star") >= 3 then
		InventoryManager.RemoveItem(Plr,"Enchantment Star",3)

		local Rolled = LootTables.DoRoll(Enchantments.Pool,nil,Balancer.GetBuff("EnchantmentLuck",Plr))
		Rod.Enchantment = Rolled
		
		TJimStore.Set(Plr,"Rods",Rods)
		print(Plr.Name,"rolled enchantment",Rolled)
		
		return Rolled
	end
	
	return
end

local UpdateInfo = require(ReplicatedStorage.Modules.UpdateInfo)

ReplicatedStorage.Communication.SyncPlayedUpdate.OnServerEvent:Connect(function(Plr)
	local Last = TJimStore.Get(Plr,"LastUpdatePlayed")
	local Current = #UpdateInfo

	if Last < Current then
		TJimStore.Set(Plr,"LastUpdatePlayed",Current)
	end
end)

Players.PlayerRemoving:Connect(function(Plr)
	Debounces[Plr] = nil
	Cache[Plr] = nil
end)

task.spawn(function()
	while task.wait(1) do
		workspace:SetAttribute("Time",SyncedTime.GetTime())
		pcall(function()
			workspace:SetAttribute("IsWeekend",SyncedTime.IsWeekend())
		end)
	end
end)

local Locations = workspace:WaitForChild("VolcanicLocations")

local function SetVis(v,Toggle)
	v.Attachment.BillboardGui.Enabled = Toggle
	
	for _,v in pairs(v:GetDescendants()) do
		if v:IsA("ParticleEmitter") or v:IsA("Beam") then
			v.Enabled = Toggle
		end
	end
	
	v.Transparency = Toggle and 0 or 1
end

for _,v in pairs(Locations:GetChildren()) do
	SetVis(v,false)
end

task.spawn(function()
	while true do
		task.wait(math.random(5,10)) --Modify to be 12-20 minuets
		
		local List = Locations:GetChildren()
		local Chosen = List[math.random(1,#List)]
		
		local Start = workspace.Core.MeteorSpawn.Position
		
		local Dis = (Chosen.Position - Start).Magnitude
		local Dur = Dis/88
		
		Communication.DoMeteor:FireAllClients(Chosen.Position,Dur)
		
		task.wait(Dur)
		
		--Add more visual code
		
		SetVis(Chosen,true)
		Chosen:SetAttribute("Enabled",true)
		local Con,Start = nil,tick()
		
		local Closest,LM = nil,math.huge
		for _,v in pairs(workspace.FishingRegions:GetChildren()) do
			local M = (Chosen.Position - v.Position).Magnitude
			if M <= LM then
				LM = M
				Closest = v.Display.BillboardGui.Title.Text
			end
		end
		
		Communication.ChatMsg:FireAllClients("<font color=\"rgb(255, 68, 0)\">A Meteor</font> has landed near "..Closest.."!")
		
		Con = workspace:GetAttributeChangedSignal("Time"):Connect(function()
			Chosen.Attachment.BillboardGui.Timer.Text = Format.SmartTimeFormat(7*70 - (tick() - Start))
		end)
		task.wait(7*70)
		Con:Disconnect()
		Chosen:SetAttribute("Enabled",false)
		SetVis(Chosen,false)
	end
end)