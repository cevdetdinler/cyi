-- LeaderboardService.luau
-- Starts the world leaderboards and keeps the one counter they need that nothing else was tracking.
--
-- TWO JOBS, AND THE SECOND IS THE ONLY REASON THIS FILE EXISTS.
--
--   1. Start RIVET's LeaderboardManager. It is a RIVET module but RivetBootstrap does not start it,
--      so without this call the boards never update. Started from here rather than by adding a line
--      to RivetBootstrap because which boards a game has - and whether it has any - is a GAME
--      decision, and GameBootstrap is where GAME decides what runs.
--
--   2. Accumulate TotalCashEarned by WATCHING THE WALLET, not by hooking the grant calls.
--
--   3. Tell LeaderboardManager when a board has appeared, so it fills immediately instead of
--      standing blank until the next refresh. A joining player's island brings its boards with it,
--      and the manager's own loop only looks for boards at the top of a five minute cycle.
--
--   4. Advance TotalPlaytime once a minute, because NOTHING ELSE IN THE GAME DOES. The key has been
--      in the save template - and in ReplicatedKeys, so every client is handed it - since RIVET
--      arrived, and no code has ever written to it: AchievementManager keeps its own separate
--      Playtime count and says so in a comment. The first test run of the Playtime board showed
--      00:00:00:00 for the only player on it, which is what a permanently-zero key looks like.
--
-- WHY WATCHING RATHER THAN HOOKING. The obvious hook is InventoryService.GrantCurrency, and it is
-- wrong: it is not the only way cash reaches a wallet. PurchaseManager and DailyChallengeManager both
-- call Wallet.IncrementCurrency directly, as does Drops. Hooking the grant would have produced a
-- board that silently ignored daily challenge payouts and Robux cash packs, and it would break again
-- the next time someone adds a fourth path. Watching the value catches every writer by construction,
-- including ones that do not exist yet.
--
-- The cost of watching is that the service has to know a rise from a load: see SeedPlayer below.
--
-- WHAT DOES NOT COUNT. Watching the value means the watcher cannot see WHY cash arrived, so anything
-- that should not count has to say so before it grants: call IgnoreCashGrant with the amount, and the
-- next rise is discounted by it. Codes use this (Marc, v3.9.40) - a code is a giveaway, and letting
-- one buy a place on the board makes the board about who read the socials rather than who played.
--
-- Robux-bought cash still counts, because that is cash arriving in the wallet. If that should change
-- too, PurchaseManager's cash grant needs the same one-line call - say the word.
--
-- API:
--   LeaderboardService.Start()
--   LeaderboardService.IgnoreCashGrant(Player, Amount)
--   LeaderboardService.ClearPlayer(Player)

local CollectionService = game:GetService("CollectionService")
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LeaderboardConfig = require(
	ReplicatedStorage:WaitForChild("Shared")
		:WaitForChild("CONFIG")
		:WaitForChild("Progression")
		:WaitForChild("LeaderboardConfig")
)

local LeaderboardService = {}

-- How long board arrivals are gathered up before the manager is told. An island arriving brings all
-- of its boards within a frame or two of each other, and one call fills every board that has turned
-- up, so this collapses three signals into one piece of work.
--
-- IT IS ALSO A SETTLING DELAY. A tagged model is reported the moment it is tagged, which can be
-- before the rest of it has been parented - a board without its Screen yet is invisible to the
-- manager's discovery and would be skipped. Waiting a beat means the clone has finished arriving.
local PaintCoalesceSeconds = 1

local Connections = {}
local LastCash = {}
local IgnoredCash = {}
local PlaytimeThreads = {}
-- os.time() when each player's playtime was last banked. WALL CLOCK on purpose: os.clock() is process
-- time, which is the wrong quantity for "how long has this person been here".
local PlaytimeSince = {}
local IsStarted = false
local PaintPending = false
-- Kept so PlayerRemoving can bank the final part-tick without being handed the store again.
local StoreRef = nil

-- How often banked playtime is written. NOT how much is added - the amount is always the real elapsed
-- time since the last write, so this number controls write frequency and nothing else. It cannot
-- change what a player's playtime comes to, which is exactly the property the old version lacked.
local PlaytimeFlushSeconds = 10

-- Resolved lazily and pcall'd, the same way Progression.Achievements resolves AchievementManager and
-- for the same reason: a module that does work at require time must not sit in the bootstrap's
-- critical path, and a leaderboard is never worth taking the server down for.
local function ResolveModule(FolderName, ModuleName)
	local Ok, Result = pcall(function()
		local Server = script:FindFirstAncestor("Server")
		local Rivet = Server and Server:FindFirstChild("RIVET")
		local Folder = Rivet and Rivet:FindFirstChild(FolderName)
		local Module = Folder and Folder:FindFirstChild(ModuleName)
		if not Module then
			return nil
		end
		return require(Module)
	end)

	return Ok and Result or nil
end

local function ReadCash(WalletData)
	if type(WalletData) ~= "table" then
		return nil
	end
	return tonumber(WalletData.Cash) or 0
end

-- THE LOAD IS NOT A RISE.
--
-- A profile loading pushes the whole wallet through the same signal a payout does, so a returning
-- player with 400k banked would look like they had just earned 400k. The first value observed for a
-- player is therefore always a BASELINE and never a delta - seeded here at bind time if the profile
-- is already loaded, and otherwise by the first fire.
local function SeedPlayer(Player, Store)
	if LastCash[Player] ~= nil then
		return
	end

	local Ok, WalletData = pcall(Store.Get, Player, "Wallet", 10)
	if not Ok then
		return
	end

	local Cash = ReadCash(WalletData)
	if Cash ~= nil then
		LastCash[Player] = Cash
	end
end

local function BindPlayer(Player, Store)
	if Connections[Player] then
		return
	end

	local Ok, Signal = pcall(Store.BindToUpdate, Player, "Wallet")
	if not Ok or not Signal or type(Signal.Connect) ~= "function" then
		return
	end

	local Connected, Connection = pcall(function()
		return Signal:Connect(function(WalletData)
			local Cash = ReadCash(WalletData)
			if Cash == nil then
				return
			end

			local Previous = LastCash[Player]
			LastCash[Player] = Cash

			if Previous == nil then
				return
			end

			-- ONLY RISES. Spending is not un-earning, and a wipe dropping the wallet to zero must not
			-- be able to drag a lifetime total down with it.
			local Delta = Cash - Previous
			if Delta <= 0 then
				return
			end

			-- DISCOUNT ANYTHING THAT ASKED NOT TO COUNT, oldest first.
			--
			-- A bucket rather than a flag, because a grant and the wallet write it causes are not
			-- guaranteed to be one delta each: two grants inside a frame can arrive as a single rise,
			-- and one grant can be split if something else writes the wallet in between. Subtracting an
			-- amount handles both, where a boolean "skip the next one" would miscount both.
			--
			-- Left in place if unclaimed. A grant that was announced and then failed leaves its amount
			-- banked against the player's next rise, which loses that player some credit - the safe
			-- direction, since the alternative is a giveaway counting after all.
			local Ignore = IgnoredCash[Player]
			if Ignore and Ignore > 0 then
				local Consumed = math.min(Ignore, Delta)
				Delta -= Consumed
				Ignore -= Consumed
				IgnoredCash[Player] = (Ignore > 0) and Ignore or nil
			end

			if Delta > 0 then
				-- A different key, so this write cannot re-enter the wallet signal it is reacting to.
				pcall(Store.Increment, Player, "TotalCashEarned", Delta)
			end
		end)
	end)

	if Connected and Connection then
		Connections[Player] = Connection
		SeedPlayer(Player, Store)
	end
end

-- Banks the time since the last bank. ELAPSED, NOT A FIXED AMOUNT [v3.9.44].
--
-- The first version added a flat 60 every 60 seconds, which quietly made playtime a count of whole
-- MINUTES pretending to be seconds: a player who left forty seconds into a minute banked nothing for
-- those forty, and one whose server hitched banked a minute for longer than a minute. Reading the
-- real clock each time is the same amount of code and cannot drift, no matter what the wait actually
-- does or how long the flush interval is set to.
local function FlushPlaytime(Player)
	local Since = PlaytimeSince[Player]
	if not Since or not StoreRef then
		return
	end

	local Now = os.time()
	local Elapsed = Now - Since
	if Elapsed <= 0 then
		return
	end

	-- READ FIRST, AND ONLY WRITE ON A GOOD READ [v3.9.52]. This used to call Increment, and Increment
	-- is not safe for a value that must accumulate: it does `Get(...) or 0`, so a read that fails
	-- because the profile has not loaded is treated as "they have nothing" and the total is REWRITTEN
	-- as just this tick. Marc rejoined and found 1840 seconds of playtime replaced by 2.
	--
	-- WHY THIS COUNTER AND NOT THE OTHERS. TotalCashEarned and MaterialsDestroyed go through the same
	-- Increment and were both fine - measured, 176357 and 2990, still climbing. They only ever fire on
	-- a gameplay event (a wallet change, a swing), and neither can happen before the profile exists.
	-- This one fires on a CLOCK, so it is the only one that runs during the join and leave windows
	-- where the profile can be missing.
	local Ok, Current = pcall(StoreRef.Get, Player, "TotalPlaytime", 5)
	if not Ok or type(Current) ~= "number" then
		-- PlaytimeSince IS DELIBERATELY NOT ADVANCED. The seconds are not lost, they are banked into
		-- the next flush that manages to read - which is strictly better than the old behaviour, where
		-- a failed flush both lost the time and destroyed the total.
		return
	end

	PlaytimeSince[Player] = Now
	pcall(StoreRef.Set, Player, "TotalPlaytime", Current + Elapsed)
end

-- ONE THREAD PER PLAYER, cleared on leave so a rejoin inside the same server cannot stack a second
-- ticker and count double. Same shape as AchievementManager's own ticker, deliberately.
local function StartPlaytimeTicker(Player)
	if PlaytimeThreads[Player] then
		return
	end

	PlaytimeThreads[Player] = true
	PlaytimeSince[Player] = os.time()

	task.spawn(function()
		while Player.Parent do
			task.wait(PlaytimeFlushSeconds)
			if not Player.Parent then
				break
			end
			FlushPlaytime(Player)
		end
		PlaytimeThreads[Player] = nil
	end)
end

-- Called BEFORE a grant that must not reach the TotalCash board. See the note at the top of the file.
--
-- Before, not after: the wallet signal can fire inside the granting call, so registering afterwards
-- would arrive to find the rise already counted.
function LeaderboardService.IgnoreCashGrant(Player, Amount)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return
	end

	local Value = tonumber(Amount) or 0
	if Value <= 0 then
		return
	end

	IgnoredCash[Player] = (IgnoredCash[Player] or 0) + Value
end

-- Takes a player OFF every board, for /reset-data [v3.9.53].
--
-- WIPING THE PROFILE WAS NOT ENOUGH, and the reason is a fix of mine. The reset zeroes all three
-- counters, but LeaderboardManager refuses to write a value of zero (v3.9.42, so a game with fewer
-- than fifty ranked players is not a board full of people tied at nothing). Those two rules meet
-- badly: the reset player's OLD entry is never overwritten, so a wiped account kept its rank forever.
-- Nothing anywhere in the game called RemoveAsync on these stores.
--
-- The ordered store is the only copy that matters here - the boards are painted from it, not from
-- anyone's profile - so removing the key IS removing them from the leaderboard.
--
-- They come back the moment they earn something again, which is correct: playtime alone will re-add
-- them within a tick or two, at the bottom, as a new player.
function LeaderboardService.ClearPlayer(Player)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return
	end

	local Cleared, Failed = 0, 0
	for _, Definition in pairs(LeaderboardConfig.Definitions or {}) do
		local Key = Definition and Definition.OrderedDataStoreKey
		if type(Key) == "string" and Key ~= "" then
			-- Per store, so one failing store cannot cost the others their removal.
			local Ok = pcall(function()
				DataStoreService:GetOrderedDataStore(Key):RemoveAsync(Player.UserId)
			end)
			if Ok then
				Cleared += 1
			else
				Failed += 1
			end
		end
	end

	-- The in-memory baselines go too, or the wallet watcher would compare the wiped wallet against
	-- what the player held before the reset and bank the difference as earnings when they re-earn it.
	LastCash[Player] = nil
	IgnoredCash[Player] = nil
	PlaytimeSince[Player] = os.time()

	print(string.format("[Leaderboard] cleared %s from %d board(s)%s",
		Player.Name, Cleared, Failed > 0 and (", " .. Failed .. " FAILED") or ""))
end

-- AN EXCLUDED ACCOUNT IS TAKEN OFF THE BOARDS ON JOIN (v3.9.135).
--
-- RIVET stops WRITING them (LeaderboardManager 1.13.40), but that alone would freeze whatever rank they
-- already held on the board for ever - the ordered store is what the boards are painted from, and
-- nothing rewrites a key it has stopped writing. The two halves only work together.
--
-- ON JOIN rather than once at startup, because the rows belong to accounts and accounts arrive one at a
-- time; a server that never sees them has nothing to remove. Spawned, since ClearPlayer makes one
-- RemoveAsync per board and there is no reason to hold up the rest of the join behind it.
local function ClearIfExcluded(Player)
	if type(LeaderboardConfig.IsExcluded) ~= "function" then
		return
	end

	local Ok, Excluded = pcall(LeaderboardConfig.IsExcluded, Player.UserId)
	if Ok and Excluded then
		task.spawn(LeaderboardService.ClearPlayer, Player)
	end
end

local function UnbindPlayer(Player)
	-- LAST CHANCE TO BANK THE PART-TICK. Best effort: if RIVET has already released the profile this
	-- is a no-op, which is why the flush interval is short rather than this being the only safety net.
	-- At worst a player loses the seconds since their last flush instead of up to a whole minute.
	FlushPlaytime(Player)

	local Connection = Connections[Player]
	Connections[Player] = nil
	LastCash[Player] = nil
	IgnoredCash[Player] = nil
	PlaytimeThreads[Player] = nil
	PlaytimeSince[Player] = nil

	if Connection then
		pcall(function()
			Connection:Disconnect()
		end)
	end
end

function LeaderboardService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Store = ResolveModule("Data", "GameStore")
	StoreRef = Store
	if Store then
		-- PlayerAdded first, then the existing roster: binding in the other order leaves a window in
		-- which somebody joining is missed by both.
		Players.PlayerAdded:Connect(function(Player)
			BindPlayer(Player, Store)
			StartPlaytimeTicker(Player)
			ClearIfExcluded(Player)
		end)
		for _, Player in ipairs(Players:GetPlayers()) do
			task.spawn(BindPlayer, Player, Store)
			StartPlaytimeTicker(Player)
			ClearIfExcluded(Player)
		end
		Players.PlayerRemoving:Connect(UnbindPlayer)
	else
		warn("[LeaderboardService] GameStore unavailable - TotalCashEarned and TotalPlaytime will not advance")
	end

	local Manager = ResolveModule("Progression", "LeaderboardManager")
	if not Manager or type(Manager.Start) ~= "function" then
		warn("[LeaderboardService] LeaderboardManager unavailable - world boards will not update")
		return
	end

	local Ok, Err = pcall(Manager.Start)
	if not Ok then
		warn(string.format("[LeaderboardService] LeaderboardManager.Start() FAILED: %s", tostring(Err)))
		return
	end

	-- A BOARD APPEARING IS THE TRIGGER, not a player joining.
	--
	-- Joining is only one of the ways a board reaches the world - buying the plot that carries one
	-- does it too, and so would anything that rebuilds an island. Watching the tag catches all of
	-- them, and it is the same discovery the manager itself uses, so the two cannot disagree about
	-- what counts as a board.
	local Tag = LeaderboardConfig.Tag
	if type(Manager.PaintNew) ~= "function" or type(Tag) ~= "string" or Tag == "" then
		return
	end

	local function RequestPaint()
		if PaintPending then
			return
		end
		PaintPending = true

		task.delay(PaintCoalesceSeconds, function()
			PaintPending = false
			pcall(Manager.PaintNew)
		end)
	end

	CollectionService:GetInstanceAddedSignal(Tag):Connect(function(Board)
		-- The authored templates carry the tag as well. They are skipped by the manager anyway, but
		-- there is no reason to wake it for one.
		if not Board:IsDescendantOf(ReplicatedStorage) then
			RequestPaint()
		end
	end)

	-- Anything already standing when this starts. Covers a server where the boards beat the service.
	for _, Board in ipairs(CollectionService:GetTagged(Tag)) do
		if not Board:IsDescendantOf(ReplicatedStorage) then
			RequestPaint()
			break
		end
	end
end

return LeaderboardService