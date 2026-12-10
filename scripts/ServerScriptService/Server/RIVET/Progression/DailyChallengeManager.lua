-- DailyChallengeManager.lua
-- Owns saved daily challenge state, refreshes it by day, and grants rewards.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Communication = ReplicatedStorage:WaitForChild("Communication")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local RivetFolder = (script:FindFirstAncestor("Server") or ServerScriptService):WaitForChild("RIVET")

local FunnelAnalytics = require(RivetFolder:WaitForChild("Analytics"):WaitForChild("FunnelAnalytics"))
local SyncedTime = require(RivetFolder:WaitForChild("Systems"):WaitForChild("SyncedTime"))
local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local Timer = require(Shared:WaitForChild("RIVET"):WaitForChild("Timing"):WaitForChild("Timer"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local Wallet = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("Wallet"))
local DailyChallengeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("DailyChallengeCatalog"))

local DailyChallengeManager = {}

local SaveInterval = 2
local DayRefreshInterval = 1
local ChallengeCount = 3

local Cache = {}
local Dirty = {}
local LastKnownDay = nil
local ClaimRemote = Communication:WaitForChild("GAME"):WaitForChild("DailyChallenges"):WaitForChild("Claim")

local function GetCurrentDay()
	return SyncedTime.GetDay()
end

local function GetNextRefreshAt()
	return SyncedTime.GetTime() + SyncedTime.GetCalenderDayTimeRemaining()
end

local function BuildFreshDailyChallenges()
	return {
		Day = GetCurrentDay(),
		RefreshAt = GetNextRefreshAt(),
		Entries = DailyChallengeCatalog.BuildRandomEntries(Random.new(), ChallengeCount),
	}
end

local function HasAnyChallengeDefinitions()
	return next(DailyChallengeCatalog.Definitions) ~= nil
end

local function NormalizeEntry(Entry)
	if type(Entry) ~= "table" then
		return nil
	end

	local Challenge = DailyChallengeCatalog.GetChallenge(Entry.Id)
	if not Challenge then
		return nil
	end

	return {
		Id = Entry.Id,
		Progress = math.clamp(math.floor(tonumber(Entry.Progress) or 0), 0, math.floor(tonumber(Challenge.Goal) or 0)),
		Claimed = Entry.Claimed == true,
	}
end

local function BuildNormalizedDailyChallenges(DailyChallengesValue)
	local CurrentDay = GetCurrentDay()
	if type(DailyChallengesValue) ~= "table" or tonumber(DailyChallengesValue.Day) ~= CurrentDay then
		return BuildFreshDailyChallenges(), true
	end

	if type(DailyChallengesValue.Entries) ~= "table" then
		return BuildFreshDailyChallenges(), true
	end

	local Changed = false
	local NormalizedEntries = {}
	local UsedTypes = {}

	for _, Entry in ipairs(DailyChallengesValue.Entries) do
		local NormalizedEntry = NormalizeEntry(Entry)
		if not NormalizedEntry then
			continue
		end

		local Challenge = DailyChallengeCatalog.GetChallenge(NormalizedEntry.Id)
		if not Challenge or UsedTypes[Challenge.Type] then
			continue
		end

		UsedTypes[Challenge.Type] = true
		table.insert(NormalizedEntries, NormalizedEntry)
	end

	if #NormalizedEntries ~= ChallengeCount and HasAnyChallengeDefinitions() then
		return BuildFreshDailyChallenges(), true
	end

	local RefreshAt = tonumber(DailyChallengesValue.RefreshAt) or 0
	local CurrentRefreshAt = GetNextRefreshAt()
	if math.floor(RefreshAt) ~= math.floor(CurrentRefreshAt) then
		RefreshAt = CurrentRefreshAt
		Changed = true
	end

	return {
		Day = CurrentDay,
		RefreshAt = RefreshAt,
		Entries = NormalizedEntries,
	}, Changed
end

local function PushDailyChallenges(Player)
	local DailyChallengesValue = Cache[Player]
	if not DailyChallengesValue then
		return
	end

	GameStore.Set(Player, "DailyChallenges", DailyChallengesValue)
	Dirty[Player] = nil
end

local function EnsureDailyChallenges(Player)
	if not Player or Player.Parent ~= Players then
		return nil
	end

	local DailyChallengesValue = Cache[Player]
	if not DailyChallengesValue then
		DailyChallengesValue = GameStore.Get(Player, "DailyChallenges")
	end

	local NormalizedDailyChallenges, Changed = BuildNormalizedDailyChallenges(DailyChallengesValue)
	Cache[Player] = NormalizedDailyChallenges
	if Changed then
		PushDailyChallenges(Player)
	end

	return Cache[Player]
end

local function MarkDirty(Player)
	if Player and Player.Parent == Players then
		Dirty[Player] = true
	end
end

local function FireDailyChallengeCompletedToast(Player)
	ToastsService:SpawnNotification("Daily Challenge Completed", 3, Color3.fromRGB(255, 206, 76), Player)
end

local function AdvanceChallengeType(Player, ChallengeType, Amount)
	if not Player or type(ChallengeType) ~= "string" then
		return
	end

	local Increment = math.max(0, math.floor(tonumber(Amount) or 0))
	if Increment <= 0 then
		return
	end

	local DailyChallengesValue = EnsureDailyChallenges(Player)
	if not DailyChallengesValue then
		return
	end

	local Changed = false
	for _, Entry in ipairs(DailyChallengesValue.Entries) do
		local Challenge = DailyChallengeCatalog.GetChallenge(Entry.Id)
		if Challenge and Challenge.Type == ChallengeType and Entry.Claimed ~= true then
			local CurrentProgress = math.floor(tonumber(Entry.Progress) or 0)
			local Goal = math.floor(tonumber(Challenge.Goal) or 0)
			local WasComplete = CurrentProgress >= Goal
			local NewProgress = math.clamp(CurrentProgress + Increment, 0, Goal)
			if NewProgress ~= CurrentProgress then
				Entry.Progress = NewProgress
				Changed = true
				if not WasComplete and NewProgress >= Goal then
					FireDailyChallengeCompletedToast(Player)
				end
			end
		end
	end

	if Changed then
		MarkDirty(Player)
	end
end

local function RefreshAllPlayersIfNeeded()
	local CurrentDay = GetCurrentDay()
	if LastKnownDay == CurrentDay then
		return
	end

	LastKnownDay = CurrentDay
	for _, Player in ipairs(Players:GetPlayers()) do
		Cache[Player] = BuildFreshDailyChallenges()
		PushDailyChallenges(Player)
	end
end

function DailyChallengeManager.Flush(Player)
	if Dirty[Player] == true then
		PushDailyChallenges(Player)
	end
end

function DailyChallengeManager.AdvanceKillChallenges(Player, DamageType, IsHeadshot, IsNoScope, IsQuickScope)
	AdvanceChallengeType(Player, "Kills", 1)
	if DamageType == "hammer" then
		AdvanceChallengeType(Player, "HammerKills", 1)
	elseif DamageType == "grenade" then
		AdvanceChallengeType(Player, "GrenadeKills", 1)
	end

	if IsHeadshot then
		AdvanceChallengeType(Player, "Headshots", 1)
	end
	if IsNoScope then
		AdvanceChallengeType(Player, "NoScopeKills", 1)
	end
	if IsQuickScope then
		AdvanceChallengeType(Player, "QuickScopeKills", 1)
	end
end

function DailyChallengeManager.AdvanceShotsLanded(Player, Amount)
	AdvanceChallengeType(Player, "ShotsLanded", Amount)
end

function DailyChallengeManager.AdvanceStudsDestroyed(Player, Amount)
	AdvanceChallengeType(Player, "StudsDestroyed", Amount)
end

function DailyChallengeManager.AdvanceRoundsPlayed(Player)
	AdvanceChallengeType(Player, "RoundsPlayed", 1)
end

function DailyChallengeManager.AdvanceRoundsWon(Player)
	AdvanceChallengeType(Player, "RoundsWon", 1)
end

local function ClaimChallenge(Player, EntryIndex)
	local DailyChallengesValue = EnsureDailyChallenges(Player)
	if not DailyChallengesValue then
		return
	end

	local Index = math.floor(tonumber(EntryIndex) or 0)
	if Index < 1 or Index > #DailyChallengesValue.Entries then
		return
	end

	local Entry = DailyChallengesValue.Entries[Index]
	local Challenge = Entry and DailyChallengeCatalog.GetChallenge(Entry.Id)
	if not Entry or not Challenge then
		return
	end

	if Entry.Claimed == true or Entry.Progress < Challenge.Goal then
		return
	end

	Entry.Claimed = true
	PushDailyChallenges(Player)

	local Reward = math.max(0, math.floor(tonumber(Challenge.Reward) or 0))
	if Reward <= 0 then
		return
	end

	local NewBalance = Wallet.IncrementCurrency(Player, "Cash", Reward)
	FunnelAnalytics.Economy(Player, "Source", "Cash", Reward, NewBalance, "Gameplay", "DailyChallenge")
end

if ClaimRemote:IsA("RemoteEvent") then
	ClaimRemote.OnServerEvent:Connect(ClaimChallenge)
elseif ClaimRemote:IsA("RemoteFunction") then
	ClaimRemote.OnServerInvoke = function(Player, EntryIndex)
		ClaimChallenge(Player, EntryIndex)
	end
end

function DailyChallengeManager.Start()
	LastKnownDay = GetCurrentDay()

	for _, Player in ipairs(Players:GetPlayers()) do
		task.defer(EnsureDailyChallenges, Player)
	end

	Players.PlayerAdded:Connect(function(Player)
		task.defer(EnsureDailyChallenges, Player)
	end)

	Players.PlayerRemoving:Connect(function(Player)
		Cache[Player] = nil
		Dirty[Player] = nil
	end)

	Timer.New(SaveInterval):Connect(function()
		for Player, IsDirty in pairs(Dirty) do
			if IsDirty ~= true then
				continue
			end
			if Player.Parent ~= Players then
				Dirty[Player] = nil
				Cache[Player] = nil
				continue
			end
			DailyChallengeManager.Flush(Player)
		end
	end)

	Timer.New(DayRefreshInterval):Connect(RefreshAllPlayersIfNeeded)
end

return DailyChallengeManager
