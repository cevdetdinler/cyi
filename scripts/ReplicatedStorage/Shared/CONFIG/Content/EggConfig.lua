-- EggConfig
-- Pet eggs (v3.9.317, rebuilt v3.9.331). Bought with GEMS at an egg display; the hatch animation was ported
-- from the team's other game (Client.GAME.Pets.EggOpenController, effects in Assets.GAME.EggOpenFX).
--
-- ONE EGG PER BIOME, starting with just the GRASSLANDS EGG, which sits in the Animal Farm on "-3,1". An egg
-- can only be opened once its Biome is open - the first biome always is, each later one once the previous
-- biome's Mega Tree has fallen (the same rule as its plots). Later eggs are added here when they are placed.
--
-- What the pets DO is decided later; for now a hatch saves the pet to the player's Pets record. The
-- Grasslands pets (Assets.GAME.Pets.Grasslands_Pets) carry Walk / Sit / Pet animations for that.
--
-- Read by: Server.GAME.Pets.EggService, Client.GAME.Pets.EggOpenController

local EggConfig = {}

-- Models live in Assets.GAME.Eggs (eggs) and Assets.GAME.Pets (pets; a pet may name a sub-Folder).
EggConfig.EggFolder = "Eggs"
EggConfig.PetFolder = "Pets"

-- Egg displays in the world: a Model tagged DisplayTag with an EggId attribute gets an Open prompt, on its
-- EggPrompt part when it has one.
EggConfig.DisplayTag = "EggDisplay"
EggConfig.PromptDistance = 12

EggConfig.Order = { "Grasslands" }

-- How many eggs the Gem buttons buy at once (v3.9.335). Multi-hatch is open to everyone; the price is the
-- egg's Price times the amount - no bulk discount.
EggConfig.BuyAmounts = { 1, 3 }

-- The menu the egg prompt opens (GameUI).
EggConfig.MenuName = "EggBuyMenu"

-- The display egg in the world spins and bobs on each client (v3.9.339).
EggConfig.DisplaySpin = {
	DegreesPerSecond = 45, -- one full turn every 8 seconds
	BobHeight = 0.35, -- studs up and down
	BobSpeed = 1.6,
	Range = 150, -- only animated when the camera is this close
}

-- The Robux button's look in that menu (v3.9.337), from the restyle done in Studio: an orange-to-yellow
-- gradient with a dark orange outline. Applied in place of the generic button colour.
EggConfig.RobuxButtonStyle = {
	Gradient = { Color3.fromRGB(255, 136, 0), Color3.fromRGB(255, 247, 0) },
	Stroke = Color3.fromRGB(98, 23, 0),
}

EggConfig.Eggs = {
	Grasslands = {
		DisplayName = "Grasslands Egg",
		Model = "Grasslands_Egg",
		-- The picture in the buy menu (v3.9.336).
		Image = "rbxassetid://103830434804436",
		Biome = "Grasslands",
		Price = 300, -- Gems, per egg (no bulk discount)
		-- ROBUX (v3.9.335): one egg for this many Robux, through the developer product named here in
		-- MarketInfo.Products. Until that product is registered the button shows "Coming soon!".
		RobuxPrice = 32,
		RobuxProduct = "PetEgg", -- v3.9.381: one shared product for every egg (MarketInfo.Products.PetEgg)
		-- Weight = relative odds; they need not add to 100.
		Pets = {
			{ Pet = "Dog", Weight = 40 },
			{ Pet = "Cat", Weight = 30 },
			{ Pet = "Sheep", Weight = 17 },
			{ Pet = "Cow", Weight = 10 },
			{ Pet = "Capybara", Weight = 3 },
		},
	},

	-- MYSTIC EGG (v3.9.358) - the Mystical Forest's egg. Its display sits beside the Grasslands one, blacked
	-- out (LockedHighlight) until the Mystical Forest is open (the Grasslands Mega Tree beaten).
	Mystic = {
		DisplayName = "Mystic Egg",
		Model = "Mystic_Egg",
		Image = "rbxassetid://138037871129004",
		Biome = "Mystical Forest",
		Price = 900, -- Gems, per egg
		RobuxPrice = 32,
		RobuxProduct = "PetEgg", -- v3.9.381: one shared product for every egg (MarketInfo.Products.PetEgg)
		Pets = {
			{ Pet = "Piggy", Weight = 40 },
			{ Pet = "Raccoon", Weight = 30 },
			{ Pet = "Unicorn", Weight = 17 },
			{ Pet = "Panda", Weight = 10 },
			{ Pet = "Flamingo", Weight = 3 },
		},
	},

	-- AUTUMN EGG (v3.9.361) - Autumn Heights' egg, beside the Mystic one; blacked out until Autumn Heights
	-- is open (the Mystical Forest's Mega Mushroom beaten).
	Autumn = {
		DisplayName = "Autumn Egg",
		Model = "Autumn_Egg",
		Image = "rbxassetid://116718526018076",
		Biome = "Autumn Heights",
		Price = 2700, -- Gems, per egg
		RobuxPrice = 32,
		RobuxProduct = "PetEgg", -- v3.9.381: one shared product for every egg (MarketInfo.Products.PetEgg)
		Pets = {
			{ Pet = "Fox", Weight = 40 },
			{ Pet = "Beaver", Weight = 30 },
			{ Pet = "Owl", Weight = 17 },
			{ Pet = "Deer", Weight = 10 },
			{ Pet = "Horse", Weight = 3 },
		},
	},

	-- SAVANNAH EGG (v3.9.557) - the Savannah's egg, in the Animal Farm beside the others; blacked out until the
	-- Savannah is open (the Autumn Heights Mega Tree beaten). Gems x3 on the Autumn Egg, as each egg before it.
	-- Its pets sit just UNDER the Puppy Egg's (Marc: "slightly worse than the puppy egg") and above Autumn's,
	-- and its own farm tier [5] digs between the two.
	Savannah = {
		DisplayName = "Savannah Egg",
		Model = "Savannah_Egg",
		Image = "rbxassetid://140523263924768", -- v3.9.559 (was nil -> the 3D model)
		Biome = "Savannah",
		Price = 3500, -- Gems, per egg (8,100 -> 3,500, v3.9.566, Marc)
		RobuxPrice = 32,
		RobuxProduct = "PetEgg", -- the one shared product for every Gem egg (MarketInfo.Products.PetEgg)
		FarmTier = 5, -- FarmConfig.EggTierAmount[5] = 2.4: above Autumn's 2.25, under the Puppy Egg's 2.5
		Pets = {
			{ Pet = "Zebra", Weight = 40 },
			{ Pet = "Elephant", Weight = 30 }, -- v3.9.558: Ostrich and Elephant swapped rarities (Marc)
			{ Pet = "Giraffe", Weight = 17 },
			{ Pet = "Ostrich", Weight = 10 },
			{ Pet = "Lion", Weight = 3 },
		},
	},

	-- PUPPY EGG (v3.9.382) - LIMITED TIME, Robux only. Two products: 1 egg (R$49) or 3 eggs (R$99, the
	-- buy menu shows the saving). Never sold for Gems (RobuxOnly); always open (Biome Grasslands); its
	-- display wears a "LIMITED TIME" sign. Image = nil -> the buy menu shows the egg's 3D model.
	Puppy = {
		DisplayName = "Puppy Egg",
		Model = "Puppy_Egg",
		Image = "rbxassetid://96500656300417", -- v3.9.384 (was nil -> the 3D model)
		Biome = "Grasslands",
		RobuxOnly = true,
		Limited = true,
		FarmTier = 4, -- v3.9.446: its own farm tier, above the Autumn pets' (FarmConfig.EggTierAmount[4])
		RobuxOptions = {
			{ Product = "PuppyEgg1", Count = 1, Price = 49 },
			{ Product = "PuppyEgg3", Count = 3, Price = 99 },
		},
		Pets = {
			{ Pet = "Pug", Weight = 40 },
			{ Pet = "Chihuahua", Weight = 30 },
			{ Pet = "Poodle", Weight = 17 },
			{ Pet = "Hound", Weight = 10 },
			{ Pet = "Fluffers", Weight = 3 },
		},
	},
}

-- Every pet: its name on the hatch tag, its model (Folder/Model under Assets.GAME.Pets) and its rarity
-- (ItemCatalog.RarityGradients colours the tag). Legendary and up get the fireworks and special sound.
-- Perk: what the pet does while it FOLLOWS you, as shown in the inventory. PerkType + PerkValue are what it
-- actually does (v3.9.356, PetPerkService): GemChance (gems drop that much more often), FishingLuck (x(1+v)
-- luck), ExtraDrop (chance per own hit of +1 material), ShopDiscount (that much off merchant shop prices), Cash (Cash
-- from merchant sales and earned rewards x(1+v)). Duplicates stack; a Happy pet's value is x1.1.
-- Order: where it sits in the pet grid (rarer first).
-- WalkFrom (v3.9.352): borrow another pet's Walk animation (the Dog's looks best; it drives every pet's legs,
-- head and body by joint name - any joint a pet lacks simply stays still). Remove it to use the pet's own.
EggConfig.Pets = {
	Dog = { DisplayName = "Dog", Folder = "Grasslands_Pets", Model = "Dog", Rarity = "Common", Order = 5,
		PerkType = "GemChance", PerkValue = 0.10,
		Perk = "Gem Sniffer: Gems drop 10% more often while chopping and mining." },
	Cat = { DisplayName = "Cat", Folder = "Grasslands_Pets", Model = "Cat", Rarity = "Common", Order = 4, WalkFrom = "Dog",
		PerkType = "FishingLuck", PerkValue = 0.08,
		Perk = "Fishing Luck: +8% luck - rarer fish bite more often." },
	Sheep = { DisplayName = "Sheep", Folder = "Grasslands_Pets", Model = "Sheep_RIGGED", Rarity = "Uncommon", Order = 3, WalkFrom = "Dog",
		PerkType = "ExtraDrop", PerkValue = 0.05,
		Perk = "Extra Materials: 5% chance of +1 extra material with every hit." },
	Cow = { DisplayName = "Cow", Folder = "Grasslands_Pets", Model = "Cow", Rarity = "Rare", Order = 2, WalkFrom = "Dog",
		PerkType = "ShopDiscount", PerkValue = 0.05,
		Perk = "Bargain Hunter: 5% off prices in the merchant's shop." },
	Capybara = { DisplayName = "Capybara", Folder = "Grasslands_Pets", Model = "Capybara", Rarity = "Legendary", Order = 1, WalkFrom = "Dog",
		PerkType = "Cash", PerkValue = 0.08,
		Perk = "Cash Boost: +8% Cash from sales and rewards." },

	-- MYSTICAL FOREST (v3.9.358) - from the Mystic Egg; each perk a step up from its Grasslands version.
	-- Panda, Piggy and Raccoon share the Dog's skeleton and use its walk; the Unicorn keeps its own (it
	-- animates the mane), and the Flamingo is two-legged, so it keeps its own too.
	Piggy = { DisplayName = "Piggy", Folder = "MysticalForestPets", Model = "Piggy_Cute_RIGGED", Rarity = "Common", Order = 10, WalkFrom = "Dog",
		PerkType = "GemChance", PerkValue = 0.15,
		Perk = "Truffle Snout: Gems drop 15% more often while chopping and mining." },
	Raccoon = { DisplayName = "Raccoon", Folder = "MysticalForestPets", Model = "Raccoon", Rarity = "Common", Order = 9, WalkFrom = "Dog",
		PerkType = "ExtraDrop", PerkValue = 0.07,
		Perk = "Scavenger: 7% chance of +1 extra material with every hit." },
	Flamingo = { DisplayName = "Flamingo", Folder = "MysticalForestPets", Model = "Flamingo_RIGGED", Rarity = "Legendary", Order = 6,
		PerkType = "FishingLuck", PerkValue = 0.12,
		Perk = "Wader: +12% luck - rarer fish bite more often." },
	Panda = { DisplayName = "Panda", Folder = "MysticalForestPets", Model = "Panda_RIGGED", Rarity = "Rare", Order = 7, WalkFrom = "Dog",
		PerkType = "ShopDiscount", PerkValue = 0.08,
		Perk = "Bargain Bear: 8% off prices in the merchant's shop." },
	Unicorn = { DisplayName = "Unicorn", Folder = "MysticalForestPets", Model = "Unicorn_RIGGED", Rarity = "Uncommon", Order = 8,
		PerkType = "Cash", PerkValue = 0.10,
		Perk = "Golden Mane: +10% Cash from sales and rewards." },

	-- AUTUMN HEIGHTS (v3.9.361) - from the Autumn Egg; another step up. Fox, Beaver and Deer share the Dog's
	-- skeleton and use its walk; the Horse keeps its own (it animates the mane), and the Owl is two-legged.
	Fox = { DisplayName = "Fox", Folder = "AutumnPets", Model = "Fox", Rarity = "Common", Order = 15, WalkFrom = "Dog",
		PerkType = "GemChance", PerkValue = 0.20,
		Perk = "Sly Sniffer: Gems drop 20% more often while chopping and mining." },
	Beaver = { DisplayName = "Beaver", Folder = "AutumnPets", Model = "Beaver2_RIGGED", Rarity = "Common", Order = 14, WalkFrom = "Dog",
		PerkType = "ExtraDrop", PerkValue = 0.10,
		Perk = "Timber Teeth: 10% chance of +1 extra material with every hit." },
	Owl = { DisplayName = "Owl", Folder = "AutumnPets", Model = "OWL_CUTE_RIGGED", Rarity = "Uncommon", Order = 13,
		-- FLYING (v3.9.444). Both its animations (Walk = flying, Sit = the idle hover) flap 8 times a second
		-- at full speed, which read as frantic: FlapSpeed plays both at a steady 30% - about 2 wingbeats a
		-- second - and never speeds up with its ground speed. Hover lifts it a little and bobs it in one slow,
		-- smooth wave (about every 3s), the same moving or still - tying the bob to each wingbeat jittered.
		FlapSpeed = 0.3,
		Hover = { Lift = 0.5, Amplitude = 0.3, Speed = 2.1 },
		PerkType = "FishingLuck", PerkValue = 0.16,
		Perk = "Night Watch: +16% luck - rarer fish bite more often." },
	Deer = { DisplayName = "Deer", Folder = "AutumnPets", Model = "deer12sd_RIGGED", Rarity = "Rare", Order = 12, WalkFrom = "Dog",
		PerkType = "ShopDiscount", PerkValue = 0.10,
		Perk = "Gentle Haggler: 10% off prices in the merchant's shop." },
	Horse = { DisplayName = "Horse", Folder = "AutumnPets", Model = "Horse_pet_RIGGED", Rarity = "Legendary", Order = 11,
		PerkType = "Cash", PerkValue = 0.14,
		Perk = "Golden Gallop: +14% Cash from sales and rewards." },

	-- PUPPIES (v3.9.382) - from the limited Puppy Egg (Robux). v3.9.446: every puppy beats the best free pet
	-- with the same perk (Fox/Beaver/Owl/Deer/Horse) - a paid egg is never a step down - and digs on the
	-- farm's own top tier. All share the Dog's skeleton and use its walk.
	Pug = { DisplayName = "Pug", Folder = "Puppies", Model = "Pug", Rarity = "Common", Order = 20, WalkFrom = "Dog",
		PerkType = "GemChance", PerkValue = 0.22,
		Perk = "Snuffle Snout: Gems drop 22% more often while chopping and mining." },
	Chihuahua = { DisplayName = "Chihuahua", Folder = "Puppies", Model = "Chihuahua", Rarity = "Common", Order = 19, WalkFrom = "Dog",
		PerkType = "ExtraDrop", PerkValue = 0.11,
		Perk = "Tiny Digger: 11% chance of +1 extra material with every hit." },
	Poodle = { DisplayName = "Poodle", Folder = "Puppies", Model = "Poodle", Rarity = "Uncommon", Order = 18, WalkFrom = "Dog",
		PerkType = "FishingLuck", PerkValue = 0.18,
		Perk = "Show Dog: +18% luck - rarer fish bite more often." },
	Hound = { DisplayName = "Hound", Folder = "Puppies", Model = "Hound", Rarity = "Rare", Order = 17, WalkFrom = "Dog",
		PerkType = "ShopDiscount", PerkValue = 0.11,
		Perk = "Bargain Hound: 11% off prices in the merchant's shop." },
	Fluffers = { DisplayName = "Fluffers", Folder = "Puppies", Model = "Fluffers", Rarity = "Legendary", Order = 16, WalkFrom = "Dog",
		PerkType = "Cash", PerkValue = 0.17,
		Perk = "Lucky Fluff: +17% Cash from sales and rewards." },

	-- SAVANNAH (rigged v3.9.543; in the Savannah Egg v3.9.557). Rigged on existing skeletons so they play
	-- animations already uploaded: Zebra and Giraffe = the Horse's joints and animations (the Giraffe's horns stay
	-- still); Lion = the Cat's, with the Dog's walk like the Cat (its mane stays still); Elephant = the Cow's, with
	-- the Dog's walk (it flaps the ears; the trunk stays still); Ostrich = the Flamingo's (two-legged).
	-- STATS (v3.9.557) [Marc: "make it slightly worse than the puppy egg"]: every perk sits just under the
	-- Puppy pet with the same perk and above the Autumn one - a free egg never beats the paid one.
	Zebra = { DisplayName = "Zebra", Folder = "SavannahPets", Model = "Zebra", Rarity = "Common", Order = 25,
		PerkType = "GemChance", PerkValue = 0.21,
		Perk = "Stripe Sniffer: Gems drop 21% more often while chopping and mining." },
	Ostrich = { DisplayName = "Ostrich", Folder = "SavannahPets", Model = "Ostritch", Rarity = "Rare", Order = 22, -- Rare since v3.9.558
		PerkType = "ExtraDrop", PerkValue = 0.105,
		Perk = "Sand Scratcher: 10.5% chance of +1 extra material with every hit." },
	Giraffe = { DisplayName = "Giraffe", Folder = "SavannahPets", Model = "Giraffe", Rarity = "Uncommon", Order = 23,
		PerkType = "FishingLuck", PerkValue = 0.17,
		Perk = "High Lookout: +17% luck - rarer fish bite more often." },
	Elephant = { DisplayName = "Elephant", Folder = "SavannahPets", Model = "Elephant", Rarity = "Common", Order = 24, WalkFrom = "Dog", -- Common since v3.9.558
		PerkType = "ShopDiscount", PerkValue = 0.105,
		Perk = "Big Bargain: 10.5% off prices in the merchant's shop." },
	Lion = { DisplayName = "Lion", Folder = "SavannahPets", Model = "Lion", Rarity = "Legendary", Order = 21, WalkFrom = "Dog",
		PerkType = "Cash", PerkValue = 0.16,
		Perk = "King's Share: +16% Cash from sales and rewards." },
}

-- PET PLACES (v3.9.342). Every pet is its own entry with a place: following you, roaming the Animal Farm, or
-- resting. The inventory sets Follow, the farm menu sets Farm; a pet in one shows blacked out in the other.
EggConfig.Places = { Follow = true, Farm = true }
-- Follow slots in order. The first is free; the rest are bought in order.
EggConfig.FollowSlots = {
	{ Unlock = "Free" },
	{ Unlock = "Cash", Cost = 75000 },
}
-- How many pets can roam the Animal Farm at once.
EggConfig.FarmSlots = 3
-- Saved under this profile key: { List = { { U = uid, Id = PetId, P = Place? } }, NextUid, FollowSlots, Migrated }.
EggConfig.DataKey = "PetData"
-- Mirrored onto the player for the client: "uid:PetId:Place,..." (Place blank when resting), and the number
-- of follow slots unlocked.
EggConfig.ListAttribute = "PetList"
EggConfig.FollowSlotsAttribute = "PetFollowSlots"
-- FOLLOWING (v3.9.349) - how following pets move. Drawn on every client for every player (PetFollowController).
EggConfig.Follow = {
	-- Where each follower walks, relative to its owner (X right, Z behind), by follow-slot order.
	Offsets = { Vector3.new(-3, 0, 4), Vector3.new(3, 0, 4), Vector3.new(0, 0, 6) },
	MinSpeed = 10, -- studs/s at the least
	CatchUp = 1.2, -- x the owner's speed when trotting to keep up
	ArriveDistance = 1.2, -- close enough to its spot to stop walking
	WanderAfter = 1.5, -- seconds of the owner standing still before it wanders a little
	WanderRadius = 5,
	SitAfter = 4.5, -- seconds of the owner standing still before it sits
	HopHeight = 2.2, -- when the owner jumps, or to climb a step
	PoofDistance = 55, -- further than this from its spot and it poofs back beside its owner
	StuckSeconds = 2.5, -- no progress toward its spot for this long and it poofs
	SwimSink = 0.55, -- how far below the surface its pivot floats, as a share of its height
	DrawRange = 250, -- other players' pets further than this from the camera are not animated

	-- NATURAL FOLLOWING (v3.9.350). Pets walk the owner's TRAIL (where they actually went) rather than a spot
	-- glued behind them, start after a short delay, and speed up / turn / slow down gradually.
	FollowDistance = 4.5, -- how far back along the trail the first pet walks
	SlotSpacing = 2.5, -- each further pet walks this much further back
	SideOffset = 1.6, -- pets walk a little to either side of the trail, alternating by slot
	StartDistance = 2.5, -- how far its trail spot has to get from it before it sets off
	ReactDelay = { 0.15, 0.45 }, -- seconds before setting off (random per start)
	Accel = 5, -- how quickly it reaches the speed it wants (higher = snappier)
	TurnRate = 300, -- degrees per second it can turn
	WalkAnimSpeed = 8, -- studs/s the Walk animation looks right at; faster/slower plays it faster/slower
	-- EVERY PET WALKS AT THE DOG'S RHYTHM (v3.9.351). The walk animations loop at different lengths (Dog/Cat
	-- 0.5s, Cow/Sheep 1.0s, Capybara 0.23s), so each is played at (its length / this) to match the Dog's
	-- steps per second. A pet's own WalkSpeedScale (in EggConfig.Pets) fine-tunes it further.
	WalkCycleSeconds = 0.5,
}

-- PETTING (v3.9.349). A small "Pet" prompt shows above a SITTING pet of yours while you stand still beside
-- it. Petting gives that pet a Happy boost (its perk +10%) and starts a cooldown for all petting.
EggConfig.Petting = {
	BoostSeconds = 30,
	BoostBonus = 0.10, -- +10% to that pet's perk while Happy
	CooldownSeconds = 600, -- 10 minutes before you can pet again (saved, so rejoining doesn't skip it)
	HeartImage = "rbxassetid://120761337933238",
	BoostIcon = "rbxassetid://70752999204344", -- its timer on the boost strip (bottom left)
	PromptDistance = 7,
	-- While its owner moves (v3.9.509, petting on the move): a follower trails ~11 studs behind a walking owner.
	PromptDistanceMoving = 16,
	PromptScale = 0.7,
	Sound = "EggReveal", -- SoundService.SFX
}
-- Mirrored for the client: which pet is Happy and until when, and when petting is next allowed (both in
-- server time, workspace:GetServerTimeNow()).
EggConfig.HappyUidAttribute = "PetHappyUid"
EggConfig.HappyUntilAttribute = "PetHappyUntil"
EggConfig.PettingReadyAttribute = "PetPettingReadyAt"

-- Rail icon for the inventory's Pets section.
EggConfig.InventoryIcon = nil -- nil = the Grasslands Egg image

EggConfig.BigRarities = { Legendary = true, Mythic = true }

-- HATCH SOUNDS, from this game's SoundService.SFX (v3.9.333). The sounds that came with the ported effects
-- (Assets.GAME.EggOpenFX) are the other game's audio, which Roblox will not play here unless that audio is
-- shared with this experience - so these are used instead. Each falls back to the EggOpenFX sound.
-- v3.9.340: every hatch sound comes from SoundService.SFX.
EggConfig.Sounds = {
	Shake = "EggCrack", -- each of the five shakes, pitch rising (the other game's shake sound, v3.9.334)
	Open = "EggOpen", -- the egg pops
	Reveal = "EggReveal", -- a pet appears
	Legendary = "Legendary", -- a Legendary+ pet appears
}

-- THE FIRST EGG IS FREE (v3.9.425) [Marc: "make it so the first egg you buy is free and it kind of does a
-- little tutorial telling you what they do ... once you unlock that plot. if you already have it unlocked
-- then dont have it"]. Buying Plot unlocks one free Egg; the pet guide (Client.GAME.Pets.PetTutorialController)
-- then walks the player to the egg, hatches it, equips it and shows what pets do. Only a plot BOUGHT from
-- now on offers it - players who already own the Animal Farm never see any of it.
--
-- FunnelSteps is a PROGRESSION funnel (AnalyticsService:LogFunnelStepEvent with no session id), named
-- FunnelName on the Creator Hub Funnels page; each step is also a custom event "FirstEgg_<Step>" so it
-- graphs over time. Steps are numbered by their place in this list - only ADD to the end once it is live.
EggConfig.FirstEgg = {
	Enabled = true,
	Plot = "-3,1",
	Egg = "Grasslands",
	DataKey = "FirstEgg",
	Attribute = "FirstEggState", -- mirrors DataKey for the client
	-- A NEW FUNNEL FOR THE STREAMLINED GUIDE (v3.9.506) [Marc: "how can we make the pet tutorial much better and
	-- streamlined" -> "implement 1-3 and 5 now, and farm should be instant dig"]. The pet now follows you as it
	-- hatches, petting comes next and the farm last, so the steps run in a new order - and a live progression
	-- funnel may only ever grow at its end. The old one ("FirstEgg", profile key "FirstEggFunnel") keeps its
	-- history untouched; this one counts the new path from step 1 on the Creator Hub Funnels page.
	FunnelKey = "FirstEggFunnelV2",
	FunnelName = "FirstEggV2",
	FunnelSteps = {
		"UnlockedAnimalFarm",
		"OpenedEggMenu",
		"HatchedFreeEgg",
		"EquippedPet",
		"SawPerks",
		"PettedPet",
		"OpenedFarm",
		"SentToFarm",
		"SawDig",
		"CollectedFarm",
		"Finished",
	},
	-- The free pet follows its owner the moment it hatches (v3.9.506) - no Inventory > Pets > tap.
	FollowOnHatch = true,
	-- How long "Have fun with your new pet!" holds over the fireworks (v3.9.506; it was the main tutorial's 5).
	DoneHoldSeconds = 2,
	-- The steps a CLIENT may report (the server logs the rest itself).
	ClientSteps = {
		OpenedEggMenu = true, OpenedFarm = true, SentToFarm = true, SawDig = true, CollectedFarm = true,
		OpenedInventory = true, OpenedPetsTab = true, EquippedPet = true, SawPerks = true, PettedPet = true,
		Finished = true,
		-- v3.9.452: Skip pressed after the hatch. NOT a funnel step (a progression funnel is one path) -
		-- it ends the guide (state Done) and is counted as the custom event "FirstEgg_Skipped".
		Skipped = true,
	},
	CustomEventPrefix = "FirstEgg_",
	-- The guide's first farm dig lands this many seconds after the pet is sent (FarmService.QuickFirstDig).
	-- 0 since v3.9.506 [Marc: "farm should be instant dig"]: it digs the moment it arrives.
	FirstDigSeconds = 0,
}

-- Player attribute the server mirrors owned pets onto: "Pet:Count,Pet:Count".
EggConfig.OwnedAttribute = "PetsOwned"
EggConfig.StoreKey = "Pets"

-- The model for a pet, from Assets.GAME (shared by server and client).
function EggConfig.FindPetModel(GameAssets, PetId)
	local Info = EggConfig.Pets[PetId]
	local Root = Info and GameAssets:FindFirstChild(EggConfig.PetFolder)
	if Root and Info.Folder then
		Root = Root:FindFirstChild(Info.Folder)
	end
	return Root and Root:FindFirstChild(Info.Model) or nil
end

-- A weighted roll, used by the server only.
function EggConfig.Roll(EggId, Generator)
	local Egg = EggConfig.Eggs[EggId]
	if not Egg then
		return nil
	end
	local Total = 0
	for _, Entry in ipairs(Egg.Pets) do
		Total += math.max(0, tonumber(Entry.Weight) or 0)
	end
	if Total <= 0 then
		return nil
	end
	local Pick = (Generator and Generator:NextNumber() or math.random()) * Total
	for _, Entry in ipairs(Egg.Pets) do
		Pick -= math.max(0, tonumber(Entry.Weight) or 0)
		if Pick <= 0 then
			return Entry.Pet
		end
	end
	return Egg.Pets[#Egg.Pets].Pet
end

-- WHAT A PLAYER'S FOLLOWING PETS ADD UP TO, for one perk type (v3.9.357) - 0.05 = 5%. Works on the server
-- AND the client from the same replicated attributes (PetList, PetHappyUid, PetHappyUntil), so a price the
-- shop draws is the price the server charges. Duplicates stack; a Happy pet counts x(1 + BoostBonus).
function EggConfig.GetPerkBonus(Player, PerkType)
	local Raw = Player and Player:GetAttribute(EggConfig.ListAttribute)
	if type(Raw) ~= "string" or Raw == "" then
		return 0
	end
	local HappyUid = Player:GetAttribute(EggConfig.HappyUidAttribute)
	local HappyActive = (tonumber(Player:GetAttribute(EggConfig.HappyUntilAttribute)) or 0) > workspace:GetServerTimeNow()
	local Total = 0
	for Item in Raw:gmatch("[^,]+") do
		local Uid, PetId, Place = Item:match("^(%d+):([^:]+):?(.*)$")
		local Info = PetId and EggConfig.Pets[PetId]
		if Place == "Follow" and Info and Info.PerkType == PerkType then
			local Value = tonumber(Info.PerkValue) or 0
			if HappyActive and tonumber(Uid) == HappyUid then
				Value *= 1 + (EggConfig.Petting.BoostBonus or 0)
			end
			Total += Value
		end
	end
	-- A running Autumn Heights Seed multiplies every perk (v3.9.567; PowerService sets the attribute).
	local Boost = tonumber(Player:GetAttribute("PetPerkMultiplier"))
	if Boost and Boost > 0 then
		Total *= Boost
	end
	return Total
end

-- PITY (v3.9.570 LIVE HOTFIX) [Marc: "add a pity system like after 50 egg hatches it gives you like an epic pet"].
-- Counted PER EGG: every hatch of an egg that is not its pity rarity adds 1, the hatch that reaches Hatches is
-- forced to that egg's pet of that rarity, and any hatch of it (forced or lucky) resets the count. Gem, Robux and
-- free hatches all count (EggService.Hatch).
-- LEGENDARY, NOT EPIC: these eggs have no Epic. Rare is 10% a hatch, so a Rare pity at 50 would almost never fire;
-- Legendary is 3%, and about 1 player in 5 goes 50 hatches without one.
EggConfig.Pity = {
	Enabled = true,
	Hatches = 50,
	Rarity = "Legendary",
	DataKey = "EggPity", -- profile: { [EggId] = hatches since the last pity-rarity pet }
	Attribute = "EggPity", -- mirrored on the player as "Grasslands:12,Mystic:3" for the egg menu's bar
}

-- Hatches this egg has gone without its pity rarity, from the mirrored attribute (client and server).
function EggConfig.GetPityCount(Player, EggId)
	local Raw = Player and Player:GetAttribute(EggConfig.Pity.Attribute)
	if type(Raw) ~= "string" then
		return 0
	end
	for Id, Count in Raw:gmatch("([^:,]+):(%d+)") do
		if Id == EggId then
			return tonumber(Count) or 0
		end
	end
	return 0
end

-- Whether this egg has a pet at the pity rarity at all (the Robux-only and seasonal eggs might not).
function EggConfig.HasPity(EggId)
	local Egg = EggConfig.Eggs[EggId]
	if not Egg or EggConfig.Pity.Enabled == false then
		return false
	end
	for _, Entry in ipairs(Egg.Pets or {}) do
		local Info = EggConfig.Pets[Entry.Pet]
		if Info and Info.Rarity == EggConfig.Pity.Rarity then
			return true
		end
	end
	return false
end

-- The forced roll: weighted among this egg's pets at the pity rarity only. Server only.
function EggConfig.RollPity(EggId, Generator)
	local Egg = EggConfig.Eggs[EggId]
	if not Egg then
		return nil
	end
	local Pool, Total = {}, 0
	for _, Entry in ipairs(Egg.Pets or {}) do
		local Info = EggConfig.Pets[Entry.Pet]
		if Info and Info.Rarity == EggConfig.Pity.Rarity then
			local Weight = math.max(0, tonumber(Entry.Weight) or 0)
			if Weight > 0 then
				table.insert(Pool, Entry)
				Total += Weight
			end
		end
	end
	if Total <= 0 then
		return nil
	end
	local Pick = (Generator and Generator:NextNumber() or math.random()) * Total
	for _, Entry in ipairs(Pool) do
		Pick -= math.max(0, tonumber(Entry.Weight) or 0)
		if Pick <= 0 then
			return Entry.Pet
		end
	end
	return Pool[#Pool].Pet
end

return EggConfig
