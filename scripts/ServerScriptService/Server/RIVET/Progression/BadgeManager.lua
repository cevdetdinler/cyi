-- BadgeManager.lua
-- Thin badge-award helper with a small per-player cache.

local BadgeModule = {}

local BadgeService = game:GetService("BadgeService")
local Players = game:GetService("Players")

local Cache = {}

function BadgeModule.Give(Player, BadgeId)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return
	end
	if type(BadgeId) ~= "number" or BadgeId <= 0 then
		return
	end
	task.spawn(function()
		if not Player:IsDescendantOf(Players) then
			return
		end
		pcall(function()
			if not Cache[Player] then
				Cache[Player] = {}
			end
			if Cache[Player][BadgeId] then
				return
			end
			Cache[Player][BadgeId] = true
			if not BadgeService:UserHasBadgeAsync(Player.UserId, BadgeId) then
				BadgeService:AwardBadge(Player.UserId, BadgeId)
			end
		end)
	end)
end

Players.PlayerRemoving:Connect(function(Player)
	Cache[Player] = nil
end)

return BadgeModule
