-- GroupRewardService.luau
-- Membership, the daily claim, and the permanent offline perk for the Group Chest.
--
-- MEMBERSHIP IS ASKED, NEVER STORED.
--
-- Player:IsInGroup is checked at the moment it matters rather than written to the profile, because a
-- stored flag would keep paying someone who left the group the day after joining. It is cached for a
-- few seconds only, so the perk turns off within seconds of them leaving rather than instantly - which
-- is the right trade against calling a web API on every payout.
--
-- API:
--   GroupRewardService.Start()
--   GroupRewardService.IsMember(Player)     -> boolean
--   GroupRewardService.GetOfflineMultiplier(Player)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local GroupService = game:GetService("GroupService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GroupRewardConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("GroupRewardConfig"))
local RunService = game:GetService("RunService")
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
-- Reused rather than a second allow list to keep in step - the same one every other developer command
-- in this game checks.
local SpawnPowerupsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("SpawnPowerupsConfig"))

local GroupRewardService = {}

local IsStarted = false
local StateRemote = nil
local ClaimRemote = nil

local CLAIM_KEY = "GroupDailyClaimedAt"

-- LONGER THAN THE POLL, on purpose. GetGroupsAsync is a real web request returning every group the
-- account belongs to, and the poll runs every six seconds per player - without a cache in front of it
-- a full server would hammer the endpoint. Ten seconds keeps a mid-session join feeling immediate
-- while making most polls free.
local CACHE_SECONDS = 10

-- Player -> { Member = bool, At = clock }
local MemberCache = {}

-- SEEDED ONCE, on the server. A per-claim seed derived from anything a client can influence is a
-- client that can fish for the good roll.
local Generator = Random.new()

local Cached = {}

local function GetService(FolderName, ModuleName)
	local Key = FolderName .. "." .. ModuleName
	if Cached[Key] == nil then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild(FolderName)
		local Module = Folder and Folder:FindFirstChild(ModuleName)
		Cached[Key] = Module and require(Module) or false
	end
	return Cached[Key] or nil
end

local function GetStore()
	if Cached.Store == nil then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Rivet = Server and Server:FindFirstChild("RIVET")
		local Folder = Rivet and Rivet:FindFirstChild("Data")
		local Module = Folder and Folder:FindFirstChild("GameStore")
		Cached.Store = Module and require(Module) or false
	end
	return Cached.Store or nil
end

function GroupRewardService.IsMember(Player)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false
	end

	local GroupId = math.floor(tonumber(GroupRewardConfig.GroupId) or 0)
	if GroupId <= 0 then
		-- No group configured. Everything reports "not a member", which leaves the chest inert rather
		-- than prompting for a group that does not exist.
		return false
	end

	-- TEST OVERRIDE. A group owner cannot leave their own group, so without this the join half of the
	-- panel can never be seen on the account that owns it. Checked before the cache so toggling it in
	-- Studio takes effect on the next poll rather than after a rejoin.
	for _, UserId in ipairs(GroupRewardConfig.ForceNonMemberUserIds or {}) do
		if Player.UserId == UserId then
			return false
		end
	end

	local Entry = MemberCache[Player]
	if Entry and (os.clock() - Entry.At) < CACHE_SECONDS then
		return Entry.Member
	end

	-- ASKED WITH GetGroupsAsync, NOT Player:IsInGroup.
	--
	-- IsInGroup answers from membership cached when the player joined the SERVER, so someone who joins
	-- the group mid-session stays "not a member" until they rejoin the game entirely - which is exactly
	-- the bug this panel had: press join, accept, and nothing ever changed.
	--
	-- GetGroupsAsync makes a live web request, so a join is picked up on the next poll. It is heavier -
	-- it returns every group the account is in - which is why the cache below exists and why the poll
	-- is six seconds rather than every frame.
	local Ok, Groups = pcall(function()
		return GroupService:GetGroupsAsync(Player.UserId)
	end)

	if not Ok or type(Groups) ~= "table" then
		-- The web call CAN fail, and a failure must not silently revoke a member's perk. The last known
		-- answer is kept; IsInGroup is the fallback only when there is nothing known at all.
		if Entry then
			return Entry.Member
		end

		local FallbackOk, Fallback = pcall(function()
			return Player:IsInGroup(GroupId)
		end)
		return FallbackOk and Fallback == true
	end

	local Member = false
	for _, Group in ipairs(Groups) do
		if Group.Id == GroupId then
			Member = true
			break
		end
	end

	MemberCache[Player] = { Member = Member, At = os.clock() }
	return Member
end

-- What OfflineEarningsService multiplies its payout by. One for everyone else.
function GroupRewardService.GetOfflineMultiplier(Player)
	if GroupRewardConfig.Enabled == false then
		return 1
	end

	if not GroupRewardService.IsMember(Player) then
		return 1
	end

	return math.max(1, tonumber(GroupRewardConfig.OfflineMultiplier) or 2)
end

local function PushState(Player)
	if not StateRemote then
		return
	end

	local Store = GetStore()
	local LastClaim = Store and tonumber(Store.Get(Player, CLAIM_KEY, 10)) or 0

	StateRemote:FireClient(Player, {
		Enabled = GroupRewardConfig.Enabled ~= false
			and math.floor(tonumber(GroupRewardConfig.GroupId) or 0) > 0,
		Member = GroupRewardService.IsMember(Player),
		CooldownLeft = GroupRewardConfig.GetCooldownLeft(LastClaim),
	})
end

local function OnClaim(Player)
	if GroupRewardConfig.Enabled == false then
		return
	end

	-- MEMBERSHIP IS RE-CHECKED HERE, not trusted from the panel. The client decides what the button
	-- looks like; the server decides whether the claim happens.
	if not GroupRewardService.IsMember(Player) then
		PushState(Player)
		return
	end

	local Store = GetStore()
	if not Store then
		return
	end

	local LastClaim = tonumber(Store.Get(Player, CLAIM_KEY, 10)) or 0
	if GroupRewardConfig.GetCooldownLeft(LastClaim) then
		-- Still on cooldown. Pushing state rather than returning silently corrects a panel that had
		-- drifted out of date.
		PushState(Player)
		return
	end

	-- STAMPED BEFORE THE GRANT, so a second click arriving while the reward is being handed out finds
	-- the cooldown already set. Granting first and stamping after is how a double claim happens.
	Store.Set(Player, CLAIM_KEY, os.time())

	local Reward = GroupRewardConfig.Roll(Generator)
	if not Reward then
		warn("[GroupRewardService] the loot pool rolled nothing")
		PushState(Player)
		return
	end

	local Inventory = GetService("Inventory", "InventoryService")
	if not Inventory then
		warn("[GroupRewardService] no InventoryService to pay the daily")
		return
	end

	Inventory.GrantReward(Player, {
		Type = Reward.Type,
		Name = Reward.Name,
		Amount = Reward.Amount,
	}, "GroupDaily")

	if ClaimRemote then
		ClaimRemote:FireClient(Player, Reward)
	end

	PushState(Player)
end

-- CLEARS THE DAILY COOLDOWN, for testing.
--
-- The claim stamp is a persisted profile key and is deliberately independent of group membership, so
-- leaving and rejoining the group does NOT reset it - which is correct, and also means the 24 hour
-- wait cannot be skipped while testing without a way in like this.
--
-- Gated on the same allow list as every other developer command, so it is inert in a live server for
-- anyone who is not on it.
function GroupRewardService.DebugResetClaim(Player)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false, "NoPlayer"
	end

	local Store = GetStore()
	if not Store then
		return false, "NoStore"
	end

	Store.Set(Player, CLAIM_KEY, 0)

	-- The membership cache goes too, so a leave or join made on the website moments ago is picked up on
	-- the next poll rather than waiting out the ten second cache.
	MemberCache[Player] = nil

	PushState(Player)
	return true
end

function GroupRewardService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("GroupReward")
	StateRemote = Folder:WaitForChild("State")
	ClaimRemote = Folder:WaitForChild("Claimed")

	Folder:WaitForChild("RequestClaim").OnServerEvent:Connect(function(Player)
		pcall(OnClaim, Player)
	end)

	-- The developer command's remote. Access is re-checked here rather than trusted from the client,
	-- exactly like the event commands.
	local DebugRemote = ReplicatedStorage:WaitForChild("Communication")
		:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("GroupReward")

	DebugRemote.OnServerEvent:Connect(function(Player)
		-- THE Enabled SWITCH IS PART OF THE BORROWED GATE [v3.9.107]. This read SpawnPowerupsConfig's
		-- allow list but not its master switch, so turning that config off disabled /spawn-powerups and
		-- left this command answering - the one lever meant to shut the debug surface down in an incident
		-- did not shut all of it down. The allow list below always held, so this was a broken kill switch
		-- rather than a way in.
		if SpawnPowerupsConfig.Enabled == false then
			return
		end

		local Allowed = SpawnPowerupsConfig.StudioAlwaysAllowed ~= false and RunService:IsStudio()
		if not Allowed then
			local List = SpawnPowerupsConfig.AllowedUserIds
			Allowed = type(List) == "table" and table.find(List, Player.UserId) ~= nil
		end

		if not Allowed then
			return
		end

		local Ok = GroupRewardService.DebugResetClaim(Player)
		pcall(function()
			ToastsService:SpawnNotification(
				Ok and "[group-daily] cooldown cleared" or "[group-daily] failed", 4, nil, Player)
		end)
	end)

	Players.PlayerAdded:Connect(function(Player)
		-- DELAYED, because a FireClient to a client whose listener has not connected yet is simply lost.
		-- The same hole the processing pushes had.
		task.delay(4, PushState, Player)
	end)

	Players.PlayerRemoving:Connect(function(Player)
		MemberCache[Player] = nil
	end)

	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(PushState, Player)
	end

	-- REFRESHED WHILE THEY PLAY, which is what makes joining mid-session work: they press the button,
	-- accept the Roblox prompt, and the panel notices within a few seconds without a rejoin.
	task.spawn(function()
		while true do
			task.wait(6)
			for _, Player in ipairs(Players:GetPlayers()) do
				PushState(Player)
			end
		end
	end)
end

return GroupRewardService
