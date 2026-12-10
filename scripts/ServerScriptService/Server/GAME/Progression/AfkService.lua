-- AfkService.luau
-- Server half of the anti-idle teleport. Keeps a player who has stopped touching the controls from
-- being disconnected, by teleporting them back into the server they are already in.
--
-- See Shared.CONFIG.Core.AfkConfig for what this is and why the threshold is fifteen minutes.
--
-- THE SERVER DECIDES, THE CLIENT ONLY ASKS. Idleness can only be measured where the input is, so the
-- client is the one that notices - but a client that can ask for a teleport is a client that can ask
-- for a thousand, and a forged request could bounce someone through a loading screen repeatedly or
-- burn a real player's teleport budget. Every request goes through the same rate limit as the
-- server's own backstop, so the worst a tampered client achieves is being teleported at exactly the
-- rate it would have been anyway.
--
-- API:
--   AfkService.Start()
--   AfkService.BringBack(Player, Source) -> boolean, Reason

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AfkConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("AfkConfig"))

local AfkService = {}

local IsStarted = false
local LastTeleportAt = {}
local InFlight = {}

-- RETRY ON THE ASYNC FAILURE (v3.9.219). Player -> { Count, Source, At }.
--
-- TeleportToPlaceInstance almost never THROWS when a teleport fails: it returns, and the failure arrives
-- moments later as TeleportService.TeleportInitFailed - the live "raiseTeleportInitFailedEvent:
-- Teleport failed because A Http error has occurred" (121 client errors in an hour with no shutdown).
-- The retry loop in BringBack only ever saw the throw, so it logged success, the handler at the bottom
-- only warned, the 20-minute Idled backstop was refused as TooSoon, and Roblox kicked the player for
-- idling: an AFK player lost from the server on every failed teleport.
--
-- A player is ARMED when BringBack starts a teleport; a TeleportInitFailed for them inside
-- ASYNC_RETRY_WINDOW retries after ASYNC_RETRY_DELAY, up to ASYNC_RETRY_MAX times - well inside the two
-- minutes between the 18-minute trigger and Roblox's 20-minute kick.
local AsyncRetries = {}
local ASYNC_RETRY_DELAY = 5
local ASYNC_RETRY_MAX = 3
local ASYNC_RETRY_WINDOW = 90

-- WHAT THE REJOIN SHOULD RESTORE (v3.9.276). An AFK fisher arrives back at the normal spawn, which
-- stopped AFK fishing at the first 18-minute teleport. Read at the moment of the teleport; FishingService
-- reads it from the join data on arrival and puts them back on their own pad. Lazy, and pcall'd, so a
-- missing or broken fishing module can never stop the teleport itself - that would get them kicked.
local function BuildTeleportData(Player)
	local Ok, IsAfkFishing = pcall(function()
		local Module = script.Parent.Parent:FindFirstChild("Fishing")
		Module = Module and Module:FindFirstChild("FishingService")
		return Module ~= nil and require(Module).IsAfkFishing(Player)
	end)
	if Ok and IsAfkFishing then
		return { AfkFishing = true }
	end
	return nil
end

local function Log(Format, ...)
	if AfkConfig.LogToOutput ~= false then
		print(string.format("[Afk] " .. Format, ...))
	end
end

-- Teleports a player into the server they are already in, which resets Roblox's idle timer.
--
-- Returns false and a REASON rather than erroring, so the caller can log why nothing happened. The
-- reasons are the interesting part of this function: almost every one of them is a case where doing
-- the teleport would have been worse than not doing it.
function AfkService.BringBack(Player, Source)
	if AfkConfig.Enabled == false then
		return false, "Disabled"
	end

	if typeof(Player) ~= "Instance" or not Player:IsA("Player") or not Player.Parent then
		return false, "NoPlayer"
	end

	-- STUDIO CANNOT DO THIS, and saying so is more useful than a failed teleport. TeleportService is
	-- blocked in playtests and game.JobId is empty, so there is no instance to teleport to. Checked as
	-- an empty JobId rather than only RunService:IsStudio(), because that is the thing actually
	-- required - and it is also empty in any other context that has no real server behind it.
	if RunService:IsStudio() or game.JobId == "" then
		return false, "NoServerInstance"
	end

	-- One at a time. A second request arriving while a teleport is being retried would start its own
	-- retry loop against the same player.
	if InFlight[Player] then
		return false, "InFlight"
	end

	-- THE RATE LIMIT IS THE SECURITY, not a courtesy to Roblox's teleport budget. At one per thirteen
	-- minutes the budget is never in sight; what this stops is a tampered client asking constantly.
	local Last = LastTeleportAt[Player]
	local Interval = tonumber(AfkConfig.MinTeleportIntervalSeconds) or 780
	if Last and (os.clock() - Last) < Interval then
		return false, "TooSoon"
	end

	LastTeleportAt[Player] = os.clock()
	InFlight[Player] = true
	local TeleportData = BuildTeleportData(Player)

	task.spawn(function()
		local Attempts = math.max(1, math.floor(tonumber(AfkConfig.MaxAttempts) or 3))
		local Delay = math.max(0, tonumber(AfkConfig.RetryDelaySeconds) or 10)

		for Attempt = 1, Attempts do
			-- Re-checked every attempt: they may have started playing again, or left, between retries.
			if not Player.Parent then
				break
			end

			local Ok, Err = pcall(function()
				TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, Player, "", TeleportData)
			end)

			if Ok then
				Log("%s teleported back into this server (source: %s, attempt %d)",
					Player.Name, tostring(Source), Attempt)
				-- Armed: if it fails asynchronously, TeleportInitFailed retries it (v3.9.219).
				AsyncRetries[Player] = { Count = 0, Source = Source, At = os.clock(), Data = TeleportData }
				break
			end

			-- A FAILED TELEPORT THAT IS NOT RETRIED MEANS THEY GET DROPPED, which is the exact outcome
			-- this whole feature exists to avoid - so a failure is worth another go rather than a warn.
			warn(string.format("[Afk] teleport failed for %s (attempt %d/%d): %s",
				Player.Name, Attempt, Attempts, tostring(Err)))

			if Attempt < Attempts then
				task.wait(Delay)
			end
		end

		InFlight[Player] = nil
	end)

	return true, "Started"
end

function AfkService.Start()
	if IsStarted or AfkConfig.Enabled == false then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Afk", 20)
	local Remote = Folder and Folder:WaitForChild("ReportIdle", 20)
	if not Remote then
		warn("[Afk] no ReportIdle remote - idle players will be disconnected as normal")
		return
	end

	Remote.OnServerEvent:Connect(function(Player)
		-- No arguments are read, deliberately. There is nothing the client could tell us that we would
		-- believe: how long it claims to have been idle changes nothing, because the rate limit is what
		-- decides, and reading a number here would only invite trusting it later.
		local Ok, Reason = AfkService.BringBack(Player, "ClientReport")
		if not Ok then
			Log("refused %s (%s)", Player.Name, tostring(Reason))
		end
	end)

	-- THE BACKSTOP. Idled fires on the server at twenty minutes, which is too late to be the primary
	-- trigger but exactly right as a second chance: it needs nothing from the client, so it still
	-- covers a player whose controller never loaded or was tampered with. If the fifteen minute path
	-- worked, the rate limit refuses this as TooSoon and it costs nothing.
	local function WatchIdle(Player)
		Player.Idled:Connect(function()
			local Ok, Reason = AfkService.BringBack(Player, "Idled")
			if not Ok and Reason ~= "TooSoon" then
				Log("backstop refused %s (%s)", Player.Name, tostring(Reason))
			end
		end)
	end

	Players.PlayerAdded:Connect(WatchIdle)
	for _, Player in ipairs(Players:GetPlayers()) do
		WatchIdle(Player)
	end

	Players.PlayerRemoving:Connect(function(Player)
		-- Cleared on leave, INCLUDING when the leave is our own teleport. They come back as a new Player
		-- instance with no history, which is correct: the rate limit is there to stop a client spamming
		-- inside one session, not to ration a player across rejoins.
		LastTeleportAt[Player] = nil
		InFlight[Player] = nil
		AsyncRetries[Player] = nil
	end)

	TeleportService.TeleportInitFailed:Connect(function(Player, Result, Message)
		local Armed = Player and AsyncRetries[Player]
		if not Armed or os.clock() - Armed.At > ASYNC_RETRY_WINDOW then
			-- Not an AFK teleport we started (or long ago): report only, as before.
			AsyncRetries[Player] = nil
			warn(string.format("[Afk] TeleportInitFailed for %s: %s (%s)",
				tostring(Player and Player.Name), tostring(Result), tostring(Message)))
			return
		end

		if Armed.Count >= ASYNC_RETRY_MAX then
			AsyncRetries[Player] = nil
			warn(string.format("[Afk] TeleportInitFailed for %s after %d retries - giving up: %s (%s)",
				Player.Name, Armed.Count, tostring(Result), tostring(Message)))
			return
		end

		Armed.Count += 1
		warn(string.format("[Afk] TeleportInitFailed for %s: %s (%s) - retry %d/%d in %ds",
			Player.Name, tostring(Result), tostring(Message), Armed.Count, ASYNC_RETRY_MAX, ASYNC_RETRY_DELAY))

		task.delay(ASYNC_RETRY_DELAY, function()
			if not Player.Parent or AsyncRetries[Player] ~= Armed then
				return
			end
			Armed.At = os.clock()
			local Ok, Err = pcall(function()
				TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, Player, "", Armed.Data)
			end)
			if not Ok then
				warn(string.format("[Afk] retry %d for %s threw: %s", Armed.Count, Player.Name, tostring(Err)))
			end
		end)
	end)

	Log("started - idle threshold %ds, minimum interval %ds",
		tonumber(AfkConfig.IdleSeconds) or 900,
		tonumber(AfkConfig.MinTeleportIntervalSeconds) or 780)
end

return AfkService