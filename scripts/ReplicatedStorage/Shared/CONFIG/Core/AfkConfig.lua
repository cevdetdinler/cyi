-- AfkConfig.luau
-- Keeping an idle player connected by teleporting them back into the same server.
--
-- WHAT ROBLOX DOES, AND WHY THIS EXISTS. Roblox disconnects a client that has sent no input for
-- twenty minutes. A teleport RESETS that timer, and a teleport to the server the player is already in
-- is the cheapest one there is - same JobId, so they land back on their own island with the world
-- exactly as they left it. This is what other games are doing when you idle and watch yourself
-- briefly reconnect.
--
-- WHY NOT JUST LISTEN TO Player.Idled. It fires at twenty minutes, which is the same moment Roblox is
-- deciding to drop them - a race with nothing to gain by winning it narrowly. Acting at fifteen
-- leaves five minutes of margin. Idled is still connected on the server as a BACKSTOP, for the case
-- where the client half is dead or has been tampered with, because a player who cannot report their
-- own idleness is exactly the player this should still work for.
--
-- ON TELEPORT LIMITS. Roblox rate-limits teleports per player. At one per fifteen minutes it is not
-- approachable - the reason the server keeps its own minimum interval below is not the Roblox limit,
-- it is that the client asks for this and clients can lie.
--
-- IT CANNOT BE TESTED IN STUDIO. TeleportService is blocked in Studio playtests, which GAME_OVERVIEW
-- already records for ResetDataService, and game.JobId is empty there. Everything up to and including
-- the server accepting the request is testable; the teleport itself has to be seen on a real server.

local AfkConfig = {}

AfkConfig.Enabled = true

-- Seconds without input before the client asks to be teleported. Three minutes clear of Roblox's
-- twenty minute disconnect, so a slow request, a retry and a rejoin all still fit.
AfkConfig.IdleSeconds = 18 * 60

-- How often the client re-checks its own idleness. Coarse on purpose: this runs forever on every
-- client, and a second either way against a fifteen minute threshold is meaningless.
AfkConfig.PollSeconds = 5

-- THE SERVER'S OWN MINIMUM BETWEEN TELEPORTS FOR ONE PLAYER, and the only thing standing between a - 13
-- forged remote and a player being bounced in a loop. Below IdleSeconds so a legitimate request is
-- never refused for being a few seconds early, and far above anything an attacker could profit from.
AfkConfig.MinTeleportIntervalSeconds = 15 * 60

-- A teleport that fails and is not retried means the player gets disconnected anyway, which is the
-- whole thing this prevents - so failures are retried rather than logged and forgotten.
AfkConfig.MaxAttempts = 3
AfkConfig.RetryDelaySeconds = 10

-- Printed when a teleport is requested, accepted or refused. On by default because the only place
-- this feature can be observed is a live server's log.
AfkConfig.LogToOutput = false

return AfkConfig