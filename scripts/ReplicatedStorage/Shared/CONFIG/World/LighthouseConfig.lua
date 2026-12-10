-- LighthouseConfig.luau
-- Day and night lighting presets for the lighthouse toggle.
--
-- Every value here was read from the live Lighting service: daytime is the game's default, nighttime
-- is what Alex set up in Studio.
--
-- Used by:
--   Server.GAME.World.LighthouseService
--   Client.GAME.World.LighthouseController

local LighthouseConfig = {}

-- Feel of a press, read by the controller.
LighthouseConfig.ClickSoundName = "Award_1"
-- Sparkles emit in batches of ten, so this is one burst - the same as the merchant tabs.
LighthouseConfig.ClickSparkleCount = 10

-- The sweeping light. Spinner is a MeshPart child of the Lighthouse model, 59.5 studs along its own Z
-- with its local Y pointing up, so it sweeps correctly when turned about Y.
LighthouseConfig.ModelName = "Lighthouse"
LighthouseConfig.SpinName = "Spinner"
LighthouseConfig.SpinDegreesPerSecond = 15

-- Server-side floor between accepted presses, per player.
LighthouseConfig.PressCooldown = 0.25

LighthouseConfig.Day = {
	SkyName = "DaySky",
	ClockTime = 14.5,
	Brightness = 3.135,
	EnvironmentDiffuseScale = 0.138,
	EnvironmentSpecularScale = 0.17,
	ShadowSoftness = 0.2,
	Ambient = Color3.fromRGB(212, 212, 212),
	OutdoorAmbient = Color3.fromRGB(123, 201, 225),
	ColorShift_Bottom = Color3.fromRGB(255, 255, 255),
	ColorShift_Top = Color3.fromRGB(255, 254, 206),
	FogColor = Color3.fromRGB(101, 250, 255),
	FogStart = 1000,
	FogEnd = 2000,
	ExposureCompensation = 0,
	Saturation = 0.4,
	CelestialBodiesShown = false,
	StarCount = 0,
}

LighthouseConfig.Night = {
	SkyName = "NightSky",
	ClockTime = 7.099999904632568,
	Brightness = 3.134999990463257,
	EnvironmentDiffuseScale = 1,
	EnvironmentSpecularScale = 0.17000000178813934,
	ShadowSoftness = 0.20000000298023224,
	Ambient = Color3.fromRGB(212, 212, 212),
	OutdoorAmbient = Color3.fromRGB(65, 116, 225),
	ColorShift_Bottom = Color3.fromRGB(255, 255, 255),
	ColorShift_Top = Color3.fromRGB(255, 254, 206),
	FogColor = Color3.fromRGB(0, 55, 255),
	FogStart = 1000,
	FogEnd = 2000,
	ExposureCompensation = 0,
	Saturation = 0.4000000059604645,
	CelestialBodiesShown = false,
	StarCount = 0,
}

-- NOT A LIGHTHOUSE MODE. The Mega Tree cutscene's white void, applied through
-- LighthouseController.Apply("Void") and handed back with Apply(GetMode()) when it ends.
--
-- IT LIVES HERE BECAUSE LIGHTING HAS AN OWNER. The controller is the only thing in the game allowed
-- to write Lighting - that is what makes day and night per player instead of per server - so a
-- cutscene that snapshotted and restored Lighting itself would fight the day/night menu AND return a
-- player who was on Night to Day. Going through Apply means "back to normal" is whatever the player
-- actually chose, not whatever happened to be in Lighting when the tree fell.
--
-- FogEnd is most of the effect. Everything past it renders as flat FogColor, so props drifting
-- across that boundary fade up out of the white rather than popping in.
--
-- FOG DOES NOT TOUCH THE SKYBOX, which is the one thing this does not solve. Roblox draws the sky
-- unfogged at infinite distance, so the first build of the void was a character floating in front of
-- DaySky's clouds and painted sea. MegaTreeCutscene puts a plain white box beyond FogEnd to occlude
-- it - see MegaTreeCutsceneConfig.ShellRadius.
--
-- DELIBERATELY NO SkyName. The shell hides the sky outright, so swapping it would be work with
-- nothing to show for it; SwapSky(nil) leaves the player's own sky alone and there is nothing to put
-- back afterwards.
LighthouseConfig.Void = {
	ClockTime = 12,
	Brightness = 2,
	EnvironmentDiffuseScale = 1,
	EnvironmentSpecularScale = 0,
	ShadowSoftness = 1,
	Ambient = Color3.fromRGB(255, 255, 255),
	OutdoorAmbient = Color3.fromRGB(255, 255, 255),
	ColorShift_Bottom = Color3.fromRGB(255, 255, 255),
	ColorShift_Top = Color3.fromRGB(255, 255, 255),
	FogColor = Color3.fromRGB(255, 255, 255),
	-- Starts well inside the debris shell so props are already dissolving before they reach the end,
	-- rather than staying solid and then vanishing at a hard line.
	-- FogStart is a FRAMING control, not a mood one, and it was the single biggest reason the fairy
	-- was hard to see. At 60 it was already 44% dissolved at the distance it spawns, so it spent most
	-- of its flight as a smudge and only became solid in the last couple of seconds.
	--
	-- Holding FULL colour out to 95 means the fairy is completely solid for its entire approach and
	-- the fog only ever eats the debris field behind it.
	--
	-- FogEnd IS BOUNDED BY THE SHELL, which is the constraint to respect when tuning these. The walls
	-- sit at MegaTreeCutsceneConfig.ShellRadius (190) and the camera can be ~20 studs out from the
	-- middle, so the nearest wall can be ~170 studs from the lens. FogEnd must stay under that or the
	-- walls stop being pure white and start reading as a grey box - a room instead of a void.
	FogStart = 95,
	FogEnd = 165,
	-- NOT blown out. A stop of positive exposure on an already-white scene pushed everything into
	-- bloom and turned the fairy into a featureless disc; the void is bright enough on its own.
	ExposureCompensation = 0,
	-- NOT desaturated. Draining colour was meant to sell emptiness, but white is white at any
	-- saturation - the only thing -0.35 actually did was wash the violet out of the one object the
	-- shot is about. Everything here is either pure white or the fairy.
	Saturation = 0,
	CelestialBodiesShown = false,
	StarCount = 0,
}

-- NOT A LIGHTHOUSE MODE EITHER. The Magic Mega Tree event, applied through
-- LighthouseController.Apply("Magic") while the event runs and handed back with Apply(GetMode()) when
-- it ends - the same borrow-and-return the Void above documents, and for the same reason: going
-- through Apply means "back to normal" is whatever the player actually chose, so someone who set
-- Night returns to NIGHT rather than to the default Day.
--
-- UNLIKE Void this DOES swap the sky, because the sky is the whole point - MagicSky is what tells a
-- player standing on their own island that something is happening out at sea.
--
-- MagicSky is authored with CelestialBodiesShown true, so that is kept rather than forced off the way
-- Day and Night both do.
--
-- THESE VALUES ARE A STARTING POINT, not a read off a live setup the way Day and Night were. They are
-- Night with the blues pulled toward violet and the fog brought in, so the horizon reads as closer and
-- stranger. Tune them against the actual skybox - this is the one preset in this file that nobody has
-- looked at on screen yet.
LighthouseConfig.Magic = {
	SkyName = "MagicSky",
	ClockTime = 7.1,
	Brightness = 2.6,
	EnvironmentDiffuseScale = 1,
	EnvironmentSpecularScale = 0.17,
	ShadowSoftness = 0.35,
	Ambient = Color3.fromRGB(198, 186, 224),
	OutdoorAmbient = Color3.fromRGB(116, 78, 200),
	ColorShift_Bottom = Color3.fromRGB(255, 255, 255),
	ColorShift_Top = Color3.fromRGB(214, 180, 255),
	FogColor = Color3.fromRGB(92, 44, 180),
	-- Brought in from 1000/2000. The event island is ~786 studs from the nearest player island, so
	-- holding full colour to 700 keeps it CLEARLY visible from home while everything past it hazes -
	-- push FogEnd much below 1200 and the island itself starts dissolving.
	FogStart = 700,
	FogEnd = 1600,
	ExposureCompensation = 0,
	Saturation = 0.4,
	CelestialBodiesShown = true,
	StarCount = 0,
}

-- NOT A LIGHTHOUSE MODE EITHER. The Meteor Shower event, borrowed and returned exactly like Magic
-- above: Apply("MeteorShower") while it runs, Apply(GetMode()) when it ends, so a player who set Night
-- gets Night back rather than the default Day.
--
-- DIFFERENT JOB FROM THE MAGIC SKY. That one is about something happening far away at sea, so its fog
-- holds full colour out to 700 studs to keep the island readable from home. This event happens on YOUR
-- OWN ISLAND - everything that matters is within a hundred studs of you - so the fog can come in much
-- closer and make the sky feel low and heavy without hiding anything you need.
--
-- MeteorShower is authored with CelestialBodiesShown true and StarCount 0, so both are kept as the
-- artist set them rather than forced the way Day and Night do.
--
-- THESE VALUES ARE A STARTING POINT. Nobody has seen this skybox on screen yet - it is Night pulled
-- warm, on the assumption that a sky full of falling rock reads orange rather than blue. Tune it.
LighthouseConfig.MeteorShower = {
	SkyName = "MeteorShower",
	ClockTime = 6.4,
	Brightness = 2.4,
	EnvironmentDiffuseScale = 1,
	EnvironmentSpecularScale = 0.2,
	ShadowSoftness = 0.4,
	Ambient = Color3.fromRGB(214, 176, 150),
	OutdoorAmbient = Color3.fromRGB(176, 96, 56),
	ColorShift_Bottom = Color3.fromRGB(255, 255, 255),
	ColorShift_Top = Color3.fromRGB(255, 198, 150),
	FogColor = Color3.fromRGB(120, 52, 30),
	-- Closer than Magic's 700/1600 on purpose: the whole event is at your feet, so there is nothing
	-- far away that needs to stay legible. 400 keeps your own island completely clear while the sea
	-- beyond it hazes over.
	FogStart = 400,
	FogEnd = 1200,
	ExposureCompensation = 0,
	Saturation = 0.25,
	CelestialBodiesShown = true,
	StarCount = 0,
}

return LighthouseConfig
