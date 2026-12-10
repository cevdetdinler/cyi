-- LeaderboardConfig.lua
-- Per-game ordered leaderboard definitions.
--
-- WHAT DRIVES A BOARD. Server.RIVET.Progression.LeaderboardManager reads Definitions below, and for
-- each one it writes every online player's DataKey into an OrderedDataStore, reads the top Count back
-- and paints them onto every board in the world carrying that name. Until v3.9.40 Definitions was
-- EMPTY, which is why the three boards authored into the island had never shown a single row.
--
-- THE BOARDS ARE NOT IN ONE PLACE. They are authored into ReplicatedStorage.Assets.GAME.Plot, so a
-- copy clones into the world with the tile that carries it - six islands means six copies of the same
-- board, all showing the same global ranking. That is why discovery is by TAG rather than by a single
-- lookup under workspace.Leaderboards: see LeaderboardManager.GetLeaderboardHolders.

local RunService = game:GetService("RunService")

local MasterConfig = require(script.Parent.Parent:WaitForChild("Core"):WaitForChild("MasterConfig"))

local LeaderboardConfig = {}

-- THE BOARDS ARE KEYED TO THE PROFILE STORE THEY RANK [Marc, v3.9.131: "can you wipe the leaderboards
-- for the old _07 datastore and use the new one"].
--
-- They used to be three hardcoded names ending _v1, independent of MasterConfig entirely. So when the
-- profile store went TIMBERLIKE_07 -> _08 in v3.9.123 and every save was abandoned, THE BOARDS DID NOT
-- FOLLOW: they carried on showing a ranking built out of profiles that no longer exist, listing players
-- against totals nothing can reproduce and that no amount of playing can overtake, since the accounts
-- behind them now start from zero.
--
-- Deriving the name removes the drift rather than correcting it once. A board ranks values read out of
-- profiles; if the profiles are gone the ranking is meaningless, so the two belong on one switch. Bump
-- DataStoreKey again and the boards reset with it, automatically.
--
-- IT ALSO SPLITS STUDIO OFF THE LIVE BOARDS, which was never true before. The old fixed names meant a
-- Studio playtest wrote test players into the same OrderedDataStore the live game reads. This mirrors
-- ResolveDataStoreName in RIVET's PlayerDataService exactly, so the two can never disagree about which
-- store is in play.
--
-- NOTHING IS DELETED, the same as the profile bump: _07's boards still hold every old row, they are
-- simply not read any more. Putting the old names back would bring the old ranking straight back.
local function StoreSuffix()
	local Studio = MasterConfig.StudioDataStoreKey
	if RunService:IsStudio() and type(Studio) == "string" and Studio ~= "" then
		return Studio
	end

	-- "UNSET" rather than an error or an empty string: a board on an obviously wrong store is a visible
	-- problem, while "" would silently collapse all three onto one shared store.
	local Live = MasterConfig.DataStoreKey
	return (type(Live) == "string" and Live ~= "") and Live or "UNSET"
end

local Store = StoreSuffix()

-- Rows fetched per board. OrderedDataStore's page cap is 100; 50 is what the boards are sized for and
-- what the scrolling frame's canvas was authored against.
LeaderboardConfig.Count = 50

-- Seconds between refreshes. Each pass costs one SetAsync per online player per board plus one
-- GetSortedAsync per board, so this is the number that decides the DataStore budget: at 5 minutes and
-- six players that is 18 writes and 3 reads per cycle against a budget measured in hundreds.
LeaderboardConfig.UpdateRate = 5 * 60

-- ACCOUNTS THAT NEVER APPEAR ON A BOARD [Marc, v3.9.135: "can you make it that me and alex do not show
-- up in the leaderboard"].
--
-- Developers hold /dev, which makes everything cost 5 and plots free, so their totals are not comparable
-- with a player's and a board topped by the people who made the game tells a visitor nothing.
--
-- DELIBERATELY ITS OWN LIST rather than reusing DevModeConfig.AllowedUserIds, at Marc's call: that list
-- is about who may run commands, this one is about who is ranked, and they are not the same question -
-- Vector3 is a dev and stays ON the board. Reusing it would have silently changed the boards every time
-- somebody was granted or lost command access.
--
-- This is READ BY RIVET (LeaderboardManager, 1.13.40) and is OPTIONAL there: a game without this key
-- ranks everybody, which is what every other game on RIVET does.
--
-- EXCLUDING SOMEONE DOES NOT REMOVE THEM. It stops them being written from now on; rows they already
-- have are deleted by LeaderboardService.ClearPlayer when they next join. Both halves are needed - one
-- without the other either leaves an old rank frozen on the board for ever, or clears it and lets the
-- next refresh put it straight back.
LeaderboardConfig.ExcludedUserIds = {
	441560575, -- yerboiBanana
	123808660, -- BoxBloxes
}

-- Shared so the RIVET writer and the GAME cleanup cannot disagree about who is excluded.
function LeaderboardConfig.IsExcluded(UserId)
	local List = LeaderboardConfig.ExcludedUserIds
	return type(List) == "table" and table.find(List, tonumber(UserId) or -1) ~= nil
end

-- HOW A BOARD IN THE WORLD IS FOUND.
--
-- The tag goes on the board MODEL in Assets.GAME.Plot and clones into the world with it, exactly as
-- GamepassSign does for the plot signs (PlotSignConfig). The attribute says WHICH definition the
-- board shows, so the Model can be renamed freely without moving the data - the sword game this was
-- taken from keyed off the Model's name and had to eat a datastore reset when a board was renamed.
LeaderboardConfig.Tag = "GlobalLeaderboard"
LeaderboardConfig.NameAttribute = "BoardName"

-- The hidden row template inside <Board>.Screen.SurfaceGui.Scroll.Hold. Cloned once per ranked player
-- and never destroyed itself.
LeaderboardConfig.TemplateName = "Template"

-- WHAT EACH BOARD RANKS.
--
--   DataKey              a TOP-LEVEL key of PlayerDataTemplate. GameStore.Get reads top-level keys
--                        only, so a nested value (Wallet.Cash, an AchievementData counter) cannot be
--                        named here - that is why TotalCashEarned and MaterialsDestroyed exist as
--                        real save keys rather than being summed out of somewhere else at read time.
--   OrderedDataStoreKey  DERIVED, and no longer written out by hand. Renaming a store starts an EMPTY
--                        board rather than carrying the old ranking over, which is exactly why it is
--                        built from the profile store name above: the two reset together or the board
--                        outlives the data it ranks. To reset one board alone, and only that one, add
--                        a suffix of its own here - but ask first whether the profiles behind it still
--                        exist, because that is usually the real question.
--   Formatter            "Duration" renders seconds as DD:HH:MM:SS. Anything else gets comma
--                        separators.
LeaderboardConfig.Definitions = {
	-- Seconds of accumulated playtime, banked every few seconds by LeaderboardService as REAL elapsed
	-- time. It advanced in flat one-minute steps until v3.9.44, which made it a minute counter wearing
	-- a seconds label: anything shorter than a minute was thrown away.
	--
	-- IT HAS TO ADVANCE IT, because until v3.9.40 nothing in the game wrote TotalPlaytime at all: the
	-- key was in the save template AND replicated to clients, and sat on zero forever. RIVET's
	-- AchievementManager counts its own separate Playtime figure and says as much in a comment. Left
	-- alone this board would have shown 00:00:00:00 for every player on it - which is exactly what it
	-- did on the first test run.
	Playtime = {
		DataKey = "TotalPlaytime",
		OrderedDataStoreKey = Store .. "_Playtime",
		Formatter = "Duration",
	},

	-- LIFETIME cash, not cash on hand. Ranking Wallet.Cash would drop a player down the board the
	-- moment they bought a plot, which punishes exactly the behaviour the game is asking for.
	TotalCash = {
		DataKey = "TotalCashEarned",
		OrderedDataStoreKey = Store .. "_TotalCash",
	},

	-- Trees felled plus rocks mined. Deliberately NOT lucky blocks, totems or crops: those are event
	-- and garden actions, and mixing them in makes a grind board turn on luck.
	MaterialsDestroyed = {
		DataKey = "MaterialsDestroyed",
		OrderedDataStoreKey = Store .. "_MaterialsDestroyed",
	},
}

return LeaderboardConfig
