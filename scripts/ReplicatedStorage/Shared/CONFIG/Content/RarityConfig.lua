-- RarityConfig.luau
-- The five rarity tiers and exactly how each one looks.
--
-- Every value here was READ OFF the authored sample cards rather than approximated from a
-- description, so what ships is what was designed.
--
-- Each tier drives four things on a card:
--   CardGradient    the card body
--   CardStroke      the card's outline colour
--   TextGradient    the rarity word itself
--   TextStroke      that word's outline
--
-- Order matters and is explicit rather than implied by table order, since pairs() has none - a UI
-- sorting by rarity needs to know Mythic beats Legendary.

local RarityConfig = {}

RarityConfig.Default = "Common"

RarityConfig.Order = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic" }

RarityConfig.Tiers = {
	Common = {
		Rank = 1,
		CardGradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromRGB(146, 187, 223)),
			ColorSequenceKeypoint.new(1.000, Color3.fromRGB(255, 255, 255)),
		}),
		CardGradientRotation = -90,
		CardStroke = Color3.fromRGB(45, 51, 77),
		TextGradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromRGB(255, 255, 255)),
			ColorSequenceKeypoint.new(1.000, Color3.fromRGB(113, 113, 113)),
		}),
		TextGradientRotation = 90,
		TextStroke = Color3.fromRGB(0, 0, 0),
	},

	-- UNCOMMON (v3.9.346) - added for pets (the Sheep), which needed a tier between Common and Rare; there
	-- was no authored sample, so it is built in the same pattern as the others (rich gradient, dark outline
	-- of the same hue). Rank 1.5 so the existing ranks stay as they were.
	Uncommon = {
		Rank = 1.5,
		CardGradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromRGB(40, 175, 30)),
			ColorSequenceKeypoint.new(1.000, Color3.fromRGB(160, 255, 90)),
		}),
		CardGradientRotation = -90,
		CardStroke = Color3.fromRGB(12, 60, 10),
		TextGradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromRGB(190, 255, 120)),
			ColorSequenceKeypoint.new(1.000, Color3.fromRGB(40, 175, 30)),
		}),
		TextGradientRotation = 90,
		TextStroke = Color3.fromRGB(12, 60, 10),
	},

	Rare = {
		Rank = 2,
		CardGradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromRGB(0, 136, 255)),
			ColorSequenceKeypoint.new(1.000, Color3.fromRGB(0, 242, 255)),
		}),
		CardGradientRotation = -90,
		CardStroke = Color3.fromRGB(15, 29, 77),
		TextGradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromRGB(0, 251, 255)),
			ColorSequenceKeypoint.new(0.182, Color3.fromRGB(0, 241, 255)),
			ColorSequenceKeypoint.new(1.000, Color3.fromRGB(0, 110, 255)),
		}),
		TextGradientRotation = 90,
		TextStroke = Color3.fromRGB(15, 29, 77),
	},

	Epic = {
		Rank = 3,
		CardGradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromRGB(115, 0, 255)),
			ColorSequenceKeypoint.new(1.000, Color3.fromRGB(255, 0, 251)),
		}),
		CardGradientRotation = -90,
		CardStroke = Color3.fromRGB(45, 0, 77),
		TextGradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromRGB(243, 105, 255)),
			ColorSequenceKeypoint.new(1.000, Color3.fromRGB(170, 0, 255)),
		}),
		TextGradientRotation = 90,
		TextStroke = Color3.fromRGB(21, 0, 36),
	},

	Legendary = {
		Rank = 4,
		CardGradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromRGB(255, 140, 0)),
			ColorSequenceKeypoint.new(0.787, Color3.fromRGB(255, 231, 0)),
			ColorSequenceKeypoint.new(1.000, Color3.fromRGB(255, 234, 0)),
		}),
		CardGradientRotation = -90,
		CardStroke = Color3.fromRGB(77, 24, 0),
		TextGradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromRGB(255, 247, 0)),
			ColorSequenceKeypoint.new(0.464, Color3.fromRGB(255, 228, 0)),
			ColorSequenceKeypoint.new(1.000, Color3.fromRGB(255, 128, 0)),
		}),
		TextGradientRotation = 90,
		TextStroke = Color3.fromRGB(77, 24, 0),
	},

	Mythic = {
		Rank = 5,
		CardGradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromRGB(128, 0, 255)),
			ColorSequenceKeypoint.new(1.000, Color3.fromRGB(255, 0, 38)),
		}),
		CardGradientRotation = -90,
		CardStroke = Color3.fromRGB(77, 0, 0),
		TextGradient = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromRGB(128, 0, 255)),
			ColorSequenceKeypoint.new(1.000, Color3.fromRGB(255, 0, 38)),
		}),
		-- The only tier whose text gradient runs the same way as its card, which is what gives it
		-- that solid look rather than the inverted sheen the others have.
		TextGradientRotation = -90,
		TextStroke = Color3.fromRGB(0, 0, 0),
	},
}

-- Falls back to Common rather than erroring: a new item with no rarity set should look plain, not
-- break the shop.
function RarityConfig.Get(Name)
	return RarityConfig.Tiers[Name] or RarityConfig.Tiers[RarityConfig.Default]
end

return RarityConfig
