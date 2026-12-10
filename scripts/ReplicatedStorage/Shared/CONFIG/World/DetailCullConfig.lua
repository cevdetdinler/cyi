-- DetailCullConfig.luau
--
-- Every "stop drawing this when it is far away" distance in one table. v3.9.31.
--
-- WHAT THE PROFILING ACTUALLY SAID, because it decides how much any of this is worth. Measured in a
-- solo play session with one island built:
--
--   CPU  73 ms per frame   against a 33 ms budget
--   GPU  18 ms per frame   comfortably inside it
--   physics 60 fps, script memory 11 MB
--
-- So the game is CPU BOUND, not GPU bound, and "draw fewer things" is not by itself the fix. What
-- helps is the LOOP that drives the drawing: the windmill spin walks every mill on every plot every
-- frame, the highlight pulse spawns a tween per worker swing, and the drop effects build instances per
-- chop. Culling those early is a CPU saving; the pixels they stop drawing are a bonus.
--
-- A THEORY THAT WAS WRONG, recorded so nobody re-tests it: the 372 plot buy-prompt billboards are all
-- AlwaysOnTop with MaxDistance = inf, which looks like an obvious culprit. Disabling every one of them
-- changed frame time by -0.3 ms. It is not them.
--
-- Scale, for judging these numbers: one island is 12,351 instances and 182 resource nodes, so six
-- players is roughly 74,000 instances in Workspace.

local DetailCullConfig = {}

DetailCullConfig.Enabled = true

-- THE ISLAND RADIUS, which is the distance Marc asked for by name: things on an island should be drawn
-- while you are on that island, and not from across the sea.
--
-- A plot is 8 tiles of 64 studs, so about 512 across and ~362 from centre to corner. This is rounded
-- up from that so standing in a far corner never blanks the island you are standing on - the failure
-- that reads as broken, rather than as an optimisation.
DetailCullConfig.IslandRadius = 420

-- How often the distance sweeps run. Sixty times a second is pointless for something that only changes
-- when the player walks - and running these on Heartbeat is a large part of what this is fixing.
DetailCullConfig.SweepSeconds = 0.5

-- Hysteresis, so an object sitting exactly on the boundary does not flicker on and off as the player
-- breathes. Applied to the far edge only: it turns on at the radius and off at radius + this.
DetailCullConfig.Hysteresis = 40

-- WORKER CHOP HIGHLIGHTS. The white flash when something is hit. Shown within the island radius so
-- your own crew still reads as working, hidden beyond it.
DetailCullConfig.HighlightRadius = 420

-- WINDMILL BLADES. Turning blades on an island you cannot make out are pure cost.
DetailCullConfig.WindmillRadius = 420

-- MATERIAL POPS AND FRUIT PICKUPS on other people's islands. These already only play for the player
-- who was paid, so this covers your OWN effects when you are nowhere near them - a worker felling a
-- tree on your island while you are off exploring.
DetailCullConfig.DropRadius = 420

-- OTHER PLAYERS' WORKERS, by the NPCSimulationRadius setting. 1 Small, 2 Medium, 3 Large.
--
-- YOUR OWN WORKERS ARE NEVER CULLED (Marc), at any setting. Your crew is your production and your
-- island must never look dead because of a graphics option.
--
-- RE-BASED ON THE ACTUAL ISLAND GEOMETRY (v3.9.61). These were 150 / 300 / 600, chosen before the
-- v3.9.58 ring existed, and at Medium the middle step was SHORTER THAN THE GAP BETWEEN ISLANDS - so
-- standing on your own island you could never see a neighbour's crew, at any distance, by
-- construction. Marc reported it as "I can't see other people's workers".
--
-- The three steps now each mean something you can point at on the map:
--
--   slots sit on a ring of radius 500, six of them 60 degrees apart
--     -> adjacent island centres are 2 * 500 * sin(30) = 500 studs apart
--     -> opposite island centres are 1000 apart
--   an island footprint is 330 x 420, so its half-diagonal is sqrt(165^2 + 210^2) = 267
--
--   1 Small   300   your own island, all of it (267 + margin) and nothing else
--   2 Medium  800   your island plus every adjacent one in full (500 + 267 = 767)
--   3 Large  1400   the whole ring, far side included (1000 + 267 = 1267)
--
-- THE VALUES MOVED RATHER THAN THE DEFAULT, deliberately. NPCSimulationRadius is saved per profile
-- and every existing player already has 2 written into their Settings, so raising NpcRadiusDefault
-- would only have reached players who have never joined. Re-stepping the table fixes it for everyone
-- with no migration, and keeps Medium as the default the menu already shows selected.
DetailCullConfig.NpcRadius = {
	[1] = 300,
	[2] = 800,
	[3] = 1400,
}

DetailCullConfig.NpcRadiusDefault = 2

-- ============================================================================
-- POTATO MODE
-- ============================================================================
--
-- One switch that turns the expensive parts of the game off, for players whose machine cannot hold
-- the frame rate. It lives here rather than in its own config because new ModuleScripts cannot be
-- created through the MCP session that authored it - and this is the "how much do we draw" file, so
-- it is the right neighbour anyway.
--
-- WHAT IT IS HONESTLY WORTH. Read the profiling at the top of this file first: this game is CPU
-- bound at 73 ms against a 33 ms budget, with the GPU comfortable at 18 ms. So the graphics half of
-- potato mode - shadows, water, post-processing - is NOT where the frame time is on the machine that
-- was profiled. It is worth real frames on a weak GPU, an integrated chip or a laptop, which is
-- exactly who asks for a potato mode.
--
-- The half that helps a CPU-bound machine is ForcedSettings: NPCSimulationRadius at 1 stops
-- simulating every other island's workers, gold trees and rainbow nodes, and Particles off stops the
-- per-chop effect instances. Those are loop costs, not pixel costs.
--
-- WHY THESE PROPERTIES AND NOT MORE.
--
-- Everything named here either has no other owner or has an owner that reads the value back. No
-- other script in the place writes GlobalShadows, WaterReflectance, WaterWaveSize or WaterWaveSpeed -
-- checked by sweeping the source of every script under ReplicatedStorage, StarterPlayer,
-- ServerScriptService and ReplicatedFirst - so potato mode owns them outright.
--
-- THE SKY PRESETS CANNOT UNDO THIS. LighthouseController.Apply writes only the properties its preset
-- tables name - Ambient, Brightness, ClockTime, ColorShift_*, Environment*, ExposureCompensation,
-- Fog*, OutdoorAmbient, ShadowSoftness - and GlobalShadows is not one of them. So shadows stay off
-- through Day, Night, Magic, MeteorShower and Void, and ShadowSoftness stops meaning anything at all
-- once they are off. That is why none of this needs a re-assert hook after a preset change.
--
-- COLORGRADING AND COLORCORRECTION ARE DELIBERATELY ABSENT. They carry the art direction rather than
-- a frame cost, and LighthouseController animates ColorCorrection.Saturation per preset. Disabling
-- them would recolour the game rather than speed it up.
--
-- DEPTHOFFIELD AND BLUR ARE SAFE TO DISABLE even though two systems drive them: UnderwaterController
-- only tweens DepthOfField.FarIntensity and never touches Enabled, and MegaTreeCutscene SNAPSHOTS
-- Enabled before its blackout and restores what it found - so with potato on it restores false, and
-- with potato off it restores true. Neither can strand the setting.
DetailCullConfig.Potato = {}

-- The setting name. This is also the NAME OF THE ROW in the settings menu - SettingsMenuController
-- reads a row's name as the setting name - and the key in the saved profile. All three must match.
DetailCullConfig.Potato.SettingName = "PotatoMode"

-- Lighting properties, written directly. Restored to whatever they were at Start when switched off.
DetailCullConfig.Potato.Lighting = {
	GlobalShadows = false,
}

-- Post-processing effects under Lighting, by name. The value is the Enabled state potato mode wants.
DetailCullConfig.Potato.PostEffects = {
	DepthOfField = false,
	Blur = false,
}

-- Terrain water. On an island game the sea is on screen most of the time, and reflectance is the
-- single most expensive thing about it; flat water costs almost nothing to draw.
DetailCullConfig.Potato.Terrain = {
	WaterReflectance = 0,
	WaterWaveSize = 0,
	WaterWaveSpeed = 0,
}

-- SETTINGS POTATO MODE FORCES, WITHOUT OVERWRITING THEM.
--
-- These four already exist as their own rows, and the player may have opinions about them. Potato
-- mode does NOT write them into the profile - if it did, switching potato off could not give the
-- player their choices back, and four other rows would silently change under them.
--
-- Instead SettingsApplyController.GetSetting returns the forced value while potato is on and the
-- real value the moment it goes off. The rows keep showing what the player actually chose, which is
-- the honest reading: the rows are their preference, potato mode is an override sitting on top.
DetailCullConfig.Potato.ForcedSettings = {
	Particles = false,
	UnderwaterDetail = false,
	ReduceOrbs = true,
	-- 1 = Small. Other people's workers, gold trees and rainbow nodes stop simulating much sooner.
	NPCSimulationRadius = 1,
}

-- ============================================================================
-- IDLE POST-EFFECTS (v3.9.258)
-- ============================================================================
--
-- DepthOfField and Blur are authored ENABLED at zero strength, because three systems borrow them:
-- UnderwaterController tweens DepthOfField.FarIntensity, MegaTreeCutscene snapshots and restores
-- Enabled, and RIVET's MenuController tweens Blur.Size between 0 and 10 as menus open and close.
-- An enabled effect at zero strength can still cost a full-screen pass every frame, on every device,
-- for the 95% of play where nothing is blurred.
--
-- SettingsApplyController now keeps each one DISABLED while every property named here is 0, and
-- enables it the moment any of them goes above 0 - so the borrowers keep tweening exactly as before
-- and nobody had to learn a new API. Potato mode still wins: with it on, both stay off regardless.
DetailCullConfig.IdleEffects = {
	Blur = { "Size" },
	DepthOfField = { "FarIntensity", "NearIntensity" },
}

-- ============================================================================
-- AUTO LITE MODE (v3.9.258)
-- ============================================================================
--
-- Potato mode only helps the players who find it, and the players who need it most - phones and
-- tablets, 41-43 fps on the analytics chart against 63 on PC - are the least likely to go looking.
--
-- So the client measures its own frame rate WHILE THE LOADING SCREEN IS UP, and if the median is under
-- FpsThreshold it switches Potato Mode on behind the curtain - the player never sees the game change
-- mid-play [Marc]. It writes through the normal settings remote (so the row shows On and it saves like
-- a manual choice) and says so in a toast once the curtain has gone.
--
-- LOADING IS NOT GAMEPLAY. The client is fetching assets and building the island while this samples,
-- so the reading is a proxy, which is why the threshold sits below the 35 a gameplay check would use
-- and why it is the median of one-second samples rather than a mean. Retune FpsThreshold if live
-- feedback says good phones are being switched, or slow ones are not.
--
-- ONCE PER PLAYER, EVER. The switch also saves PotatoAuto = true, and a player carrying that is
-- never auto-switched again - so turning Potato Mode back off is respected for good, not undone the
-- next time they join.
--
-- MEASURING HONESTLY. Frames are counted against the summed frame time with any single gap longer
-- than MaxFrameGapSeconds left out (a loading hitch is a one-off, not the frame rate), and the whole
-- reading is thrown away if the app lost focus - a backgrounded phone renders nothing, and that must
-- not read as 0 fps. A load shorter than MinSamples seconds is not judged: loading that fast is
-- itself the sign of a fast device.
DetailCullConfig.AutoLite = {
	Enabled = true,
	-- Touch devices only (phones and tablets). PC and console are already at 56-63 on average.
	TouchOnly = true,
	-- Saved flag: true once this player has been auto-switched. Validator lives in Server GameBootstrap.
	FlagSettingName = "PotatoAuto",
	-- The loading screen ScreenGui (ReplicatedFirst.LoadingScreen moves it into PlayerGui).
	CurtainName = "GameIntro",
	-- The first second is the curtain itself being built; not representative.
	SkipFirstSeconds = 1,
	-- Sampling stops when the plot is ready, or after this long at most.
	MaxSampleSeconds = 25,
	MinSamples = 3,
	FpsThreshold = 30,
	MaxFrameGapSeconds = 0.5,
	-- Wording from Marc. "Potato Mode" is named because that is the row the player has to find.
	ToastMessage = "Lite mode enabled automatically for smoother play. Change it in Settings (Potato Mode).",
	ToastSeconds = 6,
}

return DetailCullConfig
