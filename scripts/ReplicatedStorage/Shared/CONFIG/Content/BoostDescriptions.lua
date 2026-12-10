-- BoostDescriptions.luau
--
-- What each boost on the HUD strip says when you hover it.
--
-- ONE FILE, keyed by the same name the boost cell uses - a power name, an effect id, or a family. Kept
-- together rather than scattered across PowerConfig and GameInventoryConfig so the whole set can be
-- read and reworded in one place without hunting.
--
-- NO DURATIONS in the text: the cell already shows a live countdown beside it, so writing "lasts 30
-- seconds" would state the same thing twice and go stale the moment a duration is tuned.
--
-- Used by: Client.GAME.Powers.PowerController

local BoostDescriptions = {}

BoostDescriptions.Entries = {
	-- PETS (v3.9.349) - petting a following pet makes it Happy.
	PetHappy = "Your pet is happy! Its perk is 10% stronger.",

	-- POTIONS -------------------------------------------------------------------------------------

	-- All three tiers do the same thing and differ only in how long they last, which the timer beside
	-- the text already says.
	StrengthPotion1 = "Every tree and rock falls in one hit.",
	StrengthPotion2 = "Every tree and rock falls in one hit.",
	StrengthPotion3 = "Every tree and rock falls in one hit.",

	-- I and II are genuinely identical - both give a bonus every OTHER hit. Only III upgrades to every
	-- hit, so only III reads differently.
	ResourcePotion1 = "Extra materials every other hit.",
	ResourcePotion2 = "Extra materials every other hit.",
	ResourcePotion3 = "Extra materials on every hit!",

	-- The Magic Mega Tree drop. No duration in the text - the cell's countdown says it.
	MagicProcessingPotion = "All your processors run twice as fast.",

	-- The Honey Potion's effect is called PollinationBoost internally. The player never sees that word,
	-- so the text talks about what it does rather than what it is named.
	PollinationBoost = "Your crops grow twice as fast and give twice as much.",

	-- FAMILY CELLS. A pooled cell wears the family icon while any tier of it is running.
	Strength = "Every tree and rock falls in one hit.",
	Resource = "Extra materials as you chop and mine.",

	-- BOUGHT FROM THE MERCHANT ---------------------------------------------------------------------

	Fertilizer = "Trees and rocks grow back super quickly!",
	WateringCan = "Your crops grow 1.5x faster.",
	Megaphone = "Your workers move and chop 25% faster.",
	DiscountTag = "Everything the merchant sells is 10% cheaper.",

	-- FROM LUCKY BLOCKS ----------------------------------------------------------------------------

	-- Frenzy is NOT just a Strength Potion: it carries a flat +10 walk speed as well.
	Frenzy = "Every tree and rock falls in one hit, and you run faster!",
	Rockets = "Rockets fire at nearby trees and rocks.",
	Sawblades = "Spinning blades chop everything you walk past.",
	Earthquake = "Shakes the ground and breaks everything around you.",
	GrasslandsMegaSeed = "Run 40% faster and trees grow back instantly.",

	-- THE FRIEND BOOST -----------------------------------------------------------------------------

	FriendBoost = "Your workers and machines are faster while friends are in your server. More friends, bigger boost!",
}

-- The heading above the description. Falls back to the boost's own DisplayName where it has one, so
-- most entries need nothing here - this is only for cells whose internal name is not what the player
-- calls the thing.
BoostDescriptions.Titles = {
	-- The effect is PollinationBoost; the item is a Honey Potion. Players know the bottle.
	PollinationBoost = "Honey Potion",
	FriendBoost = "Friend Boost",
	PetHappy = "Happy Pet Boost",
}

-- Temporary workers get one cell each, keyed with a prefix and a guest name, so they cannot be listed
-- above by name.
BoostDescriptions.TempWorkerPrefix = "TempWorker_"
BoostDescriptions.TempWorker = "A hired helper is working your island for a while."

function BoostDescriptions.Get(Key)
	if type(Key) ~= "string" then
		return nil
	end

	local Prefix = BoostDescriptions.TempWorkerPrefix
	if Key:sub(1, #Prefix) == Prefix then
		return BoostDescriptions.TempWorker
	end

	return BoostDescriptions.Entries[Key]
end

return BoostDescriptions
