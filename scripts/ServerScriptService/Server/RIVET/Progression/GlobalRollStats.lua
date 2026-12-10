-- GlobalRollStats.lua
-- Batches global cosmetic roll counts into a standalone datastore.

local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Communication = ReplicatedStorage:WaitForChild("Communication")
local SyncRollStatsRemote = Communication:WaitForChild("GAME"):WaitForChild("RollStats"):WaitForChild("Sync")
local RollStore = DataStoreService:GetDataStore("GlobalRollStats")

local GlobalRollStats = {}

local FlushInterval = 120
local MaxRetries = 5
local BaseRetryDelay = 1

local PendingCounts = {}
local PendingLock = false
local ReplicatedCache = {}

local function BuildKey(SkinName, Condition, HasKillTracker)
	return SkinName .. "|" .. tostring(Condition) .. "|" .. tostring(HasKillTracker)
end

local function UpdateAsyncWithRetry(Key, Increment)
	for Attempt = 1, MaxRetries do
		local Ok = pcall(function()
			RollStore:UpdateAsync(Key, function(OldValue)
				local NewValue = (OldValue or 0) + Increment
				ReplicatedCache[Key] = NewValue
				return NewValue
			end)
		end)
		if Ok then
			return true
		end
		if Attempt < MaxRetries then
			task.wait(BaseRetryDelay * (2 ^ (Attempt - 1)))
		end
	end

	return false
end

function GlobalRollStats.RecordRoll(SkinName, Condition, HasKillTracker)
	local Key = BuildKey(SkinName, Condition, HasKillTracker)
	PendingCounts[Key] = (PendingCounts[Key] or 0) + 1
	ReplicatedCache[Key] = (ReplicatedCache[Key] or 0) + 1
	SyncRollStatsRemote:FireAllClients("Update", Key, ReplicatedCache[Key])
end

local function FlushPending()
	if PendingLock then
		return
	end
	PendingLock = true

	local Snapshot = PendingCounts
	PendingCounts = {}

	for Key, Count in pairs(Snapshot) do
		if Count > 0 then
			UpdateAsyncWithRetry(Key, Count)
		end
	end

	SyncRollStatsRemote:FireAllClients("Full", ReplicatedCache)

	PendingLock = false
end

function GlobalRollStats.GetRollCount(SkinName, Condition, HasKillTracker)
	return ReplicatedCache[BuildKey(SkinName, Condition, HasKillTracker)] or 0
end

function GlobalRollStats.Start()
	Players.PlayerAdded:Connect(function(Player)
		task.defer(function()
			SyncRollStatsRemote:FireClient(Player, "Full", ReplicatedCache)
		end)
	end)

	task.spawn(function()
		while true do
			task.wait(FlushInterval)
			FlushPending()
		end
	end)

	game:BindToClose(function()
		FlushPending()
	end)
end

return GlobalRollStats
