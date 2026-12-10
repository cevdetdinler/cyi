-- ServerClock.luau
-- The SERVER'S wall clock, readable from either side.
--
-- API:
--   ServerClock.Now() -> integer unix seconds, the same number the server's os.time() would return
--
-- WHY THIS EXISTS
--
-- Everything timed in this game is stored as a server timestamp - PlantedAt, StartedAt, RespawnAt,
-- RestockAt - and how far along it is falls out of (now - then). That is a good design and it is not
-- what was broken.
--
-- What was broken is that the CLIENT was reading `now` off os.time(), which on a live server is THE
-- PLAYER'S OWN MACHINE CLOCK. It is not synchronised with the server and is routinely a few seconds
-- out. So the client measured a server-stamped start against a different clock:
--
--   player's clock AHEAD  -> the bar says Ready early, and the claim is REFUSED until the server
--                            catches up. Exactly what was reported: "after the timer is over you
--                            gotta wait a few seconds to claim it."
--   player's clock BEHIND -> the dish is claimable before the bar admits it.
--
-- It cannot be reproduced in Studio, where the client and the server are the same process reading the
-- same clock, which is why the countdown measured perfectly on a test machine and still lied in game.
--
-- workspace:GetServerTimeNow() is Roblox's answer: unix seconds, synchronised to the server, readable
-- from both. FLOORED here so the client performs the identical integer arithmetic the server does with
-- os.time(), rather than being a fraction of a second out in either direction at the boundary.

local RunService = game:GetService("RunService")

local ServerClock = {}

function ServerClock.Now()
	-- On the server this IS the authority, and os.time() is what every stamp is written with.
	if RunService:IsServer() then
		return os.time()
	end

	-- GetServerTimeNow throws until the clock has synced, which is a real window early in a session.
	-- Falling back to the local clock there is no worse than what every one of these call sites did
	-- before, and it self-corrects on the next frame.
	local Ok, Synced = pcall(function()
		return workspace:GetServerTimeNow()
	end)

	if Ok and type(Synced) == "number" and Synced > 0 then
		return math.floor(Synced)
	end

	return os.time()
end

return ServerClock
