-- RollStatsCache.lua
-- Client cache of global roll stat updates replicated from the server.
--
-- API:
--   local RollStatsCache = require(Client.RIVET.Progression.RollStatsCache)
--   RollStatsCache.Start()
--   RollStatsCache.Get(SkinName, Condition, HasKillTracker) -> number
--   RollStatsCache.GetAll() -> table
--
-- NOTES:
--   Data is driven by Communication.GAME.RollStats.Sync.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Communication = ReplicatedStorage:WaitForChild("Communication")

local RollStatsCache = {}

local Cache = {}
local IsStarted = false

local function DeepCopy(Value)
	if type(Value) ~= "table" then
		return Value
	end

	local Copy = {}
	for Key, NestedValue in pairs(Value) do
		Copy[Key] = DeepCopy(NestedValue)
	end

	return Copy
end

local function BuildKey(SkinName, Condition, HasKillTracker)
	return tostring(SkinName) .. "|" .. tostring(Condition) .. "|" .. tostring(HasKillTracker)
end

local function ResolveRollStatsRemote()
	local GameFolder = Communication:FindFirstChild("GAME")
	if not GameFolder then
		return nil
	end

	local RollStats = GameFolder:FindFirstChild("RollStats")
	if RollStats and RollStats:IsA("RemoteEvent") then
		return RollStats
	end
	if RollStats and RollStats:IsA("Folder") then
		local Sync = RollStats:FindFirstChild("Sync")
		if Sync and Sync:IsA("RemoteEvent") then
			return Sync
		end
	end

	return nil
end

function RollStatsCache.Start()
	if IsStarted then
		return
	end

	local RollStatsRemote = ResolveRollStatsRemote()
	if not RollStatsRemote then
		return
	end

	IsStarted = true
	RollStatsRemote.OnClientEvent:Connect(function(Action, A, B)
		if Action == "Full" and type(A) == "table" then
			Cache = DeepCopy(A)
			return
		end

		if Action == "Update" and type(A) == "string" and type(B) == "number" then
			Cache[A] = B
		end
	end)
end

function RollStatsCache.Get(SkinName, Condition, HasKillTracker)
	RollStatsCache.Start()
	return Cache[BuildKey(SkinName, Condition, HasKillTracker)] or 0
end

function RollStatsCache.GetAll()
	RollStatsCache.Start()
	return DeepCopy(Cache)
end

return RollStatsCache
