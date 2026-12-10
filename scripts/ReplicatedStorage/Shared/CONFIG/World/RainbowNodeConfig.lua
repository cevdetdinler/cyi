-- RainbowNodeConfig.luau
-- Rainbow resources: the RainbowResources gamepass perk.
--
-- A node rolls for this when it appears - on join, when a plot is bought, and on every regrow - and a
-- rainbow one is worth more when felled. The look is the gold tree's, except Neon and cycling hue
-- instead of a flat gold.
--
-- Driven off an IsRainbow attribute the server stamps, exactly as gilding uses IsGold, so every player
-- in the server sees the same nodes rainbow and the client owns none of the decision.

local RainbowNodeConfig = {}

RainbowNodeConfig.Enabled = true

-- The gamepass this belongs to, by its MarketInfo name.
RainbowNodeConfig.PassName = "RainbowResources"

-- THE ROLL, on every appearance: spawn, plot unlock, and regrow.
--
-- OWNERS OF THE GAMEPASS ONLY. A non-owner's island never rolls at all, so a rainbow node is not
-- something they can see and fail to benefit from - it simply is not there.
--
-- 2%, down from 5%. At five, a node regrowing every twelve seconds refilled the island's twelve almost
-- as fast as they could be chopped, so the cap was the thing deciding how many there were rather than
-- the luck - which made them feel routine rather than rare.
RainbowNodeConfig.Chance = 0.02

-- NEVER BOTH RAINBOW AND GOLD.
--
-- The Gold Farmer skips rainbow nodes rather than gilding over them: gold pays 2x and rainbow pays 5x,
-- so gilding one would be the farmer quietly devaluing the rarest thing on the island. The roll below
-- likewise passes over anything already gilded.
RainbowNodeConfig.SkipGold = true

-- HOW MANY AT ONCE, per player's island.
--
-- The cap is what stops a long session turning the whole plot rainbow: without it a 5% roll on every
-- regrow accumulates, because rainbow nodes are not consumed any faster than ordinary ones.
RainbowNodeConfig.MaxAtOnce = 9

-- THE LOOK.
--
-- Neon, so it reads as lit rather than painted - the gold tree uses SmoothPlastic, and the difference
-- is what stops the two being confused at a distance.
RainbowNodeConfig.Material = Enum.Material.Neon

-- Seconds for a full trip around the wheel. Slow on purpose: a fast cycle on a dozen trees at once
-- reads as flickering rather than as a colour shift.
RainbowNodeConfig.CycleSeconds = 6

-- EVERY RAINBOW NODE IN A SERVER SHARES ONE CLOCK, so they cycle together rather than each starting
-- from wherever it happened to be stamped. A dozen trees drifting out of phase looks like a bug.
RainbowNodeConfig.Synchronised = true

-- How saturated and bright the cycle runs. Full saturation on Neon is very loud, so this is pulled
-- back a little.
RainbowNodeConfig.Saturation = 0.85
RainbowNodeConfig.Brightness = 1

-- HOW MANY ARE THERE THE MOMENT YOU JOIN.
--
-- Rolling every node on the island at 5% the instant the plot builds would hand a big island most of
-- its twelve immediately, and a player who arrives to a finished set never sees one APPEAR. Capping the
-- first pass to a handful keeps the rest as something that turns up while they play.
--
-- A range rather than a number, rolled per player, so two islands do not start identically.
RainbowNodeConfig.InitialMin = 3
RainbowNodeConfig.InitialMax = 5

-- How long after the plot builds counts as "the first pass". Anything rolled inside this window is held
-- to the initial cap; after it the full MaxAtOnce applies and regrows fill the island up.
RainbowNodeConfig.InitialWindowSeconds = 20

-- SPARKLES, so a rainbow node reads at a distance rather than only when you are looking at it.
--
-- THE GOLD TREE'S OWN EMITTER, cloned from Assets.GAME.GoldTreeReference and recoloured each frame.
-- It is hand-authored - star texture, a proper size curve, a soft 20-degree spread - and a from-scratch
-- emitter does not look like it. Only the colour and the rate are overridden here.
RainbowNodeConfig.Sparkles = true

-- The one property worth overriding on the clone. The gold emitter's own rate is tuned for a single
-- gilded tree at a time; nine rainbow ones at once is a different picture. nil keeps the reference's.
RainbowNodeConfig.SparkleRate = 14

-- What felling one is worth, against the node's normal yield. Gold is 2.
RainbowNodeConfig.MaterialMultiplier = 5

-- The colour at a point in the cycle, 0 to 1.
function RainbowNodeConfig.ColorAt(Alpha)
	local Hue = (tonumber(Alpha) or 0) % 1
	return Color3.fromHSV(
		Hue,
		math.clamp(tonumber(RainbowNodeConfig.Saturation) or 0.85, 0, 1),
		math.clamp(tonumber(RainbowNodeConfig.Brightness) or 1, 0, 1)
	)
end

return RainbowNodeConfig
