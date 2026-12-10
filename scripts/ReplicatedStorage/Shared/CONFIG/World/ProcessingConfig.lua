-- ProcessingConfig.luau
-- Per-game tunables for the GAME resource processing system (stations, recipes, feel).
--
-- WORLD CONTRACT
--   A station is a part named StationPartName authored inside a plot tile, containing a child named
--   StationHitboxName which is the part actually tested for touches. The visual part itself is never
--   used for detection, so it can be a flat decal pad without affecting the trigger volume.
--   Stations are discovered per player under their own spawned plot, so one player's station can
--   never process another player's inventory.
--
-- Used by:
--   Server.GAME.Processing.ProcessingService     (authoritative conversion)
--   Client.GAME.Processing.ProcessingController  (sound + unlock banner)

local ProcessingConfig = {}

-- WORLD
ProcessingConfig.StationPartName = "VisualProcess"
ProcessingConfig.StationHitboxName = "Hitbox"

-- RECIPES
-- [Input] = { Output = <item>, InputPerCraft = n, OutputPerCraft = n }
-- Conversion is server-authoritative: the input is spent and the output granted in one step, so a
-- failed spend never produces output.
ProcessingConfig.Recipes = {
	Logs = {
		Output = "Planks",
		InputPerCraft = 1,
		OutputPerCraft = 1,
	},
}

-- FEEL / RATE
ProcessingConfig.TickSeconds = 0.45 -- time between conversions while standing on a station
-- Most crafts converted per tick. 0 (or nil) means UNLIMITED: one tick converts the player's entire
-- stack at once, which is what the sawmill wants - walk on with 400 logs and walk off with 400 planks.
ProcessingConfig.MaxPerTick = 0
ProcessingConfig.SoundName = "Saw" -- resolved recursively under SoundService.SFX; skipped if absent

-- UNLOCK BANNER
ProcessingConfig.UnlockBannerSeconds = 2.5
ProcessingConfig.UnlockBannerTitle = "NEW MATERIAL"

-- The banner headline, per ItemCatalog ItemType.
--
-- A crafted GOOD is not a material and never appears in the material row, so announcing it as one
-- reads wrong. Keyed by type rather than by name, so every future Good is covered without a list.
ProcessingConfig.UnlockBannerTitleByType = {
	Material = "NEW MATERIAL",
	Good = "NEW ITEM",
}

-- CLICK PROCESSING
-- Processing is now driven by a panel on the machine, not by standing on a pad. Each press queues
-- HALF of what the player is holding, and the queue converts one item at a time.
ProcessingConfig.PanelName = "ProcessorPanel" -- part on the tile carrying the BillboardGui
ProcessingConfig.ClickFraction = 0.5 -- share of held input taken per press
ProcessingConfig.SecondsPerItem = 0.5 -- how long one input takes to convert
ProcessingConfig.MinimumPerClick = 1 -- so the last item can always be pressed through
-- OPTIONAL PER-PANEL CEILING: MaxInputPerClick = n on a Panels entry caps how much INPUT one press
-- may take, on top of ClickFraction. Absent means uncapped, which is what every machine did before and
-- what all but the Mine still do.
--
-- Written in INPUTS because that is how a player thinks about it ("25 coal a go"), but applied to whole
-- OUTPUTS, and never below one output - so a machine whose recipe needs more input than its own cap
-- still moves rather than jamming forever.
-- PANEL RANGE IS DERIVED FROM THE BUTTON, NOT AUTHORED TWICE (v3.8.56).
--
-- The panel used to appear from 45 studs (BillboardGui.MaxDistance, authored on the instance) while the
-- button only worked from 24 (ClickDetector.MaxActivationDistance, authored separately). Two numbers
-- describing one interaction range, drifting apart with nothing to catch it: the result was a wide band
-- where the UI was up and the press did nothing. Reported by Marc.
--
-- THIS NUMBER IS NOW THE SOURCE OF BOTH RANGES (v3.8.89). Marc: "increase the range for the processors
-- UI and the range of being able to click the button".
--
-- It used to be only a fallback - the real range was read off whatever MaxActivationDistance each tile
-- was authored with, and all eleven machines carry 24. That made raising the range an edit to eleven
-- assets plus a save of the place, for one number. ProcessorPanelController now drives the billboard's
-- MaxDistance and the detector's activation distance from here, so all eleven move together and a
-- twelfth machine inherits it.
--
-- 40, up from 24. The panel was actually VISIBLE from 20 (24 minus the camera allowance below), so this
-- is a doubling of what the player could see and a two-thirds increase on what they could press.
ProcessingConfig.PanelRange = 40 -- studs

-- THE TWO RANGES ARE NOT THE SAME MEASUREMENT, which is why this exists.
--
-- BillboardGui.MaxDistance is measured from the CAMERA to the panel; ClickDetector.MaxActivationDistance
-- is measured from the CHARACTER to the button. In this game's camera the two differ by about three
-- studs at the boundary - measured, walking a character out from the Sawmill: at 24.1 studs of character
-- distance the camera sat 20.9 from the panel.
--
-- So the billboard is given the detector's distance MINUS this, and the panel then disappears within a
-- stud of where the button stops working.
--
-- SUBTRACTED RATHER THAN ADDED ON PURPOSE. Zoom changes the gap, and erring this way keeps the panel
-- INSIDE the pressable range at every zoom level: fully zoomed out the camera is further still, so the
-- panel hides slightly early, which is a panel you cannot see and could have pressed. The other
-- direction gives back the bug - a panel you can see and cannot press.
--
-- FOUR RATHER THAN THE MEASURED THREE for that same reason. Three left a single stud at the very edge
-- still reading as visible-but-dead; four hides the panel about a stud EARLY instead. One stud of
-- "walk closer and it appears" is worth spending to have none of the thing Marc reported.
-- NO LONGER APPLIED (v3.8.89), and kept only so the reasoning above is not lost.
--
-- The whole problem it solved was a press range and a draw range that were different measurements of
-- one interaction. Now that the press is a GuiButton inside the billboard itself, the button is
-- pressable exactly while it is drawn - they are not two numbers any more, they are the same number,
-- and there is no boundary left to err on the safe side of.
ProcessingConfig.PanelCameraAllowance = 4 -- studs
ProcessingConfig.ClickSoundName = "Click"
ProcessingConfig.ClickSparkleCount = 18
-- The blade turns only while a queue is running, so the machine visibly idles when there is nothing
-- to do. Named per panel entry rather than globally, since a crafter will have its own moving part.
ProcessingConfig.SpinSpeed = 14 -- radians per second

-- Which machine sits on which plot, and what it converts. Keyed by coord so a second processor is a
-- config entry rather than new code.
ProcessingConfig.Panels = {
	["0,1"] = {
		Title = "Sawmill",
		ModelName = "Sawmill",
		SpinPart = "SAWBLADE",
		Input = "Logs",
		Output = "Planks",
		Ratio = 1, -- outputs per input
		-- 0.78s a plank, stated here rather than left to fall through to the global 0.5.
		--
		-- The sawmill was the only bench still on the default, which made "the default" and "the
		-- sawmill's rate" the same number by accident - changing one silently changed the other. Every
		-- bench now names its own rate, so the global is only a fallback for a bench that forgets to.
		--
		-- 15% FASTER, DOWN FROM 0.9 (Marc, v3.9.111). 0.9 / 1.15 = 0.783, so 0.78 - which is a clean
		-- number AND lands the throughput almost exactly where it was asked: 1.11 planks a second becomes
		-- 1.28, a rise of 15.4%. (Read the other way round it is 13% off the clock; at this size the two
		-- readings of "15% faster" are 0.015s apart and not worth choosing between.)
		--
		-- THE FIRST MACHINE A NEW PLAYER OWNS, which is why it is the one worth speeding up: planks are
		-- the only thing they can sell, so this bench sits directly on the path from the first tree to the
		-- first cash and every second here is felt.
		--
		-- The ProcessingSpeed upgrade still divides this, so a maxed player runs 0.78 / 1.5 = 0.52.
		SecondsPerItem = 0.78,
	},
	["-2,5"] = {
		Title = "Stonecutter",
		Input = "Stone",
		Output = "Brick",
		Ratio = 1,
		-- Ten stone per brick. The queue counts OUTPUTS, so one queued item consumes ten stone and
		-- yields one brick - which keeps the bar and the "N left" count meaning bricks rather than
		-- a number that only divides evenly by accident.
		InputsPerOutput = 8,
		-- 5s a brick, rather than falling through to the global 0.5.
		--
		-- The default is tuned for the sawmill, which converts one log into one plank; the stonecutter
		-- eats EIGHT stone for one brick, so at half a second it turned a long mining trip into bricks
		-- almost as fast as they could be queued. Bricks feed the Kiln and the plot costs, so the
		-- stone tier should take about as long to process as it does to gather.
		SecondsPerItem = 5,
		ModelName = "StoneCutter",
		-- Same shape of machine as the sawmill: a blade that turns while it works, and the Saw clip
		-- one-shot per batch rather than looped.
		SpinPart = "SAWBLADE",
		SoundName = "Saw",
		SoundLooped = false,
		SoundPart = "SAWBLADE",
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},
	["-2,7"] = {
		Title = "Smelter",
		Input = "IronOre",
		Output = "IronBar",
		Ratio = 1,
		InputsPerOutput = 8,

		-- FUEL. Spent alongside the input, on top of it, so a bar costs ten ore AND one coal.
		--
		-- This gives coal a second sink besides the mine and stops iron being a pure ore-to-bar pipe:
		-- you have to keep rock mining going to keep the furnace lit.
		FuelInput = "Coal",
		FuelPerOutput = 1,
		SecondsPerItem = 10,
		ModelName = "Furnace",

		-- No spinning part on this one; the fire and smoke ARE the working state.
		SoundName = "FlameIgnite",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},

	-- 20 mushrooms a bowl, mushrooms only. No fuel: flour was worth 225 cash a bowl and stew cannot be
	-- sold, so every brew quietly destroyed money. Mushrooms-only makes the chain closed - chop, brew,
	-- feed the fairies - with no cash leaking either way.
	-- Mystical Forest's stone line: sandstone melted into glass.
	--
	-- 10 in, matching the Smelter and Stonecutter, which are the other stone conversions.
	--
	-- No fuel. The Smelter burns coal and the Kiln an iron bar, but both of those are biome 1 chains
	-- with coal to hand; making this depend on coal would tie a Mystical Forest station back to rocks.
	-- Easy to add later if it turns out to be too cheap.
	-- The Potion Station: honey and glass brewed into a Honey Potion.
	--
	-- Glass rides in the FUEL slot. A panel takes one Input plus one FuelInput, and "5 of each" maps
	-- onto that exactly - the fuel slot is not only for things that burn, the Kiln already spends an
	-- iron bar per pot.
	["3,11"] = {
		Title = "Potion Station",
		Input = "Honey",
		Output = "HoneyPotion",
		Ratio = 1,
		InputsPerOutput = 5,
		SecondsPerItem = 30,
		ModelName = "PotionStation",

		-- The VFX disc spins while it brews. It lives INSIDE the station model, because both the
		-- emitter sweep and the SpinPart lookup only search there - as a sibling it was managed by
		-- neither, so its particles never went dark and it never turned.
		SpinPart = "VFX",
		-- Y, not the default Z: this is a flat disc lying in the world, and Z would tumble it end
		-- over end. Its own speed too, so tuning it cannot change the sawmill.
		SpinAxis = "Y",
		SpinSpeed = 6,

		FuelInput = "Glass",
		FuelPerOutput = 5,

		SoundName = "Alchemy",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},

	-- The Jam Press (v3.9.264): Berries -> Jam, 8 to 1, 6s. The first machine with a PRESS: the Press model
	-- slides PressDepth studs down onto the pot and back up every PressSeconds while it works, and rests
	-- exactly where it was authored when idle (ProcessorPanelController, State.PressRest). Its Slashes
	-- emitters are authored off and lit by the emitter sweep while pressing. Sound: "Squash".
	["-2,17"] = {
		Title = "Jam Press",
		Input = "Berry",
		Output = "Jam",
		Ratio = 1,
		InputsPerOutput = 8,
		SecondsPerItem = 6,
		ModelName = "Jammer_Epic",
		PressPart = "Press",
		PressDepth = 1.5,
		PressSeconds = 0.8,
		SoundName = "Squash",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},

	-- The Apple Cider Keg (v3.9.253): Autumn Heights' first SELLING product, and the first THREE-ingredient
	-- machine - 10 Apples + 5 Acorns + 3 Glass -> 1 Apple Cider, 10s. The third ingredient rides the new
	-- Fuel2Input / Fuel2PerOutput (ProcessingService + ProcessorPanelController, same rules as FuelInput),
	-- and the panel carries a Fuel2 slot. Its beams and Raindrop particle are authored OFF and lit by the
	-- controller's sweep only while it works. Sound: the Potion Station's.
	["2,16"] = {
		Title = "Apple Juice Keg",
		Input = "Apple",
		Output = "AppleCider",
		Ratio = 1,
		InputsPerOutput = 10,
		FuelInput = "Acorn",
		FuelPerOutput = 5,
		Fuel2Input = "Glass",
		Fuel2PerOutput = 3,
		SecondsPerItem = 10,
		ModelName = "AppleCiderKeg",
		SoundName = "Alchemy",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},

	-- The Copper Scrap Processor (v3.9.435), the last row's machine (row 19): 3 Copper Bars + 3 Birch Planks
	-- (v3.9.437, was 10 Birch Logs) -> 1 Copper Scrap, 12s. The deepest product in Autumn Heights (three bars are 21 ore and 3 coal of
	-- smelting), so it sells for the most - 15,000. Model GearProcessor; sounds like the furnaces
	-- (FlameIgnite); its Smoke emitters are authored OFF and lit by the controller's sweep while it works.
	["-2,19"] = {
		Title = "Copper Scrap Processor",
		Input = "CopperBar",
		Output = "CopperScrap",
		Ratio = 1,
		InputsPerOutput = 3,
		FuelInput = "BirchPlanks",
		FuelPerOutput = 3,
		SecondsPerItem = 12,
		ModelName = "GearProcessor",
		SoundName = "FlameIgnite",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},

	-- The Copper Furnace (v3.9.251), Autumn Heights' smelter: Copper Ore -> Copper Bars. Set up exactly
	-- like the Iron Smelter - 8 ore and 1 Coal a bar, 10s, the same FlameIgnite sound - so the two read as
	-- one family. Coal is the fuel on purpose: copper rocks drop it on the same 25% as Iron, so the
	-- furnace is fed from its own biome. Its Smoke emitters are authored OFF and lit by the controller's
	-- emitter sweep only while it works, like every other machine.
	["-2,15"] = {
		Title = "Copper Furnace",
		Input = "CopperOre",
		Output = "CopperBar",
		Ratio = 1,
		-- 8 ore / 10s -> 7 ore / 8s (v3.9.309), to ease the deep Autumn rows' bar costs.
		InputsPerOutput = 7,
		FuelInput = "Coal",
		FuelPerOutput = 1,
		-- 8s -> 7.14s (v3.9.548) [Marc: "can you make copper furnace 12% faster"]: 8 / 1.12, 12% more bars an hour.
		SecondsPerItem = 7.14,
		ModelName = "Copper_Furnace",
		SoundName = "FlameIgnite",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},

	-- The Birch Sawmill (v3.9.247), Autumn Heights' first machine: Birch Logs -> Birch Planks. The
	-- Sawmill's twin in every way the player can see and hear - same SAWBLADE spin (the model carries the
	-- same blade and sawdust emitter), same "Saw" sound - so it reads instantly as "the sawmill, but
	-- birch".
	--
	-- 5 logs a plank and 5s each, far steeper than the original's 1:1 at 0.78s: birch is a late-game
	-- wood (axe 5), drops 1-3 a hit, and its planks are meant to be a real Autumn price, not a free one.
	-- That is 12 planks a minute from one machine, so the processor - not the chopping - is the pace.
	["2,14"] = {
		Title = "Birch Sawmill",
		ModelName = "Birch_Sawmill",
		SpinPart = "SAWBLADE",
		Input = "BirchLogs",
		Output = "BirchPlanks",
		Ratio = 1,
		InputsPerOutput = 5,
		-- 5s -> 3s (v3.9.309): the Sawmill was the slowest machine in Autumn and paced the whole biome.
		SecondsPerItem = 3,

		SoundName = "Saw",
		SoundLooped = false,
		SoundPart = "SAWBLADE",
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},

	-- The Totem Kiln (v3.9.541), the Savannah's top machine. v3.9.560 balance: 2 Gold Bars + 5 Copper Bars +
	-- 5 Acacia Planks + 3 Coal -> 1 Gold Totem, 18s (was 10 / 10 / 10 / 5 - ten Gold Bars per totem cost more
	-- than any sensible totem price, and made one INSTANT worth a fortune). Same four ingredients as Marc set.
	-- Rides FuelInput/Fuel2Input/Fuel3Input like the Gold Furnace. Sounds like the Kiln on -3,6 (FlameIgnite);
	-- its Smoke is authored OFF and lit by the controller's sweep while it works. Sells for 45,000.
	["2,24"] = {
		Title = "Totem Kiln",
		Input = "GoldBar",
		Output = "GoldTotem",
		Ratio = 1,
		InputsPerOutput = 2,
		FuelInput = "CopperBar",
		FuelPerOutput = 5,
		Fuel2Input = "AcaciaPlanks",
		Fuel2PerOutput = 5,
		Fuel3Input = "Coal",
		Fuel3PerOutput = 3,
		SecondsPerItem = 18,
		ModelName = "Totem_Kiln",
		SoundName = "FlameIgnite",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},

	-- The Gold Furnace (v3.9.538), the Savannah's top machine and the first FOUR-ingredient one: 10 Gold Ore +
	-- 5 Acacia Planks + 5 Coal + 5 Copper Ore -> 1 Gold Bar, 14s (two longer than the Copper Scrap Processor).
	-- The fourth ingredient rides the new Fuel3Input / Fuel3PerOutput (ProcessingService +
	-- ProcessorPanelController, same rules as FuelInput/Fuel2Input), and the panel carries Fuel2 + Fuel3 slots.
	-- Sounds like the other furnaces (FlameIgnite); its Smoke and Fire emitters are authored OFF and lit by the
	-- controller's sweep while it works. Sells for Copper Scrap + 10% (MerchantConfig).
	["-5,24"] = {
		Title = "Gold Furnace",
		Input = "GoldOre",
		Output = "GoldBar",
		Ratio = 1,
		InputsPerOutput = 10,
		FuelInput = "AcaciaPlanks",
		FuelPerOutput = 5,
		Fuel2Input = "Coal",
		Fuel2PerOutput = 5,
		Fuel3Input = "CopperOre",
		Fuel3PerOutput = 5,
		SecondsPerItem = 14,
		ModelName = "Gold_Furnace",
		SoundName = "FlameIgnite",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},

	-- The Acacia Sawmill (v3.9.528), the Savannah's first machine: Acacia Logs -> Acacia Planks. The Birch
	-- Sawmill's twin (same model family, SAWBLADE spin, "Saw" sound) but steeper: 10 logs a plank, 3s each.
	-- NO COAL since v3.9.571 (LIVE HOTFIX) [Marc: "the sawmill should not require coal"] - it was 10 logs + 1 Coal.
	-- With no FuelInput the panel hides its fuel row and ProcessingService burns nothing, like the Birch Sawmill.
	["-2,22"] = {
		Title = "Acacia Sawmill",
		ModelName = "Acacia_Sawmill",
		SpinPart = "SAWBLADE",
		Input = "AcaciaLogs",
		Output = "AcaciaPlanks",
		Ratio = 1,
		InputsPerOutput = 10,
		SecondsPerItem = 3,

		SoundName = "Saw",
		SoundLooped = false,
		SoundPart = "SAWBLADE",
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},

	-- The Cactus Spindel (v3.9.238): cactus spun into Rope. The Forest's first cactus product - until
	-- this, cactus only ever paid for plots and could not even be sold.
	--
	-- 5 cactus a rope. Cactus is the Forest's "logs" - no tool, plentiful - so the ratio sits between
	-- the Sawmill's 1:1 and the stone conversions' 10:1, and 4s a rope keeps a pile of 100 cactus to
	-- under a minute and a half.
	["-2,13"] = {
		Title = "Cactus Spindel",
		Input = "Cactus",
		Output = "Rope",
		Ratio = 1,
		InputsPerOutput = 5,
		SecondsPerItem = 4,
		ModelName = "Spindel",

		-- The SpinParts model turns while it works. A Model, so it is PIVOTED (the controller handles
		-- that); its disc stands upright, so the default Z axis turns it like a spinning wheel.
		-- The SpinFX emitters inside the cylinder are switched on and off by the controller's emitter
		-- sweep, which already covers every emitter in the machine - authored off, on while it runs.
		SpinPart = "SpinParts",
		SpinSpeed = 5,

		-- The Loom's sound - spinning fibre either way.
		SoundName = "Textile",
		SoundLooped = false,
		SoundPart = "Cylinder",
		SoundMinDistance = 8,
		SoundMaxDistance = 40,
	},

	["1,11"] = {
		Title = "Glass Furnace",
		Input = "Sandstone",
		Output = "Glass",
		Ratio = 1,
		-- Steeper than the other stone conversions (Smelter and Stonecutter are both 10:1), because
		-- glass has a use beyond selling and should feel worth the pile.
		-- 10, not the 15 this shipped at. Glass is the sandstone tier's ONLY cash product and that tier is
		-- the last hour and a half of progression against the priciest plots in the game; at 15 a pane it
		-- earned less per minute than bamboo did four hours earlier. Paired with the sell price going
		-- 120 -> 300 in MerchantConfig - both halves had to move.
		InputsPerOutput = 10,
		SecondsPerItem = 10,
		ModelName = "GlassFurnace",

		-- No SpinPart: the six emitters on the model ARE the working state, the same as the Kiln's fire.
		-- They are authored off and the controller enables them while it runs.
		SoundName = "FlameIgnite",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},

	["1,9"] = {
		Title = "Cauldron",
		Input = "Mushroom",
		Output = "MushroomStew",
		Ratio = 1,
		InputsPerOutput = 20,
		SecondsPerItem = 15,
		ModelName = "Cauldron",

		-- No fuel input at all: see above.

		-- No moving part: the cauldron's emitters ARE the working state, the same as the Kiln's fire.
		--
		-- One-shot, not looped: it fires when a batch BEGINS, and the controller guards on IsPlaying so
		-- pressing again mid-clip cannot layer a second copy. The clip is 4.3s against a 15s item, so it
		-- plays out well before the batch ends rather than being cut off.
		SoundName = "CauldronCook",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},
	["-3,6"] = {
		Title = "Kiln",
		Input = "Brick",
		Output = "Pot",
		Ratio = 1,
		-- 5 brick, down from 8. At 8 a pot cost 80 STONE plus ten iron ore of fuel and sold for 500 - the
		-- worst return of any machine here, and a reason to walk past the Kiln entirely. 5 brick (50 stone)
		-- against a 650 sell price makes it worth lighting. Both halves moved together.
		InputsPerOutput = 5,
		SecondsPerItem = 10,
		ModelName = "Kiln",

		-- An iron bar per pot, rather than coal. Gives IronBar its first sink.
		FuelInput = "IronBar",
		FuelPerOutput = 1,

		-- No moving part: the fire IS the working state, and the controller already drives every
		-- emitter on a machine model off that.
		SoundName = "FlameIgnite",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 45,
	},
	["0,4"] = {
		Title = "Banana Crate Crafter",
		Input = "Planks",
		Output = "BananaCrate",
		Ratio = 1,
		InputsPerOutput = 5,
		SecondsPerItem = 3,
		ModelName = "BananaCrafter",

		-- Bananas alongside the planks. The crate is the volume good that carries the wood tier into the
		-- stone one, where there is otherwise nothing to sell.
		FuelInput = "Banana",
		-- 2, down from 3 - and 5 before that (v3.8.47).
		--
		-- BANANAS ARE THE THROTTLE, not the planks. Planks are the sawmill's endless output; bananas are a
		-- CHANCE DROP off fruit, so the number of crates a player can make is bananas divided by this.
		-- Lowering it therefore RAISES throughput - the same fruit now makes 50 percent more crates.
		--
		-- That is deliberate: the crafter is meant to be an EARLY BURST that pays well while you have
		-- fruit, not a station anyone can run continuously. The fruit rate does the limiting, which is
		-- why it ages out on its own once the stone tier's goods come online.
		--
		-- If it ever becomes sustained income rather than a burst, THIS is the lever - not the sell price,
		-- which is what makes the burst worth chasing in the first place.
		FuelPerOutput = 2,

		SoundName = "CraftWood",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 40,

		ShakeSeconds = 0.4,
		ShakeStuds = 0.1,
		ShakeDegrees = 1.0,
	},
	["1,4"] = {
		Title = "Loom",
		Input = "Bamboo",
		Output = "Clothing",
		Ratio = 1,
		InputsPerOutput = 50,
		SecondsPerItem = 15,
		ModelName = "Loom",

		-- No moving part and no emitters on this model, so nothing is driven while it works. Naming a
		-- wheel or shuttle in the model and adding SpinPart here is all it would take.
		SoundName = "Textile",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 40,

		-- A burst of sparkles at the loom when a batch is queued. The panel already sparkles on press;
		-- this is the same beat carried into the world so the machine reacts, not just the button.
		PressVfxName = "MagicOrb",
		PressVfxFolder = "FX_Assets",
		PressVfxSeconds = 0.25,
		PressVfxHeightStuds = 3,
		-- Shakes while working. The loom has no turning part, so this and its emitters are the only
		-- signs it is running.
		ShakeStuds = 0.12,
		ShakeDegrees = 0.8,
		ShakeSpeed = 26,
		-- A shudder as the loom takes up the work, then it settles. Only at the START of a batch, not
		-- for the whole run: a machine that shakes for fifteen seconds reads as broken rather than busy.
		ShakeSeconds = 0.5,
		ShakeStuds = 0.12,
		ShakeDegrees = 1.2,
	},

	-- The windmill, which already stood on 0,7 turning with nothing to do. Grinding wheat is the
	-- job the building was always implying.
	["0,7"] = {
		Title = "Windmill",
		Input = "Wheat",
		Output = "Flour",
		Ratio = 1,
		InputsPerOutput = 3,
		SecondsPerItem = 5,
		ModelName = "Windmill",

		SoundName = "Achievement_3",
		SoundLooped = false,
		SoundMinDistance = 8,
		SoundMaxDistance = 40,

		-- No shake: the windmill's own sails already move, and shaking a building that size would
		-- read as it falling over rather than working.
	},
	["-2,4"] = {
		Title = "Mine",
		Input = "Coal",
		-- Pays CURRENCY, not an item. Cash lives in the wallet rather than the inventory, so the
		-- service grants it through GrantCurrency instead of GrantItem.
		Output = "Cash",
		OutputCurrency = true,
		-- 45 CASH PER COAL, up from 25 (v3.8.47). The Mine is the stone tier's ONLY faucet and it is the
		-- right shape for one - it is a processor whose output is Cash rather than an item, so it pays for
		-- a finished chain instead of letting the player sell the parts. It was simply undertuned at both
		-- ends: the coal supply (now 25% off rocks, ResourceNodeCatalog) and the price per coal.
		--
		-- At ~30 rocks a minute that is 7.5 coal, so roughly 340 Cash/min from mining alone - which is
		-- what the stone band's plot costs are now priced against.
		Ratio = 45,

		-- 25 COAL A PRESS, HARD CEILING. Without it ClickFraction hands the machine half of everything
		-- held: a player carrying 800 coal queued 400 of them, and at SecondsPerItem = 10 that is over an
		-- hour of cart trips they cannot cancel. The cap keeps a press to a batch you can watch finish.
		-- Enforced SERVER-side in ProcessingService; the panel mirrors it so the readout agrees.
		MaxInputPerClick = 25,
		-- Overrides the global 0.5s. A cart trip is 1.6s, so a fast conversion would finish before the
		-- cart had been anywhere - the long time is what makes the journey visible.
		--
		-- 4, DOWN FROM 10 (v3.8.47). Still comfortably longer than the 1.6s trip, so the journey still
		-- reads. At 10 the Mine was the stone tier's supposed second faucet and could only clear 6 coal a
		-- minute - 150 Cash/min - which is why that tier stalled: the coal was there, the machine simply
		-- would not take it fast enough. 4 puts it at 375/min, and it stays capped at 25 coal a press so
		-- one button is still a batch you can watch finish.
		SecondsPerItem = 4,
		ModelName = "Mine",
		-- The cart runs the rails instead of a part spinning in place.
		CartPart = "MINECART",
		CartTravelStuds = 7.2, -- measured along that axis
		CartTravelAxis = "X", -- the cart's OWN X; its RightVector points at the mine
		CartSecondsPerTrip = 1.6,
		-- Played from the cart itself, and looped: at 10s per coal a one-shot would leave the machine
		-- silent for most of a run, unlike the saw where a batch is over in moments.
		SoundName = "Minecart",
		-- One-shot: it fires as the cart sets off in and again as it comes out, rather than
		-- droning for the whole batch.
		SoundLooped = false,
		SoundPart = "MINECART",
		SoundMinDistance = 8,
		SoundMaxDistance = 40,

		-- The cart sounds as it sets off AND as it returns, which no other machine wants.
		SoundOnStop = true,
	},
}

-- Materials that are RECORDED as unlocked but never announced.
--
-- The banner is meant for a genuine discovery - something the player made for the first time. Logs
-- and fruit are gathered directly, so by the time anything marks them the player has been handling
-- them for ages. Logs in particular were never marked on chopping at all, so the FIRST hut collection
-- was announcing a material the player had been stockpiling since the first minute.
--
-- They are still written to MaterialsUnlocked, so the record stays accurate and anything gating on it
-- (a HUD row, a future collection screen) still works. Only the banner is suppressed.
ProcessingConfig.UnlockBannerExclude = {
	Logs = true,
	Apple = true,
	Banana = true,
	Coconut = true,
}

-- PAD BURST
-- Particles played on the station pad each time a conversion happens, so stepping on the sawmill has
-- the same physical kick as buying a plot. Cloned from
-- ReplicatedStorage.Assets.GAME.<PadVfxFolderName>.<PadVfxName>, which is an Attachment of
-- ParticleEmitters, so it is parented to a throwaway holder part at the pad. Missing asset = skipped.
ProcessingConfig.PadVfxFolderName = "FX_Assets"
ProcessingConfig.PadVfxName = "Expand"
ProcessingConfig.PadVfxSeconds = 0.15 -- how long the emitters stay on; a burst, not a stream
ProcessingConfig.PadVfxHeight = 0.5 -- studs above the pad surface

-- SAWMILL VISUALS (client-only, purely cosmetic - the server owns every conversion)
-- Resolved inside the player's OWN plot: <Plot>..ModelName, then BaseName / BladeName anywhere under
-- it. Any missing piece is skipped silently, so a plot without a sawmill simply shows nothing.
ProcessingConfig.Sawmill = {
	ModelName = "Sawmill",
	BaseName = "Sawmill_Base", -- the bed the log rides along; its LONGEST axis is the travel axis
	BladeName = "SAWBLADE", -- disc; thin axis is its spin axis

	-- Log prop pulled from ReplicatedStorage.Assets.GAME.<LogAssetFolder>.<LogAssetName>
	LogAssetFolder = "FX_Assets",
	LogAssetName = "Log",
	LogTravelSeconds = 0.45, -- one pass across the bed; matches TickSeconds so passes flow continuously
	LogHeightOffset = 0.5, -- studs above the bed surface
	LogRotation = CFrame.Angles(0, 0, math.rad(90)), -- lays the mesh's long axis along the travel axis
	LogTravelReversed = false, -- flip if the log runs the wrong way down the bed
	LogStripHighlight = true, -- the authored asset carries a Highlight, which glows through geometry

	BladeSpinSpeed = 18, -- radians per second
	BladeSpinLingerSeconds = 0.6, -- keeps spinning briefly after the last conversion tick
	ParticleSeconds = 0.25, -- how long the SAWBLADE emitters stay enabled per tick
	PopHeightOffset = 1.5, -- studs above the blade the output material icons burst from

	-- Burst played on the station pad the player is standing on, each time a batch converts. Cloned
	-- from ReplicatedStorage.Assets.GAME.<PadVfxFolderName>.<PadVfxName>, which is an Attachment of
	-- ParticleEmitters, so it is parented to a throwaway holder part at the pad. Missing asset = skipped.
	PadVfxFolderName = "FX_Assets",
	PadVfxName = "Expand",
	PadVfxSeconds = 0.15, -- how long the emitters stay on; a burst, not a stream
	PadVfxHeight = 0.5, -- studs above the pad surface
}

return ProcessingConfig