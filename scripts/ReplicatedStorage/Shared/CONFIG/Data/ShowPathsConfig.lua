-- ShowPathsConfig.luau
-- Tuning for the /show-paths developer command.
--
-- Draws every rig's live route in the world: waypoint balls and the legs between them, one stable
-- colour per rig, destination always green. Toggling it flips a single WORKSPACE ATTRIBUTE that
-- Shared.GAME.Workers.PathAgent reads when it draws, so it needs no per-service wiring and every agent
-- picks it up on its next route - a second or two, no restart.
--
-- FILED HERE beside ResetDataConfig and SpawnPowerupsConfig because what groups the three is that they
-- are DEVELOPER COMMANDS - same gate, same chat plumbing, same authored-instance contract.
--
-- THE TAMEST OF THE THREE: it changes nothing about the game, only draws. It is gated anyway, because
-- a few hundred neon parts is a way to make someone else's client miserable.

local ShowPathsConfig = {}

-- Master switch. False makes the server refuse every request, including in Studio.
ShowPathsConfig.Enabled = true

-- ACCESS. Same shape as the other two rather than sharing their table, so one command can be opened up
-- or shut off without dragging the others with it.
ShowPathsConfig.StudioAlwaysAllowed = true
ShowPathsConfig.AllowedUserIds = {
	441560575, -- yerboiBanana
	123808660, -- BoxBloxes
}

-- THE COMMAND ITSELF
-- These must match TextChatService.ShowPathsCommand, which is an AUTHORED instance rather than one
-- built at runtime. Changing an alias here does not move the instance; change both.
ShowPathsConfig.PrimaryAlias = "/show-paths"
ShowPathsConfig.SecondaryAlias = "/paths"

-- PER ISLAND since v3.9.210. Bare "/show-paths" toggles YOUR island; "/show-paths <name>" toggles the
-- island of the player whose name or display name starts with it; "/show-paths all" is every island;
-- "/show-paths off" turns everything off. An on/off word forces a state and combines with a name
-- ("/show-paths krit on"). Drawings go in PathAgentVisuals.<plot name> ("_All" for every island).
ShowPathsConfig.OnWords = { "on", "true", "1", "show" }
ShowPathsConfig.OffWords = { "off", "false", "0", "hide" }

-- The attribute PathAgent reads. Named here so nothing has to hardcode the string twice.
ShowPathsConfig.Attribute = "PathAgentVisualize"
-- The folder PathAgent draws into, cleared when the command turns drawing off so no stale route is
-- left hanging over the island.
ShowPathsConfig.FolderName = "PathAgentVisuals"

ShowPathsConfig.DebounceSeconds = 0.5

-- FEEDBACK (ToastsService)
ShowPathsConfig.ToastOnMessage = "Worker paths: ON"
ShowPathsConfig.ToastOffMessage = "Worker paths: OFF"
ShowPathsConfig.ToastDeniedMessage = "You can't use that command"
ShowPathsConfig.ToastSeconds = 3
ShowPathsConfig.ToastOnColor = Color3.fromRGB(120, 220, 255)
ShowPathsConfig.ToastOffColor = Color3.fromRGB(170, 170, 170)
ShowPathsConfig.ToastDeniedColor = Color3.fromRGB(255, 75, 78)

ShowPathsConfig.LogToOutput = true

return ShowPathsConfig
