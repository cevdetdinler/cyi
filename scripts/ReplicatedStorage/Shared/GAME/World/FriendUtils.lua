-- FriendUtils.luau
--
-- "Are these two players friends?" - asked in ONE place, by everything that needs to know.
--
-- WHY THIS IS A MODULE AND NOT A LOCAL FUNCTION. Three systems now turn on this question: the friend
-- boost, the helping-out meter, and the meter's request path. The first version had its own copy
-- inside FriendBoostService, and v3.9.28 had just finished fixing a bug whose entire cause was one
-- rule written out twice in two places that drifted apart. Writing it a second time here would have
-- been the same mistake with the ink still wet.
--
-- IsFriendsWith IS A WEB CALL. It yields, it can fail, and the callers ask on join, on leave, on every
-- felled node and on every island a player walks onto - so answers are cached.
--
-- CACHED PER PAIR, under a key built from both ids in a fixed order, so A-asking-about-B and
-- B-asking-about-A share one answer and one request.
--
-- A FAILED CALL IS NOT CACHED. A dropped request is not evidence that two people are strangers, and
-- storing false would make one bad moment permanent for the rest of the session.
--
-- Friendship changing mid-session is deliberately not chased: the cost of missing it is a boost or a
-- bar that is right again next server, and the cost of not caching is a burst of web calls every time
-- anybody joins.
--
-- Works on the server and on the client. On the client, pass LocalPlayer as the asker.
--
-- API:
--   FriendUtils.AreFriends(Player, OtherUserId) -> boolean
--   FriendUtils.Forget(UserId)                  -- drop a leaver's cached pairs

local FriendUtils = {}

local Cache = {}

local function PairKey(A, B)
	local Low, High = A, B
	if Low > High then
		Low, High = High, Low
	end

	return Low .. ":" .. High
end

function FriendUtils.AreFriends(Player, OtherUserId)
	if typeof(Player) ~= "Instance" then
		return false
	end

	OtherUserId = tonumber(OtherUserId)
	if not OtherUserId or OtherUserId <= 0 then
		return false
	end

	-- Nobody is their own friend, and no caller means it that way.
	if OtherUserId == Player.UserId then
		return false
	end

	local Key = PairKey(Player.UserId, OtherUserId)
	local Cached = Cache[Key]
	if Cached ~= nil then
		return Cached
	end

	local Ok, Result = pcall(function()
		return Player:IsFriendsWith(OtherUserId)
	end)
	if not Ok then
		return false
	end

	Cache[Key] = Result == true
	return Result == true
end

-- Drops every pair involving this user, so a long-lived server does not hold answers about people who
-- left hours ago. Cheap: the table is one entry per pair that has actually been asked about.
function FriendUtils.Forget(UserId)
	UserId = tonumber(UserId)
	if not UserId then
		return
	end

	local Needle = tostring(UserId)
	for Key in pairs(Cache) do
		local Low, High = Key:match("^(%d+):(%d+)$")
		if Low == Needle or High == Needle then
			Cache[Key] = nil
		end
	end
end

return FriendUtils
