-- WindmillConfig.luau
-- The windmill: turning blades and a quiet local hum.
--
-- Cosmetic and client-side. The blades are decoration, so nothing about this replicates.
--
-- Used by: Client.GAME.World.WindmillController

local WindmillConfig = {}

WindmillConfig.Enabled = true
WindmillConfig.ModelName = "Windmill"
WindmillConfig.SpinName = "Spin"

-- The blade assembly is 28.7 x 29.7 x 0.4 - thin on Z - so it turns about its own Z axis.
WindmillConfig.SpinAxis = "Z"
WindmillConfig.DegreesPerSecond = 26

WindmillConfig.SoundName = "Windmill"
-- Audible standing at the mill, gone a plot away. The clip is 43s, so it loops.
WindmillConfig.SoundVolume = 0.35
WindmillConfig.SoundMinDistance = 12
WindmillConfig.SoundMaxDistance = 55

return WindmillConfig
