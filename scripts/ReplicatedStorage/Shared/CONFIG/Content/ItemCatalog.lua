-- ItemCatalog.luau
-- Game-neutral item catalog shape used by RIVET inventory, rewards, and UI.
--
-- Add concrete items for the next game under ItemCatalog.Items.

local ItemCatalog = {}

ItemCatalog.RarityGradients = {
	Common = {
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(179, 179, 179)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 255, 255)),
		}),
		Color = Color3.fromRGB(39, 39, 39),
		TextFill = Color3.fromRGB(255, 255, 255),
		FancyStroke = Color3.fromRGB(255, 255, 255),
		GenericColor = Color3.fromRGB(207, 207, 207),
	},
	Uncommon = {
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(63, 176, 11)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(212, 255, 156)),
		}),
		Color = Color3.fromRGB(18, 24, 14),
		TextFill = Color3.fromRGB(255, 255, 255),
		FancyStroke = Color3.fromRGB(179, 255, 128),
		GenericColor = Color3.fromRGB(109, 242, 61),
	},
	Rare = {
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(20, 153, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(53, 218, 255)),
		}),
		Color = Color3.fromRGB(9, 28, 31),
		TextFill = Color3.fromRGB(255, 255, 255),
		FancyStroke = Color3.fromRGB(90, 238, 255),
		GenericColor = Color3.fromRGB(41, 144, 255),
	},
	Epic = {
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(240, 79, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(149, 0, 255)),
		}),
		Color = Color3.fromRGB(22, 5, 35),
		TextFill = Color3.fromRGB(255, 255, 255),
		FancyStroke = Color3.fromRGB(238, 89, 213),
		GenericColor = Color3.fromRGB(180, 33, 253),
	},
	Legendary = {
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 157, 44)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 238, 7)),
		}),
		Color = Color3.fromRGB(27, 18, 2),
		TextFill = Color3.fromRGB(255, 255, 255),
		FancyStroke = Color3.fromRGB(255, 224, 49),
		GenericColor = Color3.fromRGB(252, 219, 30),
	},
	Mythic = {
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(46, 56, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 51, 51)),
		}),
		Color = Color3.fromRGB(29, 13, 13),
		TextFill = Color3.fromRGB(255, 255, 255),
		FancyStroke = Color3.fromRGB(255, 109, 83),
		GenericColor = Color3.fromRGB(255, 61, 61),
	},
}

ItemCatalog.Gradients = {
	Golden = {
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 176, 49)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 234, 185)),
		}),
		Color = Color3.fromRGB(40, 17, 3),
		GenericColor = Color3.fromRGB(255, 169, 70),
	},
	Diamond = {
		Gradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(82, 186, 255)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(207, 242, 255)),
		}),
		Color = Color3.fromRGB(15, 26, 35),
		GenericColor = Color3.fromRGB(83, 189, 255),
	},
}

ItemCatalog.RarityValues = {
	Common = 1,
	Uncommon = 1.5,
	Rare = 2,
	Epic = 3,
	Legendary = 4,
	Mythic = 5,
}

ItemCatalog.RarityOrders = {
	"Common",
	"Uncommon",
	"Rare",
	"Epic",
	"Legendary",
	"Mythic",
}

-- Description length cap for the inventory hint.
--
-- The hint is a fixed 240x250 box and scales its text between 19 and 23px to fit. Anything longer
-- than this clips rather than growing the box, which is deliberate - a tooltip that changes size as
-- you move between items reads badly.
ItemCatalog.DescriptionMaxCharacters = 85

-- The colour of the CLASS line in the inventory hint, per class.
--
-- The title's gradient is authored on the label and never changes. This one does: a class is what the
-- colour is telling you, so each gets its own. Keyed by class name so adding a class is an entry here
-- rather than a code change.
--
-- A class with no entry falls back to whatever is authored on the label, so a new class shows
-- something readable rather than nothing.
ItemCatalog.ClassGradients = {
	Item = ColorSequence.new({
		ColorSequenceKeypoint.new(0.000, Color3.fromRGB(0, 110, 255)),
		ColorSequenceKeypoint.new(0.652, Color3.fromRGB(0, 221, 255)),
		ColorSequenceKeypoint.new(1.000, Color3.fromRGB(0, 229, 255)),
	}),
}

ItemCatalog.Items = {
	-- "Materials" (the v0.1.0 prototype placeholder) was removed in v3.9.389 - nothing granted or cost it.
	-- Old stacks are dropped by GameInventoryConfig.RemovedItems.
	Apple = {
		Image = "rbxassetid://136944988431836",
		ItemType = "Material",
		MaxAmount = 999999999,
		Rarity = "Common",
		DisplayName = "Apple",
		Class = "Item",
		Description = "Crisp and common. Picked from the trees around the island.",
	},

	-- Pressed from Berries (8:1) at the Jam Press on "-2,17" (v3.9.264). A good to sell, like Apple Juice;
	-- a later recipe will use it.
	Jam = {
		Image = "rbxassetid://121195409565692",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Rare",
		DisplayName = "Jam",
		Class = "Item",
		Description = "Sweet berry jam, freshly pressed. Tasty on its own, even better in something.",
	},

	-- Picked by running into a Berry Bush (v3.9.261), 1-7 at a time. An item like Apples, not a bar
	-- material. Shown as "Berries" (v3.9.266); the id stays Berry so recipes, plot prices and saves keep
	-- working.
	Berry = {
		Image = "rbxassetid://77183340092854",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Common",
		DisplayName = "Berries",
		Class = "Item",
		Description = "Juicy wild berries, picked fresh off the bush.",
	},

	-- A bonus drop from felling Birch Trees in Autumn Heights (v3.9.252) - 10%, like Coal off rocks. An
	-- ITEM, not a bar material (it is not in MaterialBarController.TrackedItems), the same as Apples and
	-- Shells. Its use comes later.
	Acorn = {
		Image = "rbxassetid://74039343790517",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Uncommon",
		DisplayName = "Acorn",
		Class = "Item",
		Description = "A plump little acorn that fell from a birch. Hang on to these!",
	},

	-- Brewed at the Apple Juice Keg on "2,16" (v3.9.253) from Apples, Acorns and Glass. A GOOD to sell,
	-- like Clothing - not a bar material. Shown as "Apple Juice" (v3.9.256); the id stays AppleCider so
	-- nothing keyed on it breaks.
	AppleCider = {
		Image = "rbxassetid://138395926586852",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Epic",
		DisplayName = "Apple Juice",
		Class = "Item",
		Description = "Fresh, sweet apple juice made in Autumn Heights. The merchant loves it!",
	},

	-- Copper Scrap (v3.9.435): the Copper Scrap Processor's product (row 19), made from Copper Bars and
	-- Birch Planks. A Good - sold to the merchant, Autumn Heights' best-paying item.
	CopperScrap = {
		Image = "rbxassetid://113066532083807",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Legendary",
		DisplayName = "Copper Scrap",
		Class = "Item",
		Description = "Gears, bolts and shiny bits of copper. The merchant pays a fortune for it!",
	},

	-- Gold Bar (v3.9.538): the Gold Furnace's product (Savannah, "-5,24") - 10 Gold Ore + 5 Acacia Planks + 5 Coal
	-- + 5 Copper Ore. A Good, sold to the merchant for a little over Copper Scrap.
	GoldBar = {
		Image = "rbxassetid://76012776178324",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Legendary",
		DisplayName = "Gold Bar",
		Class = "Item",
		Description = "A heavy, gleaming bar of Savannah gold. The merchant can't get enough of these!",
	},

	-- Gold Totem (v3.9.541): the Totem Kiln's product (Savannah, "2,24") - 10 Gold Bars + 10 Copper Bars + 10
	-- Acacia Planks + 5 Coal. A Good, the Savannah's best seller (2x Copper Scrap).
	GoldTotem = {
		Image = "rbxassetid://102682877673155",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Mythic",
		DisplayName = "Gold Totem",
		Class = "Item",
		Description = "A grinning totem fired from pure Savannah gold. Worth a fortune to the right buyer!",
	},

	-- FISH (generated from FishingConfig). Caught off the 5,5 dock. Golden and Diamond are their own
	-- items so they stack apart and sell for their own price. Icons for the variants reuse the base
	-- fish's until variant art exists.
	Nibble_fish = {
		Image = "rbxassetid://104378902239842",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Common",
		DisplayName = "Nibble Fish",
		Class = "Item",
		Description = "Small fry, but it really takes a bite out of your day.",
	},
	GoldenNibble_fish = {
		Image = "rbxassetid://104378902239842",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Epic",
		DisplayName = "Golden Nibble Fish",
		Class = "Item",
		Description = "Small bites, big bling.",
	},
	DiamondNibble_fish = {
		Image = "rbxassetid://104378902239842",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Legendary",
		DisplayName = "Diamond Nibble Fish",
		Class = "Item",
		Description = "Tiny, shiny, and a cut above the rest.",
	},
	Carp = {
		Image = "rbxassetid://87665181474447",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Common",
		DisplayName = "Carp",
		Class = "Item",
		Description = "Stop carping on. It's a perfectly good fish.",
	},
	GoldenCarp = {
		Image = "rbxassetid://87665181474447",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Epic",
		DisplayName = "Golden Carp",
		Class = "Item",
		Description = "Carpe diem. Seize the gold.",
	},
	DiamondCarp = {
		Image = "rbxassetid://87665181474447",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Legendary",
		DisplayName = "Diamond Carp",
		Class = "Item",
		Description = "A real gem of a carp.",
	},
	Goldfish = {
		Image = "rbxassetid://90151120271321",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Uncommon",
		DisplayName = "Goldfish",
		Class = "Item",
		Description = "Remembers you for three seconds. Loves you for all of them.",
	},
	GoldenGoldfish = {
		Image = "rbxassetid://90151120271321",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Epic",
		DisplayName = "Golden Goldfish",
		Class = "Item",
		Description = "So gold it's gold twice. Gold-fish-ception.",
	},
	DiamondGoldfish = {
		Image = "rbxassetid://90151120271321",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Legendary",
		DisplayName = "Diamond Goldfish",
		Class = "Item",
		Description = "Going through a bit of an identity crisis.",
	},
	Catfish = {
		Image = "rbxassetid://104620414994183",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Uncommon",
		DisplayName = "Catfish",
		Class = "Item",
		Description = "Not who it said it was online.",
	},
	GoldenCatfish = {
		Image = "rbxassetid://104620414994183",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Epic",
		DisplayName = "Golden Catfish",
		Class = "Item",
		Description = "Purr-fectly polished.",
	},
	DiamondCatfish = {
		Image = "rbxassetid://104620414994183",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Legendary",
		DisplayName = "Diamond Catfish",
		Class = "Item",
		Description = "Nine lives, and every one of them sparkles.",
	},
	Squid = {
		Image = "rbxassetid://96430138850835",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Rare",
		DisplayName = "Squid",
		Class = "Item",
		Description = "Inky lil' guy.",
	},
	GoldenSquid = {
		Image = "rbxassetid://96430138850835",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Epic",
		DisplayName = "Golden Squid",
		Class = "Item",
		Description = "Inks in 24 karat.",
	},
	DiamondSquid = {
		Image = "rbxassetid://96430138850835",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Legendary",
		DisplayName = "Diamond Squid",
		Class = "Item",
		Description = "Eight arms, zero rough edges.",
	},
	Pufferfish = {
		Image = "rbxassetid://92273036427261",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Rare",
		DisplayName = "Pufferfish",
		Class = "Item",
		Description = "Huffs and puffs. Mostly puffs.",
	},
	GoldenPufferfish = {
		Image = "rbxassetid://92273036427261",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Epic",
		DisplayName = "Golden Pufferfish",
		Class = "Item",
		Description = "Puffed up with pride, and rightly so.",
	},
	DiamondPufferfish = {
		Image = "rbxassetid://92273036427261",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Legendary",
		DisplayName = "Diamond Pufferfish",
		Class = "Item",
		Description = "Under a lot of pressure. That's how diamonds are made.",
	},
	Tuna = {
		Image = "rbxassetid://95218840277707",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Epic",
		DisplayName = "Tuna",
		Class = "Item",
		Description = "You can tune a piano, but you can't tuna fish.",
	},
	GoldenTuna = {
		Image = "rbxassetid://95218840277707",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Epic",
		DisplayName = "Golden Tuna",
		Class = "Item",
		Description = "A real gold-tuna-ty.",
	},
	DiamondTuna = {
		Image = "rbxassetid://95218840277707",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Legendary",
		DisplayName = "Diamond Tuna",
		Class = "Item",
		Description = "Flawless clarity. Simply fin-tastic.",
	},
	Shark = {
		Image = "rbxassetid://117689104942992",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Legendary",
		DisplayName = "Shark",
		Class = "Item",
		Description = "A jaw-dropping catch. Mind the jaws.",
	},
	GoldenShark = {
		Image = "rbxassetid://117689104942992",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Legendary",
		DisplayName = "Golden Shark",
		Class = "Item",
		Description = "Not a loan shark. This one pays YOU back.",
	},
	DiamondShark = {
		Image = "rbxassetid://117689104942992",
		ItemType = "Good",
		MaxAmount = 999999999,
		Rarity = "Legendary",
		DisplayName = "Diamond Shark",
		Class = "Item",
		Description = "The only thing sharper than its teeth is its cut.",
	},
	Banana = {
		Image = "rbxassetid://104204562032841",
		ItemType = "Material",
		MaxAmount = 999999999,
		Rarity = "Rare",
		DisplayName = "Banana",
		Class = "Item",
		Description = "Sweet and soft. Worth more than an apple, and harder to find.",
	},
	Coconut = {
		Image = "rbxassetid://137675129554236",
		ItemType = "Material",
		MaxAmount = 999999999,
		Rarity = "Epic",
		DisplayName = "Coconut",
		Class = "Item",
		Description = "Hard shell, rich inside. The pick of the island's fruit.",
	},
	Logs = {
		Image = "rbxassetid://74848446966924",
		DisplayName = "Logs",
		Rarity = "Common",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Description = "Rough timber straight off the tree. The sawmill turns it into something useful.",
	},
	Planks = {
		Image = "rbxassetid://121022004480131", -- HUD icon; shown once the material is unlocked
		DisplayName = "Planks",
		Rarity = "Common",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Description = "Milled and squared. The backbone of anything you build.",
	},
	Stone = {
		Image = "rbxassetid://140197229314771",
		DisplayName = "Stone",
		Rarity = "Common",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Description = "Chipped from rock. Heavy, plain, and needed everywhere.",
	},
	Coal = {
		ItemType = "Material",
		DisplayName = "Coal",
		Image = "rbxassetid://78252994141047",
		Class = "Material",
		Description = "Burns hot and long. Feeds the smelter, or sells at the mine.",
		Rarity = "Common",
	},
	Brick = {
		ItemType = "Material",
		DisplayName = "Brick",
		Image = "rbxassetid://115807340329783",
		Class = "Material",
		Description = "Cut and shaped by the stonecutter. Fires into pottery at the kiln.",
		Rarity = "Rare",
	},
	Flour = {
		ItemType = "Good",
		DisplayName = "Flour",
		Image = "rbxassetid://113353476364412",
		Class = "Item",
		Rarity = "Common",
		Description = "Ground at the windmill. The start of almost everything in the kitchen.",
	},

	Bread = {
		ItemType = "Good",
		DisplayName = "Bread",
		Image = "rbxassetid://99029341118150",
		Class = "Item",
		Rarity = "Common",
		Description = "Warm from the oven. The start of every good meal.",
	},

	-- AUTUMN KITCHEN DISHES (v3.9.302), cooked at the Kitchen from Autumn Heights' Jam, Berries, Acorns and
	-- Apples with the older Honey, Flour and Pumpkins.
	GranolaBar = {
		ItemType = "Good",
		DisplayName = "Granola Bar",
		Image = "rbxassetid://92764022821770",
		Class = "Item",
		Rarity = "Common",
		Description = "Crunchy acorns stuck together with honey. A quick snack.",
	},
	PumpkinSpiceLatte = {
		ItemType = "Good",
		DisplayName = "Pumpkin Spice Latte",
		Image = "rbxassetid://132885041582135",
		Class = "Item",
		Rarity = "Rare",
		Description = "Warm, sweet and very autumn.",
	},
	BerryCupcake = {
		ItemType = "Good",
		DisplayName = "Berry Cupcake",
		Image = "rbxassetid://118930299363209",
		Class = "Item",
		Rarity = "Epic",
		Description = "A fluffy cupcake filled with berry jam.",
	},
	CaramelApple = {
		ItemType = "Good",
		DisplayName = "Caramel Apple",
		Image = "rbxassetid://106119712071580",
		Class = "Item",
		Rarity = "Legendary",
		Description = "A shiny apple dipped in honey caramel and jam. The fanciest treat around!",
	},

	Pancakes = {
		ItemType = "Good",
		DisplayName = "Pancakes",
		Image = "rbxassetid://79694294483824",
		Class = "Item",
		Rarity = "Common",
		Description = "A tall stack, golden at the edges.",
	},

	-- Claimed from the Bee Hive plot, 5-10 at a time. An ITEM, not a Material: it sits with the
	-- crops and crafted goods you pick and sell, rather than in the bulk-stock material row.
	Honey = {
		ItemType = "Good",
		DisplayName = "Honey",
		Image = "rbxassetid://134497569904965",
		Class = "Item",
		Rarity = "Uncommon",
		Description = "Claimed from the hive while the bees are working. Sells well, cooks better.",
	},

	-- A bonus find while fishing (v3.9.239): a 10% extra on top of whatever was caught. Sells for Cash.
	Shell = {
		ItemType = "Good",
		DisplayName = "Shell",
		Image = "rbxassetid://106196071421639",
		Class = "Item",
		Rarity = "Rare",
		Description = "A pretty shell that came up with your catch. The merchant pays well for these.",
	},

	StrawberryShortcake = {
		ItemType = "Good",
		DisplayName = "Strawberry Shortcake",
		Image = "rbxassetid://120806682002972",
		Class = "Item",
		Rarity = "Rare",
		Description = "Layered, sweet, and gone far too quickly.",
	},

	PumpkinPie = {
		ItemType = "Good",
		DisplayName = "Pumpkin Pie",
		Image = "rbxassetid://96032665652692",
		Class = "Item",
		Rarity = "Epic",
		Description = "Slow-baked and worth every minute of it.",
	},
	IronBar = {
		ItemType = "Material",
		DisplayName = "Iron Bar",
		Image = "rbxassetid://138581018911043",
		Class = "Material",
		Description = "Smelted down and poured. The most costly thing on the island.",
		Rarity = "Epic",
	},
	-- A crafted GOOD, not a gathered material. Deliberately absent from the wallet bar: it is made to
	-- be sold, so it belongs in the merchant and later an inventory rather than the material row.
	Clothing = {
		ItemType = "Good",
		DisplayName = "Clothing",
		Image = "rbxassetid://127467105328042",
		Class = "Item",
		Description = "Woven on the loom from bamboo fibre. Fetches a good price.",
		Rarity = "Epic",
	},
	-- HOTDOG REMOVED (v3.9.248, Marc: "can we remove the hotdog item from the entire game"). It was the
	-- merchant's test item, off the shelf since v3.9.127. Any still sitting in an old save are dropped by
	-- GameInventoryConfig.RemovedItems - see there. Worth keeping from its old note: an ImageLabel needs
	-- the IMAGE id, not the Creator Store DECAL id, or it loads "fine" and renders blank.
	-- A crafted GOOD, not a gathered material: made to be sold, so it belongs in the merchant and
	-- later an inventory rather than the material row.
	Pot = {
		ItemType = "Good",
		DisplayName = "Pot",
		Image = "rbxassetid://116927495123298",
		Class = "Item",
		Description = "Fired clay, banded with iron. Sells well and looks the part.",
		Rarity = "Rare",
	},
	BananaCrate = {
		ItemType = "Good",
		DisplayName = "Banana Crate",
		Image = "rbxassetid://74832360802692",
		Class = "Item",
		Description = "Planks nailed round a load of bananas. Quick to knock together, cheap to sell.",
		Rarity = "Common",
	},
	Strawberry = {
		ItemType = "Good",
		DisplayName = "Strawberry",
		Image = "rbxassetid://138073109923531",
		Class = "Item",
		Rarity = "Common",
		Description = "Grown in the garden. The merchant pays well for them.",
	},

	StrawberrySeed = {
		ItemType = "Good",
		DisplayName = "Strawberry Seeds",
		Image = "rbxassetid://122105579306763",
		Class = "Seed",
		Rarity = "Common",
		Description = "Plant in the garden. Ready in moments.",
	},
	Pumpkin = {
		ItemType = "Good",
		DisplayName = "Pumpkin",
		Image = "rbxassetid://91336270674190",
		Class = "Item",
		Rarity = "Rare",
		Description = "Slow to grow and heavy to carry. Worth the wait.",
	},

	PumpkinSeed = {
		ItemType = "Good",
		DisplayName = "Pumpkin Seeds",
		Image = "rbxassetid://102417053186017",
		Class = "Seed",
		Rarity = "Rare",
		Description = "Plant in the garden. Takes its time.",
	},
	Wheat = {
		ItemType = "Good",
		DisplayName = "Wheat",
		Image = "rbxassetid://76892911736617",
		Class = "Item",
		Rarity = "Common",
		Description = "Cheap, quick and plentiful. The backbone of any kitchen.",
	},

	WheatSeed = {
		ItemType = "Good",
		DisplayName = "Wheat Seeds",
		Image = "rbxassetid://129097912070395",
		Class = "Seed",
		Rarity = "Common",
		Description = "Plant in the garden. Grows almost before you turn around.",
	},
	Bamboo = {
		ItemType = "Material",
		DisplayName = "Bamboo",
		Image = "rbxassetid://104207822167274",
		Class = "Material",
		Description = "Tough, fibrous stalks. Needs a sharper axe than most trees.",
		Rarity = "Rare",
	},
	IronOre = {
		DisplayName = "Iron Ore",
		Image = "rbxassetid://126554714655852",
		Rarity = "Rare",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Description = "Raw ore flecked with metal. Worthless until it is smelted.",
	},
	-- Resource-node materials (see Shared.CONFIG.Content.ResourceNodeCatalog).
	Mushroom = {
		DisplayName = "Mushroom",
		Rarity = "Common",
		ItemType = "Material",
		MaxAmount = 999999999,
		-- Class "Material", matching Logs and Stone: this is bulk stock you gather and process, not
		-- something you click. It was authored as a Consumable, which put it in the wrong inventory
		-- section and gave it the wrong hover class.
		Class = "Material",
		Image = "rbxassetid://127254775801400",
		Description = "Harvested from the Mystical Forest. Strange, sturdy, and good for something.",
	},
	-- DIAMOND REMOVED (v3.9.389): no Diamond rock existed anywhere, so it could never be mined, and it had
	-- no icon. Not to be confused with Diamond FISH (DiamondCarp etc.), which are separate items.
	-- CASH POTION REMOVED (v3.9.388, Marc: "no if they have on remove it"). It had no icon and its CashBoost
	-- was read by nothing, so drinking it did nothing. Stacks in old saves are dropped by
	-- GameInventoryConfig.RemovedItems - see there.
	-- STRENGTH POTIONS I, II and III.
	--
	-- Powers rather than Effects. An Effect is a multiplier read at a moment; this is a timed ability,
	-- which is what a Power is - and it means the boost bar picks the timer up for free, since
	-- PowerController already draws every active power.
	--
	-- The DURATION lives in PowerConfig, not here. Passing one from the item would let two sources
	-- disagree, and PowerService extends an already-running power rather than restarting it.
	ResourcePotion1 = {
		DisplayName = "Resource Boost Potion I",
		Rarity = "Rare",
		ItemType = "Potion",
		MaxAmount = 99999,
		Class = "Consumable",
		Image = "rbxassetid://134253257216891",
		Description = "Every other swing gives one extra. Lasts a minute.",
		Use = {
			-- The effect lands as the bottle empties, not on the click. The potion still leaves
			-- the bag immediately; only the reward waits.
			ApplyDelay = 2.2,
			Type = "Power",
			PowerId = "ResourcePotion1",
			SoundName = "PotionDrink",
		},
	},

	ResourcePotion2 = {
		DisplayName = "Resource Boost Potion II",
		Rarity = "Epic",
		ItemType = "Potion",
		MaxAmount = 99999,
		Class = "Consumable",
		Image = "rbxassetid://87062056596004",
		Description = "Every other swing gives one extra. Lasts three minutes.",
		Use = {
			-- The effect lands as the bottle empties, not on the click. The potion still leaves
			-- the bag immediately; only the reward waits.
			ApplyDelay = 2.2,
			Type = "Power",
			PowerId = "ResourcePotion2",
			SoundName = "PotionDrink",
		},
	},

	ResourcePotion3 = {
		DisplayName = "Resource Boost Potion III",
		Rarity = "Legendary",
		ItemType = "Potion",
		MaxAmount = 99999,
		Class = "Consumable",
		Image = "rbxassetid://113112866771897",
		Description = "Every swing gives one extra. Lasts five minutes.",
		Use = {
			-- The effect lands as the bottle empties, not on the click. The potion still leaves
			-- the bag immediately; only the reward waits.
			ApplyDelay = 2.2,
			Type = "Power",
			PowerId = "ResourcePotion3",
			SoundName = "PotionDrink",
		},
	},

	StrengthPotion1 = {
		DisplayName = "Strength Potion I",
		Rarity = "Rare",
		ItemType = "Potion",
		MaxAmount = 99999,
		Class = "Consumable",
		Image = "rbxassetid://85901137624625",
		Description = "One swing fells anything. Lasts a minute.",
		Use = {
			-- The effect lands as the bottle empties, not on the click. The potion still leaves
			-- the bag immediately; only the reward waits.
			ApplyDelay = 2.2,
			Type = "Power",
			PowerId = "StrengthPotion1",
			SoundName = "PotionDrink",
		},
	},

	StrengthPotion2 = {
		DisplayName = "Strength Potion II",
		Rarity = "Epic",
		ItemType = "Potion",
		MaxAmount = 99999,
		Class = "Consumable",
		Image = "rbxassetid://92134163348374",
		Description = "One swing fells anything. Lasts three minutes.",
		Use = {
			-- The effect lands as the bottle empties, not on the click. The potion still leaves
			-- the bag immediately; only the reward waits.
			ApplyDelay = 2.2,
			Type = "Power",
			PowerId = "StrengthPotion2",
			SoundName = "PotionDrink",
		},
	},

	StrengthPotion3 = {
		DisplayName = "Strength Potion III",
		Rarity = "Legendary",
		ItemType = "Potion",
		MaxAmount = 99999,
		Class = "Consumable",
		Image = "rbxassetid://139615405831079",
		Description = "One swing fells anything. Lasts five minutes.",
		Use = {
			-- The effect lands as the bottle empties, not on the click. The potion still leaves
			-- the bag immediately; only the reward waits.
			ApplyDelay = 2.2,
			Type = "Power",
			PowerId = "StrengthPotion3",
			SoundName = "PotionDrink",
		},
	},

	Drill = {
		ItemType = "Good",
		DisplayName = "Drill",
		Image = "rbxassetid://91372567341504",
		Class = "Consumable",
		Rarity = "Rare",
		Description = "Place it down and it tears through nearby rock for 60 seconds.",
	},
	Rocket_Barrel = {
		ItemType = "Good",
		DisplayName = "Rocket Barrel",
		Image = "rbxassetid://113058078856910",
		Class = "Consumable",
		-- Rare, alongside the drill: it is the same job at the same reach for the same price, so it
		-- should surface as often.
		Rarity = "Rare",
		Description = "Place it down and it shells nearby rock with rockets.",
	},

	Fertilizer = {
		ItemType = "Good",
		DisplayName = "Fertilizer",
		Image = "rbxassetid://103808478409248",
		Class = "Consumable",
		Rarity = "Rare",
		MaxAmount = 99999,
		Description = "Materials grow back super quickly!",

		-- Clicked in the inventory to start the power.
		--
		-- Type is "Power", NOT "Effect". The two are different runtimes: Effect goes to
		-- TimedEffectService and drives stat multipliers, while the instant-regrow rule is read off
		-- PowerConfig by ResourceNodeService and only PowerService can start one. An Effect here would
		-- be accepted, tick down a timer, and regrow nothing.
		Use = {
			Type = "Power",
			PowerId = "Fertilizer",
			SoundName = "Tree_Grow",
		},
	},

	WateringCan = {
		ItemType = "Good",
		DisplayName = "Watering Can",
		Image = "rbxassetid://134440908555783",
		Class = "Consumable",
		Rarity = "Rare",
		MaxAmount = 99999,
		Description = "Crops in your garden grow 1.5x faster for 30 seconds.",

		Use = {
			Type = "Power",
			PowerId = "WateringCan",
			SoundName = "WaterPowerUp",
		},
	},

	Megaphone = {
		ItemType = "Good",
		DisplayName = "Megaphone",
		Image = "rbxassetid://119590539897276",
		Class = "Consumable",
		Rarity = "Rare",
		MaxAmount = 99999,
		Description = "Your workers work 10% faster for 30 seconds.",

		Use = {
			Type = "Power",
			PowerId = "Megaphone",
			SoundName = "Deploy",
		},
	},

	DiscountTag = {
		ItemType = "Good",
		DisplayName = "Discount Tag",
		Image = "rbxassetid://129647863878218",
		Class = "Consumable",
		Rarity = "Rare",
		MaxAmount = 99999,
		Description = "Everything the merchant sells is 10% cheaper for 30 seconds.",

		Use = {
			Type = "Power",
			PowerId = "DiscountTag",
			SoundName = "Money_1",
		},
	},

	GrasslandsMegaSeed = {
		ItemType = "Good",
		DisplayName = "Grasslands Seed",
		Image = "rbxassetid://71226857427214",
		Class = "Consumable",
		Rarity = "Legendary",
		MaxAmount = 99999,
		Description = "Dropped by the Grasslands Mega Tree. Fell anything in one hit, regrow it instantly, and move twice as fast for 60 seconds.",

		Use = {
			Type = "Power",
			PowerId = "GrasslandsMegaSeed",
			SoundName = "MagicSeed",
		},
	},

	-- Sold in the Mystery Shop (v3.9.249). Used from the inventory: 60s of doubled fishing luck.
	FishFinder = {
		ItemType = "Good",
		DisplayName = "Fish Finder",
		Image = "rbxassetid://137835821510341",
		Class = "Consumable",
		Rarity = "Rare",
		MaxAmount = 99999,
		Description = "Catch rare fish more often for 1 minute!",

		Use = {
			Type = "Power",
			PowerId = "FishFinder",
			SoundName = "MagicSeed",
		},
	},

	-- The Mega Mushroom's reward (v3.9.241). Spent from the inventory like the Grasslands Seed.
	MegaMushroomSeed = {
		ItemType = "Good",
		DisplayName = "Mega Mushroom Seed",
		Image = "rbxassetid://116846675047335",
		Class = "Consumable",
		Rarity = "Legendary",
		MaxAmount = 99999,
		Description = "Dropped by the Mega Mushroom. For 90 seconds: machines work 3x faster, every hit drops double, and your enchantments are 1.5x stronger!",

		Use = {
			Type = "Power",
			PowerId = "MegaMushroomSeed",
			SoundName = "MagicSeed",
		},
	},

	-- The Autumn Heights Mega Tree's reward (v3.9.567). Spent from the inventory like the other boss seeds.
	AutumnHeightsSeed = {
		ItemType = "Good",
		DisplayName = "Autumn Heights Seed",
		Image = "rbxassetid://115331728002237",
		Class = "Consumable",
		Rarity = "Legendary",
		MaxAmount = 99999,
		Description = "Dropped by the Autumn Heights Mega Tree. For 1 minute, your pets' perks are 50% stronger!",

		Use = {
			Type = "Power",
			PowerId = "AutumnHeightsSeed",
			SoundName = "MagicSeed",
		},
	},

	MagicProcessingPotion = {
		ItemType = "Good",
		DisplayName = "Magic Processing Potion",
		Image = "rbxassetid://87608757300280",
		Class = "Consumable",
		-- Legendary because of what it does, not where it comes from. It was the Magic Mega Tree's
		-- exclusive drop; it is now in the Lucky Pack pool as well, so the description no longer claims
		-- the tree is the only way to get one.
		Rarity = "Legendary",
		MaxAmount = 99999,
		Description = "Every processor you own runs twice as fast for 5 minutes.",

		Use = {
			Type = "Power",
			PowerId = "MagicProcessingPotion",
			SoundName = "MagicReveal",
		},
	},

	MushroomStew = {
		ItemType = "Good",
		DisplayName = "Mushroom Stew",
		Image = "rbxassetid://122728910818082",
		-- Class "Item" like the cooked food, not "Material": this is a finished good you sell or spend,
		-- not bulk stock you gather.
		Class = "Item",
		Rarity = "Epic",
		MaxAmount = 99999,
		Description = "Simmered in the Mystical Forest. Rich, earthy, and worth a fortune.",
	},

	HoneyPotion = {
		-- ItemType "Potion", matching the other three, not "Good" - the inventory sections and any
		-- future potion filtering key off this.
		ItemType = "Potion",
		DisplayName = "Honey Potion",
		Image = "rbxassetid://117759964132512",
		-- Consumable so it lands in the clickable section of the inventory, like the other potions.
		Class = "Consumable",
		Rarity = "Epic",
		MaxAmount = 99999,
		Description = "Brewed from honey and glass. Crops grow twice as fast and yield twice as much for 60 seconds.",

		Use = {
			-- The effect lands as the bottle empties, not on the click. The potion still leaves
			-- the bag immediately; only the reward waits.
			ApplyDelay = 2.2,
			Type = "Effect",
			EffectId = "PollinationBoost",
			SoundName = "PotionDrink",
		},
	},

	Glass = {
		ItemType = "Material",
		DisplayName = "Glass",
		Image = "rbxassetid://81280601617216",
		Class = "Material",
		Rarity = "Rare",
		MaxAmount = 999999999,
		Description = "Sandstone melted down and cooled clear.",
	},

	Cactus = {
		DisplayName = "Cactus",
		Rarity = "Common",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Image = "rbxassetid://125128784255012",
		Description = "Tough desert growth. Prickly to handle, useful once cut.",
	},

	-- Spun from Cactus at the Cactus Spindel on "-2,13" (v3.9.238).
	Rope = {
		DisplayName = "Rope",
		Rarity = "Uncommon",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Image = "rbxassetid://140575587304840",
		Description = "Cactus fibres spun tight into strong rope.",
	},

	-- Chopped from Birch Trees in Autumn Heights (v3.9.243), axe 5.
	BirchLogs = {
		DisplayName = "Birch Logs",
		Rarity = "Uncommon",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Image = "rbxassetid://132222903038816",
		Description = "Pale, papery wood from the birches of Autumn Heights.",
	},

	-- Chopped from Acacia Trees in the Savannah (v3.9.518), axe 6.
	AcaciaLogs = {
		DisplayName = "Acacia Logs",
		Rarity = "Rare",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Image = "rbxassetid://74126363500705",
		Description = "Hard, sun-baked wood from the flat-topped trees of the Savannah.",
	},

	-- Mined from Gold rocks in the Savannah (v3.9.519), pickaxe 5.
	GoldOre = {
		DisplayName = "Gold Ore",
		Rarity = "Rare",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Image = "rbxassetid://99231482840407",
		Description = "Glittering ore chipped from the sunbaked rocks of the Savannah.",
	},

	-- Mined from Copper rocks in Autumn Heights (v3.9.250), pickaxe 4.
	CopperOre = {
		DisplayName = "Copper Ore",
		Rarity = "Uncommon",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Image = "rbxassetid://95321805890269",
		Description = "Bright orange ore dug from the rocks of Autumn Heights.",
	},

	-- Smelted from Copper Ore (8 + 1 Coal) at the Copper Furnace on "-2,15" (v3.9.251).
	CopperBar = {
		DisplayName = "Copper Bar",
		Rarity = "Rare",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Image = "rbxassetid://131926698888095",
		Description = "A shiny bar of smelted copper. Autumn Heights runs on these.",
	},

	-- Sawn from Birch Logs (5:1) at the Birch Sawmill on "2,14" (v3.9.247).
	BirchPlanks = {
		DisplayName = "Birch Planks",
		Rarity = "Rare",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Image = "rbxassetid://122876163425321",
		Description = "Smooth, light planks cut from birch. Autumn Heights builds with these.",
	},

	-- Sawn from Acacia Logs (10, no coal since v3.9.571) at the Acacia Sawmill on "-2,22" (v3.9.528).
	AcaciaPlanks = {
		DisplayName = "Acacia Planks",
		Rarity = "Epic",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Image = "rbxassetid://98230370023863",
		Description = "Dense, sun-hardened planks of acacia. The Savannah builds with these.",
	},

	Sandstone = {
		DisplayName = "Sandstone",
		Rarity = "Common",
		ItemType = "Material",
		MaxAmount = 999999999,
		Class = "Material",
		Image = "rbxassetid://95602723032395",
		Description = "Soft, sandy stone. Crumbles easily under a pickaxe.",
	},

	Sprinkler = {
		ItemType = "Good",
		DisplayName = "Sprinkler",
		Class = "Consumable",
		Rarity = "Epic",
		Description = "Place it and it turns nearby trees golden, one at a time.",
		Image = "rbxassetid://123670335906175",
	},
	-- MUTATION POTION REMOVED (v3.9.388), for the same reason as the Cash Potion: no icon, and nothing
	-- read its MutationBoost. Old stacks are dropped by GameInventoryConfig.RemovedItems.
	PhoneAWorker = {
		DisplayName = "Phone-A-Worker",
		Rarity = "Epic",
		ItemType = "Consumable",
		MaxAmount = 99999,
		Class = "Consumable",
		Image = "rbxassetid://117636795939411",
		-- THEY, NOT HE. The rig is drawn from the worker pool and can be either, so the description was
		-- wrong about half the people it summoned.
		Description = "Calls in a fully trained worker for two minutes. They do not take questions.",

		Use = {
			Type = "Action",
			ActionId = "HireTemporaryWorker",
			Seconds = 120,
			SoundName = "CallWorker",
		},
	},

	GoldPotion = {
		DisplayName = "Gold Potion",
		Rarity = "Legendary",
		ItemType = "Consumable",
		MaxAmount = 99999,
		Class = "Consumable",
		Image = "rbxassetid://78519536933013",
		Description = "Drink it and the 20 nearest resources turn to gold.",

		-- "Action" rather than Power: this does something ONCE and is gone. A Power is a timed ability
		-- with a duration - the Magic Processing Potion is one - and nothing here runs on a clock. The
		-- gold itself lasts until the nodes are chopped, which is the gold's own rule rather than a
		-- timer on the potion.
		Use = {
			Type = "Action",
			ActionId = "GildNearbyNodes",
			Amount = 20,
			SoundName = "MagicReveal",
		},
	},

	LuckyButton = {
		DisplayName = "Lucky Button",
		Rarity = "Epic",
		ItemType = "Consumable",
		MaxAmount = 99999,
		Class = "Consumable",
		Image = "rbxassetid://119612505163230",
		Description = "Press it and five lucky blocks land on your island. Nobody knows who made it.",

		-- "Action" rather than Effect or Power: this does something ONCE and is gone. An Effect is a
		-- multiplier that runs for a while and a Power is a timed ability - neither describes spawning
		-- five blocks and finishing.
		Use = {
			Type = "Action",
			ActionId = "SpawnLuckyBlocks",
			Amount = 5,
			SoundName = "LuckyClick",
		},
	},

	-- StarterGift / ResourceGift (ItemType "Gift") removed in v3.9.389: nothing granted them and they had
	-- no icon. A new gift needs an entry here with GiftId plus GameInventoryConfig.Gifts[GiftId].
}

ItemCatalog.TypeValues = {
	None = math.huge,
}

return ItemCatalog
