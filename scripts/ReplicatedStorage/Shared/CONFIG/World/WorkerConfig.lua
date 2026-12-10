-- WorkerConfig.luau
-- Data-only tunables for the Worker Hut: hired NPC workers that harvest the owner's island for them.
--
-- WORLD CONTRACT
--   Owning the HutCoords tile is what unlocks workers, AND it grants the first one free (HutFreeType).
--   Rigs are cloned from ReplicatedStorage.Assets.GAME.Workers.<type's RigAsset> and parented to a
--   runtime workspace.GAME.Plots.<Player>.<WorkersFolderName> folder - never into a Land tile, which is
--   treated as static authored geometry.
--
-- WORKER TYPES (v1.7.0)
--   Every worker has a TYPE, saved per worker, deciding its rig, its tool and which resources it may be
--   pointed at. WorkerConfig.Types below is the single source for all of it: the roster's sections, the
--   hire ladders, the configure panel's options and what the server will actually let a worker walk to.
--
-- PAYOUT (v1.8.0)
--   A worker's yield goes STRAIGHT INTO THE PLAYER'S INVENTORY, on the swing that earned it. There is
--   no carrying, no walk back, and no hut storage.
--
--   What this replaced: workers used to hold up to a CarryCapacity, walk home, deposit into a hut with
--   a StorageCapacity, and stop dead once it was full until the player came and stood on a collect pad.
--   All of it is gone - the carry counter, the 27-log pile that revealed as the hut filled, the collect
--   button, the Returning / Depositing / Full states.
--
--   The mechanism is a DELETION rather than new code: ResourceNodeService.ChopNode already granted to
--   the chopper's inventory unless it was handed a Sink, and the worker was the only caller passing
--   one. Dropping it is the entire change - the roll, the lucky double, the fruit, the first-time
--   unlock banner and the regrow were always shared.
--
--   WORTH KNOWING: nothing caps accumulation any more, and nothing asks the player to come back. The
--   full hut was the only thing that ever did.
--
-- See Server.GAME.Workers.WorkerService (authority) and Shared.GAME.Workers.WorkerUtils (helpers).

local WorkerConfig = {}

WorkerConfig.Enabled = true

-- The authored Worker Hut lives on this tile. Owning it is the gate for hiring.
WorkerConfig.HutCoords = "1,2"

-- Workers must never end up on their backs.
--
-- A rig has no client driving it, so once an R15 humanoid enters FallingDown or Ragdoll it usually
-- never recovers - it just lies there for the rest of the session while its job queue backs up.
-- Disabling the states outright is far more reliable than trying to detect and right them afterwards.
WorkerConfig.PreventFalling = true
-- A backstop for anything that gets them down regardless: if a rig is not upright for this long, it
-- is stood back up where it lies.
WorkerConfig.UprightCheckSeconds = 1
WorkerConfig.UprightDotThreshold = 0.4

-- What buying a worker upgrade looks and sounds like.
WorkerConfig.UpgradeSoundName = "WorkerUpgrade"
WorkerConfig.UpgradeSparkleCount = 24
-- Fireworks over the hut. Tuned like the axe station's, since an upgrade is an occasional moment
-- rather than something that repeats constantly.
WorkerConfig.FireworkCount = 3
WorkerConfig.FireworkSpreadStuds = 6
WorkerConfig.FireworkStaggerSeconds = 0.12
WorkerConfig.FireworkHeightVariance = 0.3
WorkerConfig.FireworkStartHeight = 1
WorkerConfig.FireworkLaunchStuds = 9
WorkerConfig.FireworkLaunchSeconds = 0.45
WorkerConfig.FireworkBurstSeconds = 0.25
WorkerConfig.FireworkFlySeconds = 0.5
-- Optional part authored inside that tile marking where workers spawn / stand idle. When it is
-- missing the tile pivot is used, which is the MIDDLE of the tile rather than the hut door - so
-- authoring this part is the recommended setup step, not a requirement.
WorkerConfig.HutSpawnPartName = "WorkerSpawn"

-- FALLBACKS for a type that omits RigAsset / ToolName. Types.<n>.RigAsset and .ToolName are what a
-- worker actually spawns with; these only catch a half-filled catalog entry.
WorkerConfig.WorkerAssetName = "Worker" -- ReplicatedStorage.Assets.GAME.Workers.<name>
WorkerConfig.WorkersFolderName = "Workers" -- runtime folder under workspace.GAME.Plots.<Player>
WorkerConfig.ToolName = "Axe" -- Assets.GAME.Tools.<name>; also picks the swing animation

-- ---------------------------------------------------------------------------------------------
-- Progression
-- ---------------------------------------------------------------------------------------------

-- Per TYPE, not per player: six Lumberjacks and six Miners is twelve workers. A type may override
-- either of these with its own MaxWorkers / HireCosts.
-- 5 -> 6 (v3.9.573 LIVE HOTFIX) [Marc: "add another worker for mining and wood"]; HireCosts gained the 6th price.
WorkerConfig.MaxWorkers = 6

-- How many Phone-A-Worker guests can be on the island at once.
--
-- Separate from MaxWorkers because guests do not occupy hire slots - they are extra hands on
-- top of the crew, and the phone refuses rather than silently doing nothing when full.
WorkerConfig.MaxTemporaryWorkers = 5
WorkerConfig.MaxLevel = 5

-- The type handed to the player free the moment they own the hut tile, so buying the hut is what puts
-- your first worker on the island rather than a menu visit. Granted ONCE - WorkerData.HutGranted
-- remembers it, so it cannot re-trigger on rejoin. "" = no free worker.
WorkerConfig.HutFreeType = "Lumberjack"

-- TEMP test mode, mirroring PlotExpansionConfig.FreePlotUnlocks: hiring and upgrading are free so
-- the system can be exercised before any Cash faucet is tuned. Set false to charge the costs
-- below, which stay authoritative either way.
WorkerConfig.FreeHiring = false

-- WORKERS ARE THE AUTOMATION CURVE (v3.8.47). Not a flat helper - a RAMP. A fresh worker is meant to
-- be visibly poor value: it trickles, and the player still does the chopping. By Mystical Forest a
-- levelled crew should be gathering most of the raw material on its own, so the second biome plays as
-- management rather than as more swinging.
--
-- The shape that produces, and the two halves that have to agree:
--   HIRING is cheap enough to fill both crews inside Grasslands (~99k for all ten).
--   LEVELLING is the long tail (~36k per worker, ~364k for all ten at level 5), so a player entering
--   the Forest has bodies but not yet the rates, and finishes the automation over the second biome.
-- Getting every worker to level 3 is about 123k all in, which is where "mostly automated" lands - the
-- top two levels are the flex, not the requirement.

WorkerConfig.HireCurrency = "Cash"
-- Cost of the Nth worker OF A TYPE: HireCosts[1] buys your first. Running off the end of the list means
-- the worker cannot be bought, so the list length is a second cap alongside MaxWorkers.
--
-- The hut's free worker occupies slot 1, so HireCosts[1] is never charged for a type that was granted
-- free - the first hire you pay for is HireCosts[2].
-- The 6th, 45,000 (v3.9.573), roughly doubles the 5th as the earlier steps do.
WorkerConfig.HireCosts = { 0, 1200, 4000, 12000, 22000, 45000 }
-- Cost to take ONE worker from level N to N + 1. Each worker levels on its own: upgrading the worker
-- whose panel is open raises that worker and nothing else.
--
-- Front-loaded cheap so the first two levels are an easy yes on every worker, then steep: 400 and 2,000
-- are pocket change by the time you own a crew, while 9,000 and 25,000 are decisions. That is what
-- makes level 3 the practical "my island runs itself" point and levels 4-5 the thing the second biome
-- is spent finishing.
WorkerConfig.UpgradeCosts = { 400, 1000, 6000, 19000 }

-- Per-level stats. ChopInterval is clamped up to ResourceNodeCatalog.Settings.HitDebounceSeconds at
-- runtime, so a too-fast value here is wasted rather than dropped hits.
--
-- THIN, AND KNOWINGLY SO (v1.8.0). CarryCapacity and StorageCapacity both died with the hut, so a level
-- now buys only walk speed and swing rate - roughly a 2x throughput gain from 1 to 5, all of it in
-- travel and cadence. Whatever replaces the progression the storage cap used to carry (a yield
-- multiplier, a second target slot, a rarity bonus) belongs here.
--
-- PACE NERF (v2.5.3). A worker's SWING is identical to the player's - same 1-3 roll, same 1-in-25
-- lucky double, same fruit on the felling hit - because ChopNode is one implementation and the worker
-- passes no Sink. So every hire is a second player who never stops, and MEASURED on the authored
-- island a crew of five ran:
--
--     level 1   321 Logs/min   (chopping 50%, walking 47%, idle 4%)
--     level 5   518 Logs/min   (chopping 33%, walking 60%, idle 6%)
--
-- At 1 Log -> 1 Plank -> 3 Cash that is 1,554 Cash a minute of pure idle income, and 82 trees felled a
-- minute off an island holding 57 of them.
--
-- Note WHERE the time goes: a level 1 crew splits evenly between swinging and walking, but a level 5
-- crew is TRAVEL-bound at 60% walking. Slowing only the swing would therefore barely touch the top
-- end, which is exactly the end that needed touching - so both knobs move.
--
-- WALKING SLOWER PARTLY PAYS FOR ITSELF, which is the thing worth knowing here. Dividing WalkSpeed by
-- 1.5 and multiplying ChopInterval by 1.5 should stretch the whole cycle by 1.5 and cut a clean third;
-- measured, it cut 18% at level 1 and 14% at level 5. The island is a BUFFER: a slower crew strips
-- fewer trees, so more are left standing near the hut, so the walk gets SHORTER. The walking share of
-- the cycle fell from 47% to 38% at level 1 - the rigs moved slower and still spent less of their time
-- travelling. Travel is self-correcting; swing time is not, because nothing about the world changes how
-- long a swing takes.
--
-- So the weight sits on ChopInterval (roughly 2.2x the pre-nerf values) with WalkSpeed carrying the
-- visible half. The top levels are stretched slightly harder than the bottom because a level 5 crew is
-- travel-bound and therefore resists the nerf most, which flattens the level 1 -> 5 swing gain from 2.0x
-- to 1.8x - a deliberate trade, and small next to what the pace change is worth.
--
-- WHERE IT LANDED, same island, same crew of five, same 60s windows:
--
--     level 1   321 -> 229 Logs/min   (-28.7%)
--     level 5   518 -> 374 Logs/min   (-27.8%)
--
-- Even across the curve, which is the point of stretching the top harder. Trees felled a minute at
-- level 5 went 82 -> 61, and idle time FELL (6.4% -> 4.2%) rather than rising - a slower crew searches
-- less, because it is not outrunning the regrow.
--
-- Anything that reads WalkSpeed adapts on its own: the Walk clip plays at speed/WalkAnimationBaseSpeed
-- so rigs step slower instead of moonwalking, and the stuck check is displacement-based (1 stud in 3s,
-- which 8 studs/sec clears many times over). TargetTimeoutSeconds is the one exception - see its note.
-- STRETCHED FOR THE AUTOMATION RAMP (v3.8.47). The curve above was nearly flat - 8 -> 13 studs/s and
-- 2.4s -> 1.35s, about 1.6x across four levels - which made a level 1 worker already most of a level 5
-- one. A crew of five out of the box ran 229 Logs/min, more than a player chopping by hand, so the
-- free hut worker was doing the game for you before you had paid for anything.
--
-- Now roughly 4x from bottom to top, taken from both knobs at once for the reason spelled out above -
-- a top-level crew is TRAVEL-bound, so speeding the swing alone barely moves it:
--   level 1   6 studs/s, 4.0s a swing   a trickle; you still chop, it just tops you up
--   level 3  10 studs/s, 2.2s           roughly where the old level 1 sat: a real second pair of hands
--   level 5  16 studs/s, 1.0s           faster than the player, which is the point of the endgame
--
-- ChopInterval is clamped up to ResourceNodeCatalog.Settings.HitDebounceSeconds (0.4), so 1.0 is well
-- inside what the node service will actually honour.
WorkerConfig.Levels = {
	[1] = { WalkSpeed = 6, ChopInterval = 4.0 },
	[2] = { WalkSpeed = 8, ChopInterval = 3.0 },
	[3] = { WalkSpeed = 10, ChopInterval = 2.2 },
	[4] = { WalkSpeed = 13, ChopInterval = 1.5 },
	[5] = { WalkSpeed = 16, ChopInterval = 1.0 },
}

-- ---------------------------------------------------------------------------------------------
-- Behaviour
-- ---------------------------------------------------------------------------------------------

WorkerConfig.WorkRadius = 0 -- studs from the hut a worker will range; 0 = the whole island
-- Workers ignore nodes on the plots the player STARTS with. Those tiles are the player's own patch:
-- at join they are the only land owned, and with WorkRadius covering the whole island a couple of
-- workers will otherwise keep the starting trees permanently felled, so the player walks up to stumps
-- and thinks chopping is broken. Set false to let workers roam every owned tile.
WorkerConfig.ExcludeStartingPlots = true
WorkerConfig.ChopStandOffset = 6 -- studs short of the trunk the worker stops at, so it does not walk into it
WorkerConfig.StepSeconds = 0.2 -- worker think tick

-- THE HIT LANDS WHEN THE AXE DOES (v3.9.263). WorkerSwing1 (rbxassetid://14976966717, 1.0s, arms and
-- torso only) winds up to 0.35s, strikes 0.37-0.48s and is back near rest by 0.65s - read off its
-- keyframes. The hit used to be applied the instant the swing STARTED, so every tree reacted half a
-- second before the axe reached it. Now it is applied SwingContactSeconds into the swing: a touch
-- before the visual strike, so the replication trip to clients lands it on the frame.
WorkerConfig.SwingContactSeconds = 0.42
-- After the FELLING hit the worker stands for this long - the strike's follow-through - and then walks
-- to its next tree. Long enough not to walk off mid-strike, short enough not to read as a pause.
WorkerConfig.FollowThroughSeconds = 0.12
WorkerConfig.RepathSeconds = 2 -- Humanoid:MoveTo self-cancels after 8s, so re-issue well inside that
-- Give up on a tree that is taking too long to reach. This is really a RANGE budget wearing a clock:
-- what it actually bounds is timeout x WalkSpeed studs of travel, so cutting walk speed without
-- raising it would quietly shrink how far across the island a worker can reach. At the old 12 studs/s
-- a level 1 worker could cover 240 studs inside it; the island runs to roughly 300 x 330 studs (30 per
-- tile) and a route over a ramp backtracks before it climbs, so that budget was already the binding
-- constraint on the far corners. 30s x 8 studs/s restores exactly the old 240 - this is holding reach
-- STILL, not extending it. Letting it shrink instead would re-open v1.8.4: reachable nodes abandoned,
-- cooled for NodeCooldownSeconds, and retried in a loop.
--
-- NOW THE MINIMUM, NOT THE BUDGET (v3.9.275) [Marc: "look into the 30 second idle thing"]. The warning
-- above came true: level 1 dropped to 6 studs/s (180 studs in 30s) and the island grew whole biomes, so
-- a miner sent from the hut to Autumn Heights copper (a 383-stud walk) gave up at 30s, went Idle, cooled
-- the rock, claimed the next one and started over - three tries and 81s to arrive. Each claim now gets
-- (route length / walk speed) x TargetTravelSlack + TargetTravelGraceSeconds, measured from the route
-- actually walked, never less than this and never more than TargetTimeoutMaxSeconds. Being WEDGED is
-- still StuckCheckSeconds' job (3s without moving), so a long budget never parks a stuck rig longer.
WorkerConfig.TargetTimeoutSeconds = 30
WorkerConfig.TargetTravelSlack = 1.5
WorkerConfig.TargetTravelGraceSeconds = 5
-- The circling-route guard: however often the route is recomputed, a claim ends by this.
WorkerConfig.TargetTimeoutMaxSeconds = 180
WorkerConfig.StuckCheckSeconds = 3 -- not moving for this long = abandon the target
-- Distance the worker must MOVE within StuckCheckSeconds - displacement, not distance closed to the
-- node. Closing-distance was the old rule and it punished the ramps: a route up one starts by walking
-- away, down to the foot of it, so a worker on a perfectly good detour looked identical to one wedged
-- against a wall and kept abandoning nodes it could reach (v1.8.4).
WorkerConfig.StuckProgressStuds = 1
WorkerConfig.NodeCooldownSeconds = 10 -- an abandoned node is skipped by every worker for this long

-- A NODE WITH NO ROUTE TO IT IS A DIFFERENT PROBLEM, and gets a much longer cooldown.
--
-- NodeCooldownSeconds above is for a node that was BUSY - blocked by another rig, or one the worker
-- made no progress toward. Ten seconds is right there, because the obstruction usually clears.
--
-- "PathfindingService found no route at all" does not clear. The node is across a terrace with no ramp
-- the player owns, or behind a sealed corridor. Cooling it for ten seconds meant the worker re-picked
-- the SAME unreachable node seconds later, because AcquireTarget takes the nearest by straight-line
-- distance and an unreachable node on the next terrace up is often the nearest thing there is. A miner
-- with only a handful of rocks owned could spend its whole life cycling through nodes it had already
-- proven it could not walk to, standing still between attempts.
--
-- Parking them for two minutes lets the reachable ones win, and is still short enough that buying the
-- ramp puts the node back in play without a rejoin.
WorkerConfig.UnreachableCooldownSeconds = 30 -- v3.9.217: matches the live place; the stranded reset (WorkerService) covers the long tail

-- SPREADING WORKERS OUT (v2.5.1)
-- Workers pointed at the SAME resource used to pick purely the nearest free node, so two of them
-- standing near each other took the two nearest trees - which are adjacent - and ended up inside one
-- another. Nothing was broken by it: ClaimedNodes already stops two workers sharing a trunk, and the
-- Workers collision group already stops them shoving each other. It is a LOOK, and it gets worse with
-- the crew, which caps at 5 PER TYPE and has two types live.
--
-- MEASURED on the authored island, nearest same-material neighbour: Logs 11.0 median (p25 9.1, p75
-- 13.5), Bamboo 11.1, Stone 12.6. So 16 clears a node's immediate neighbours and the pair beyond them.
-- Room is not the constraint - at 16 studs the island seats 29 Logs workers, 16 Stone and 12 Bamboo
-- pairwise apart, against a cap of 5 - so the full distance is what a worker gets in practice.
--
-- Bigger is NOT better: every extra stud is walked, and the point is that rigs read as separate, not
-- that they are flung to opposite ends of the island.
--
-- Only ever a PREFERENCE. AcquireTarget tries the full distance, then half, then none at all, so a
-- crowded patch gives up spacing one step at a time and no worker is ever left idle because its
-- colleagues reached the good trees first. Enabled = false is exactly the pre-2.5.1 behaviour.
WorkerConfig.WorkerSeparationEnabled = true
WorkerConfig.WorkerSeparationStuds = 40

-- PATHFINDING (v1.4.2). Workers used to walk in straight lines, which is what walked them off the
-- island: the hut tile and the tile holding the nearest tree are usually NOT in a straight line over
-- owned ground. Any plot that is not a solid rectangle - an L, or the common 0,0 + 1,0 + 1,1 + 1,2
-- route to the hut - has a direct route that cuts the corner across empty space, and a rig following it
-- steps off the edge and falls out of the world.
--
-- Every move now follows PathfindingService waypoints, and an UNREACHABLE target is treated as no
-- target at all (cooled down, another tree picked) rather than as a walk into the void. Set
-- Enabled = false to fall back to the old straight-line MoveTo.
-- Routes and route-following both live in Shared.GAME.Workers.PathAgent now (v3.6.0), which wears the
-- vendored SimplePath library's interface over a follower that does not brake at every waypoint. These
-- values are what this game hands it; see that module for what each one defends against.
WorkerConfig.Pathfinding = {
	Enabled = true,
	-- 2, AND THE STEP FROM 2 TO 2.5 IS EXPENSIVE. A wider agent makes the navmesh refuse gaps, and the
	-- refused gaps here are the ones between tiles and around scenery - so routes go the long way.
	-- MEASURED over 114 fixed tile-to-tile pairs, the same pairs at every radius:
	--   radius 1    8619 studs, mean detour 1.40x
	--   radius 1.5  8743 studs, 1.42x
	--   radius 2    8822 studs, 1.43x
	--   radius 2.5 10053 studs, 1.63x
	--   radius 3   11079 studs, 1.77x
	-- Identical reachability throughout (52 of 114 - the rest are pairs with no connection at all), so
	-- the only thing radius buys above 2 is walking. Below 2 buys almost nothing back (2%) while eating
	-- the clearance that keeps a rig from wedging: an R15 body is about 2 studs across, so radius 2 is
	-- one body width of margin and radius 1 is none. 2 is also Roblox's own default.
	-- And the feared trade-off did not appear: a tighter agent is allowed through gaps its BODY may not
	-- fit, so 2 was expected to wedge more often than 2.5. Measured over two matched 120s soaks with the
	-- same crew, counting commanded-but-stationary samples - radius 2: 7.3% wedged, 3270 studs walked;
	-- radius 2.5: 8.2% wedged, 3084 studs. Tighter was slightly BETTER on both, so nothing is being
	-- traded away here.
	AgentRadius = 2,
	AgentHeight = 5,
	-- Deliberately false: a jumping agent is allowed to path OFF a ledge, which is the exact behaviour
	-- being fixed here. PathAgent is also told JumpWhenStuck = false, because that is a SECOND way to
	-- make a rig jump and SimplePath turns it on by default.
	AgentCanJump = false,
	-- 4 studs, WHICH REVERSES v1.4.2 - and it reverses because the reason for v1.4.2 stopped existing.
	--
	-- Corner-only (math.huge) was right for the OLD follower: that issued one MoveTo per waypoint and
	-- waited for it to finish, and MoveTo ends by DECELERATING, so every waypoint was a brake and fewer
	-- waypoints meant fewer brakes. PathAgent (v3.6.0) re-targets continuously and never waits for
	-- arrival, so that cost is gone - leaving only corner-only's downside, which is long uncorrected
	-- legs. Audited over 18 routes: corner-only produces legs up to 85.9 studs with 51 of 154 over 20,
	-- each walked as a single straight line with no chance to correct; at spacing 4 the longest leg is
	-- 5.0 studs.
	--
	-- MEASURED, 120s each with 4 rigs - three corner-only soaks, two at spacing 4, one at spacing 3:
	--                        corner-only          spacing 4        spacing 3
	--   distance per rig     615 / 617 / 636      763 / 712        730
	--   mean trough speed    7.42 / 7.58 / 7.92   10.44 / 10.37    10.93
	--   hand-offs stopping   38% / 40% / 34%      17% / 18%        14%
	--   stalled windows      35.0%                35.4%            34.6%
	-- Monotonic: tighter spacing keeps improving cornering, and the stall rate never moves, so nothing
	-- is traded for it. 3 is shipped; 4 is Roblox's default and measures nearly the same.
	--
	-- IF YOU CHANGE THE FOLLOWER, RE-TEST THIS. The right spacing is a property of how the follower
	-- consumes waypoints, not of the island - which is the whole reason this value flipped.
	WaypointSpacing = 3,
	-- How close counts as "start on the next waypoint". PathAgent clamps this to at most 6 and to HALF
	-- THE SPACING, because a look-ahead approaching the spacing eats several waypoints in one frame and
	-- re-targets every tick - which stutters worse than braking did. That mistake has shipped once.
	--
	-- SO THIS NUMBER IS USUALLY NOT THE ONE IN EFFECT: at spacing 3 the clamp cuts it to 1.5, at
	-- spacing 4 to 2. Tightening the spacing tightens the look-ahead with it, which is worth knowing
	-- before blaming this value for anything - it does nothing at all below spacing 12.
	WaypointReachedStuds = 4,
	-- WHAT GROUND COSTS EXTRA TO WALK. Keys are PathfindingModifier LABELS (or Roblox material names);
	-- values multiply the cost of crossing that ground, so a rig prefers any cheaper way round.
	--
	-- A part is only affected if it carries a PathfindingModifier whose Label matches a key here. The
	-- authored DangerZone parts in Assets.GAME.Plot each have one; a zone without a modifier, or a label
	-- with no entry here, is simply invisible to pathfinding.
	--
	-- math.huge IS A HARD BLOCK, NOT JUST AN EXPENSIVE ONE, and that is the whole choice here. MEASURED
	-- with a zone grown to straddle the only corridor between two points:
	--     no Costs         Success, 55 studs
	--     DangerZone=1000  Success, 55 studs   - crosses, because there is no alternative
	--     DangerZone=inf   NoPath
	-- Infinity does not corrupt the search or throw; it cleanly makes the ground impassable. So a rig
	-- will NEVER set foot in a zone, which is the point - but if a zone ever seals the only route to a
	-- node, MoveAlongPath gets false, the brain reads "unreachable" and cools that node for
	-- NodeCooldownSeconds. Everything beyond a sealed corridor stops being worked, silently.
	-- Drop this to 1000 if you would rather a rig took a dangerous shortcut than stopped working.
	--
	-- 10 IS TOO WEAK to bother with: measured on the authored zones it changed nothing on one of them,
	-- the route crossing it exactly as if no cost existed at all.
	--
	-- AUTHORING NOTE - KEEP A ZONE AT LEAST ~8 STUDS ACROSS ITS THIN AXIS. Routing is exact: crossing a
	-- costed strip at seven points along its length leaked 0 of 7. But rigs still register INSIDE the
	-- one 4-stud-deep zone about 1% of the time, mean depth 1.0 stud and never more than 2.05 - which is
	-- exactly that strip's half-depth. The 15-stud and 17-stud zones never leak at all. The route goes
	-- tightly around, and a body 2 studs wide walking that boundary has nowhere to be: half of it is
	-- inside a strip only 4 studs deep. Make them thicker rather than trying to fix it in code.
	--
	-- AND COSTS GOVERN ROUTES, NOT DESTINATIONS. A node standing inside a zone is still a legal target -
	-- the worker brain picks targets without consulting the navmesh - so a rig will walk in and work it.
	-- Do not place a zone over a tree or rock and expect it to be left alone.
	--
	-- PassThrough on those modifiers must stay FALSE. True removes the part from the navmesh including
	-- as walkable floor - that is what broke v3.2.6.
	Costs = {
		DangerZone = math.huge,
	},
	RecomputeSeconds = 1.5, -- floor on how often one worker may rebuild a path
	DestinationMoveStuds = 6, -- rebuild only once the destination has drifted this far
	-- Humanoid:MoveTo gives up on its own after 8 seconds, and a corner-to-corner leg can be longer
	-- than that at walking pace, so the current order is refreshed on this beat. Re-issuing the SAME
	-- point costs nothing - the rig keeps walking without a hitch.
	ReissueSeconds = 2,
	-- The agent's own stuck check, which only STOPS the route so the next tick builds a fresh one.
	-- Giving up on a NODE is still StuckProgressStuds/StuckCheckSeconds below; these are set tighter so
	-- a wedged rig gets a new route before the brain writes the tree off.
	AgentStuckStuds = 2,
	AgentStuckSeconds = 3,
	-- Below this, a refused path means "already there" rather than "cannot get there". A route that ran
	-- out a stride short would otherwise ask for a new one from where the rig stands, get too few
	-- waypoints back, and cool down the tree it is standing next to.
	FinalApproachStuds = 8,

	-- TRIM REDUNDANT WAYPOINTS OUT OF A ROUTE ROBLOX HAS ALREADY RETURNED (v3.6.3).
	--
	-- ComputeAsync sometimes answers with a route that is simply not the short way. Measured on tile
	-- 1,5: a miner walked 213 studs to cover 63, and the excess was one out-and-back - 35 studs east
	-- along the terrace, a shuffle, then 23 studs back the way it came. The two ends of that excursion
	-- are 13 studs apart and the navmesh walks between them in 13. Ruled out first, by measurement:
	-- the terrace walls (all 13 off, no change), AgentRadius (0.5 through 2 identical) and
	-- WaypointSpacing (4, 8, 16 and math.huge all return the SAME route). It is the pathfinder, not
	-- the world and not the follower.
	--
	-- PathAgent string-pulls those out, accepting a shortcut ONLY where the ground under it is
	-- continuous and clear at body height. Its first version was not that careful and put a rig in the
	-- sea inside 90 seconds - see the module for what closed it. Turning this off restores exactly the
	-- route Roblox hands back.
	Shortcut = true,
}

-- Workers walk shoulder to shoulder between the hut and the same stand of trees, so left in the default
-- collision group they shove each other off course - and shove the PLAYER around too. Each rig's parts
-- go into the Workers group, player characters into PlayerCharacters, and those two are made
-- non-collidable with themselves and with each other. Ground and structures still collide normally,
-- which is why this needs real groups rather than CanCollide = false.
WorkerConfig.CollisionGroups = {
	Enabled = true,
	Workers = "Workers",
	PlayerCharacters = "PlayerCharacters",
	PassableScenery = "WorkerPassableScenery",
}

-- Scenery a worker walks THROUGH (v1.8.5; street lamps and stalactites added v1.8.6). Non-collidable
-- with the Workers group and with NOTHING else - the player still bumps into all of it exactly as before.
--
-- WHY: a worker stops ChopStandOffset studs from a node's CENTRE, and a rock is 6.6 studs across, so two
-- rocks standing close together leave a stand point in the gap between them that the navmesh calls
-- walkable and a humanoid cannot actually fit into. The rig wedged there and stayed until the stuck
-- check gave up on it - measured at 0.4 studs of movement in 2 seconds while being commanded 25 studs
-- sideways. Pathfinding cannot see this, because a navmesh has no notion of collision groups; it is the
-- same reason making the scenery passable does NOT make workers walk through trunks on the way to a
-- tree, since the route is still planned around them.
WorkerConfig.PassableScenery = {
	Enabled = true,
	-- Every resource node qualifies automatically - they are all trees or rocks - and the tag is the one
	-- thing guaranteed to be on all of them, including node types added later.
	NodeTagPrefix = "ResourceNode_",
	-- Decoration carries no tag, so it is matched by name. Model names are matched EXACTLY.
	--
	-- THE FOUR GAMEPASS SIGNS are in here for the same reason the rocks are: they stand on the ground
	-- workers walk, between the hut and the nodes, and a rig that barges into one stops dead against it
	-- or gets shoved off its route.
	--
	-- PASSABLE TO WORKERS ONLY. The scenery group still collides with player characters, with Default
	-- and with itself (see EnsureCollisionGroups), so a player cannot walk through a sign. The
	-- SurfaceGui button is unaffected either way - a click is a raycast, which answers to CanQuery, not
	-- to the collision group.
	ModelNames = {
		"Rock",
		"Rock1",
		"MossRock",
		"DarkMossRock",
		"MegaTree",
		"Streetlamp",
		"FasterWorkerSign",
		"GalaxyToolsSign",
		"PirateBoatSign",
		"DoubleProcessorSign",
	},
	-- Loose scenery parts that are not under one of those models. Matched as a PREFIX of the part name,
	-- which keeps the mesh variants (_Plane, _Plane.009, _Plane.012) covered without listing every one.
	--
	-- PREFIXES, deliberately not substrings, and kept as SPECIFIC as the asset naming allows. The live
	-- hazard is Meshes/cool9rr: .001 is the bulb on top of a street lamp, but .002 is 22 fence planks up
	-- to 16 studs long belonging to something else entirely, so a "Meshes/cool9rr" prefix would quietly
	-- make a fence walk-through. Left out on purpose - see the note under street lamps below.
	PartNamePrefixes = {
		"Meshes/newrocks43",
		"Meshes/rocky",
		"Meshes/mega_tree6",
		"Meshes/TREE_BARK",
		"Meshes/leaves34d",
		-- Street lamps (v1.8.6): all 75 parts - post, arm, base and torus - carry this prefix, so the
		-- whole lamp is passable at every height a worker occupies. The only lamp pieces NOT covered are
		-- the cool9rr_Plane.001 bulbs, which sit on top of a 10.8-stud post and cannot block anything
		-- walking underneath; 15 of the 18 in the place are lamp bulbs and 3 belong to another prop
		-- 77 studs away, which is not a trade worth making for a part nothing can touch.
		"Meshes/street_lamp",
		-- Stalactites (v1.8.6): 14 parts, all three mesh variants, no ambiguity.
		"Meshes/stalactites3",
	},
}

-- Studs below the hut point that counts as "this worker has fallen off the world". Pathfinding cannot
-- cover a rig shoved off an edge by physics, or one standing on a tile at the moment it is replaced, so
-- a fallen worker is caught mid-air and put back at the hut WITH ITS LOAD instead of being retired and
-- respawned empty.
WorkerConfig.FallRecoveryStuds = 12
-- Locomotion animation. A worker counts as MOVING by its horizontal speed, NOT by
-- Humanoid.MoveDirection: an NPC walked by Humanoid:MoveTo reports MoveDirection 0 even while it is
-- travelling at full WalkSpeed, so reading that left every worker sliding around in its idle pose.
WorkerConfig.MoveAnimationThreshold = 0.5 -- studs/sec of horizontal speed that counts as walking
-- The rig's Walk clip is authored for this WalkSpeed. The track is played back at
-- (actual speed / this) so upgraded workers step faster instead of moonwalking.
WorkerConfig.WalkAnimationBaseSpeed = 16

-- ---------------------------------------------------------------------------------------------
-- The overhead badge
-- ---------------------------------------------------------------------------------------------

-- Every worker rig authors a BillboardGui over its head. It shipped as Timber 2's CARRY COUNTER,
-- reading "0 / 6", and with nothing left to carry it becomes the worker's ID badge instead: what level
-- it is, and what it is out there collecting.
--
-- Both halves were already in the authored asset - a TextLabel and an Icon that happened to be the Logs
-- image - so nothing new is built, only driven. The icon resolves through WorkerUtils.GetTargetIcon,
-- which reads ItemCatalog, so a miner shows the Stone image with no art added anywhere.
--
-- Written SERVER-side. The rig is server-owned, so the label replicates on its own and there is no
-- client controller for any of this - unlike the hut counter it replaces, which was a client write and
-- therefore always read as its authored placeholder from the server.
-- ONLY THE LUMBERJACK RIG SHIPS ONE. The other rigs came from different sources and carry their own
-- unrelated billboards instead - the miner has an "Overhead" name tag reading "OnlyTwentyCharacter's
-- Miner", others have quest-style "Objective" bubbles. So the badge is CLONED from SourceRigAsset onto
-- any rig that lacks one, which is what makes every worker type wear the same badge rather than only
-- lumberjacks. Cloned onto the runtime rig, never into the asset.
--
-- Any OTHER billboard on the rig's head is disabled rather than destroyed, so one badge is on show and
-- nothing authored is thrown away.
WorkerConfig.Overhead = {
	Enabled = true,
	BillboardName = "CountBBG",
	SourceRigAsset = "Worker",
	LabelName = "TextLabel",
	IconName = "Icon",
	Format = "Lvl. %d",
	HideOtherBillboards = true,
}

-- THE ORPHAN RIG WATCHDOG, in WorkerService.Start.
--
-- SpawnWorker parents the rig near the top and registers its Record on the last line, so anything
-- that yields in between leaves a model on the island with nothing behind it - unable to move, and
-- invisible to every other watchdog here, since they all iterate Runtime.Workers. The sweep reads the
-- parented MODEL instead and warns once per rig.
--
-- The grace has to clear a legitimate spawn, which is synchronous and takes a frame. 20s is far
-- beyond it and well under the six minutes players sat watching the PlayerOwnsPass hang.
WorkerConfig.OrphanRigGraceSeconds = 20
WorkerConfig.OrphanRigSweepSeconds = 30

WorkerConfig.SpawnSpacingStuds = 4 -- lateral gap between rigs spawned at the same hut point
-- Slots per ROW before the fan steps back and starts another (v2.5.1). One long line runs out of tile:
-- at 5 per row the widest column is 8 studs out, which is well inside ground the hut tile is known to
-- have, whereas a single line put slot 10 twenty studs out over nothing and collapsed it back onto an
-- occupied slot. A full crew is 10 (5 per type, two types live), so this is two rows.
WorkerConfig.SpawnRowSlots = 5
-- Only used when the tile has no authored HutSpawnPartName. A downward hit is accepted as open
-- GROUND only if it lands within this many studs of the tile floor - otherwise it is a structure,
-- and spawning there would drop the rig on the hut roof. Same rule the buy pads use.
WorkerConfig.OpenGroundRise = 3
WorkerConfig.SpawnSearchRadius = 11 -- studs from the tile centre the open-ground ring is tested at

-- ---------------------------------------------------------------------------------------------
-- WORKER TYPES
-- ---------------------------------------------------------------------------------------------

-- The catalog. Ordered, because this is also the order the roster's sections appear in.
--
-- Per entry:
--   Id            unique; what is SAVED on each worker, so renaming one orphans existing saves
--   Title         section heading in the menu
--   RigAsset      Assets.GAME.Workers.<name>
--   ToolName      Assets.GAME.Tools.<name>, and the key into ResourceNodeCatalog.ToolAnimations for the
--                 swing clip. Only attached when the rig does not already carry a Tool of its own -
--                 Minor ships a Pickaxe and FarmWorker a Watering Can, the base Worker rig ships none.
--   ToolIcon      shown on the worker card
--   Available     false = the section renders LOCKED. The server refuses to hire it too; the greying
--                 out is only the readable half of that.
--   RequiresMaterial (v3.8.47) an ITEM name the player must have gathered before this type can be
--                 hired at all. The same rule RequiresUnlock applies to one target, raised to the
--                 whole section - and unlike Available it is PER PLAYER and opens on its own as they
--                 play. Enforced in WorkerService.Hire; WorkerMenuController greys the section and
--                 rebinds on MaterialsUnlocked so it opens live.
--   MaxWorkers /  optional per-type overrides of the module-level values above
--   HireCosts
--   Targets       what this type may be pointed at, as ITEM names. The nodes that yield each item are
--                 DERIVED from ResourceNodeCatalog (any interactive node whose Material matches), so a
--                 new tree variety is picked up with no edit here.
--   DefaultTarget which of them a freshly hired worker starts on
--
-- FLIPPING Available IS THE LAST STEP of making a type real, not the first: the node work comes
-- first. A type whose targets resolve to no interactive nodes finds nothing to walk to and stands at
-- the hut, which reads as a broken worker rather than as a locked feature. Both types are live now -
-- Rock and Iron carry Interaction = "Mine" and are tagged, as Tree, Palm, Bamboo and the three
-- mushrooms are - but the rule is what stops the next type shipping early.
--
-- The same rule at TARGET granularity is RequiresUnlock below, which hides an individual option
-- until the player has gathered that material themselves.
WorkerConfig.Types = {
	{
		Id = "Lumberjack",
		Title = "Lumberjacks",
		RigAsset = "Worker",
		ToolName = "Axe",
		ToolIcon = "rbxassetid://112545356134058",
		Available = true,
		-- Icon is OPTIONAL on a target and is only an override: WorkerUtils.GetTargetIcon falls through to
		-- ItemCatalog.Items[<item>].Image, which is where every material's art already lives. Nothing needs
		-- an asset id copied in here.
		Targets = {
			{ Item = "Logs", Label = "Logs" },
			-- Hidden until the player has gathered some themselves. A worker sent after a material the
			-- player cannot chop yet would just stand there, which reads as broken.
			{ Item = "Bamboo", Label = "Bamboo", RequiresUnlock = true },
			-- Mushroom is an Axe node too (ResourceNodeCatalog.Categories.Mushroom.Tool = "Axe"), so the
			-- lumberjack already carries the right tool and the right swing - nothing about the rig or the
			-- brain changes. GetTargetNodes resolves it to all three variants (Mushroom, Mushroom2,
			-- Mushroom3), the same way "Logs" resolves to Tree and Palm.
			--
			-- Gated like Bamboo: the Mystical Forest is not somewhere a new player has been, and a worker
			-- sent after a material you have never seen reads as broken rather than as a hint.
			{ Item = "Mushroom", Label = "Mushroom", RequiresUnlock = true },
			-- Cactus is a Wood-category node like Tree, Palm and Bamboo, so the lumberjack already carries
			-- the right tool and the right swing - nothing about the rig or the brain changes. Checked
			-- against the rule above BEFORE adding it rather than after: Interaction = "Chop", 29 instances
			-- across the plot templates, and ResourceNodeAssets.Wood holds both Cactus and Cactus2 with
			-- three DestroyedStates each - so a worker pointed at it walks somewhere real.
			--
			-- GetTargetNodes resolves "Cactus" to BOTH variants, the same way "Logs" resolves to Tree and
			-- Palm and "Mushroom" resolves to all three, because they share a Material rather than a name.
			--
			-- Gated like Bamboo and Mushroom: the cacti are on the far shore of the Mystical Forest, so a
			-- worker sent after one before the player has been there would stand at the hut doing nothing,
			-- which reads as broken rather than as a hint.
			{ Item = "Cactus", Label = "Cactus", RequiresUnlock = true },
			-- BIRCH (v3.9.273) [Marc: "what about the new birch logs"]. Birch Tree shipped in v3.9.243 and was
			-- never added here. Same checks as Cactus: Wood category (axe + chop swing), Interaction = "Chop",
			-- 51 tagged ResourceNode_Birch Tree instances in the plot templates. Its AXE 5 gate is enforced
			-- on the worker's swing (WorkerService.OwnerCanBreak), which tells the owner instead of
			-- swinging forever. Gated like the others, so it appears once the player has birch.
			{ Item = "BirchLogs", Label = "Birch", RequiresUnlock = true },
			-- ACACIA (v3.9.518), the Savannah's wood. Same checks as Birch; AXE 6 gate enforced on the swing.
			{ Item = "AcaciaLogs", Label = "Acacia", RequiresUnlock = true },
		},
		DefaultTarget = "Logs",
	},
	{
		Id = "Miner",
		Title = "Miners",
		RigAsset = "Miner",
		ToolName = "Pickaxe",
		-- STONE FIRST. Every rock on the island is on the west strip from "-3,4" outward, which is a good
		-- twenty minutes past the hut on "1,2" - so a miner hired on the first visit to the roster was a
		-- paid worker with nothing on the island to mine. Gating the section on the material means it
		-- appears exactly when there is work for it, and it is the player's own first swing at a rock
		-- that opens it rather than a plot count or a timer.
		RequiresMaterial = "Stone",
		ToolIcon = "rbxassetid://119944047736232", -- TODO: pickaxe card icon
		-- LIVE since v1.8.0. Everything it was waiting on shipped in 1.6.2-1.6.7: Rock carries
		-- Interaction = "Mine", the rocks are tagged, ResourceNodeAssets.Stone.Rock has its DestroyedStates
		-- and the Pickaxe has its idle and its two alternating swings.
		Available = true,
		-- UNLOCK GATED, the same as the lumberjack's Bamboo. Both lists used to differ for no reason: a
		-- lumberjack hid Bamboo until you had gathered some, while a miner offered Iron and Diamond from
		-- the first hire. Iron needs a level 2 pickaxe (ResourceNodeCatalog.Nodes.Iron.RequiredToolLevel)
		-- and Diamond has no Interaction and nothing tagged for it at all, so pointing a miner at either
		-- before then parks it at the hut doing nothing - which reads as a broken worker, not as a
		-- locked feature.
		--
		-- Hiding rather than greying out is what the shared TargetRequiresUnlock does, and matching it is
		-- the point: one rule, enforced server-side in WorkerService for both types.
		Targets = {
			{ Item = "Stone", Label = "Stone" },
			{ Item = "IronOre", Label = "Iron", RequiresUnlock = true },
			-- Sandstone is a Stone-category node like Rock and Iron, so the miner already carries the right
			-- tool and the right swing and nothing about the rig or the brain changes. Checked against the
			-- rule above before adding it, rather than after: Interaction = "Mine", 29 tagged instances in
			-- the plot templates, and ResourceNodeAssets.Stone.Sandstone has its three DestroyedStates. It
			-- resolves to real nodes, so a miner pointed at it walks somewhere.
			--
			-- Ordered after Iron because that is the tool tier order - Iron needs a level 2 pickaxe,
			-- Sandstone a level 3. Both are now buyable; the pickaxe station has capped at 3 since Sandstone
			-- shipped.
			{ Item = "Sandstone", Label = "Sandstone", RequiresUnlock = true },
			-- COPPER (v3.9.274) [Marc: "can you add the copper for miners as well"]. Autumn Heights' ore,
			-- shipped in v3.9.250 and never added here. Checked first: Stone category (pickaxe + mine swing),
			-- Interaction = "Mine", 19 tagged ResourceNode_Copper rocks in the plot templates, and
			-- ResourceNodeAssets.Stone.Copper exists. After Sandstone because that is the tool tier order
			-- (pickaxe 4); the gate is enforced on the worker's swing by WorkerService.OwnerCanBreak.
			{ Item = "CopperOre", Label = "Copper", RequiresUnlock = true },
			-- GOLD (v3.9.519), the Savannah's ore. Pickaxe 5 gate enforced on the swing.
			{ Item = "GoldOre", Label = "Gold", RequiresUnlock = true },
			-- Diamond removed (v3.9.389) with the item and its node type - there was never a rock to mine.
		},
		DefaultTarget = "Stone",
	},
}

-- WORKERS MENU
-- Opened by standing on the hut tile's own Visual pad, which is separate from the Collect pad, so
-- browsing the roster never competes with collecting logs.
--
-- Sections come from Types above rather than being listed again here, so the menu and the server can
-- never disagree about what a type is or what it may target.
WorkerConfig.Menu = {
	Enabled = true,
	MenuName = "WorkersMenu",
	PadName = "Visual", -- on the hut tile; the Collect pad is a separate part

	-- The pad's FOOTPRINT is the button, the same contract the Collect pad and every Processing and
	-- Merchant station use - NOT a radius around its centre.
	--
	-- It was a 12 stud radius, and the Collect button stands 9.56 studs away: walking up to collect your
	-- logs was therefore inside the menu's radius, so the roster opened on top of you every single time
	-- you banked. The two pads are 7 and 6 studs wide, so their footprints do not overlap at all and this
	-- separates them cleanly rather than by tuning a number until it happens to fit.
	OpenPadMargin = 1.5, -- studs added around the pad's footprint, so its edge is not a knife edge
	-- The pad is a flat plate a few thousandths of a stud thick, so unlike the Collect column its own
	-- height cannot be the vertical test. A character's root sits about 3 studs up.
	OpenHeightStuds = 8,

	-- Written into the authored HireCardTemplate's own Label for a type that is not Available, rather
	-- than authoring a separate lock badge.
	LockedLabel = "SOON",
	-- THE OTHER LOCK, and it needs its own words. A type held back by RequiresMaterial is not "soon" -
	-- it is available the moment the player picks up the thing, so the card names it and shows its
	-- icon in place of the "+": "Unlock the Stone" over the stone image. %s is the material's
	-- DisplayName from ItemCatalog, so this and a buy pad's material row cannot end up calling the
	-- same stuff different things.
	--
	-- The Icon those cards use is an ImageLabel authored on HireCardTemplate, hidden by default; only
	-- a material lock turns it on. See WorkerMenuController.BuildRoster.
	MaterialLockedLabel = "Unlock the %s",
	LockedTransparency = 0.55,

	-- Buying a worker gets its own panel rather than hiring on the spot, so the price is something you
	-- are shown and agree to. Cloned from the configure panel, so it carries the same authored styling.
	HirePanelName = "HirePanel",
	ConfigurePanelName = "ConfigurePanel",
}

return WorkerConfig