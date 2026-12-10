-- SpawnPowerupsConfig.luau
-- Tuning for the /spawn-powerups developer command.
--
-- The command puts ONE OF EVERY item in ItemSpawnConfig.Items on the caller's island straight away -
-- currently a Bomb and a LuckyBlock - instead of waiting on the natural roll, which is one 12% chance
-- every 45 seconds and picks only one kind at a time. Optionally takes a name ("/spawn-powerups bomb")
-- to place just that one. See Server.GAME.Debug.SpawnPowerupsService.
--
-- FILED HERE, next to ResetDataConfig, because what groups these two is that they are DEVELOPER
-- COMMANDS - same gate, same chat plumbing, same authored-instance contract - not because this one is
-- about saved data. Look for the other command's config in the same folder.
--
-- MUCH TAMER THAN /reset-data: this only adds props to your own island, and they despawn on
-- ItemSpawnConfig.DespawnSeconds like any other spawn. It is gated the same way regardless, because a
-- player who can conjure bombs on demand can farm the blast payout at will.

local SpawnPowerupsConfig = {}

-- Master switch. False makes the server refuse every request, including in Studio.
SpawnPowerupsConfig.Enabled = true

-- ACCESS
-- Deliberately the same shape as ResetDataConfig rather than sharing its table: these are separate
-- commands and one should be able to be opened up or shut off without dragging the other with it.
SpawnPowerupsConfig.StudioAlwaysAllowed = true
SpawnPowerupsConfig.AllowedUserIds = {
	441560575, -- yerboiBanana
	123808660, -- BoxBloxes
	4062263585 -- Vector3
}

-- THE COMMAND ITSELF
-- These must match TextChatService.SpawnPowerupsCommand, which is an AUTHORED instance rather than one
-- built at runtime. Changing an alias here does not move the instance; change both.
SpawnPowerupsConfig.PrimaryAlias = "/spawn-powerups"
SpawnPowerupsConfig.SecondaryAlias = "/powerups"

-- Short, unlike the reset's 3s: spawning a couple of props is cheap and repeating it is a normal thing
-- to want while testing. This only stops a held key spamming the island.
SpawnPowerupsConfig.DebounceSeconds = 1

-- Studs the command keeps between the items it places IN ONE RUN. The placement rules already hold a
-- spawn 8-20 studs from a resource node, but they have no memory between calls, so without this the
-- bomb and the lucky block can seat themselves on top of each other. A PREFERENCE only - an island
-- with nowhere spaced left still gets its item, it just gets it closer.
SpawnPowerupsConfig.SeparationStuds = 14

-- FEEDBACK (ToastsService)
SpawnPowerupsConfig.ToastMessage = "Spawned %s" -- %s = comma separated list of what appeared
SpawnPowerupsConfig.ToastNothingMessage = "Nowhere to put them - clear some space"
SpawnPowerupsConfig.ToastUnknownMessage = "No such powerup: %s"
SpawnPowerupsConfig.ToastDeniedMessage = "You can't use that command"
SpawnPowerupsConfig.ToastSeconds = 3
SpawnPowerupsConfig.ToastColor = Color3.fromRGB(120, 220, 255)
SpawnPowerupsConfig.ToastDeniedColor = Color3.fromRGB(255, 75, 78)

-- Printed server-side on every accepted spawn, matching /reset-data. These items pay out real
-- materials and powers, so it is worth being able to explain where a windfall came from.
SpawnPowerupsConfig.LogToOutput = true

return SpawnPowerupsConfig
