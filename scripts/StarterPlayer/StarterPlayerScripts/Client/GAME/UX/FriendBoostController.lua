-- FriendBoostController.luau
--
-- Draws the friend boost badge on the boost strip: the friends icon with the percentage on it, no
-- countdown, for as long as the player's FRIENDS are in the server.
--
-- ("other people" until v3.9.27, which is what the badge was actually being paid for. The counting
-- lives entirely in FriendBoostService; this only ever draws the attribute it is handed.)
--
-- READS THE PLAYER ATTRIBUTE the server stamps. There is no remote and no second copy of the number,
-- so the badge and the effect cannot disagree.
--
-- API:
--   FriendBoostController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FriendBoostConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("FriendBoostConfig"))

local FriendBoostController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local function Refresh()
	local Percent = tonumber(LocalPlayer:GetAttribute(FriendBoostConfig.Attribute or "FriendBoostPercent")) or 0

	local Ok, Powers = pcall(function()
		return require(script.Parent.Parent:WaitForChild("Powers"):WaitForChild("PowerController"))
	end)

	if not Ok or not Powers or not Powers.SetStaticBadge then
		return
	end

	-- Nothing at zero: a badge reading "0%" is worse than no badge, because it advertises a boost the
	-- player does not have.
	if Percent <= 0 then
		Powers.SetStaticBadge(FriendBoostConfig.BadgeKey or "FriendBoost", nil, nil)
		return
	end

	Powers.SetStaticBadge(
		FriendBoostConfig.BadgeKey or "FriendBoost",
		FriendBoostConfig.BadgeIcon,
		Percent .. "%")
end

function FriendBoostController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if FriendBoostConfig.Enabled == false then
		return
	end

	local Attribute = FriendBoostConfig.Attribute or "FriendBoostPercent"
	LocalPlayer:GetAttributeChangedSignal(Attribute):Connect(Refresh)

	-- Redrawn on respawn too: PowerController rebinds its strip against the fresh GameUI and clears
	-- every cell it was holding, so a badge that is never repainted would simply vanish on death.
	LocalPlayer.CharacterAdded:Connect(function()
		-- Deferred past the rebind, which happens on the same event.
		task.delay(1, Refresh)
	end)

	-- The attribute is usually stamped before this controller starts, so the first draw is a read
	-- rather than a wait for a change that already happened.
	task.defer(Refresh)
end

return FriendBoostController
