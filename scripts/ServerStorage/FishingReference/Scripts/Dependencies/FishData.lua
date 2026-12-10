local ServerScriptService = game:GetService("ServerScriptService")
local module = {}

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Assets = ReplicatedStorage:WaitForChild("Assets")
local ContentProvider = game:GetService("ContentProvider")
local FishFolder = Assets:WaitForChild("Fish")
local RunService = game:GetService("RunService")
local Format = require(ReplicatedStorage.Modules.Format)
local ItemData = require(ReplicatedStorage.Modules.ItemData)


module.Data = {
	--Island 1
	["Goldfish"] = {
		Color = Color3.fromRGB(255, 119, 21),
		Odds = 10,
		Weight = 1.2,
		Island = 1,
		Index = 1,
		Icon = "rbxassetid://84115805445102",
	},
	["Blobfish"] = {
		Color = Color3.fromRGB(208, 67, 255),
		Odds = 30,
		Weight = 1.4,
		Island = 1,
		Index = 2,
		Icon = "rbxassetid://127910692467697",
	},
	["Clownfish"] = {
		Color = Color3.fromRGB(255, 157, 46),
		Odds = 75,
		Weight = 1.6,
		Island = 1,
		Index = 3,
		Icon = "rbxassetid://83617630712651",
	},
	["Mackerel"] = {
		Color = Color3.fromRGB(125, 160, 255),
		Odds = 150,
		Weight = 2,
		Island = 1,
		Index = 4,
		Icon = "rbxassetid://95246223829293",
	},
	["Swordfish"] = {
		Color = Color3.fromRGB(84, 195, 255),
		Odds = 300,
		Weight = 3,
		Island = 1,
		Index = 5,
		Icon = "rbxassetid://98110251296014",
	},
	["Whale"] = {
		Color = Color3.fromRGB(84, 87, 255),
		Odds = 600,
		Weight = 3,
		Island = 1,
		Index = 6,
		Icon = "rbxassetid://126123617360682",
	},
	
	--Island 2
	["Flying Fish"] = {
		Color = Color3.fromRGB(32, 99, 255),
		Odds = 85,
		Weight = 1.2,
		Island = 2,
		Index = 1,
		Icon = "rbxassetid://74257056536474",
	},
	["Jellyfish"] = {
		Color = Color3.fromRGB(214, 133, 255),
		Odds = 150,
		Weight = 1.4,
		Island = 2,
		Index = 2,
		Icon = "rbxassetid://84151038944837",
	},
	["Piranha"] = {
		Color = Color3.fromRGB(255, 116, 24),
		Odds = 250,
		Weight = 1.6,
		Island = 2,
		Index = 3,
		Icon = "rbxassetid://77161419049050",
	},
	["Seahorse"] = {
		Color = Color3.fromRGB(255, 163, 110),
		Odds = 500,
		Weight = 2,
		Island = 2,
		Index = 4,
		Icon = "rbxassetid://84735169742205",
	},
	["Koi Fish"] = {
		Color = Color3.fromRGB(255, 77, 53),
		Odds = 1000,
		Weight = 3,
		Island = 2,
		Index = 5,
		Icon = "rbxassetid://91983195334114",
	},
	["Shark"] = {
		Color = Color3.fromRGB(49, 128, 255),
		Odds = 1700,
		Weight = 3,
		Island = 2,
		Index = 6,
		Icon = "rbxassetid://81416745465050",
	},
	
	--Island 3
	["Eel"] = {
		Color = Color3.fromRGB(175, 106, 56),
		Odds = 85,
		Weight = 1.2,
		Island = 3,
		Index = 1,
		Icon = "rbxassetid://137929598633263",
	},
	["Flatfish"] = {
		Color = Color3.fromRGB(75, 255, 55),
		Odds = 150,
		Weight = 1.4,
		Island = 3,
		Index = 2,
		Icon = "rbxassetid://111246721963962",
	},
	["Sea Turtle"] = {
		Color = Color3.fromRGB(123, 211, 22),
		Odds = 250,
		Weight = 1.6,
		Island = 3,
		Index = 3,
		Icon = "rbxassetid://80810659108522",
	},
	["Angler Fish"] = {
		Color = Color3.fromRGB(255, 44, 44),
		Odds = 1000,
		Weight = 3,
		Island = 3,
		Index = 4,
		Icon = "rbxassetid://132221410524940",
	},
	["Sharpfish"] = {
		Color = Color3.fromRGB(198, 198, 198),
		Odds = 500,
		Weight = 2,
		Island = 3,
		Index = 5,
		Icon = "rbxassetid://71147515706827",
	},
	["Hammerhead"] = {
		Color = Color3.fromRGB(99, 255, 122),
		Odds = 1700,
		Weight = 3,
		Island = 3,
		Index = 6,
		Icon = "rbxassetid://129490449954493",
	},
	
	--Island 4
	["Tentacle Fish"] = {
		Color = Color3.fromRGB(255, 127, 23),
		Odds = 85,
		Weight = 1.2,
		Island = 4,
		Index = 1,
		Icon = "rbxassetid://108360070788556",
	},
	["Parrotfish"] = {
		Color = Color3.fromRGB(168, 105, 255),
		Odds = 150,
		Weight = 1.4,
		Island = 4,
		Index = 2,
		Icon = "rbxassetid://112522019190060",
	},
	["Lobster"] = {
		Color = Color3.fromRGB(255, 50, 14),
		Odds = 250,
		Weight = 1.6,
		Island = 4,
		Index = 3,
		Icon = "rbxassetid://83812496911987",
	},
	["Lionfish"] = {
		Color = Color3.fromRGB(255, 155, 14),
		Odds = 1000,
		Weight = 3,
		Island = 4,
		Index = 4,
		Icon = "rbxassetid://71671891880320",
	},
	["Paddlefish"] = {
		Color = Color3.fromRGB(255, 180, 29),
		Odds = 500,
		Weight = 2,
		Island = 4,
		Index = 5,
		Icon = "rbxassetid://98518363632971",
	},
	["Rock Basher"] = {
		Color = Color3.fromRGB(255, 201, 109),
		Odds = 1700,
		Weight = 3,
		Island = 4,
		Index = 6,
		Icon = "rbxassetid://116109386792053",
	},
}

--Auto do odds
local function RoundToNiceNumber(N)
	if N < 10 then return math.floor(N + 0.5) end

	local Magnitude = 10 ^ math.floor(math.log(N) / math.log(10))
	local FirstDigit = N / Magnitude
	local RoundingSteps = {1, 1.5, 2, 2.5, 3, 4, 5, 6, 7.5, 8, 9}
	local BestMatch = RoundingSteps[1]

	for _, Step in ipairs(RoundingSteps) do
		if math.abs(Step - FirstDigit) < math.abs(BestMatch - FirstDigit) then
			BestMatch = Step
		end
	end

	return BestMatch * Magnitude
end

function GetOdds(World, Index)
	local Base = 10
	local Multiplier = 2.5
	local WorldScale = 1.5

	if World > 1 then
		local PrevWorldMax = GetOdds(World - 1, 6)
		Base = math.floor(PrevWorldMax * 0.75)
	end

	return math.floor(Base * (Multiplier ^ (Index - 1)))
end


for Name,Data in pairs(module.Data) do
	Data.Odds = RoundToNiceNumber(GetOdds(Data.Island,Data.Index))
end

--End

module.BorderImages = {
	Golden = "rbxassetid://124725342351792",
	Diamond = "rbxassetid://73583231243159",
	Molten = "rbxassetid://113513394705077"
}

function module.FishStrength(Data)
	local Type = Data.Type
	local Info = module.Data[Type]
	
	return Info.Odds
end


local DrawPools = {}

local WorldStrengths = {}

for i,v in pairs(module.Data) do
	local Key = "World"..v.Island
	if not DrawPools[Key] then
		DrawPools[Key] = {}
	end
	
	if v.Index == 1 then
		WorldStrengths[Key] = v.Odds
	end
	DrawPools[Key][i] = (1/v.Odds)*100
end

function module.GetWorldsFish(World)
	return DrawPools[World]
end


function module.GetWorldStrength(World)
	return WorldStrengths[World]
end

function module.FormatInfo(Name)
	local Data = module.Data[Name]
	return {
		Odds = "1 in".." "..Format.AddCommas(Data.Odds),
		Weight = (math.round(Data.Weight*10)/10).." kg"
	}
end
local SizeList = {
	'Normal',
	"Big",
	"Huge",
	"Titan"
}

function module.AvailableForSize(FishData,Fish,ExcludedHash)
	local Found = {}
	for Hash,Data in pairs(Fish) do
		if Data.Locked then continue end
		if Hash == ExcludedHash then continue end
		if Data.Size == FishData.Size and Data.Type == FishData.Type and Data.Craft == FishData.Craft then
			table.insert(Found,Hash)
		end
	end

	return Found
end

function module.HasFish(Inventory,Name,Data)
	for Hash,Fish in pairs(Inventory) do
		print(Fish.Type,"->",Name)
		if Fish.Type == Name then
			if Data then
				local Invalid = false
				for i,v in pairs(Data) do
					if Fish[i] ~= v then
						Invalid = true
						break
					end
				end
				
				return not Invalid,Hash
			else
				return true,Hash
			end
		end
	end
	return false
end

function module.GetNextSize(Size)
	local Result = table.find(SizeList,Size)
	if not Result then return nil end
	return SizeList[Result + 1]
end
function module.MakeFish(Name)
	return {
		Type = Name,
		Locked = false,
		Size = "Normal"
	}
end
function module.FishModel(Data)
	local Name = Data.Type
	
	if not ReplicatedStorage.Assets.Fish:FindFirstChild(Name) then
		warn("Invalid fish has been caught",Name)
	end
	
	local Fish = ReplicatedStorage.Assets.Fish:FindFirstChild(Name):Clone()

	Fish.Anchored = false
	Fish.CanCollide = false
	Fish.CollisionGroup = "Character"

	local Overhead = ReplicatedStorage.Assets.Overhead:Clone()
	Overhead.Parent = Fish
	Overhead.Enabled = true

	local Info = module.FormatInfo(Name)
	Overhead.Odds.Text = Info.Odds
	Overhead.Weight.Text = Info.Weight
	
	local Craft = Data.Craft
	if Craft then
		Fish.TextureID = ""
		Fish.Color = Craft == "Diamond" and Color3.fromRGB(74, 231, 255) or Craft == "Golden" and Color3.fromRGB(255, 161, 30) or Craft == "Molten" and Color3.fromRGB(255, 83, 15)
	end
	
	
	return Fish
end

function module.FormatFishDisplay(Data)
	local List = {}
	if Data.Size then
		table.insert(List,Data.Size)
	end
	if Data.Craft then
		table.insert(List,Data.Craft)
	end

	return List
end

function module.FishHover(Data)
	if typeof(Data) == "string" then
		Data = {
			Type = Data,
		}
	end
	local Name = Data.Type
	local Info = module.Data[Name]

	local List = {
		{
			Type = "Outlined",
			Text = Name
		},
	}

	local Formatted = module.FormatFishDisplay(Data)
	local Empty = true
	for _,_ in pairs(Formatted) do
		Empty = false
		break
	end
	
	if not Empty then
		table.insert(List,{
			Type = "Line"
		})
		
		for i,v in pairs(Formatted) do
			local ColorData = ItemData.Gradients[v]
			table.insert(List,{
				Type = "Block",
				Gradient = ColorData.Gradient,
				OutlineColor = ColorData.Color,
				Text = string.upper(v)
			})
		end
	end

	return List
end

function module.Draw(Data,Luck,Seed)
	local rng = Random.new(Seed or nil)
	local SumChance = 0
	local Ordered = {}
	if not Luck then Luck = 0 end
	if typeof(Data) == "string" then
		Data = DrawPools[Data]
	end

	for Name, Chance in pairs(Data) do
		local Curr = SumChance
		if Chance < 1 then
			Chance *= 1+Luck
		else
			Chance += Luck*2
		end
		
		SumChance += Chance
		table.insert(Ordered, {
			Name;
			Curr;
			SumChance;
		})
	end

	local Chosen = rng:NextNumber(0, SumChance)

	for _, Data in ipairs(Ordered) do
		local Name, Min, Max = unpack(Data)
		if Max >= Chosen and Chosen >= Min then
			return Name
		end
	end

	warn("No draw chosen?! This should never print")
	return nil
end

return module
