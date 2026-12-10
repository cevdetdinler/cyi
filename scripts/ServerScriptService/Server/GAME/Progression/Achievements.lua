-- Achievements.luau
-- A safe way for game services to advance an achievement.
--
-- WHY THIS EXISTS: requiring AchievementManager directly at the top of a service puts it in that
-- service's critical path. It runs code at module scope - remote lookups, a player loop, a timer - so
-- anything wrong in it takes the requiring service down, and the bootstrap with it. That is exactly
-- what happened: a broken require in the achievement wiring stopped the whole island loading.
--
-- So the manager is resolved LAZILY on first use and every call is wrapped. An achievement failing is
-- now a missed count, not a dead server.
--
-- API:
--   Achievements.Advance(Player, Name, Increment)
--   Achievements.UnloadPlayer(Player)

local Achievements = {}

local Manager = nil
local Resolved = false

local Store = nil
local StoreResolved = false

-- WHICH ACHIEVEMENTS ALSO COUNT TOWARD THE MATERIALS DESTROYED LEADERBOARD (v3.9.40).
--
-- Counted HERE rather than in ResourceNodeService because this shim is the single place both of
-- those achievements are advanced from. A second caller added later is covered without anyone
-- remembering this board exists, which is exactly the failure a second call site would invite.
--
-- GoldTreesFelled is deliberately absent even though it fires on the same blow: a gold tree already
-- advances TreesFelled, and listing both would count one tree twice.
local MaterialAchievements = {
	TreesFelled = true,
	RocksMined = true,
}

local function GetManager()
	if Resolved then
		return Manager
	end
	Resolved = true

	-- pcall'd because a failure here must never propagate into the caller.
	local Ok, Result = pcall(function()
		local Server = script:FindFirstAncestor("Server")
		local Rivet = Server and Server:FindFirstChild("RIVET")
		local Progression = Rivet and Rivet:FindFirstChild("Progression")
		local Module = Progression and Progression:FindFirstChild("AchievementManager")

		-- FindFirstChild rather than WaitForChild throughout: waiting is what hangs a bootstrap, and
		-- by the time anything advances an achievement the tree is long since built.
		if not Module then
			return nil
		end
		return require(Module)
	end)

	Manager = Ok and Result or nil
	return Manager
end

-- Resolved the same lazy, pcall'd way and for the same reason as the manager above: a leaderboard
-- counter must never be able to take a swing down with it.
local function GetStore()
	if StoreResolved then
		return Store
	end
	StoreResolved = true

	local Ok, Result = pcall(function()
		local Server = script:FindFirstAncestor("Server")
		local Rivet = Server and Server:FindFirstChild("RIVET")
		local Data = Rivet and Rivet:FindFirstChild("Data")
		local Module = Data and Data:FindFirstChild("GameStore")
		if not Module then
			return nil
		end
		return require(Module)
	end)

	Store = Ok and Result or nil
	return Store
end

function Achievements.Advance(Player, Name, Increment)
	local Amount = Increment or 1

	-- BEFORE the achievement, so a manager that is missing or throwing still leaves the leaderboard
	-- counter advanced. The two are independent records of the same swing and neither should be able
	-- to swallow the other.
	if MaterialAchievements[Name] then
		local StoreTarget = GetStore()
		if StoreTarget and type(StoreTarget.Increment) == "function" then
			pcall(StoreTarget.Increment, Player, "MaterialsDestroyed", Amount)
		end
	end

	local Target = GetManager()
	if not Target or type(Target.Advance) ~= "function" then
		return
	end

	pcall(Target.Advance, Player, Name, Amount)
end

-- Drops a player's cached achievement progress so the manager re-reads their profile.
--
-- For an IN-PLACE PROFILE WIPE (/reset-data). The manager caches progress for as long as a player is
-- in the server, so wiping the save alone leaves the old numbers in memory - and its batched save
-- puts them straight back. Routed through this shim for the same reason Advance is: resolving the
-- manager lazily keeps its module-scope work out of the caller's critical path.
function Achievements.UnloadPlayer(Player)
	local Target = GetManager()
	if not Target or type(Target.UnloadPlayer) ~= "function" then
		return
	end

	pcall(Target.UnloadPlayer, Player)
end

return Achievements
