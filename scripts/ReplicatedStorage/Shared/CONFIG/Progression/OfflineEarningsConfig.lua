-- OfflineEarningsConfig.luau
-- What a player is owed for the time they were away, and the panel that shows it on their next join.
--
-- TWO DIFFERENT THINGS, deliberately treated differently:
--
--   WORKERS are INCOME. They generate resources out of nothing, so paying them at full rate while
--   logged out would make logging in the worse option. Run at a fraction, and capped.
--
--   PROCESSORS are DELIVERY. The player already paid the inputs and loaded the machine before they
--   left; the queue is work in progress, not new income. Nothing can be put INTO a processor while
--   offline - only a player standing at the panel can load one - so this is bounded by what they
--   chose to leave behind, and cannot be farmed.
--
-- Used by:
--   Server.GAME.Progression.OfflineEarningsService   works out and grants the payout
--   Client.GAME.UX.OfflineEarningsController         shows the panel

local OfflineEarningsConfig = {}

OfflineEarningsConfig.Enabled = true

-- THE CAP, and the most important number here.
--
-- It is what decides whether logging in TOMORROW is worth anything. Uncapped offline earnings teach
-- people to stay away longer, because a week away pays a week; at four hours, someone gone overnight
-- collects the same as someone gone two days, so the reward is for coming BACK rather than for leaving.
OfflineEarningsConfig.MaxHours = 4

-- Below this there is nothing worth interrupting a join for. Someone who rejoins after a disconnect
-- should land back in the game, not in a popup offering them four logs.
-- TEMPORARILY 10 SECONDS FOR A TEST - PUT 5 * 60 BACK.
OfflineEarningsConfig.MinimumSeconds = 5 * 60

-- WORKERS at roughly a third of their live rate.
--
-- Workers are already sold as a gamepass, so their offline output should read as a bonus rather than
-- as a reason to stop playing. 0.35 is applied to a SIMULATED rate, not to their raw chop interval:
-- taking a fraction of the theoretical rate overpaid enormously, because live workers spend most of
-- their time walking, waiting on regrowth and queueing for the same node. Those are all modelled
-- below, and the fraction is applied on top of the result.
-- HALVED, 0.25 -> 0.125 [v3.9.97, Marc: "can you nerf the offline rewards by 50%"].
--
-- THIS IS THE LEVER THAT ACTUALLY HALVES THE PAYOUT. It multiplies straight into the harvest count in
-- OfflineEarningsService.SimulateWorkers:
--
--   Harvests = Effective * Seconds * WorkerRate
--   Amount   = floor(Harvests * HitsPerNode * 2)
--
-- so it is linear in every direction - half the rate, half the materials, at every absence length and
-- every crew size. Worked example, three level-1 lumberjacks on six tree nodes away the full four
-- hours: 4,810 logs before, 2,405 after. Small payouts do not round away either - a five minute
-- absence still pays ~50 logs rather than dropping to zero.
OfflineEarningsConfig.WorkerRate = 0.125

-- TEMPORARY WORKERS EARN NOTHING while offline.
--
-- They are a bought consumable with a wall-clock expiry, so paying them offline would burn the timer
-- the player paid for on time they were not there to see. Their entries carry ExpiresAt; anything with
-- one is skipped outright.
OfflineEarningsConfig.IncludeTemporaryWorkers = false

-- A WORKER ONLY COLLECTS ITS OWN TARGET, exactly as it does live.
--
-- Every worker stores a Type (Lumberjack or Miner) and a Target material. A lumberjack set to Logs
-- earns Logs and nothing else, and a miner set to a material with no nodes on the owned plots earns
-- NOTHING - it does not drift to whatever is nearby. That is how it behaves with the player watching,
-- so it is how it behaves while they are away.
OfflineEarningsConfig.RespectWorkerTarget = true

-- EVERY WORKER WORKS AT LEVEL 1 WHILE OFFLINE, whatever it is really upgraded to.
--
-- Upgrades cut a worker's cycle from 17.9 seconds to 4.7, so letting them apply offline made a maxed
-- crew earn nearly four times an early one - and the late game was where this got loose. Flattening to
-- level 1 keeps the payout modest at every stage.
--
-- KNOWN TRADE, and worth remembering before anyone "fixes" it: a maxed crew of five now earns about
-- 93% of what an early player's three level-3 workers earn, so upgrading workers does not improve
-- offline income and very slightly dilutes it per worker. That is accepted because offline is meant to
-- be a welcome-back gift rather than a progression system - upgrades still do everything they ever did
-- while the player is actually here.
OfflineEarningsConfig.WorkerLevelCap = 1

-- THE WORK CYCLE, used to model a worker's real throughput.
--
-- Every node in the game has three destroyed states, so four hits fell one. MaterialPerHit runs 1 to 3
-- depending on the node, and the AVERAGE is used rather than a roll per hit: a payout that varies
-- between sessions for no visible reason invites "why did I get less than yesterday".
OfflineEarningsConfig.HitsPerNode = 4

-- Average distance to the next node, measured across the authored plots. Walking is most of what stops
-- a live worker from hitting its theoretical rate, so it is in the cycle rather than approximated.
OfflineEarningsConfig.WalkStudsPerNode = 11.5

-- REGROWTH, which is what caps a crew that outnumbers its nodes.
--
-- A felled node is gone for this long, so a material's supply is bounded by how many nodes give it. Six
-- miners on two rocks do not earn three times what two miners earn - they queue, exactly as they would
-- if the player were standing there watching.
OfflineEarningsConfig.RegrowSeconds = 12

-- PROCESSORS at half speed.
--
-- Not 1.0: a machine that runs exactly as fast unattended makes standing at the panel pointless, and
-- the Instant Processors gamepass is sold against exactly that wait. Half keeps the queue moving
-- without making presence worthless.
--
-- The same cap applies, so a queue cannot quietly drain over a week away.
--
-- DELIBERATELY NOT TOUCHED BY THE v3.9.97 NERF, and worth stating because it looks like an omission.
-- Two reasons:
--
--   IT IS NOT A REWARD. The header of this file makes the distinction and it holds: the player bought
--   the inputs and loaded the machine before they left. This delivers goods they already own - it
--   cannot be farmed, because nothing can go INTO a processor while nobody is standing at it.
--
--   HALVING IT WOULD BARELY WORK ANYWAY. AdvanceProcessors clamps to what is in the queue
--   (Done = min(Could, Amount)), so on any long absence the queue drains fully at either rate and the
--   output is identical. It would only bite on short absences - taking goods off the players who were
--   away least, which is the opposite of what a nerf is for.
--
-- One number if that reasoning is ever overruled.
OfflineEarningsConfig.ProcessorRate = 0.5

-- THE 2X. Doubles everything the panel showed, bought once, on the panel.
--
-- Safe to sell BECAUSE of the cap above: doubling a bounded eight hours is a fixed offer, where
-- doubling an uncapped payout would pay the most to whoever stayed away longest.
OfflineEarningsConfig.DoubleProductName = "OfflineDouble"
OfflineEarningsConfig.DoubleMultiplier = 2

-- WHETHER THE BUTTON SHOWS THE ROBUX PRICE [v3.9.57, Marc]. False leaves it reading just "2X", and
-- the label centres itself in the button rather than sitting high with a gap under it.
--
-- THE PLAYER STILL SEES THE PRICE BEFORE PAYING. Roblox's own purchase prompt shows the cost and
-- takes the confirmation - this only changes what the button advertises, not what is disclosed.
OfflineEarningsConfig.ShowDoublePrice = false

-- Seconds of offline time, clamped, or nil when there is not enough to bother with.
function OfflineEarningsConfig.GetElapsed(LastSeenAt, Now)
	LastSeenAt = tonumber(LastSeenAt)
	if not LastSeenAt or LastSeenAt <= 0 then
		-- FIRST EVER JOIN. No stamp means nobody has been away, and a welcome-back panel on a brand new
		-- account would be nonsense. This is also why no separate "has played before" flag is needed.
		return nil
	end

	local Elapsed = (tonumber(Now) or os.time()) - LastSeenAt

	-- A clock that went backwards - server time drift, or a profile written on a machine ahead of this
	-- one - must not pay anything.
	if Elapsed < (tonumber(OfflineEarningsConfig.MinimumSeconds) or 300) then
		return nil
	end

	return math.min(Elapsed, (tonumber(OfflineEarningsConfig.MaxHours) or 8) * 3600)
end

-- True when the away time was long enough to have been capped, so the panel can say so.
function OfflineEarningsConfig.WasCapped(LastSeenAt, Now)
	local Raw = (tonumber(Now) or os.time()) - (tonumber(LastSeenAt) or 0)
	return Raw > (tonumber(OfflineEarningsConfig.MaxHours) or 8) * 3600
end

-- HOW LONG ONE WORKER TAKES PER NODE: walk to it, then fell it.
--
-- This is the number that makes a fraction of the live rate honest. A level 5 worker chops every
-- second, but it does not chop every second - it walks about twelve studs first and then lands four
-- hits. Modelling that is the difference between a plausible payout and one fifty times too large.
function OfflineEarningsConfig.GetCycleSeconds(Stats)
	local WalkSpeed = math.max(1, tonumber(Stats and Stats.WalkSpeed) or 6)
	local ChopInterval = math.max(0.05, tonumber(Stats and Stats.ChopInterval) or 4)

	local Walk = (tonumber(OfflineEarningsConfig.WalkStudsPerNode) or 11.5) / WalkSpeed
	local Chop = (tonumber(OfflineEarningsConfig.HitsPerNode) or 4) * ChopInterval

	return Walk + Chop
end

-- HOW MANY NODES OF ONE MATERIAL CAN BE FELLED PER SECOND, given how many of them exist.
--
-- A node is unavailable for RegrowSeconds after it goes down, so a pool of N nodes can sustain at most
-- N / (regrow + the time it takes to fell one) harvests a second however many workers are stood over
-- it. This is the ceiling that stops a big crew on a small plot paying out like a big crew on a big one.
function OfflineEarningsConfig.GetSupplyRate(NodeCount, CycleSeconds)
	if NodeCount <= 0 then
		return 0
	end

	local Regrow = math.max(0, tonumber(OfflineEarningsConfig.RegrowSeconds) or 12)
	return NodeCount / (Regrow + math.max(0.1, CycleSeconds))
end

return OfflineEarningsConfig
