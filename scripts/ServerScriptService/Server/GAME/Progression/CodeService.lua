-- CodeService.luau
-- Server half of the Redeem tab: turns a typed code into items.
--
-- THE REPLY IS A STRING, and the client prints it on the button for three seconds. Every outcome is
-- a message from CodesConfig.Messages - there are no error codes, because the only consumer is one
-- text label. Ported from Timber 2, whose redeem worked the same way.
--
-- AUTHORITY: the client sends a string and nothing else. Which codes exist, what they give, whether
-- this player has had it, and whether a limited code has any uses left are all decided here.
--
-- THREE THINGS TIMBER 2 GOT WRONG, FIXED HERE:
--
--   1. IT RECORDED THE CODE AS USED BEFORE IT KNEW THE REWARD LANDED. CodesUsed was written first,
--      then the global cap was checked - so hitting the cap burned the code permanently in that
--      player's save while giving them nothing, and they could never redeem it later even if the cap
--      was raised. Here the write happens LAST, after the grant has actually succeeded.
--
--   2. A FAILED CODE-LIST FETCH TOOK REDEEMING DOWN FOR THE WHOLE SERVER. Timber 2 pulled its list
--      off a Trello card; until the first fetch returned, the list was nil and indexing it threw
--      inside OnServerInvoke. That error crossed back into the client's InvokeServer, so the line
--      after it never ran, so the client's debounce never cleared and the button was dead until
--      rejoin. There is no fetch here - the list is CONFIG - and every path below still returns a
--      string rather than throwing.
--
--   3. THE GLOBAL USE COUNTER WAS CHECK-THEN-INCREMENT. Two players redeeming the last use of a
--      limited code in the same moment both passed. UpdateAsync makes the check and the increment
--      one operation, so the cap is exact.
--
-- A LIMITED CODE RESERVES ITS USE BEFORE GRANTING and gives it back if the grant fails, because the
-- other order can exceed the cap. That is one extra DataStore write on a failure only.
--
-- Codes with no Uses field - which is all of them by default - touch no DataStore at all.
--
-- API:
--   CodeService.Start()

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local ServerFolder = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerFolder:WaitForChild("RIVET")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local InventoryService = require(ServerFolder:WaitForChild("GAME"):WaitForChild("Inventory"):WaitForChild("InventoryService"))
local LeaderboardService = require(script.Parent:WaitForChild("LeaderboardService"))

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CodesConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("CodesConfig"))

local CodeService = {}

local IsStarted = false
local Messages = CodesConfig.Messages or {}
local UsesStore = nil

-- One redemption in flight per player.
--
-- Not for correctness - the CodesUsed check already stops a code being granted twice - but because a
-- held-down button would otherwise queue DataStore writes, and the profile read below yields.
local InFlight = {}

-- Lowercase name -> canonical name. Players type codes by hand off a video, so matching is
-- case-insensitive, but CodesUsed stores the CANONICAL spelling: matching on what the player typed
-- would let "timber" and "Timber" both be redeemed by the same person.
local Canonical = {}
for Name in pairs(CodesConfig.Codes or {}) do
	Canonical[string.lower(Name)] = Name
end

local ExpiredSet = {}
for _, Name in ipairs(CodesConfig.Expired or {}) do
	ExpiredSet[string.lower(Name)] = true
end

local function Message(Key)
	return Messages[Key] or Key
end

-- Trimmed and length-capped BEFORE anything expensive happens, so a pasted essay costs nothing.
local function Clean(Code)
	if type(Code) ~= "string" then
		return nil
	end

	local Trimmed = string.match(Code, "^%s*(.-)%s*$") or ""
	if Trimmed == "" or #Trimmed > (CodesConfig.MaxLength or 40) then
		return nil
	end

	return Trimmed
end

local function GetUsesStore()
	if UsesStore then
		return UsesStore
	end

	-- Wrapped because Studio without API access enabled throws here rather than returning nil, and a
	-- limited code should degrade to "try again" instead of taking the invoke down.
	local Ok, Store = pcall(function()
		return DataStoreService:GetDataStore(CodesConfig.UsesDataStoreName or "CodeUses_v1")
	end)
	if Ok then
		UsesStore = Store
	end

	return UsesStore
end

-- Claims one use of a capped code, or reports that there are none left.
--
-- UpdateAsync rather than Get-then-Increment: the decision and the write are the same operation, so
-- two servers cannot both take the last one. Returns true only if a use was actually taken.
local function ReserveUse(CodeName, Limit)
	local Store = GetUsesStore()
	if not Store then
		return false, Message("Unavailable")
	end

	local Claimed = false
	local Ok = pcall(function()
		Store:UpdateAsync(CodeName, function(Current)
			local Used = tonumber(Current) or 0
			if Used >= Limit then
				Claimed = false
				-- Returning nil aborts the write, so a full code costs a read and nothing else.
				return nil
			end

			Claimed = true
			return Used + 1
		end)
	end)

	if not Ok then
		return false, Message("Unavailable")
	end
	if not Claimed then
		return false, Message("UsedUp")
	end

	return true, nil
end

-- Hands a reserved use back when the grant it was taken for did not happen.
--
-- Best effort: if this write fails the code is one use poorer than it should be, which is the safe
-- direction to fail in - the alternative is handing out more than the cap.
local function ReleaseUse(CodeName)
	local Store = GetUsesStore()
	if not Store then
		return
	end

	pcall(function()
		Store:UpdateAsync(CodeName, function(Current)
			return math.max(0, (tonumber(Current) or 1) - 1)
		end)
	end)
end

local function Redeem(Player, Code)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return Message("Invalid")
	end
	if InFlight[Player] then
		return Message("Unavailable")
	end

	local Cleaned = Clean(Code)
	if not Cleaned then
		return Message("Empty")
	end

	local Lowered = string.lower(Cleaned)
	if ExpiredSet[Lowered] then
		return Message("Expired")
	end

	local Name = Canonical[Lowered]
	local Info = Name and CodesConfig.Codes[Name]
	if not Info then
		return Message("Invalid")
	end

	InFlight[Player] = true

	-- Everything from here can yield, so the guard above is released on every path out.
	--
	-- VARIADIC as of v3.9.147, so the success path can hand the REWARD LIST back alongside the message
	-- and the client can show the same loot banner the gifts and the two chests use. Every refusal path
	-- still returns a bare string, so the client's existing type(Reply) ~= "string" check is untouched.
	local function Finish(...)
		InFlight[Player] = nil
		return ...
	end

	-- 30 second timeout, matching RewardsService: GameStore.Get with no timeout returns nil before the
	-- profile has loaded, and a nil list would read as "never redeemed anything".
	local Used = GameStore.Get(Player, "CodesUsed", 30)
	if type(Used) ~= "table" then
		return Finish(Message("Unavailable"))
	end
	if table.find(Used, Name) then
		return Finish(Message("AlreadyUsed"))
	end

	local Limit = tonumber(Info.Uses)
	if Limit then
		local Reserved, Refusal = ReserveUse(Name, Limit)
		if not Reserved then
			return Finish(Refusal)
		end
	end

	-- CODE CASH DOES NOT REACH THE TotalCash LEADERBOARD (Marc, v3.9.40).
	--
	-- LeaderboardService counts cash by watching the wallet, which cannot see WHY a rise happened, so
	-- a giveaway has to declare itself first. Without this a code would buy a place on the board and
	-- the board would rank who follows the socials rather than who plays.
	--
	-- ANNOUNCED BEFORE THE GRANT, because the wallet signal fires inside GrantRewards - registering
	-- afterwards would arrive to find the rise already banked. Announced even if the grant then fails
	-- on a stack cap below: an unclaimed amount stays pending against the player's next rise, which
	-- costs them a little credit rather than letting a giveaway through.
	local CodeCash = 0
	for _, Reward in ipairs(Info.Rewards or {}) do
		if type(Reward) == "table" and Reward.Type == "Currency" and Reward.Name == "Cash" then
			CodeCash += tonumber(Reward.Amount) or 0
		end
	end
	if CodeCash > 0 then
		LeaderboardService.IgnoreCashGrant(Player, CodeCash)
	end

	-- GrantRewards, not a loop of GrantReward: it checks the WHOLE list against stack caps first, so a
	-- code either lands completely or not at all rather than granting half of itself.
	local Granted = InventoryService.GrantRewards(Player, Info.Rewards, "Code")
	if not Granted then
		if Limit then
			ReleaseUse(Name)
		end
		return Finish(Message("Full"))
	end

	-- LAST, and only now. See note 1 in the header: writing this before the grant is what let Timber 2
	-- burn a code and hand over nothing.
	--
	-- Re-read rather than reusing the list from above, because the grant yielded and something else
	-- may have written the profile in between.
	local Latest = GameStore.Get(Player, "CodesUsed", 5)
	if type(Latest) ~= "table" then
		Latest = Used
	end
	if not table.find(Latest, Name) then
		table.insert(Latest, Name)
		GameStore.Set(Player, "CodesUsed", Latest)
	end

	print(string.format("[CodeService] %s redeemed %s", Player.Name, Name))

	-- THE SECOND RETURN VALUE IS THE LOOT, and a RemoteFunction carries every value the handler returns.
	-- A new remote was the obvious alternative and is the wrong one: this reply already exists, already
	-- arrives at exactly the moment the banner should appear, and cannot race it.
	--
	-- Info.Rewards is the AUTHORED list rather than anything GrantRewards reports back, which is correct
	-- here precisely because GrantRewards is all-or-nothing: it has already returned true, so every
	-- entry in this list landed. A partial grant would have taken the Full branch above.
	return Finish(Message("Success"), Info.Rewards)
end

function CodeService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Codes")
	local Remote = Folder:WaitForChild("Redeem")

	-- Wrapped so a bug in here can never propagate across the remote boundary. An error out of
	-- OnServerInvoke leaves the caller's InvokeServer raising, which in Timber 2 left the redeem
	-- button permanently debounced - see note 2 in the header.
	--
	-- table.pack / table.unpack RATHER THAN `local Ok, Reply`, and that is not style (fixed v3.9.148).
	-- Redeem returns TWO values on success - the message and the reward list for the loot banner - and
	-- a two-name capture here silently dropped the second one. The remote faithfully returned a message
	-- and nothing else, the client's Rewards arrived nil, and the banner built no tiles. Marc: "when I
	-- entered the code none of the rewards showed up there".
	--
	-- So this wrapper must stay ARITY-AGNOSTIC: it is a pass-through, and it should not need editing
	-- again the next time Redeem's reply grows. Results.n rather than #Results, because a nil in the
	-- middle of the returns would truncate the length operator.
	Remote.OnServerInvoke = function(Player, Code)
		local Results = table.pack(pcall(Redeem, Player, Code))
		if not Results[1] then
			InFlight[Player] = nil
			warn("[CodeService] redeem failed: " .. tostring(Results[2]))
			return Message("Unavailable")
		end

		return table.unpack(Results, 2, Results.n)
	end

	Players.PlayerRemoving:Connect(function(Player)
		InFlight[Player] = nil
	end)
end

return CodeService
