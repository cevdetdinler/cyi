local ReplicatedStorage = game:GetService("ReplicatedStorage")
local module = {}

local FishData = require(ReplicatedStorage.Modules.FishData)
local RunService = game:GetService("RunService")
local IsClient = RunService:IsClient()
local Communication = ReplicatedStorage:WaitForChild("Communication")
local Achievements = require(ReplicatedStorage.Modules.Achievements)
local UpgradeManager = require(ReplicatedStorage.Modules.UpgradeManager)


local OwnsPass,GetData,GetPassive,GetRune,GetAchievementBuff,HasBoost
if IsClient then
	local DataStore = require(ReplicatedStorage.Modules.Client.LocalDataStore):Get()
	local LocalMarketModule = require(ReplicatedStorage.Modules.Client.LocalMarketModule)
	local BoostModule = require(ReplicatedStorage.Modules.BoostModule)

	OwnsPass = function(_,Pass)
		return LocalMarketModule.OwnsPass(Pass)
	end
	GetData = function(_,Data)
		return DataStore:Get(Data)
	end
	GetUpgrade = function(_,Key)
		return UpgradeManager.GetAmount(Key)
	end
	HasBoost = function(_,Key)
		return BoostModule.HasBoost(Key)
	end
	GetAchievementBuff = function(_,Name)
		local AchievementData = DataStore:Get("AchievementData")
		if not AchievementData[Name] then
			return 0
		else
			local Data = AchievementData[Name]
			local Stage = Data.Stage
			local Info = Achievements[Name]


			local Increase = Info.Increase
			local Output = Increase*(Stage-1)

			return Output
		end
	end
else
	local ServerScriptService = game:GetService("ServerScriptService")
	local TJimStore = require(ServerScriptService.TJimStore)

	OwnsPass = function(Plr,Pass)
		return Communication.PlayerOwnsPass:Invoke(Plr,Pass)
	end
	GetData = function(Plr,Data)
		return TJimStore.Get(Plr,Data)
	end
	GetUpgrade = function(Plr,Key)
		return UpgradeManager.GetAmount(Plr,Key)
	end
	HasBoost = function(Plr,Key)
		return Communication.PlayerHasBoost:Invoke(Plr,Key)
	end
	GetAchievementBuff = function(Plr,Name)
		local AchievementData = TJimStore.Get(Plr,"AchievementData")
		if not AchievementData[Name] then
			return 0
		else
			local Data = AchievementData[Name]
			local Stage = Data.Stage
			local Info = Achievements[Name]

			local Increase = Info.Increase
			local Output = Increase*(Stage-1)

			return Output
		end
	end
end

local BuffFunctions = {
	["Luck"] = function(Plr)
		local Luck = 0
		
		Luck += GetUpgrade(Plr,"Luck")

		if HasBoost(Plr,"Lucky Potion I") then
			Luck += .5
		end
		if HasBoost(Plr,"Lucky Potion II") then
			Luck += 1
		end
		if HasBoost(Plr,"Lucky Potion III") then
			Luck += 1.5
		end

		return Luck
	end,
	["FishingSpeed"] = function(Plr) --this basically just reduces the amount of time you gotta click targets for
		--Returning a total duration (in seconds) which it'd take to catch a fish without clicking ANY targets
		local Dur = 4
		Dur -= GetUpgrade(Plr,"FishingSpeed")
		return Dur
	end,
	["Strength"] = function(Plr)
		local Value = 100
		Value += GetUpgrade(Plr,"Strength")
		
		return Value
	end,
	["SellMult"] = function(Plr)
		return 1
	end,
	["QuestRewards"] = function(Plr)
		return 1
	end,
	["WalkSpeed"] = function(Plr)
		return 22
	end,
	["BaitBuff"] = function(Plr)
		--This is a mult
		local Mult = 1
		Mult+=GetUpgrade(Plr,"BaitBuff")
		return Mult
	end,
	["PotionBuff"] = function(Plr)
		local Mult = 1
		Mult+=GetUpgrade(Plr,"PotionBuff")
		return Mult
	end,
	["TreasureChance"] = function(Plr)
		local Chance = 0
		Chance += GetUpgrade(Plr,"TreasureChance")
		return Chance
	end,
	["GoldenChance"] = function(Plr)
		local Chance = 5
		if HasBoost(Plr,"Golden Potion I") then
			Chance += 2
		end
		if HasBoost(Plr,"Golden Potion II") then
			Chance += 3
		end
		if HasBoost(Plr,"Golden Potion III") then
			Chance += 4
		end
		return Chance
	end,
	["DiamondChance"] = function(Plr)
		local Chance = 1
		if HasBoost(Plr,"Diamond Potion I") then
			Chance += 1
		end
		if HasBoost(Plr,"Diamond Potion II") then
			Chance += 2
		end
		if HasBoost(Plr,"Diamond Potion III") then
			Chance += 3
		end
		return Chance
	end,
	["PickupRange"] = function(Plr)
		return 10
	end,
	["CastLines"] = function(Plr)
		local Lines = 1
		if HasBoost(Plr,"Multicast Potion") then
			Lines += 1
		end
		return Lines
	end,
	["GemChance"] = function(Plr)
		return 15 --50% chance of getting ~20 gems from catching a fish
	end,
	["DynamiteChance"] = function(Plr)
		return 0 + GetUpgrade(Plr,"DynamiteChance") 
	end,
	["EnchantmentStarChance"] = function(Plr)
		return 0 + GetUpgrade(Plr,"EnchantmentStarChance")
	end,
	["EnchantmentLuck"] = function(Plr)
		return 1 + GetUpgrade(Plr,"EnchantmentLuck")
	end,
	
	["Fisherman"] = function(Plr)
		local Count = 0
		Count += GetUpgrade(Plr,"Fisherman")
		return Count
	end,
	["FishermanLuck"] = function(Plr)
		local Value = 1
		Value += GetUpgrade(Plr,"FishermanLuck")
		return Value
	end,
	["FishermanCarry"] = function(Plr)
		return 3 + GetUpgrade(Plr,"FishermanCarry")
	end,
	["FishermanSpeed"] = function(Plr)
		local Value = 1
		Value += GetUpgrade(Plr,"FishermanSpeed")
		return Value
	end,
	["FishermanCrateCapacity"] = function(Plr)
		return 20 + GetUpgrade(Plr,"FishermanCrateCapacity")
	end,
}

function module.GetBuff(Buff,Plr)
	if IsClient then
		return BuffFunctions[Buff]()
	else
		return BuffFunctions[Buff](Plr)
	end
end

local CraftBuffs = {
	Golden = .5,
	Diamond = 1
}

if IsClient then
	function module.FishCost(Data)
		local Name = Data.Type
		local Craft = Data.Craft
		
		local Base = FishData.Data[Name].Odds
		local Mult = module.GetBuff("SellMult")
		Mult += (Craft and CraftBuffs[Craft] or 0)
		return math.round(Base*Mult)
	end
else
	function module.FishCost(Data,Plr)
		local Name = Data.Type
		local Craft = Data.Craft
		
		local Base = FishData.Data[Name].Odds
		local Mult = module.GetBuff("SellMult",Plr)
		Mult += (Craft and CraftBuffs[Craft] or 0)
		return math.round(Base*Mult)
	end
end

return module
