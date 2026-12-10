-- FriendshipConfig.luau
--
-- The daily friendship meter: help on a friend's island, fill the bar, get a reward.
--
-- WHY IT EXISTS. Helping pays the ISLAND OWNER - the drops go to them, not to the helper - so without
-- this there is nothing in it for the person swinging. The meter is the helper's side of the deal.
--
-- Used by: Server.GAME.World.FriendshipService, Client.GAME.UX.FriendshipController

local FriendshipConfig = {}

FriendshipConfig.Enabled = true

-- How many nodes you have to fell on ONE friend's island to fill their bar.
--
-- Counted per NODE FELLED rather than per swing, so a galaxy chain that takes three trees counts
-- three - the meter measures what the owner actually got, not how many times you clicked.
--
-- 250 is a real session's worth of helping rather than a couple of minutes, which is what makes the
-- reward mean something and stops a player hopping between islands topping up bars.
FriendshipConfig.TargetNodes = 250

-- PER FRIEND, PER DAY. One bar for each island you help on, all reset together on the day rollover.
--
-- Per friend rather than one shared bar, because a shared one would mean the second friend you helped
-- got nothing - and the whole point is to make helping several people worth doing.
FriendshipConfig.PerFriendPerDay = true

-- What the HELPER gets for filling one. Nothing is taken from the owner: this is minted, in exchange
-- for the labour they donated.
--
-- The cash is deliberately SMALL against the effort - 250 nodes is 11-18 minutes by hand - because
-- the meter is bounded at one fill per friend per day, and a big cash reward would make it an income
-- source that scales with how many friends you have rather than with how you play. 1,500 reads as a
-- thank-you; the potions are the part actually worth having.
FriendshipConfig.Reward = {
	{ Type = "Item", Name = "ResourcePotion3", Amount = 1 },
	{ Type = "Item", Name = "LuckyButton", Amount = 2 },
	{ Type = "Currency", Name = "Cash", Amount = 1500 },
}

-- Shown on the bar while it is filling and when it is done.
FriendshipConfig.Title = "Helping %s"
FriendshipConfig.DoneTitle = "Thanks for helping!"
FriendshipConfig.Label = "%d / %d"
FriendshipConfig.DoneLabel = "Reward claimed!"

-- The heading on the loot banner when the bar completes, and how long it stays up.
--
-- It says when to come back rather than just naming the reward: the meter resets on the day rollover,
-- and a player who does not know that has no reason to return tomorrow.
FriendshipConfig.LootTitle = "Help out in 24 hours for more rewards!"
FriendshipConfig.LootSeconds = 5

-- Fireworks round the player when the bar completes, the same ring the rewards menu uses. Filling a
-- bar for somebody else is the biggest thing a helper does, and it should look like it.
FriendshipConfig.Fireworks = true

-- How long the finished bar stays up before it fades, so the completion is seen rather than the bar
-- simply vanishing on the last swing.
FriendshipConfig.DoneSeconds = 4

-- The bar only exists while you are ON a friend's island. Off it, there is nothing to fill.
FriendshipConfig.HideDelaySeconds = 0.5

return FriendshipConfig
