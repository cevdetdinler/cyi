-- SuperWorkersConfig.luau
--
-- The Super Workers gamepass: every worker the player owns moves and swings at double rate.
--
-- Used by: Server.GAME.Workers.WorkerService

local SuperWorkersConfig = {}

SuperWorkersConfig.Enabled = true

-- The MarketInfo.Passes key. Ownership is asked of PurchaseManager, never trusted from a client.
SuperWorkersConfig.PassName = "SuperWorkers"

-- Applied to whatever the worker's LEVEL already gives rather than replacing it. Upgrading still
-- matters after buying, and the pass is worth more the more you have invested.
--
-- 1.5 rather than a flat double. Doubling both stats compounds - a worker's cycle is walk plus chop,
-- so halving both roughly quartered the time per tree - and a level 5 pair at 32 walk and 0.5 swing
-- outran the plot's ability to regrow. This is still a large buff without emptying an island.
SuperWorkersConfig.WalkSpeedMultiplier = 1.5
SuperWorkersConfig.ChopSpeedMultiplier = 1.5

-- A FLOOR, so a brand new player notices immediately.
--
-- This is the part NOT to nerf. The multipliers are what make a maxed pair absurd; the floor is what
-- makes the pass feel bought at all on a level 1 worker, and it is capped by definition - it cannot
-- push anyone past it.
--
-- The floor never SLOWS anything: it lifts a worker up to it and leaves a faster one alone.
SuperWorkersConfig.MinWalkSpeed = 12
SuperWorkersConfig.MaxChopInterval = 1.6

-- Applies to every worker the player owns, including the free Lumberjack - so the pass is worth
-- something the moment it is bought rather than only once somebody has hired.
SuperWorkersConfig.IncludeFreeWorker = true

-- The badge colours for a super worker, so the buff is visible on the rig itself rather than only in
-- how fast it moves. Gold on the level text, matching the game's other "this is premium" cue.
SuperWorkersConfig.BadgeStrokeColor = Color3.fromRGB(120, 74, 0)
SuperWorkersConfig.BadgeTextColor = Color3.fromRGB(255, 214, 66)

-- Suffixed onto the level label - "Lvl. 3" becomes "Lvl. 3+". Short on purpose: the badge is small and
-- read at a glance from across a plot.
SuperWorkersConfig.BadgeSuffix = "+"

return SuperWorkersConfig
