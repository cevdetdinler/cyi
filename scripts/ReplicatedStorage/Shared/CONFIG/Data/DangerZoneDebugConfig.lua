-- DangerZoneDebugConfig.luau
-- Tuning for the /danger-zone-debug developer command.
--
-- Danger zones are the invisible volumes the pathfinder is told to avoid: an anchored, non-collidable
-- Part carrying a PathfindingModifier labelled DangerZone, authored into the plot templates under
-- Assets.GAME.Plot.<coords> and cloned into the world with the tile. Being invisible is the point in
-- normal play and the problem when a rig takes a route nobody can explain - so this makes them visible
-- at 0.5 transparency and then puts them back exactly as they were.
--
-- FILED HERE beside ShowPathsConfig, ResetDataConfig and SpawnPowerupsConfig, because what groups the
-- four is that they are DEVELOPER COMMANDS - same gate, same chat plumbing, same authored-instance
-- contract.
--
-- FOUND BY LABEL, NOT BY NAME. The Part is called "DangerZone" and its modifier "DangerModifier"
-- today, but what actually makes a volume dangerous is the modifier's Label - it is what
-- WorkerConfig.Pathfinding.Costs and GoldFarmerConfig.Costs are keyed by. A zone renamed in Studio
-- still shows up; a part named DangerZone with no modifier correctly does not.

local DangerZoneDebugConfig = {}

-- Master switch. False makes the server refuse every request, including in Studio.
DangerZoneDebugConfig.Enabled = true

-- ACCESS. Same shape and same list as the other three rather than sharing their table, so one command
-- can be opened up or shut off without dragging the others with it.
DangerZoneDebugConfig.StudioAlwaysAllowed = true
DangerZoneDebugConfig.AllowedUserIds = {
	441560575, -- yerboiBanana
	123808660, -- BoxBloxes
}

-- THE COMMAND ITSELF
-- These must match TextChatService.DangerZoneDebugCommand, which is an AUTHORED instance rather than
-- one built at runtime. Changing an alias here does not move the instance; change both.
DangerZoneDebugConfig.PrimaryAlias = "/danger-zone-debug"
DangerZoneDebugConfig.SecondaryAlias = "/zones"

-- Bare "/danger-zone-debug" toggles. An argument forces a state, so it can be scripted or typed twice
-- without guessing which way it went.
DangerZoneDebugConfig.OnWords = { "on", "true", "1", "show" }
DangerZoneDebugConfig.OffWords = { "off", "false", "0", "hide" }

-- WHAT A SHOWN ZONE LOOKS LIKE
-- 0.5 as asked for: solid enough to read as a volume, clear enough to see the island through.
DangerZoneDebugConfig.Transparency = 0.5
-- The zones are authored Really red already. Applied anyway so a zone someone recoloured in Studio
-- still reads as one of these rather than as scenery; nil would leave the authored colour alone.
DangerZoneDebugConfig.Color = Color3.fromRGB(255, 60, 60)
DangerZoneDebugConfig.Material = Enum.Material.Neon

-- The Label that marks a PathfindingModifier as a danger zone. Matches the Costs tables in
-- WorkerConfig.Pathfinding and GoldFarmerConfig.
DangerZoneDebugConfig.ModifierLabel = "DangerZone"

-- Attribute stamped on a shown part so the restore knows what to put back, and so a zone can never be
-- shown twice and have 0.5 saved as its "original".
DangerZoneDebugConfig.SavedAttribute = "DangerZoneDebugSaved"

DangerZoneDebugConfig.DebounceSeconds = 0.5

-- FEEDBACK (ToastsService). The count goes in the message: "none found" and "they are all invisible
-- again" look identical otherwise.
DangerZoneDebugConfig.ToastOnMessage = "Danger zones: ON (%d)"
DangerZoneDebugConfig.ToastOffMessage = "Danger zones: OFF"
DangerZoneDebugConfig.ToastDeniedMessage = "You can't use that command"
DangerZoneDebugConfig.ToastSeconds = 3
DangerZoneDebugConfig.ToastOnColor = Color3.fromRGB(255, 120, 90)
DangerZoneDebugConfig.ToastOffColor = Color3.fromRGB(170, 170, 170)
DangerZoneDebugConfig.ToastDeniedColor = Color3.fromRGB(255, 75, 78)

DangerZoneDebugConfig.LogToOutput = true

return DangerZoneDebugConfig
