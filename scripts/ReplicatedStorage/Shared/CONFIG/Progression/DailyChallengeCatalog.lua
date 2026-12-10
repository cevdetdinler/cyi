-- DailyChallengeCatalog.lua
-- Per-game daily challenge definitions and helpers.
--
-- Each challenge needs:
--   Id
--   Type
--   Goal
--   Reward
--
-- BuildRandomEntries() keeps one challenge per type when possible so the
-- same type is not repeated across one day's set.

local DailyChallengeCatalog = {}

DailyChallengeCatalog.Definitions = {}

local function GetChallenge(ChallengeId)
	if type(ChallengeId) ~= "string" then
		return nil
	end

	return DailyChallengeCatalog.Definitions[ChallengeId]
end

local function BuildRandomEntries(RandomObject, Count)
	local EntryRandom = RandomObject or Random.new()
	local TargetCount = math.max(0, math.floor(tonumber(Count) or 0))
	if TargetCount <= 0 then
		return {}
	end

	local Pool = {}
	for ChallengeId, Challenge in pairs(DailyChallengeCatalog.Definitions) do
		if type(Challenge) == "table" and type(Challenge.Type) == "string" then
			table.insert(Pool, {
				Id = ChallengeId,
				Type = Challenge.Type,
			})
		end
	end

	local Results = {}
	local UsedTypes = {}

	while #Pool > 0 and #Results < TargetCount do
		local Index = EntryRandom:NextInteger(1, #Pool)
		local Entry = Pool[Index]
		table.remove(Pool, Index)

		if UsedTypes[Entry.Type] then
			continue
		end

		UsedTypes[Entry.Type] = true
		table.insert(Results, {
			Id = Entry.Id,
			Progress = 0,
			Claimed = false,
		})
	end

	return Results
end

DailyChallengeCatalog.GetChallenge = GetChallenge
DailyChallengeCatalog.BuildRandomEntries = BuildRandomEntries

return DailyChallengeCatalog
