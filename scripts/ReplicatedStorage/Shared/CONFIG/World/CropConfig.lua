-- CropConfig.luau
-- The crops you can plant in the garden, and how the garden itself is laid out.
--
-- GROWTH IS COMPUTED, NEVER TICKED.
--
-- A slot stores the crop and a PlantedAt wall-clock timestamp; how grown it is falls out of
-- os.time() - PlantedAt on read. That is what makes offline growth work without any code for it:
-- nothing runs while the player is away, and the arithmetic is the same whether they were gone ten
-- seconds or ten days.
--
-- Ticking a counter while online would silently lose all offline time, and no amount of saving would
-- get it back.
--
-- Used by:
--   Server.GAME.Garden.GardenService
--   Client.GAME.Garden.GardenController

local CropConfig = {}

CropConfig.Enabled = true

-- WHERE IT IS
CropConfig.PlotCoords = "0,6"
CropConfig.GardenModelName = "Garden"
CropConfig.PromptPartName = "Prompt"
CropConfig.PromptActionText = "Garden"

-- The eight beds, named as they are in the model. Order here is menu order.
--
-- The bed is two columns of four while the menu is four across by two down, so these do not line up
-- visually - deliberately accepted, since slots are matched by NAME and planting always lands where
-- it should.
CropConfig.SlotCount = 8
CropConfig.SlotPartPrefix = "Crop_"

-- The plant's own holder sits half a stud below its model base, so pivoting to the bed's top surface
-- plus this puts it standing on the soil rather than sunk into it.
-- How far the holder sits INTO the bed, so only a sliver shows. The holder is a mount point,
-- not scenery - it is also made invisible when a plant is placed.
-- How much of a bed's width a fully grown plant may occupy.
--
-- The models are authored at their own scale - the pumpkin is 145 percent of a bed - so each
-- one is scaled DOWN to fit when placed. Expressed as a fraction of the bed rather than a
-- per-crop number, so a new crop needs no tuning: whatever size it is authored at, it fits.
--
-- Under 1 so a plant does not touch the edges of its bed.
-- 0.45 rather than 0.8: at 0.8 a grown pumpkin stood taller than the player. A crop should read
-- as something you bend down to pick, so the tallest lands around waist height.
CropConfig.PlantFitFraction = 0.45

CropConfig.PlantHolderSink = 0.4

-- Played on top of whatever else a harvest does.
-- A new growth stage springs in rather than appearing.
--
-- The swap was a jump cut: the old model destroyed, the new one simply there. Starting small
-- and easing out past full size turns that into the plant pushing up.
CropConfig.StagePopSeconds = 0.28
CropConfig.StagePopFrom = 0.6

CropConfig.HarvestSoundName = "Dig"

-- Sparkles on a crop that is ready, so the plot reads at a glance without opening the menu.
CropConfig.ReadyVfxFolder = "FX_Assets"
CropConfig.ReadyVfxName = "Sparkles"

CropConfig.Crops = {
	Strawberry = {
		DisplayName = "Strawberry",

		-- 90 seconds (v3.8.47). The three grow times were 15/20/10 while iterating, which made the garden a
		-- slot machine you stood next to rather than something you set going and walked away from.
		--
		-- The eight beds are tuned to land within reach of each other per minute, differing in ATTENTION
		-- rather than in rate: 8 beds of strawberry net ~347 Cash/min and want checking every 90 seconds.
		GrowSeconds = 90,

		SeedItem = "StrawberrySeed",
		HarvestItem = "Strawberry",
		HarvestAmount = 3,

		-- The seed is CONSUMED on planting and does not come back on harvest, so the merchant keeps
		-- selling them rather than being a one-off purchase.
		ReturnsSeed = false,

		Rarity = "Common",

		-- Assets.GAME.Crops.<Folder>, holding <Model>_1 through _3.
		ModelFolder = "Strawberry",
		StageCount = 3,
	},
	Pumpkin = {
		DisplayName = "Pumpkin",

		-- Two minutes: the slowest and the chunkiest. 8 beds net ~320 Cash/min, and it is the one crop you
		-- can leave running while you go and chop something.
		GrowSeconds = 120,

		SeedItem = "PumpkinSeed",
		HarvestItem = "Pumpkin",
		HarvestAmount = 2,

		ReturnsSeed = false,

		Rarity = "Rare",

		ModelFolder = "Pumpkin",
		StageCount = 3,
	},
	Wheat = {
		DisplayName = "Wheat",

		-- One minute, the quickest of the three. Cheap seed, big yield, low unit price - so it is the
		-- volume crop rather than the valuable one, and the best Cash/min of the three (~416 across 8 beds)
		-- precisely because it demands the most replanting.
		GrowSeconds = 60,

		SeedItem = "WheatSeed",
		HarvestItem = "Wheat",
		HarvestAmount = 5,

		ReturnsSeed = false,

		Rarity = "Common",

		ModelFolder = "Wheat",
		StageCount = 3,

		-- Wheat is TALL and NARROW, so fitting on width barely shrinks it and it ends up the tallest
		-- of the three despite being the humblest crop. This trims it on top of the shared fit.
		--
		-- Per-crop rather than changing PlantFitFraction, which would shrink everything.
		FitScaleMultiplier = 0.75,
	},
}

-- Which visual stage a fraction of growth maps to.
--
-- Split evenly across the stages, with the last one meaning ready - so a player can read how close a
-- crop is from the plot without opening the menu.
function CropConfig.GetStage(Fraction, StageCount)
	local Count = math.max(1, tonumber(StageCount) or 3)
	local Stage = math.floor(math.clamp(Fraction, 0, 1) * Count) + 1
	return math.min(Stage, Count)
end

-- How much GROWN time a slot has banked, in seconds.
--
-- Boost windows are credited as extra seconds over the stretch they covered, rather than by shrinking
-- GrowSeconds while a boost runs. Shrinking the duration would make progress jump FORWARD on use and
-- BACKWARD on expiry - a crop could read as ready and then un-ready itself, which is worse than not
-- having the boost at all.
--
-- Crediting elapsed time instead is monotonic: a second already grown at 1.5x stays grown. It also
-- keeps the offline guarantee, since a window is two wall-clock stamps and overlaps are arithmetic.
--
-- Boosts is a list of { StartedAt, EndsAt, Multiplier }, and may be nil.
function CropConfig.GetGrownSeconds(PlantedAt, Now, Boosts)
	local Planted = tonumber(PlantedAt) or 0
	if Planted <= 0 then
		return 0
	end

	local Clock = tonumber(Now) or os.time()
	local Elapsed = math.max(0, Clock - Planted)
	if type(Boosts) ~= "table" then
		return Elapsed
	end

	local Bonus = 0
	for _, Window in ipairs(Boosts) do
		-- Only the part of the window that overlaps this crop's own lifetime counts, so a boost used
		-- before it was planted gives it nothing.
		local Start = math.max(Planted, tonumber(Window.StartedAt) or 0)
		local Finish = math.min(Clock, tonumber(Window.EndsAt) or 0)
		if Finish > Start then
			Bonus += (math.max(1, tonumber(Window.Multiplier) or 1) - 1) * (Finish - Start)
		end
	end

	return Elapsed + Bonus
end

-- The growth rate running RIGHT NOW, used for the countdown text so it ticks at the speed the player
-- can see. Highest wins rather than multiplying, so overlapping windows cannot compound.
function CropConfig.GetRateAt(Now, Boosts)
	local Clock = tonumber(Now) or os.time()
	local Rate = 1

	if type(Boosts) == "table" then
		for _, Window in ipairs(Boosts) do
			if Clock >= (tonumber(Window.StartedAt) or 0) and Clock < (tonumber(Window.EndsAt) or 0) then
				Rate = math.max(Rate, tonumber(Window.Multiplier) or 1)
			end
		end
	end

	return Rate
end

-- Seconds left before ready, at the rate currently running.
function CropConfig.GetRemainingSeconds(PlantedAt, GrowSeconds, Now, Boosts)
	local Duration = math.max(1, tonumber(GrowSeconds) or 1)
	local Left = Duration - CropConfig.GetGrownSeconds(PlantedAt, Now, Boosts)
	if Left <= 0 then
		return 0
	end

	return Left / CropConfig.GetRateAt(Now, Boosts)
end

-- How grown a slot is, from 0 to 1.
--
-- Takes a timestamp rather than reading the clock itself, so the server and client can both call it
-- and agree. Boosts is optional; without it this is plain elapsed over duration as before.
function CropConfig.GetProgress(PlantedAt, GrowSeconds, Now, Boosts)
	local Duration = math.max(1, tonumber(GrowSeconds) or 1)
	return math.clamp(CropConfig.GetGrownSeconds(PlantedAt, Now, Boosts) / Duration, 0, 1)
end

return CropConfig
