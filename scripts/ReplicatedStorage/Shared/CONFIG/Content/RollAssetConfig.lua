-- RollAssetConfig.luau
-- Asset path and icon ids used by the RIVET roll/upgrade sample content.

local RollAssetConfig = {}

RollAssetConfig.AssetRoot = {
	"Assets",
	"RIVET",
	"RollAndUpgrade",
}

RollAssetConfig.Folders = {
	VFX = "VFX",
	RollItems = "Slimes",
	SurfaceAppearances = "SurfaceAppearances",
}

RollAssetConfig.Icons = {
	Coin = "rbxassetid://122969271337222",
	Dice = "rbxassetid://70552367482504",
	GoldDice = "rbxassetid://70552367482504",
	DiamondDice = "rbxassetid://70552367482504",
	VoidDice = "rbxassetid://70552367482504",
	BonusRoll = "rbxassetid://140261141615631",
	Backpack = "rbxassetid://105077353817989",
	AutoRoll = "rbxassetid://123255552974008",
	Luck = "rbxassetid://78716776587262",
	UpgradeButton = "rbxassetid://109166255435070",
}

RollAssetConfig.Sounds = {
	RollTick = {
		SoundId = "rbxassetid://107763176353227",
		Volume = 0.3,
	},
	RollFinal = {
		SoundId = "rbxassetid://117945572498547",
		Volume = 0.5,
	},
	UpgradeUnlock = {
		SoundId = "rbxassetid://14810387808",
		Volume = 0.5,
	},
}

return RollAssetConfig
