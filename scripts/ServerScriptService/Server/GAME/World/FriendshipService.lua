-- FriendshipService.luau
--
-- The daily friendship meter. Felling nodes on a FRIEND'S island fills a bar for that island; filling
-- it rewards the HELPER.
--
-- FRIENDS ONLY SINCE v3.9.30 (Marc: "the helping out bar should be strictly only for friends"). It
-- used to fill for any island owner at all, which made "friendship meter" a name rather than a rule -
-- the same gap the friend boost had in v3.9.27. Both now ask Shared.GAME.World.FriendUtils, which is
-- the single place that question is answered.
--
-- Helping pays the island's owner - the drops go to them - so this is the helper's side of the deal.
-- The reward is MINTED rather than taken: nothing leaves the owner's inventory.
--
-- PERSISTED PER DAY. Progress survives leaving, rejoining and a server restart; the day stamp is what
-- resets it.
--
-- It used to live only in memory, which was fine at a 25 target and wrong at 250: that is 11-18
-- minutes of helping, and losing it because a friend disconnected once is a bad deal for the player
-- who did the work.
--
-- Stored under GameStore key "Friendship":
--   Day   number   the SyncedTime day this progress belongs to
--   Bars  table    ["<ownerUserId>"] = { Count = n, Claimed = bool }
--
-- Keyed by USER ID as a STRING, not by Player instance: an instance is meaningless across a rejoin,
-- and datastores turn numeric keys into strings anyway - doing it here keeps the shape identical
-- before and after a save.
--
-- API:
--   FriendshipService.Start()
--   FriendshipService.NoteHelp(Helper, Owner)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local ServerFolder = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerFolder:WaitForChild("RIVET")
local SyncedTime = require(RivetFolder:WaitForChild("Systems"):WaitForChild("SyncedTime"))
local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FriendshipConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("FriendshipConfig"))
local FriendUtils = require(Shared:WaitForChild("GAME"):WaitForChild("World"):WaitForChild("FriendUtils"))

local FriendshipService = {}

local IsStarted = false
local StoreKey = "Friendship"

-- The loaded profile per player, so a swing never hits the datastore.
local Cache = {}

local StateRemote = nil

local function InventoryService()
	local Game = ServerFolder:FindFirstChild("GAME")
	local Folder = Game and Game:FindFirstChild("Inventory")
	local Module = Folder and Folder:FindFirstChild("InventoryService")
	return Module and require(Module) or nil
end

-- Repairs rather than rejects, so a profile saved before this existed still loads.
--
-- THE DAY STAMP IS THE RESET. A stored day that is not today means every bar in it belongs to
-- yesterday, so they go wholesale rather than being aged one at a time.
local function Normalize(Data)
	local Today = SyncedTime.GetDay()

	if type(Data) ~= "table" or Data.Day ~= Today or type(Data.Bars) ~= "table" then
		return { Day = Today, Bars = {} }
	end

	return Data
end

local function Save(Player, Data)
	Cache[Player] = Data
	GameStore.Set(Player, StoreKey, Data)
end

local function Load(Player)
	local Data = Cache[Player]
	if not Data then
		-- 30 second timeout: an untimed Get returns nil before the profile has loaded, and caching that
		-- nil would hand a fresh bar to somebody who had already filled one today.
		Data = Normalize(GameStore.Get(Player, StoreKey, 30))
		Cache[Player] = Data
	end

	-- Re-checked on every read, not only on load: a session running across the rollover has to reset
	-- without the player rejoining.
	local Today = SyncedTime.GetDay()
	if Data.Day ~= Today then
		Data.Day = Today
		Data.Bars = {}
		Save(Player, Data)
	end

	return Data
end

local function GetEntry(Helper, OwnerId)
	local Data = Load(Helper)
	local Key = tostring(OwnerId)

	local Entry = Data.Bars[Key]
	if not Entry then
		Entry = { Count = 0, Claimed = false }
		Data.Bars[Key] = Entry
	end

	return Entry, Data
end

local function PushState(Helper, Owner, JustClaimed)
	if not StateRemote or not Helper.Parent then
		return
	end

	local Entry = GetEntry(Helper, Owner.UserId)
	-- The reward list rides along ONLY on the push that completes the bar, so the client can show the
	-- loot banner without keeping its own copy of what the reward is - and cannot show it twice.
	StateRemote:FireClient(Helper, Owner.UserId, Entry.Count,
		tonumber(FriendshipConfig.TargetNodes) or 250, Entry.Claimed,
		JustClaimed and FriendshipConfig.Reward or nil)
end

-- One node felled on somebody else's island.
--
-- Called from the resource system at the moment a node is FELLED, not on every swing: a tree takes
-- three hits and the meter measures what the owner actually got.
function FriendshipService.NoteHelp(Helper, Owner)
	if FriendshipConfig.Enabled == false then
		return
	end

	if typeof(Helper) ~= "Instance" or typeof(Owner) ~= "Instance" then
		return
	end

	-- Your own island is not helping.
	if Helper == Owner then
		return
	end

	-- FRIENDS ONLY (Marc, v3.9.30). It filled for ANY island owner before, friend or stranger, while
	-- being called the friendship meter and paying a reward for "helping a friend".
	--
	-- CHECKED HERE RATHER THAN AT THE CALL SITE, because this is the only function that can advance a
	-- bar and ResourceNodeService should not have to know the rule to call it correctly.
	if not FriendUtils.AreFriends(Helper, Owner.UserId) then
		return
	end

	local Entry, Data = GetEntry(Helper, Owner.UserId)
	if Entry.Claimed then
		-- Already filled today. The bar stays finished rather than rolling over into a second one, so
		-- one island cannot be farmed all day.
		return
	end

	local Target = tonumber(FriendshipConfig.TargetNodes) or 250
	Entry.Count += 1

	local JustClaimed = false
	if Entry.Count >= Target then
		Entry.Claimed = true
		JustClaimed = true

		-- MINTED, not moved. The owner is not charged for the help they received.
		local Inventory = InventoryService()
		if Inventory then
			pcall(Inventory.GrantRewards, Helper, FriendshipConfig.Reward, "Friendship")
		end
	end

	-- PERSISTED ON COMPLETION, and on a cadence otherwise.
	--
	-- Writing every single node would be 250 datastore writes for one bar. The count is held in the
	-- cache and flushed every tenth, so a crash costs at most nine nodes of progress rather than the
	-- whole bar - and the moment that actually matters, the claim, is always written immediately.
	if JustClaimed or (Entry.Count % 10) == 0 then
		Save(Helper, Data)
	end

	PushState(Helper, Owner, JustClaimed)
end

-- Drops the cache for a player who is STAYING, so the next read comes from the wiped profile.
--
-- MUST run AFTER the wipe, or it re-reads a profile that has not been cleared yet. Without this a
-- player who resets their data keeps yesterday's bars until they rejoin, because the cache outlives
-- the store.
function FriendshipService.ResetPlayer(Player)
	if typeof(Player) ~= "Instance" then
		return
	end

	Cache[Player] = nil
end

function FriendshipService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Friendship")
	StateRemote = Folder:WaitForChild("State")

	-- Clients ask when they arrive on an island, so a bar that was filled earlier in the session is
	-- drawn at its real value rather than starting from zero. Same reason the permission state is
	-- asked for rather than only pushed: a FireClient sent before the listener existed is lost.
	local Request = Folder:WaitForChild("Request", 10)
	if Request then
		Request.OnServerEvent:Connect(function(Player, OwnerId)
			local Owner = Players:GetPlayerByUserId(tonumber(OwnerId) or 0)
			if not Owner or Owner == Player then
				return
			end

			-- GATED THE SAME WAY NoteHelp IS, and it has to be, for two reasons. The client draws its bar
			-- from this push and hides it while it has no entry - so refusing here is what keeps the bar
			-- off a stranger's island, with no client change at all. And PushState reaches GetEntry,
			-- which CREATES the entry as a side effect: answering for a stranger would quietly write a
			-- zeroed bar for them into the asker's save, one per island they ever walked onto.
			if not FriendUtils.AreFriends(Player, Owner.UserId) then
				return
			end

			PushState(Player, Owner)
		end)
	end

	Players.PlayerRemoving:Connect(function(Player)
		-- Flushed on the way out, so the nine nodes the cadence above may not have written are not lost
		-- on a clean leave.
		local Data = Cache[Player]
		if Data then
			GameStore.Set(Player, StoreKey, Data)
		end

		Cache[Player] = nil
	end)
end

return FriendshipService
