-- RollingConfig.luau
-- Tunable values for RIVET's generic roll progression system.

local RollAssetConfig = require(script.Parent.Parent:WaitForChild("Content"):WaitForChild("RollAssetConfig"))

local RollingConfig = {}

RollingConfig.DefaultStats = {
	BaseLuck = 1,
	BaseColumns = 1,
	MaxColumns = 5,
	BaseRollTime = 3,
	MinRollTime = 0.15,
	LuckRollChance = 0.18,
	BonusRollChance = 0.001,
	MaxNonItemRolls = 8,
	BonusChainLengthForJackpot = 3,
	BonusTeaseMultiplier = 100,
	MaxBonusStartChance = 0.25,
}

RollingConfig.Currency = {
	Name = "RollCurrency",
	BaseReward = 1,
	LuckReward = 1,
	BonusReward = 3,
	ItemDenominatorDivisor = 10,
	MaxItemReward = 1000,
}

RollingConfig.DefaultRollData = {
	TotalRolls = 0,
	DiscoveredItems = {},
	LastResults = {},
	ActiveSpecialRolls = {},
	SpecialRollProgression = {},
	Upgrades = {},
}

RollingConfig.SpecialRollKinds = {
	Golden = {
		Key = "golden",
		UpgradeKey = "goldenRolls",
		DefaultMultiplier = 2,
		EnhancedMultiplier = 2.5,
		BaseCadence = 10,
		Icon = RollAssetConfig.Icons.GoldDice,
	},
	Diamond = {
		Key = "diamond",
		UpgradeKey = "diamondRolls",
		DefaultMultiplier = 5,
		EnhancedMultiplier = 6.5,
		BaseCadence = 100,
		Icon = RollAssetConfig.Icons.DiamondDice,
	},
	Void = {
		Key = "void",
		UpgradeKey = "voidRolls",
		DefaultMultiplier = 50,
		EnhancedMultiplier = 65,
		BaseCadence = 1000,
		Icon = RollAssetConfig.Icons.VoidDice,
	},
}

RollingConfig.SpecialRollPriority = {
	"void",
	"diamond",
	"golden",
}

RollingConfig.ForcedRollResults = {
	[1] = {
		{
			{
				Type = "Item",
				ItemId = "goopy",
			},
		},
	},
	[2] = {
		{
			{
				Type = "Item",
				ItemId = "fin",
			},
		},
	},
	[3] = {
		{
			{
				Type = "Item",
				ItemId = "sunset",
			},
		},
	},
	[4] = {
		{
			{
				Type = "Luck",
				Multiplier = 2,
			},
			{
				Type = "Luck",
				Multiplier = 4,
			},
			{
				Type = "Item",
				ItemId = "buggy",
			},
		},
	},
	[11] = {
		{
			{
				Type = "Item",
				ItemId = "cat",
			},
		},
	},
	[24] = {
		{
			{
				Type = "Luck",
				Multiplier = 2,
			},
			{
				Type = "Luck",
				Multiplier = 4,
			},
			{
				Type = "Luck",
				Multiplier = 8,
			},
			{
				Type = "Luck",
				Multiplier = 16,
			},
			{
				Type = "Item",
				ItemId = "orca",
			},
		},
	},
	[62] = {
		{
			{
				Type = "Item",
				ItemId = "spike",
			},
		},
	},
}

return RollingConfig
