-- FollowChestConfig.luau
-- The Follow Chest on plot 3,0: a one-time reward for following the developer.
--
-- NOT THE GROUP CHEST. That one is a permanent perk plus a daily claim, and its chest stays forever.
-- This is claimed ONCE, pays a fixed bundle, and the chest is gone for good.
--
-- THERE IS NO WAY TO VERIFY A FOLLOW. Roblox has no in-experience API for follower status, so this is
-- an honour system with a delay: the first press names who to follow and starts a timer, and the claim
-- only opens once that timer is up. It is a nudge, not a check - anyone can wait it out without
-- following - which is worth remembering before the rewards are made any bigger than they are.
--
-- Used by:
--   Server.GAME.Progression.FollowRewardService   the claim, the timer and the payout
--   Client.GAME.World.FollowChestController        the panel on the chest

local FollowChestConfig = {}

FollowChestConfig.Enabled = true

-- Where the chest lives.
FollowChestConfig.PlotCoords = "3,0"
FollowChestConfig.ChestName = "FollowChest"
FollowChestConfig.PanelName = "FollowPanel"

-- WHO TO FOLLOW, one of these, picked 50/50.
--
-- The choice is written to the profile the first time it is made, so a player who reads "Follow
-- BoxBloxes", leaves without claiming and comes back is not told to follow someone else. A prompt that
-- changes its mind reads as broken.
FollowChestConfig.Names = { "BoxBloxes", "yerboiBanana" }

-- HOW LONG AFTER THE FIRST PRESS the claim opens.
--
-- Measured from the press, not from joining, so the timer starts when the player has actually been
-- told who to follow. It survives leaving and rejoining, because it is a timestamp on the profile
-- rather than a countdown held in memory.
FollowChestConfig.WaitSeconds = 25

-- THE REWARD, fixed. No roll - what the panel promises is what lands.
FollowChestConfig.Rewards = {
	{ Type = "Item", Name = "PhoneAWorker", Amount = 2 },
	{ Type = "Item", Name = "StrengthPotion3", Amount = 1 },
	{ Type = "Item", Name = "ResourcePotion2", Amount = 1 },
}

-- How long the chest takes to fade out once claimed, before it is removed.
FollowChestConfig.FadeSeconds = 1.2

FollowChestConfig.LootTitle = "Thanks for following!"
FollowChestConfig.LootHoldSeconds = 5

-- Panel copy. %s is the name the player was given.
--
-- NOTHING HERE MENTIONS A WAIT. The panel names who to follow and the button says CLAIM, start to
-- finish - a visible countdown would tell the player that outlasting it is the whole requirement,
-- which is the opposite of sending them to the profile.
FollowChestConfig.Text = {
	Title = "FREE REWARD",
	Prompt = "Follow %s on Roblox for a free reward!",
	ButtonReady = "CLAIM",

	-- The toast on a press that is too early. Several, picked at random, so pressing repeatedly does
	-- not read as one canned line on a loop.
	Reminders = {
		"Make sure you follow %s!",
		"Go follow %s first!",
		"You need to follow %s to claim this!",
	},
}

FollowChestConfig.ReminderSeconds = 4

-- One of the reminder lines, filled in with the name.
function FollowChestConfig.GetReminder(Name, Generator)
	local Lines = FollowChestConfig.Text.Reminders
	if type(Lines) ~= "table" or #Lines == 0 then
		return string.format("Make sure you follow %s!", tostring(Name))
	end

	local Index = Generator and Generator:NextInteger(1, #Lines) or math.random(1, #Lines)
	return string.format(Lines[Index], tostring(Name))
end

-- Seconds left on the wait, or 0 when the claim is open. Nil when it has not been started.
function FollowChestConfig.GetWaitLeft(StartedAt, Now)
	local Started = tonumber(StartedAt) or 0
	if Started <= 0 then
		return nil
	end

	local Elapsed = (tonumber(Now) or os.time()) - Started

	-- A clock that went backwards must not park the reward forever.
	if Elapsed < 0 then
		return 0
	end

	return math.max(0, (tonumber(FollowChestConfig.WaitSeconds) or 25) - Elapsed)
end

-- Picks a name. Takes a Random so the SERVER owns the choice.
function FollowChestConfig.PickName(Generator)
	local Names = FollowChestConfig.Names
	if #Names == 0 then
		return nil
	end

	local Index = Generator and Generator:NextInteger(1, #Names) or math.random(1, #Names)
	return Names[Index]
end

return FollowChestConfig
