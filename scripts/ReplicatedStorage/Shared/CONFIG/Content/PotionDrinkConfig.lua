-- PotionDrinkConfig.luau
-- The drinking animation played when a potion is used from the inventory.
--
-- Purely LOCAL. Nobody else sees it, so nothing here is replicated and the server knows nothing about
-- it - the only thing the animation changes for the server is WHEN the use request arrives.

local PotionDrinkConfig = {}

PotionDrinkConfig.Enabled = true

PotionDrinkConfig.AnimationId = "rbxassetid://103510878065137"

-- The potion prop, rigged the way RigX had it: an AnimationConstraint tying the bottle to an
-- attachment on the right hand, which is how Moon Animator attaches a prop. The animation itself
-- drives the bottle, so nothing here has to move it.
PotionDrinkConfig.AssetFolder = "FX_Assets"
PotionDrinkConfig.AssetName = "DrinkPotion"
PotionDrinkConfig.HandName = "RightHand"
PotionDrinkConfig.PivotAttachmentName = "Meshes/potion_basic8_Icosphere_RoRiggedPivot"

-- HOW THE BOTTLE SITS IN THE FIST, copied exactly off RigX's right hand.
--
-- Read from the rig rather than guessed: this is the offset and the ninety degree rotation the
-- animation was authored against, and the prop's own attachment is identity so it says nothing
-- about orientation. Copying that one instead put the cork facing inward.
PotionDrinkConfig.HandAttachmentCFrame = CFrame.new(0.000000, -0.695738, -0.250000, -1.000000, -0.000001, -0.000000, 0.000000, -0.000000, -1.000000, 0.000001, -1.000000, 0.000000)

-- A quarter of the way in: the cork comes off and the particles start.
PotionDrinkConfig.UncorkFraction = 0.25

PotionDrinkConfig.CorkFadeSeconds = 0.9
PotionDrinkConfig.BottleFadeSeconds = 0.45

-- How long to wait for the track's length before giving up and using this. A track that has not
-- loaded reports 0, and timing the cork off 0 would drop it on the first frame.
PotionDrinkConfig.FallbackSeconds = 2.5

-- THE LIQUID'S COLOUR, per item. The Union inside the bottle is what gets tinted; the glass itself
-- stays as authored.
--
-- Anything not listed keeps the authored colour, so a new potion looks like the strength one until it
-- is given an entry rather than turning up untinted or black.
PotionDrinkConfig.LiquidPartName = "Union"
PotionDrinkConfig.Tints = {
	ResourcePotion1 = Color3.fromRGB(150, 60, 220),
	ResourcePotion2 = Color3.fromRGB(150, 60, 220),
	ResourcePotion3 = Color3.fromRGB(150, 60, 220),

	-- The bee one, so it reads as honey rather than the authored red.
	HoneyPotion = Color3.fromRGB(255, 191, 0),

	-- Blue, and deliberately a long way from the Resource potions' purple: these are the two rarest
	-- things a player drinks and they should not be mistaken for each other mid-fight.
	MagicProcessingPotion = Color3.fromRGB(40, 130, 255),

	-- Gold, obviously - the bottle should say what it does before the label is read.
	GoldPotion = Color3.fromRGB(255, 196, 40),
}

-- Which items drink. Keyed by item name rather than guessed from the name containing "Potion", so a
-- future item can opt in or out deliberately.
PotionDrinkConfig.Items = {
	StrengthPotion1 = true,
	StrengthPotion2 = true,
	StrengthPotion3 = true,
	ResourcePotion1 = true,
	ResourcePotion2 = true,
	ResourcePotion3 = true,
	HoneyPotion = true,
	MagicProcessingPotion = true,
	GoldPotion = true,
}

function PotionDrinkConfig.IsPotion(ItemName)
	return PotionDrinkConfig.Enabled ~= false and PotionDrinkConfig.Items[ItemName] == true
end

return PotionDrinkConfig
