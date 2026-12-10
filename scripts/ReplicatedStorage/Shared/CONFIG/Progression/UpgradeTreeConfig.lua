-- UpgradeTreeConfig.luau
-- Game-tweakable roll upgrade tree used by RIVET's UpgradeManager.

local RollAssetConfig = require(script.Parent.Parent:WaitForChild("Content"):WaitForChild("RollAssetConfig"))

local UpgradeTreeConfig = {}

UpgradeTreeConfig.OriginDependency = "origin"

UpgradeTreeConfig.Sides = {
	Origin = 0,
	Top = 1,
	TopRight = 2,
	BotRight = 3,
	Bot = 4,
	BotLeft = 5,
	TopLeft = 6,
}

UpgradeTreeConfig.Coords = {
	[UpgradeTreeConfig.Sides.Origin] = Vector2.new(0, 0),
	[UpgradeTreeConfig.Sides.Top] = Vector2.new(0, -0.9),
	[UpgradeTreeConfig.Sides.Bot] = Vector2.new(0, 0.9),
	[UpgradeTreeConfig.Sides.TopRight] = Vector2.new(0.4, -0.45),
	[UpgradeTreeConfig.Sides.BotRight] = Vector2.new(0.4, 0.45),
	[UpgradeTreeConfig.Sides.TopLeft] = Vector2.new(-0.4, -0.45),
	[UpgradeTreeConfig.Sides.BotLeft] = Vector2.new(-0.4, 0.45),
}

UpgradeTreeConfig.LevelValues = {
	Luck = {
		[0] = 1,
		[1] = 1.2,
		[2] = 1.5,
		[3] = 2,
		[4] = 2.5,
		[5] = 3,
		[6] = 3.5,
		[7] = 4,
		[8] = 4.5,
		[9] = 5,
		[10] = 5.5,
		[11] = 6,
		[12] = 6.5,
		[13] = 7,
		[14] = 7.5,
		[15] = 8,
	},
	RollSpeed = {
		[0] = 1,
		[1] = 1.1,
		[2] = 1.2,
		[3] = 1.3,
		[4] = 1.4,
		[5] = 1.5,
		[6] = 1.6,
	},
	CloverRolls = {
		[0] = 1,
		[1] = 1.1,
		[2] = 1.2,
		[3] = 1.3,
		[4] = 1.4,
		[5] = 1.5,
	},
	BonusRolls = {
		[0] = 1,
		[1] = 1.05,
		[2] = 1.1,
		[3] = 1.15,
	},
	ExtraRollChance = {
		[0] = 0,
		[1] = 0.01,
		[2] = 0.02,
		[3] = 0.03,
	},
	RollCurrencyMultiplier = {
		[0] = 1,
		[1] = 1.25,
		[2] = 1.5,
		[3] = 2,
		[4] = 4,
		[5] = 8,
		[6] = 16,
		[7] = 32,
		[8] = 64,
	},
	SpecialRollCadence = {
		golden = {
			[1] = 10,
			[2] = 9,
			[3] = 8,
		},
		diamond = {
			[1] = 100,
			[2] = 90,
			[3] = 75,
		},
		void = {
			[1] = 1000,
			[2] = 950,
			[3] = 900,
		},
	},
}

local Main = {
	backpack = {
		Name = "Backpack",
		Description = "Unlock roll item storage hooks for games that use inventory.",
		Dependency = UpgradeTreeConfig.OriginDependency,
		Side = UpgradeTreeConfig.Sides.Origin,
		Icon = RollAssetConfig.Icons.Backpack,
		Cost = {
			Currency = "RollCurrency",
			Amount = 25,
		},
	},
	autoRoll = {
		Name = "Auto Roll",
		Description = "Allow the roll controller to keep rolling automatically.",
		Dependency = "backpack",
		Side = UpgradeTreeConfig.Sides.Top,
		Icon = RollAssetConfig.Icons.AutoRoll,
		Cost = {
			Currency = "RollCurrency",
			Amount = 200,
		},
	},
	diamondRolls = {
		Name = "Diamond Rolls",
		Description = "Unlock a periodic 5x luck roll.",
		Dependency = "goldenRolls3",
		Side = UpgradeTreeConfig.Sides.Top,
		Icon = RollAssetConfig.Icons.DiamondDice,
		Cost = {
			Currency = "RollCurrency",
			Amount = 25000,
		},
	},
	voidRolls = {
		Name = "Void Rolls",
		Description = "Unlock a rare periodic 50x luck roll.",
		Dependency = "diamondRolls",
		Side = UpgradeTreeConfig.Sides.Top,
		Icon = RollAssetConfig.Icons.VoidDice,
		Cost = {
			Currency = "RollCurrency",
			Amount = 250000,
		},
	},
}

for Level, Upgrade in ipairs({
	{ "Roll Speed", "backpack", UpgradeTreeConfig.Sides.BotRight, 25 },
	{ "Faster Rolls", "rollSpeed1", UpgradeTreeConfig.Sides.BotRight, 100 },
	{ "Rapid Rolls", "rollSpeed2", UpgradeTreeConfig.Sides.BotRight, 1000 },
	{ "Quick Rolls", "rollSpeed3", UpgradeTreeConfig.Sides.Bot, 3000 },
	{ "Speed Rolls", "rollSpeed4", UpgradeTreeConfig.Sides.Bot, 9000 },
	{ "Lightning Rolls", "rollSpeed5", UpgradeTreeConfig.Sides.Bot, 27000 },
}) do
	Main["rollSpeed" .. Level] = {
		Name = Upgrade[1],
		Dependency = Upgrade[2],
		Description = tostring(math.round((UpgradeTreeConfig.LevelValues.RollSpeed[Level] - 1) * 100)) .. "% faster rolls.",
		Side = Upgrade[3],
		Icon = RollAssetConfig.Icons.Dice,
		Cost = {
			Currency = "RollCurrency",
			Amount = Upgrade[4],
		},
	}
end

for Level, Upgrade in ipairs({
	{ "Extra Roll", "rollSpeed4", UpgradeTreeConfig.Sides.BotRight, 6000 },
	{ "Bonus Column", "extraRollChance1", UpgradeTreeConfig.Sides.BotRight, 15000 },
	{ "Column Surge", "extraRollChance2", UpgradeTreeConfig.Sides.Bot, 35000 },
}) do
	Main["extraRollChance" .. Level] = {
		Name = Upgrade[1],
		Dependency = Upgrade[2],
		Description = tostring(math.round(UpgradeTreeConfig.LevelValues.ExtraRollChance[Level] * 100)) .. "% chance for another roll column.",
		Side = Upgrade[3],
		Icon = RollAssetConfig.Icons.Dice,
		Cost = {
			Currency = "RollCurrency",
			Amount = Upgrade[4],
		},
	}
end

for Level, Upgrade in ipairs({
	{ "More Clovers", "rollSpeed1", UpgradeTreeConfig.Sides.TopRight, 125 },
	{ "More Clovers II", "cloverRolls1", UpgradeTreeConfig.Sides.TopRight, 1500 },
	{ "More Clovers III", "cloverRolls2", UpgradeTreeConfig.Sides.BotRight, 10000 },
	{ "More Clovers IV", "cloverRolls3", UpgradeTreeConfig.Sides.BotRight, 70000 },
	{ "More Clovers V", "cloverRolls4", UpgradeTreeConfig.Sides.Bot, 210000 },
}) do
	Main["cloverRolls" .. Level] = {
		Name = Upgrade[1],
		Dependency = Upgrade[2],
		Description = "Luck rolls happen " .. tostring(math.round((UpgradeTreeConfig.LevelValues.CloverRolls[Level] - 1) * 100)) .. "% more often.",
		Side = Upgrade[3],
		Icon = RollAssetConfig.Icons.Luck,
		Cost = {
			Currency = "RollCurrency",
			Amount = Upgrade[4],
		},
	}
end

for Level, Upgrade in ipairs({
	{ "Bonus Chance", "rollSpeed1", UpgradeTreeConfig.Sides.Bot, 300 },
	{ "Bonus Chains", "bonusRolls1", UpgradeTreeConfig.Sides.Bot, 5000 },
	{ "Bonus Frenzy", "bonusRolls2", UpgradeTreeConfig.Sides.BotLeft, 10000 },
}) do
	Main["bonusRolls" .. Level] = {
		Name = Upgrade[1],
		Dependency = Upgrade[2],
		Description = "Bonus rolls happen " .. tostring(math.round((UpgradeTreeConfig.LevelValues.BonusRolls[Level] - 1) * 100)) .. "% more often.",
		Side = Upgrade[3],
		Icon = RollAssetConfig.Icons.BonusRoll,
		Cost = {
			Currency = "RollCurrency",
			Amount = Upgrade[4],
		},
	}
end

for Level, Upgrade in ipairs({
	{ "Roll Multiplier I", "backpack", "1.25x roll currency.", UpgradeTreeConfig.Sides.BotLeft, 1000 },
	{ "Roll Multiplier II", "goldenRolls", "1.5x roll currency.", UpgradeTreeConfig.Sides.BotLeft, 5000 },
	{ "Roll Multiplier III", "goldenRolls2", "2x roll currency.", UpgradeTreeConfig.Sides.Bot, 25000 },
	{ "Roll Multiplier IV", "goldenRolls3", "4x roll currency.", UpgradeTreeConfig.Sides.Bot, 100000 },
	{ "Roll Multiplier V", "goldenRolls4", "8x roll currency.", UpgradeTreeConfig.Sides.BotLeft, 500000 },
	{ "Roll Multiplier VI", "goldenRolls5", "16x roll currency.", UpgradeTreeConfig.Sides.BotLeft, 2500000 },
	{ "Roll Multiplier VII", "goldenRolls6", "32x roll currency.", UpgradeTreeConfig.Sides.Bot, 12500000 },
	{ "Roll Multiplier VIII", "goldenRolls7", "64x roll currency.", UpgradeTreeConfig.Sides.Bot, 62500000 },
}) do
	local UpgradeId = Level == 1 and "goldenRolls" or "goldenRolls" .. Level
	Main[UpgradeId] = {
		Name = Upgrade[1],
		Dependency = Upgrade[2],
		Description = Upgrade[3],
		Side = Upgrade[4],
		Icon = RollAssetConfig.Icons.GoldDice,
		Cost = {
			Currency = "RollCurrency",
			Amount = Upgrade[5],
		},
	}
end

for Level, Upgrade in ipairs({
	{ "Luck I", "goldenRolls", UpgradeTreeConfig.Sides.TopLeft, 1500 },
	{ "Luck II", "luck1", UpgradeTreeConfig.Sides.TopLeft, 10000 },
	{ "Luck III", "luck2", UpgradeTreeConfig.Sides.TopLeft, 100000 },
	{ "Super Luck I", "luck3", UpgradeTreeConfig.Sides.BotLeft, 1000000 },
	{ "Super Luck II", "luck4", UpgradeTreeConfig.Sides.BotLeft, 5000000 },
	{ "Super Luck III", "luck5", UpgradeTreeConfig.Sides.BotLeft, 25000000 },
	{ "Ultra Luck I", "luck6", UpgradeTreeConfig.Sides.BotLeft, 125000000 },
	{ "Ultra Luck II", "luck7", UpgradeTreeConfig.Sides.TopLeft, 625000000 },
	{ "Ultra Luck III", "luck8", UpgradeTreeConfig.Sides.TopLeft, 3100000000 },
	{ "Supreme Luck I", "luck9", UpgradeTreeConfig.Sides.TopLeft, 20000000000 },
	{ "Supreme Luck II", "luck10", UpgradeTreeConfig.Sides.BotLeft, 140000000000 },
	{ "Supreme Luck III", "luck11", UpgradeTreeConfig.Sides.Bot, 1000000000000 },
	{ "Epic Luck I", "luck12", UpgradeTreeConfig.Sides.Bot, 8000000000000 },
	{ "Epic Luck II", "luck13", UpgradeTreeConfig.Sides.TopLeft, 64000000000000 },
	{ "Epic Luck III", "luck14", UpgradeTreeConfig.Sides.TopLeft, 512000000000000 },
}) do
	Main["luck" .. Level] = {
		Name = Upgrade[1],
		Dependency = Upgrade[2],
		Description = tostring(math.round((UpgradeTreeConfig.LevelValues.Luck[Level] - 1) * 100)) .. "% more luck.",
		Side = Upgrade[3],
		Icon = RollAssetConfig.Icons.Luck,
		Cost = {
			Currency = "RollCurrency",
			Amount = Upgrade[4],
		},
	}
end

UpgradeTreeConfig.Trees = {
	Main = Main,
}

return UpgradeTreeConfig
