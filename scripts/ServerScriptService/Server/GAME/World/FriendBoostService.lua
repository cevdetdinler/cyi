-- FriendBoostService.luau
--
-- Stamps every player with the speed boost they get for having FRIENDS in the server.
--
-- IT USED TO COUNT ANYONE (Marc, v3.9.27: "i'm in a server with no friends but it still shows 5%
-- friend boost"). The count was #Players:GetPlayers() - 1, so a lobby of strangers paid exactly like a
-- lobby of friends while every label - the name, the badge, the friends icon - promised friends. Now
-- it asks.
--
-- THE NUMBER IS PER PLAYER NOW, NOT PER SERVER. Headcount was the same for everybody, so one value
-- could be stamped on all of them; friendship is not symmetric across a room - three players can be
-- one person's two friends and another's none - so each is counted separately.
--
-- ONE NUMBER, ON THE PLAYER. Player attributes replicate, so the client reads the same value to draw
-- its badge that the processing and worker services read to apply it - there is no second copy to
-- fall out of step, and no remote.
--
-- API:
--   FriendBoostService.Start()
--   FriendBoostService.GetMultiplier(Player) -> number

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FriendBoostConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("FriendBoostConfig"))
local FriendUtils = require(Shared:WaitForChild("GAME"):WaitForChild("World"):WaitForChild("FriendUtils"))

local FriendBoostService = {}

local IsStarted = false

-- How many of this player's friends are in the server right now.
--
-- THE FRIENDSHIP QUESTION ITSELF LIVES IN FriendUtils, not here. It started as a private copy in this
-- file and moved out the moment the helping-out meter needed the same answer (v3.9.30) - two copies of
-- one rule is exactly what made the magic tree unbreakable in v3.9.28, and it is not a mistake worth
-- making twice in three versions. The caching and the failure handling live there too.
local function CountFriends(Player)
	local Count = 0
	for _, Other in ipairs(Players:GetPlayers()) do
		if Other ~= Player and FriendUtils.AreFriends(Player, Other.UserId) then
			Count += 1
		end
	end

	return Count
end

local function StampPlayer(Player)
	local Attribute = FriendBoostConfig.Attribute or "FriendBoostPercent"

	local Value = 0
	if FriendBoostConfig.Enabled ~= false then
		local Per = tonumber(FriendBoostConfig.PercentPerPlayer) or 5
		local Max = tonumber(FriendBoostConfig.MaxPercent) or 20
		Value = math.min(CountFriends(Player) * Per, Max)
	end

	-- CountFriends yields on any pair it has not cached, so the player can have left while it ran.
	if not Player.Parent then
		return
	end

	-- Written only when it changed: an attribute write replicates, and rewriting the same number on
	-- every player on every join is traffic for nothing.
	if Player:GetAttribute(Attribute) ~= Value then
		Player:SetAttribute(Attribute, Value)
	end
end

-- Everyone is restamped together, because one player arriving or leaving changes the count for each of
-- THEIR friends, not just for themselves.
--
-- SPAWNED PER PLAYER rather than looped through, because StampPlayer yields on any pair it has not
-- cached - a serial loop would make each player wait on every player ahead of them, on the join path.
local function Restamp()
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(StampPlayer, Player)
	end
end

-- What to multiply a speed by, or divide an interval by.
--
-- Read from the ATTRIBUTE rather than recounting, so a caller can never disagree with what the player
-- was told - the badge and the effect are the same number by construction.
function FriendBoostService.GetMultiplier(Player)
	if typeof(Player) ~= "Instance" or FriendBoostConfig.Enabled == false then
		return 1
	end

	local Value = tonumber(Player:GetAttribute(FriendBoostConfig.Attribute or "FriendBoostPercent")) or 0
	return 1 + math.max(Value, 0) / 100
end

function FriendBoostService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	Players.PlayerAdded:Connect(Restamp)

	-- Deferred on the way out, because the leaving player is still in GetPlayers when this fires and
	-- the count would be one too high.
	Players.PlayerRemoving:Connect(function(Player)
		FriendUtils.Forget(Player.UserId)
		task.defer(Restamp)
	end)

	Restamp()
end

return FriendBoostService
