-- FriendBoostConfig.luau
--
-- A speed boost for having FRIENDS in the server.
--
-- It counted ANY other player until v3.9.27, which is what Marc hit: a server full of strangers paid
-- exactly like a server full of friends, while the name, the badge and the friends icon all said
-- friends. FriendBoostService asks Player:IsFriendsWith now.
--
-- That also makes the boost do the job it is presumably for - it is a reason to press the Invite
-- button, which a plain headcount bonus was not.
--
-- SPEED, NOT RESOURCES. A 5% resource bonus would do literally nothing: almost every node yields ONE
-- material a hit and every multiplier in ResolveChop is floored, so 1 x 1.05 floors straight back to
-- 1. Processing intervals and worker stats are continuous, so a small multiplier lands exactly - which
-- is why every existing resource multiplier in the game is 2x or higher and this one is not a
-- resource multiplier at all.
--
-- Used by: Server.GAME.World.FriendBoostService

local FriendBoostConfig = {}

FriendBoostConfig.Enabled = true

-- Percent per FRIEND in the server, and the ceiling.
--
-- 5 / 10 / 15 / 20, capping at four friends. Deliberately well under Super Workers at 50%, so a free
-- boost never makes the pass feel wasted.
--
-- Worth knowing now that it is friends only: this is much harder to reach than it was, since it needs
-- four actual friends in one server rather than any four players. If it turns out to be unreachable
-- in practice, this is the number to raise - not the friendship check to remove.
FriendBoostConfig.PercentPerPlayer = 5
FriendBoostConfig.MaxPercent = 20

-- What it speeds up. Both are TIME values, so the multiplier divides an interval or multiplies a
-- speed - no rounding either way.
FriendBoostConfig.AffectsProcessing = true
FriendBoostConfig.AffectsWorkers = true

-- The badge on the boost strip. It shows the PERCENT rather than a countdown, because this boost has
-- no duration - it lasts as long as the people do.
FriendBoostConfig.BadgeKey = "FriendBoost"
FriendBoostConfig.BadgeIcon = "rbxassetid://131091192372443"

-- Stamped on the Player so the client can draw the badge and both services can read it without
-- another lookup. Player attributes replicate, so there is one number and everything reads it.
FriendBoostConfig.Attribute = "FriendBoostPercent"

return FriendBoostConfig
