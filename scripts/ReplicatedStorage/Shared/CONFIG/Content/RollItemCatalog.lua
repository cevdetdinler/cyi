-- RollItemCatalog.luau
-- Game-tweakable sample content for RIVET's generic rolling system.

local RollItemCatalog = {}

RollItemCatalog.DefaultItemId = "cat"

RollItemCatalog.RarityTiers = {
	{
		Name = "Basic",
		Threshold = 0,
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(241, 252, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(191, 200, 207)),
		}),
		Color = Color3.fromRGB(61, 71, 82),
	},
	{
		Name = "Common",
		Threshold = 6,
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(216, 255, 204)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(130, 255, 92)),
		}),
		Color = Color3.fromRGB(38, 104, 28),
	},
	{
		Name = "Uncommon",
		Threshold = 25,
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(201, 255, 224)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(60, 214, 126)),
		}),
		Color = Color3.fromRGB(24, 119, 78),
	},
	{
		Name = "Rare",
		Threshold = 100,
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(204, 255, 242)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(99, 185, 255)),
		}),
		Color = Color3.fromRGB(38, 95, 160),
	},
	{
		Name = "Epic",
		Threshold = 500,
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(234, 211, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(160, 89, 255)),
		}),
		Color = Color3.fromRGB(101, 59, 176),
	},
	{
		Name = "Legendary",
		Threshold = 2500,
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 224, 204)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 132, 60)),
		}),
		Color = Color3.fromRGB(176, 88, 23),
	},
	{
		Name = "Mythic",
		Threshold = 15000,
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 209, 229)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 66, 156)),
		}),
		Color = Color3.fromRGB(179, 43, 118),
	},
}

RollItemCatalog.Items = {
	cat = {
		DisplayName = "Cat",
		Weight = 1000,
		Image = "rbxassetid://114790114783905",
		MinZone = 1,
		ModelName = "cat",
		Colors = {
			Color3.fromRGB(139, 255, 44),
			Color3.fromRGB(0, 201, 124),
		},
	},
	dog = {
		DisplayName = "Dog",
		Weight = 0,
		Image = "rbxassetid://76770593211430",
		MinZone = 1,
		ModelName = "dog",
		Colors = {
			Color3.fromRGB(93, 255, 161),
			Color3.fromRGB(18, 212, 0),
		},
	},
	bunny = {
		DisplayName = "Bunny",
		Weight = 0,
		Image = "rbxassetid://87335772919694",
		MinZone = 1,
		ModelName = "bunny",
		Colors = {
			Color3.fromRGB(189, 156, 107),
			Color3.fromRGB(119, 92, 73),
		},
	},
	["golden cat"] = {
		DisplayName = "Golden Cat",
		Weight = 0,
		Image = "rbxassetid://92724703044834",
		MinZone = 1,
		ModelName = "golden cat",
		Colors = {
			Color3.fromRGB(255, 201, 72),
			Color3.fromRGB(181, 111, 19),
		},
	},
	["golden dog"] = {
		DisplayName = "Golden Dog",
		Weight = 0,
		Image = "rbxassetid://99391017065031",
		MinZone = 1,
		ModelName = "golden dog",
		Colors = {
			Color3.fromRGB(255, 213, 92),
			Color3.fromRGB(178, 123, 28),
		},
	},
	["golden bunny"] = {
		DisplayName = "Golden Bunny",
		Weight = 0,
		Image = "rbxassetid://98097734768152",
		MinZone = 1,
		ModelName = "golden bunny",
		Colors = {
			Color3.fromRGB(255, 220, 120),
			Color3.fromRGB(176, 128, 42),
		},
	},
	goopy = {
		DisplayName = "Goopy",
		Weight = 160,
		Image = "rbxassetid://93576822965992",
		MinZone = 1,
		ModelName = "goopy",
		Colors = {
			Color3.fromRGB(139, 255, 44),
			Color3.fromRGB(0, 201, 124),
		},
	},
	leafy = {
		DisplayName = "Leafy",
		Weight = 130,
		Image = "rbxassetid://118269267221639",
		MinZone = 1,
		ModelName = "leafy",
		Colors = {
			Color3.fromRGB(93, 255, 161),
			Color3.fromRGB(18, 212, 0),
		},
	},
	sunset = {
		DisplayName = "Sunset",
		Weight = 100,
		Image = "rbxassetid://101910415781230",
		MinZone = 1,
		ModelName = "sunset",
		Colors = {
			Color3.fromRGB(255, 165, 0),
			Color3.fromRGB(255, 100, 50),
		},
	},
	fin = {
		DisplayName = "Fin",
		Weight = 75,
		Image = "rbxassetid://77566745168520",
		MinZone = 1,
		ModelName = "fin",
		Colors = {
			Color3.fromRGB(70, 130, 180),
			Color3.fromRGB(30, 90, 160),
		},
	},
	glo = {
		DisplayName = "Glo",
		Weight = 50,
		Image = "rbxassetid://120805062845282",
		MinZone = 1,
		ModelName = "glo",
		Colors = {
			Color3.fromRGB(200, 100, 255),
			Color3.fromRGB(150, 50, 200),
		},
	},
	buggy = {
		DisplayName = "Buggy",
		Weight = 30,
		Image = "rbxassetid://123639242990439",
		MinZone = 1,
		ModelName = "buggy",
		Colors = {
			Color3.fromRGB(100, 200, 100),
			Color3.fromRGB(50, 150, 50),
		},
	},
	orca = {
		DisplayName = "Orca",
		Weight = 15,
		Image = "rbxassetid://126276994015013",
		MinZone = 1,
		ModelName = "orca",
		Colors = {
			Color3.fromRGB(30, 30, 30),
			Color3.fromRGB(255, 255, 255),
		},
	},
	spike = {
		DisplayName = "Spike",
		Weight = 8,
		Image = "rbxassetid://92978270626547",
		MinZone = 1,
		ModelName = "spike",
		Colors = {
			Color3.fromRGB(180, 80, 80),
			Color3.fromRGB(120, 40, 40),
		},
	},
	sunny = {
		DisplayName = "Sunny",
		Weight = 0,
		Image = "rbxassetid://124866647020868",
		MinZone = 1,
		ModelName = "sunny",
		Craftable = true,
		Colors = {
			Color3.fromRGB(255, 217, 83),
			Color3.fromRGB(255, 133, 64),
		},
	},
}

return RollItemCatalog
