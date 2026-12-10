-- RewardsService.luau
-- Server half of the Rewards menu: the TIMED track and the DAILY track.
--
-- TIMED accumulates PLAYTIME, not wall clock, so the eight hour reward cannot arrive while the player
-- is asleep. It accrues across sessions inside a 24 hour window; when the window expires the whole
-- track resets and anything unclaimed is lost, which is the point of it.
--
-- DAILY advances one entry per CALENDAR DAY (SyncedTime.GetDay, so every server agrees). It is not a
-- streak: missing a week costs nothing, you simply have not advanced. Day N's contents are computed
-- by RewardsConfig.GetDailyReward, never stored, so a profile holds a counter rather than 100 entries.
--
-- AUTHORITY: the client sends an index and nothing else. Everything about whether that index is
-- claimable is decided here against the saved profile.
--
-- Saved under GameStore key RewardsConfig.StoreKey:
--   WindowStart   number  SyncedTime seconds at which the current timed window opened
--   Playtime      number  seconds accumulated inside that window
--   TimedClaimed  { [tostring(Index)] = true }
--   DailyIndex    number  how many daily entries have been claimed
--   DailyDay      number  SyncedTime day on which the last daily was claimed
--
-- Indices are STRING keys in TimedClaimed because DataStores turn a sparse numeric table into an
-- array and lose the holes - claiming reward 4 before reward 2 would silently drop reward 4.
--
-- API:
--   RewardsService.Start()
--   RewardsService.GetState(Player) -> table
--   RewardsService.UnloadPlayer(Player)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local ServerFolder = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerFolder:WaitForChild("RIVET")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local SyncedTime = require(RivetFolder:WaitForChild("Systems"):WaitForChild("SyncedTime"))
local InventoryService = require(ServerFolder:WaitForChild("GAME"):WaitForChild("Inventory"):WaitForChild("InventoryService"))

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RewardsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("RewardsConfig"))
-- The like goal lives in MasterConfig beside the other outward-facing endpoints (Clock, analytics).
local MasterConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("MasterConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
-- The like goal's toast (v3.9.254).
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local RewardsService = {}

local IsStarted = false

-- Player -> saved table. Written through to GameStore on every change rather than only on leave: a
-- crash between claiming and leaving would otherwise hand the reward out twice.
local Cache = {}

-- Player -> os.clock at the last accrual tick. Not the join time: accrual is incremental so a player
-- who claims mid-session does not have their credit recomputed from scratch.
local LastTick = {}

local AccrueInterval = 5

local function Now()
	return SyncedTime.GetTime()
end

local function Today()
	return SyncedTime.GetDay()
end

local function BlankState()
	return {
		WindowStart = Now(),
		Playtime = 0,
		TimedClaimed = {},
		DailyIndex = 0,
		DailyDay = -1,
		-- os.time() of the last daily claim. Zero means never claimed - see GetDailyWait.
		DailyClaimedAt = 0,
	}
end

-- Repairs anything missing rather than rejecting it, so a profile saved before a field existed still
-- loads. A wrong type here would otherwise throw on the first arithmetic and lock the player out of
-- the whole menu.
local function Normalize(Data)
	if type(Data) ~= "table" then
		return BlankState()
	end

	Data.WindowStart = tonumber(Data.WindowStart) or Now()
	Data.Playtime = math.max(tonumber(Data.Playtime) or 0, 0)
	Data.DailyIndex = math.max(math.floor(tonumber(Data.DailyIndex) or 0), 0)
	Data.DailyDay = math.floor(tonumber(Data.DailyDay) or -1)
	Data.DailyClaimedAt = math.max(math.floor(tonumber(Data.DailyClaimedAt) or 0), 0)

	if type(Data.TimedClaimed) ~= "table" then
		Data.TimedClaimed = {}
	end

	return Data
end

-- IN-FLIGHT CLAIMS, by player.
--
-- ClaimDaily checks readiness, then grants, then stamps - and the grant YIELDS. Two presses arriving
-- inside that yield both pass the readiness check before either one stamps, so both pay out. That is
-- how a player ends up with several days' rewards in one sitting from one afternoon of clicking.
--
-- The same hole exists on the timed track for the same reason, so the lock covers both.
local Claiming = {}

local function Save(Player, Data)
	Cache[Player] = Data
	GameStore.Set(Player, RewardsConfig.StoreKey, Data)
end

-- Rolls the timed window forward if it has expired, returning whether anything changed.
--
-- Deliberately NOT a catch-up loop: someone returning after a fortnight gets one fresh window, not
-- fourteen windows' worth of rewards.
local function RollWindow(Data)
	local Window = tonumber(RewardsConfig.TimedWindowSeconds) or (24 * 60 * 60)
	if Now() - Data.WindowStart < Window then
		return false
	end

	Data.WindowStart = Now()
	Data.Playtime = 0
	Data.TimedClaimed = {}
	return true
end

local function Load(Player)
	local Data = Cache[Player]
	if not Data then
		-- 30 second timeout: GameStore.Get with no timeout returns nil before the profile has loaded,
		-- and a nil read here would hand the player a blank track and wipe their real one on the next
		-- save.
		Data = Normalize(GameStore.Get(Player, RewardsConfig.StoreKey, 30))
		Cache[Player] = Data
	end

	if RollWindow(Data) then
		Save(Player, Data)
	end

	return Data
end

-- STATE ------------------------------------------------------------------------------------------

-- What the menu draws. The rewards themselves are included so the client never has to agree with the
-- server about what day 43 holds - it just renders what it is sent.
function RewardsService.GetState(Player)
	local Data = Load(Player)

	local Timed = {}
	for Index, Entry in ipairs(RewardsConfig.Timed) do
		table.insert(Timed, {
			Index = Index,
			Seconds = Entry.Seconds,
			Icon = Entry.Icon,
			Rewards = RewardsConfig.GetTimedRewards(Index),
			Claimed = Data.TimedClaimed[tostring(Index)] == true,
			Unlocked = Data.Playtime >= Entry.Seconds,
		})
	end

	-- The daily list is sent as a WINDOW rather than all hundred: a table that size crosses the remote
	-- on every state push, and the menu only ever shows a handful of days around the current one.
	local Daily = {}
	local First = math.max(1, Data.DailyIndex - 2)
	local Last = math.min(RewardsConfig.DailyCount, First + 13)
	for Day = First, Last do
		local Rewards = RewardsConfig.GetDailyRewards(Day)

		table.insert(Daily, {
			Day = Day,
			-- The HEADLINE, which is what the card's single icon shows. A day may pay more than one
			-- thing - day 10 does - and the first entry is the one worth advertising.
			Reward = Rewards and Rewards[1],
			-- How many it pays in total, so a card showing one icon can say there is more behind it
			-- rather than quietly under-advertising the day.
			RewardCount = Rewards and #Rewards or 0,
			Claimed = Day <= Data.DailyIndex,
		})
	end

	local Window = tonumber(RewardsConfig.TimedWindowSeconds) or (24 * 60 * 60)

	return {
		Playtime = Data.Playtime,
		WindowRemaining = math.max(Window - (Now() - Data.WindowStart), 0),
		Timed = Timed,
		Daily = Daily,
		DailyIndex = Data.DailyIndex,
		DailyCount = RewardsConfig.DailyCount,
		DailyReady = RewardsService.IsDailyReady(Data),
		-- So the menu can count down instead of only saying "not yet".
		DailyWait = RewardsService.GetDailyWait(Data),
	}
end

-- Takes the DATA table, not the player: every caller here already holds it, and re-loading inside a
-- claim would read the profile twice for one press.
function RewardsService.IsDailyReady(Data)
	if Data.DailyIndex >= RewardsConfig.DailyCount then
		return false
	end

	return RewardsService.GetDailyWait(Data) <= 0
end

-- SECONDS UNTIL THE NEXT DAILY, or 0 when it is ready now.
--
-- A ROLLING 24 HOURS FROM THE LAST CLAIM, not a calendar day boundary.
--
-- It used to compare SyncedTime day numbers, which reset at midnight UTC shifted by
-- MasterConfig.Clock.TimezoneOffsetHours - 8pm for players near the developer. Two claims ten minutes
-- apart either side of that line counted as two different days, so a player could take day 1 and day 2
-- in the same sitting and then wait a full day for day 3. The boundary was also an odd hour for
-- everyone not in that timezone.
--
-- Measured from the CLAIM, so the wait is the same length wherever a player lives and whatever time
-- they play, and time spent offline counts toward it exactly like time spent playing.
function RewardsService.GetDailyWait(Data)
	local Last = tonumber(Data.DailyClaimedAt) or 0
	if Last <= 0 then
		-- Never claimed, or a profile from before this field existed. Ready.
		return 0
	end

	local Cooldown = tonumber(RewardsConfig.DailyCooldownSeconds) or (24 * 60 * 60)
	local Elapsed = os.time() - Last

	-- A clock that went backwards must not park the reward forever.
	if Elapsed < 0 then
		return 0
	end

	return math.max(0, Cooldown - Elapsed)
end

local StateRemote = nil
local ClaimedRemote = nil

-- What each client was last TOLD about the daily reward (v3.9.268). See the daily check in Accrue.
local PushedDailyReady = {}

local function PushState(Player)
	if not StateRemote or not Player.Parent then
		return
	end

	local State = RewardsService.GetState(Player)
	PushedDailyReady[Player] = State.DailyReady == true
	StateRemote:FireClient(Player, State)
end

-- CLAIMING ---------------------------------------------------------------------------------------

-- Credits the real seconds a player has been here since their last tick.
--
-- Clamped to twice the interval so a server hitch cannot credit a large block in one go - the clamp is
-- the cheat guard, not the loop rate.
--
-- Pulled out of the loop because a CLAIM has to do it too. The accrual loop runs every five seconds
-- while the client counts down every frame, so the client can be up to five seconds ahead: it shows
-- CLAIM!, the player presses, and the server still reads the old playtime and refuses. That is the
-- "had to click twice" bug. Accruing before validating closes the window.
local function AccrueOne(Player, Data)
	local Previous = LastTick[Player]
	if not Previous then
		LastTick[Player] = os.clock()
		return
	end

	local Elapsed = math.clamp(os.clock() - Previous, 0, AccrueInterval * 2)
	LastTick[Player] = os.clock()
	Data.Playtime += Elapsed
end

local function ClaimTimed(Player, Data, Index)
	Index = math.floor(tonumber(Index) or 0)
	local Entry = RewardsConfig.Timed[Index]
	if not Entry then
		return false
	end

	local Key = tostring(Index)
	if Data.TimedClaimed[Key] then
		return false
	end

	-- Before the threshold check, never after.
	AccrueOne(Player, Data)

	-- A FEW SECONDS OF GRACE (v3.9.268) [Marc: "claiming daily rewards or gift rewards do not work
	-- sometimes"]. The client counts playtime itself and lights the gift the moment ITS count reaches
	-- the threshold; the server's count can trail it by a few seconds (accrual is clamped per tick, so a
	-- server hitch loses a little). A press in that gap was refused silently and the gift flipped back to
	-- "0:03". Seconds of grace on gifts that take minutes to hours is not a meaningful early payout.
	local Grace = math.max(0, tonumber(RewardsConfig.TimedClaimGraceSeconds) or 3)
	if Data.Playtime + Grace < Entry.Seconds then
		return false
	end

	local Rewards = RewardsConfig.GetTimedRewards(Index)
	if type(Rewards) ~= "table" or #Rewards == 0 then
		return false
	end

	-- GrantRewards, not a loop of GrantReward: it validates the WHOLE list against stack caps before
	-- granting any of it, so a gift cannot pay out its cash and then fail on the item.
	--
	-- Granted BEFORE the entry is marked: a full inventory makes this fail, and marking first would
	-- burn the gift on a grant that never landed.
	local Ok = InventoryService.GrantRewards(Player, Rewards, "TimedReward")
	if not Ok then
		return false
	end

	Data.TimedClaimed[Key] = true
	Save(Player, Data)
	return true, Rewards
end

local function ClaimDaily(Player, Data)
	if not RewardsService.IsDailyReady(Data) then
		return false
	end

	local Day = Data.DailyIndex + 1
	local Rewards = RewardsConfig.GetDailyRewards(Day)
	if not Rewards then
		return false
	end

	-- GrantRewards, not a loop of GrantReward: it validates the WHOLE list against stack caps before
	-- granting any of it, so a day that pays two things cannot hand over the first and fail on the
	-- second. Days that pay one thing go through the same path as a list of one.
	--
	-- Granted BEFORE the day is marked: a full inventory makes this fail, and marking first would burn
	-- the day on a grant that never landed.
	local Ok = InventoryService.GrantRewards(Player, Rewards, "DailyReward")
	if not Ok then
		return false
	end

	Data.DailyIndex = Day
	Data.DailyClaimedAt = os.time()
	-- Still written so a profile rolled back to an older build behaves sensibly rather than handing out
	-- a free claim; nothing reads it any more.
	Data.DailyDay = Today()
	Save(Player, Data)
	-- Both tracks answer with a LIST, so the client never has to tell them apart.
	return true, Rewards
end

-- PLAYTIME ---------------------------------------------------------------------------------------

-- Credits elapsed real seconds to every player in the server.
--
-- Clamped to twice the interval so a server hitch or a resumed-from-sleep client cannot credit a
-- large block of time in one tick - the clamp is the cheat guard, not the loop rate.
local function Accrue()
	for _, Player in ipairs(Players:GetPlayers()) do
		local Data = Cache[Player]
		if Data then
			local WasReady = false
			for _, Entry in ipairs(RewardsConfig.Timed) do
				if Data.Playtime >= Entry.Seconds then
					WasReady = true
					break
				end
			end

			AccrueOne(Player, Data)

			if RollWindow(Data) then
				Save(Player, Data)
				PushState(Player)
			else
				-- The profile is written on the interval rather than every frame, and the client is only
				-- pushed when something it draws actually changed - the countdown ticks locally.
				GameStore.Set(Player, RewardsConfig.StoreKey, Data)

				local IsReady = false
				for Index, Entry in ipairs(RewardsConfig.Timed) do
					if Data.Playtime >= Entry.Seconds and not Data.TimedClaimed[tostring(Index)] then
						IsReady = true
						break
					end
				end

				if IsReady ~= WasReady then
					PushState(Player)
				end
			end

			-- THE DAILY REWARD BECOMING READY MID-SESSION (v3.9.268) [Marc: "claiming daily rewards ... do
			-- not work sometimes"]. Nothing above ever looked at the daily cooldown, and the client has no
			-- countdown of its own for it and refuses presses on a card not marked Claimable - so a player
			-- whose 24 hours ran out while they were playing saw a locked card until they rejoined or
			-- claimed a timed gift. Measured with a 20s cooldown: no push and day 2 still Locked after 30s.
			-- Now the client is pushed within one AccrueInterval of it becoming ready.
			if Player.Parent and RewardsService.IsDailyReady(Data) ~= PushedDailyReady[Player] then
				PushState(Player)
			end
		end
	end
end

-- LIFECYCLE --------------------------------------------------------------------------------------

function RewardsService.UnloadPlayer(Player)
	if typeof(Player) ~= "Instance" then
		return
	end

	Cache[Player] = nil
	LastTick[Player] = nil
	PushedDailyReady[Player] = nil
	-- Dropped with the rest of their state. A lock left behind would be harmless for this session but
	-- keeps a reference to a player who has gone.
	Claiming[Player] = nil
end

-- Drop everything held for a player who is STAYING in the server, and tell their client.
--
-- The cache is the whole problem a reset has with this service. It holds the player's gift progress
-- for as long as they are in the server and only clears on PlayerRemoving, which a reset deliberately
-- is not - so the wipe clears the saved key while the old numbers sit in memory, and the very next
-- accrual tick writes all of them straight back five seconds later. Exactly the trap AchievementManager
-- hit, and ResetDataService's own comments call it out as the general rule: wiping the SAVE does not
-- stop anything already RUNNING.
--
-- MUST be called AFTER the wipe. Run before it, this re-reads a profile that has not been cleared yet
-- and caches the old numbers back - the same bug one step earlier.
--
-- The client is pushed too, unlike UnloadPlayer: it holds its own copy of the last state and would
-- otherwise keep drawing claimed gifts and a stale countdown until something else happened. A reset,
-- unlike a leave, has someone left to tell.
function RewardsService.ResetPlayer(Player)
	RewardsService.UnloadPlayer(Player)

	if typeof(Player) ~= "Instance" or not Player.Parent then
		return
	end

	-- Re-reads the freshly wiped profile and starts the accrual clock from now, so the seconds the
	-- reset itself took are not credited to the new window.
	Load(Player)
	LastTick[Player] = os.clock()

	PushState(Player)
end

local function OnPlayerAdded(Player)
	task.spawn(function()
		-- Load blocks on the profile, so the tick clock is started AFTER it returns - otherwise the wait
		-- for the profile would be credited as playtime on the first accrual.
		Load(Player)
		LastTick[Player] = os.clock()

		if Player.Parent then
			PushState(Player)
		end
	end)
end

-- =================================================================================================
-- THE LIKE GOAL (v3.9.161)
-- =================================================================================================
--
-- Every MasterConfig.LikeRewards.Increment likes, everyone CURRENTLY IN THIS SERVER gets a cheap
-- potion. Marc: "every 100 likes everybody gets a reward ... it should only be given for the players
-- who are currently in the game".
--
-- WHY IT IS HERE AND NOT IN ITS OWN SERVICE: new ModuleScripts cannot be created through this MCP
-- session (every parent refuses the reparent on Capabilities). This file already owns "grant a reward
-- to a player" and already requires InventoryService, so it is the least wrong home. Lift it out when
-- creation works again - nothing below reaches into the reward tracks above.
--
-- STARTED SEPARATELY from RewardsService.Start, deliberately: that returns early when
-- RewardsConfig.Enabled is false, and the like goal has nothing to do with the timed and daily tracks.

local HttpService = game:GetService("HttpService")

local LikeRemote = nil
local LikesStarted = false

-- The highest milestone this SERVER has already paid, seeded from its first successful reading.
--
-- NEVER SAVED, and that is Timber 2's design rather than an oversight. Seeding from the first poll
-- means a server that starts at 450 likes treats 400 as already done, so nobody is back-paid for
-- milestones that happened before they arrived - which is the whole reason this needs no DataStore,
-- no per-player record, and no migration.
local LastRounded = nil

local function LikeConfig()
	return MasterConfig.LikeRewards or {}
end

-- The current like count, or nil.
--
-- A GAME CANNOT ASK ROBLOX DIRECTLY - HttpService is blocked from roblox.com - so this goes through a
-- proxy that mirrors the API. Each URL is tried in turn and the first usable answer wins.
--
-- EVERY FAILURE IS SWALLOWED AND RETURNS nil: GetAsync THROWS on a dead host, a rate limit or a
-- Cloudflare challenge page, and an unwrapped throw would kill the polling loop permanently rather
-- than for one cycle. JSONDecode throws on a challenge page too, hence the second pcall.
local function FetchLikes()
	local Config = LikeConfig()
	local Universe = tostring(game.GameId)

	for _, Template in ipairs(Config.Urls or {}) do
		local Ok, Body = pcall(function()
			return HttpService:GetAsync(string.format(Template, Universe))
		end)

		if Ok and type(Body) == "string" then
			local DecodedOk, Data = pcall(function()
				return HttpService:JSONDecode(Body)
			 end)

			-- The SINGULAR route returns an unwrapped { id, upVotes, downVotes }. The plural
			-- ?universeIds= form returns { data = { ... } } and is Cloudflare-blocked on roproxy - both
			-- shapes are read anyway, so swapping the URL later cannot silently return nothing.
			if DecodedOk and type(Data) == "table" then
				local Votes = tonumber(Data.upVotes)
				if not Votes and type(Data.data) == "table" and type(Data.data[1]) == "table" then
					Votes = tonumber(Data.data[1].upVotes)
				end

					-- SANITY-CHECKED BEFORE IT IS TRUSTED. This number decides how many times everyone in the
				-- server is paid, and it comes from a third party - so a garbled or hostile response must
				-- not be able to drive the milestone loop. A whole number, not negative, and under a ceiling
				-- no real game will reach.
				if Votes and Votes >= 0 and Votes < 1e9 and Votes == math.floor(Votes) then
					return Votes
				end
			end
		end
	end

	return nil
end

-- Which potion this milestone pays. Seeded by the milestone so every server agrees - see the config.
local function RewardForMilestone(Milestone)
	local Pool = LikeConfig().RewardPool
	if type(Pool) ~= "table" or #Pool == 0 then
		return nil
	end

	local Entry = Pool[Random.new(Milestone):NextInteger(1, #Pool)]
	if type(Entry) ~= "table" then
		return nil
	end

	local Catalogue = ItemCatalog.Items[Entry.Name]
	return Entry, (Catalogue and Catalogue.DisplayName) or Entry.Name
end

local function PayLikeGoal(Milestone)
	local Entry, DisplayName = RewardForMilestone(Milestone)
	if not Entry then
		warn("[RewardsService] like goal " .. tostring(Milestone) .. " reached but the reward pool is empty")
		return
	end

	-- GrantRewards takes a LIST, and it is all-or-nothing against stack caps - the same path every other
	-- payout in the game uses, so a full inventory refuses cleanly instead of half-granting.
	local Rewards = { Entry }

	-- ONLY THE PLAYERS WHO ARE HERE. Nothing is banked for anyone offline or joining later.
	--
	-- TOLD ONE BY ONE, WITH WHETHER IT LANDED (v3.9.254). The client now puts up the loot banner and the
	-- server a toast, the way a chest claim reads - so each player is told individually, and the reward
	-- is only passed along when GrantRewards actually succeeded. A full inventory still gets the chat
	-- line (the goal WAS reached) but no banner or toast claiming an item they did not receive.
	local Config = LikeConfig()
	for _, Player in ipairs(Players:GetPlayers()) do
		local CallOk, Granted = pcall(InventoryService.GrantRewards, Player, Rewards, "LikeGoal")
		local Landed = CallOk and Granted == true

		if LikeRemote then
			LikeRemote:FireClient(Player, Milestone, DisplayName, Landed and Entry or nil)
		end

		if Landed then
			pcall(function()
				local Ok, Text = pcall(string.format, Config.ToastMessage or "%d likes reached! You got a %s",
					Milestone, tostring(DisplayName))
				ToastsService:SpawnNotification(Ok and Text or "Like goal reached!",
					tonumber(Config.ToastSeconds) or 5, Config.ToastColour, Player)
			end)
		end
	end

	print(string.format("[RewardsService] like goal %d reached - granted %s to %d player(s)",
		Milestone, tostring(Entry.Name), #Players:GetPlayers()))
end

function RewardsService.StartLikeRewards()
	local Config = LikeConfig()
	if LikesStarted or Config.Enabled == false then
		return
	end
	LikesStarted = true

	local Increment = math.max(math.floor(tonumber(Config.Increment) or 100), 1)
	local Poll = math.max(tonumber(Config.PollSeconds) or 300, 60)
	local MaxPerPoll = math.max(math.floor(tonumber(Config.MaxPerPoll) or 3), 1)
	local ResyncThreshold = math.max(math.floor(tonumber(Config.ResyncThreshold) or 20), 1)

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):FindFirstChild("LikeRewards")
	LikeRemote = Folder and Folder:FindFirstChild("Reached")
	if not LikeRemote then
		-- Authored via MCP, never created at runtime (AGENT_RULES). Missing means the place was not saved
		-- with it, and the grant would then happen with nothing said in chat.
		warn("[RewardsService] Communication.GAME.LikeRewards.Reached is missing - the like goal will pay "
			.. "silently")
	end

	task.spawn(function()
		while true do
			local Likes = FetchLikes()

			if Likes then
				local Rounded = math.floor(Likes / Increment) * Increment

				if not LastRounded then
					-- First reading: adopt where the game already is, paying nothing.
					LastRounded = Rounded
				elseif Rounded < LastRounded then
					-- WENT DOWN. Either likes were genuinely removed, or - far more likely - the PREVIOUS
					-- reading was wrong. Adopting silently is what makes a bad reading survivable: without
					-- it, one inflated response leaves LastRounded above every future real count and this
					-- server never pays another milestone for the rest of its life. Costs nothing when likes
					-- really do dip, because the goal is only ever paid on the way UP.
					LastRounded = Rounded
				elseif Rounded - LastRounded > ResyncThreshold * Increment then
					-- IMPLAUSIBLY FAR AHEAD. A real game does not gain this many milestones between two polls,
					-- so this is a bad response or a very long outage. Re-seed and pay NOTHING: handing out a
					-- burst of potions on the strength of one suspect number is worse than missing some.
					warn(string.format("[RewardsService] like count jumped from %d to %d in one poll - "
						.. "re-seeding without paying", LastRounded, Rounded))
					LastRounded = Rounded
				elseif Rounded > LastRounded then
					-- SEVERAL CAN BE CROSSED BETWEEN POLLS, and they are paid - a busy five minutes should not
					-- be silently collapsed into one potion.
					--
					-- BUT THE LOOP IS BOUNDED, and that is not defensive decoration. Two real cases:
					--   a proxy outage - 9,000 likes at the last good poll, 12,400 at the next, which is 34
					--     grants and 34 chat lines in one tick
					--   a garbled response that survives parsing - one bad number and the loop runs millions
					--     of times, granting to every player on each pass, and the server stops answering
					-- The ceiling above makes the second case unlikely; this makes both harmless.
					--
					-- THE NEWEST ARE PAID, NOT THE OLDEST. If only some can be, "10,000 likes!" is the one worth
					-- announcing - 9,100 is history nobody was here for.
					local Pending = math.floor((Rounded - LastRounded) / Increment)
					local Paying = math.min(Pending, MaxPerPoll)

					for Behind = Paying - 1, 0, -1 do
						PayLikeGoal(Rounded - Behind * Increment)
					end

					if Pending > Paying then
						warn(string.format("[RewardsService] like count jumped %d milestones in one poll "
							.. "(%d -> %d); paid the newest %d and skipped the rest",
							Pending, LastRounded, Rounded, Paying))
					end

					-- Moved to the CURRENT figure either way, so a skipped stretch is not re-attempted on every
					-- subsequent poll.
					LastRounded = Rounded
				end
			end

			task.wait(Poll)
		end
	end)
end

function RewardsService.Start()
	if IsStarted or RewardsConfig.Enabled == false then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Rewards")

	StateRemote = Folder:WaitForChild("State")
	ClaimedRemote = Folder:WaitForChild("Claimed")

	Folder:WaitForChild("Claim").OnServerEvent:Connect(function(Player, Track, Index)
		local Data = Cache[Player]
		if not Data then
			-- Not loaded yet: a press this early is a press against a menu that cannot have been
			-- populated, so there is nothing legitimate to claim.
			return
		end

		-- ONE CLAIM AT A TIME. Held across the whole grant, which yields, so a second press cannot slip
		-- past the readiness check while the first is still paying out.
		if Claiming[Player] then
			return
		end
		Claiming[Player] = true

		local Ok, Rewards
		local Success, Err = pcall(function()
			if Track == "Timed" then
				Ok, Rewards = ClaimTimed(Player, Data, Index)
			elseif Track == "Daily" then
				Ok, Rewards = ClaimDaily(Player, Data)
			end
		end)

		-- Released whatever happened, or a single error would lock the player out of the menu for the
		-- rest of the session.
		Claiming[Player] = nil

		if not Success then
			warn(string.format("[RewardsService] claim failed for %s: %s", Player.Name, tostring(Err)))
		end

		if Ok then
			-- The client is told so it can celebrate locally; the server cannot play one player's sound.
			ClaimedRemote:FireClient(Player, Track, Rewards)
		end

		-- Pushed either way. A refused claim means the client's picture was wrong, and that is exactly
		-- when it most needs correcting.
		PushState(Player)
	end)

	Players.PlayerAdded:Connect(OnPlayerAdded)
	Players.PlayerRemoving:Connect(RewardsService.UnloadPlayer)

	for _, Player in ipairs(Players:GetPlayers()) do
		OnPlayerAdded(Player)
	end

	task.spawn(function()
		while true do
			task.wait(AccrueInterval)
			local Ok, Err = pcall(Accrue)
			if not Ok then
				warn("[RewardsService] accrual failed: " .. tostring(Err))
			end
		end
	end)
end

return RewardsService
