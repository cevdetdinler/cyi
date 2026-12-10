-- TutorialConfig.luau
-- The onboarding tutorial: what it says, where it points, and when each step is done.
--
-- DATA, NOT CODE. Every step is a table here rather than a block in the controller, which is what
-- lets the script be re-ordered, re-worded or cut without touching Lua - and what lets /tutorial
-- jump straight to step 11 instead of playing ten steps to reach it. The controller knows how to
-- point an arrow, cut a spotlight and test a predicate; it knows nothing about sawmills.
--
-- GUIDE ONLY (Marc). Nothing here blocks input. A player who ignores the arrow and wanders off is
-- not stopped, not teleported and not nagged - the step simply stays up until they do it. An
-- onboarding that takes the island away from you is worse than no onboarding.
--
-- Used by:
--   Client.GAME.Tutorial.TutorialController
--   Server.GAME.Progression.TutorialService

local TutorialConfig = {}

TutorialConfig.Enabled = true

-- The authored overlay. Its own ScreenGui rather than a GameUI child, for two reasons: it has to
-- draw above every menu, and MenuExclusivity.Validate warns about any GameUI child whose name looks
-- like a menu.
TutorialConfig.OverlayName = "TutorialOverlay"

-- WHO SEES IT (Marc: new players only).
--
-- A profile that has already played is treated as finished on join, rather than being walked through
-- an island it already built. TotalPlaytime is the signal because it is the one key that is non-zero
-- for anybody who has ever played and zero for everybody who has not.
TutorialConfig.SkipIfPlaytimeOver = 0

-- The profile key holding progress. A NUMBER, not a boolean: at thirteen steps a player who leaves
-- part-way must not restart at "chop a tree". 0 = not started, >= #Steps = finished.
TutorialConfig.DataKey = "TutorialStep"

-- =================================================================================================
-- THE ONBOARDING FUNNEL (Marc, v3.9.109: "create tutorial funnel events #1 starting with joining
-- the game")
-- =================================================================================================
--
-- Reported through FunnelAnalytics.Onboarding, which is Roblox's own onboarding funnel - so the
-- drop-off shows up in the Creator Dashboard rather than having to be inferred from retention.
--
-- STEP 1 IS THE JOIN, AND EVERY TUTORIAL STEP SHIFTS UP BY ONE. Numbering the first CHOP as step 1
-- meant the funnel could never show the players who arrived and left before doing anything - which at
-- launch is the single most important number on the board. A funnel that starts at the first action
-- has already thrown away everyone who took none.
--
--   1   Joined          they are in, and the tutorial is for them
--   2   Loaded in       PlayerGui is up (the loading screen is still showing)
--   3   Intro finished  the loading screen is gone                        (v3.9.220)
--   4   First log       their first log                                   (v3.9.220)
--   5   ChopTree        ... and so on through the tutorial steps, then Tutorial Complete
--   17+ milestones      see FunnelMilestones
--
-- THE NUMBERS ABOVE SHIFT WHENEVER A STEP IS ADDED OR REMOVED and that is harmless - the dedupe is on
-- the NAME, per the note below. They were 2/17 before SeeMiners went in v3.9.154 and SeeShop in
-- v3.9.158.
--
-- LOGGED ONCE EVER PER PLAYER, not once per session: FunnelAnalytics keeps a FunnelLogs list on the
-- profile and refuses a name it has already sent. That is what makes the numbers a funnel (how many
-- unique players got this far) rather than a counter.
--
-- SO THE NAMES ARE THE IDENTITY, not the numbers - the dedupe is keyed on the name. Renaming a step Id
-- re-opens it for everyone who already passed it; renumbering is harmless. Do not rename step Ids to
-- tidy them up.
TutorialConfig.FunnelJoinStepName = "Joined"

-- Logs a player is topped UP to when they finish BuySawmill (v3.9.398) - the Sawmill costs exactly what
-- ChopTree asked for, so they otherwise reach MakePlanks with none. See TutorialService.
--
-- 8, NOT 6 (v3.9.485) [Marc: "it should give you 8 logs instead of 6"]. A press takes HALF the logs held
-- (ProcessingConfig.ClickFraction), so 8 makes MakePlanks' one press queue 4 planks - exactly the plank
-- half of the Shop's price, the next thing they buy (8 Logs + 4 Planks). 6 queued 3.
-- 10 since v3.9.503 [Marc: "make that 10"]: the one press now queues 5 planks and leaves 5 logs.
TutorialConfig.SawmillLogTopUp = 10

-- STEP 2 IS FINISHING THE LOAD, SEPARATELY FROM ARRIVING (v3.9.121).
--
-- Taken from Sword Clashers, which splits "Join Game" from "Loaded in" and is right to. Without the
-- split, a player lost while the loading screen is still up is INVISIBLE - they are counted as having
-- joined and then simply never reach step 3, so the drop reads as "quit during the first instruction"
-- when they never saw one. At launch that is one of the most actionable numbers on the board and it was
-- the one thing our funnel could not answer.
--
-- FIRED FROM AN EXISTING SIGNAL rather than a new remote: Communication.GAME.OfflineEarnings.Ready.
-- The client sends it only once PlayerGui and its menu are up - "the payout is worked out and granted
-- the moment the player joins, long before this file has finished waiting on PlayerGui" - which is
-- exactly the moment being measured. Remotes must not be created at runtime (AGENT_RULES), and
-- borrowing an honest signal beats authoring a second one that means the same thing.
TutorialConfig.FunnelLoadedStepName = "Loaded in"

-- STEPS 3 AND 4 SPLIT THE GAP BETWEEN LOADING AND THE FIRST INSTRUCTION (v3.9.220).
--
-- Marc: "why do you think there is a big fall off here after step 2" - 11.65% lost between Loaded in
-- and ChopTree, the one big drop on the board. It could not be read, because "Loaded in" fires when
-- PlayerGui is up, BEFORE the loading screen's preload, its button and "Waiting for plot to load", and
-- ChopTree needs ten logs. Everything a new player does in their first minute sat inside one rung.
--
--   3  Intro finished   the loading screen is gone (IntroRunner fires Tutorial.IntroDone)
--   4  First log        a log reached their inventory - they found the axe and a tree
--
-- A drop before 3 is a LOADING problem; 3 to 4 is not understanding what to do; 4 to ChopTree is the
-- grind to ten. Both are counted only for players the tutorial is for, like Joined.
--
-- EVERY LATER NUMBER MOVED UP BY TWO. Harmless per the note above - the dedupe is on the name - but
-- the dashboard mixes old and new numbering for the days either side of the publish.
TutorialConfig.FunnelIntroStepName = "Intro finished"
TutorialConfig.FunnelIntroStepNumber = 3
TutorialConfig.FunnelFirstLogStepName = "First log"
TutorialConfig.FunnelFirstLogStepNumber = 4
TutorialConfig.FunnelFirstLogItem = "Logs"

-- MILESTONES AFTER THE TUTORIAL ENDS (v3.9.121).
--
-- The other half of what Sword Clashers does differently: their funnel runs to "Beat Boss 2" and "Open
-- Auras", hours in, so it answers DID THEY STAY. Ours stopped at AxeStation - about twenty minutes -
-- so it could only answer did they finish onboarding, and a funnel that ends where the tutorial ends
-- cannot show you where the GAME loses people.
--
-- WATCHED RATHER THAN CALLED, and that is the whole reason this is three lines of config instead of
-- edits scattered through five services. RivetStore.Set fires a per-key signal on every write, so
-- BindToUpdate on the key a milestone lives in catches it wherever it was written - and a milestone
-- added later needs no new call site at all.
--
-- EACH ONE IS A SINGLE KEY, DELIBERATELY. "Reached the second biome" was the obvious fourth and is
-- omitted: it means owning a Mystical Forest coord, which needs coord-to-biome maths that would have to
-- be guessed here and kept in step with the island. Axe 2 is the better proxy anyway - it is the wall
-- the tutorial's own last step points at.
--
-- ORDERED BY WHEN THEY TYPICALLY HAPPEN, against the economy pacing: Axe 2 lands in the bamboo tier,
-- a crew of three is a real investment after it, and the Mega Tree is the end of Grasslands.
-- THE FIVE MATERIALS ARE WATCHED ON Inventory, NOT ON MaterialsUnlocked (Marc, v3.9.124: "can you
-- create funnel events for mining stone, bamboo, iron, mushroom, sandstone").
--
-- MaterialsUnlocked IS THE OBVIOUS KEY AND IT IS THE WRONG ONE. It exists for "first time obtained" and
-- would have been perfect - except ProcessingService.MarkUnlocked is only ever called with an OUTPUT:
-- Recipe.Output on the pad path, Entry.Output on the queue and instant paths. So it records PROCESSED
-- goods - Planks, Brick, IronBar - and not the raw material a player digs out of the ground. That file
-- says as much about the one case it was forced to notice: "Logs in particular were never marked on
-- chopping at all".
--
-- Wiring these to it would have measured the wrong moment for Stone and Sandstone and nothing at all
-- for Bamboo, Mushroom and IronOre, which are gathered and sold rather than fed to a machine. Worse, it
-- would have looked correct on the dashboard.
--
-- Inventory is force-synced, written on every grant, and holding the material IS having mined it. The
-- value going back to zero later does not matter: the funnel dedupes on the name, so the rung is banked
-- the first time it is ever true.
--
-- "Iron" IS IronOre, THE MINED ONE. IronBar is the smelted good and would measure a different player -
-- one who has already built a Smelter and fed it coal.
--
-- ORDERED CHRONOLOGICALLY against the tool gates and the economy pacing, because a funnel is read top
-- to bottom as a sequence: Stone during the tutorial, Bamboo behind Axe 2, IronOre behind Pickaxe 2,
-- then the Mega Tree, then the two Mystical Forest materials which need Axe 3 and Pickaxe 3 and are
-- therefore post-boss by construction.
local function HoldsMaterial(Name)
	return function(Value)
		local Generic = type(Value) == "table" and Value.Generic
		return type(Generic) == "table" and (tonumber(Generic[Name]) or 0) >= 1
	end
end

-- MILESTONES WAIT FOR THE LAST VISIBLE STEP (v3.9.577), which is what makes the funnel readable.
--
-- Roblox counts a player on every rung up to the highest one they have logged, so a milestone that fires early
-- fills in everything below it. "First Processor Queue" is Step 22 but MakePlanks loads the Sawmill, so nearly
-- everyone logged it about a minute in - and steps 7 to 21 all read a flat 27,000 of 32,000 (live, 27 Oct - 3 Nov)
-- while only 42% of sessions reached ten minutes. Every drop after MakePlanks was invisible. Offline Earnings and
-- Day 2 do the same thing to anyone who comes back mid-tutorial.
--
-- Nothing is lost by waiting: TutorialService re-checks them all the moment this step passes, the dedupe is still
-- on the name, and a skipper passes straight through. Id, not number, so reordering steps cannot silently move it.
TutorialConfig.MilestonesAfterStepId = "BuyUpgrade"

TutorialConfig.FunnelMilestones = {
	-- REPLACES THE MineStone STEP, which measured the same act (v3.9.170).
	--
	-- The two ran side by side: the tutorial step fired for anyone walked through it, and this fired for
	-- anyone who held stone at all. Same moment, two rungs, and a drop between them on the dashboard
	-- that was never a drop. The milestone is the one kept because it catches SKIPPERS too - they fire
	-- no step events whatsoever - so it measures every player rather than most of them.
	{
		Step = 17,
		Name = "Stone",
		Key = "Inventory",
		Reached = HoldsMaterial("Stone"),
	},

	-- REPLACES THE AxeStation STEP, for exactly the same reason.
	{
		Step = 18,
		Name = "Axe Level 2",
		Key = "AxeLevel",
		Reached = function(Value)
			return (tonumber(Value) or 0) >= 2
		end,
	},

	{
		Step = 19,
		Name = "Bamboo",
		Key = "Inventory",
		Reached = HoldsMaterial("Bamboo"),
	},

	-- TWO WORKER RUNGS, AND THEY ARE NOT A DUPLICATE PAIR.
	--
	-- The tutorial's HireMiner is the FIRST hire, walked through with the cash handed over. These are
	-- the second and the third, both bought unprompted - which is the question worth asking: having been
	-- shown once, did they choose to do it again.
	{
		Step = 20,
		Name = "Second Worker",
		Key = "WorkerData",
		Reached = function(Value)
			local List = type(Value) == "table" and Value.Workers
			return type(List) == "table" and #List >= 2
		end,
	},
	{
		Step = 21,
		Name = "Worker Crew",
		Key = "WorkerData",
		Reached = function(Value)
			local List = type(Value) == "table" and Value.Workers
			return type(List) == "table" and #List >= 3
		end,
	},

	-- THE FIRST MACHINE THEY LOAD OF THEIR OWN ACCORD.
	--
	-- The tutorial hands them the Sawmill and walks them through one batch. This is whether they ever
	-- queued anything afterwards - the moment the processing loop either took or did not.
	--
	-- ProcessingQueues is written on every load, so holding a non-empty queue is the signal. It empties
	-- again as the machine runs, which does not matter: the funnel banks the name the first time it is
	-- ever true.
	{
		Step = 22,
		Name = "First Processor Queue",
		Key = "ProcessingQueues",
		Reached = function(Value)
			if type(Value) ~= "table" then
				return false
			end
			for _, Remaining in pairs(Value) do
				if (tonumber(Remaining) or 0) > 0 then
					return true
				end
			end
			return false
		end,
	},

	-- CAME BACK AFTER BEING AWAY, which is the first rung on this ladder that measures RETENTION rather
	-- than progress. Everything above it can be reached in one sitting.
	--
	-- OfflineEarningsClaimedAt is stamped only when a payout was actually granted, so this cannot fire
	-- for someone who never left.
	{
		Step = 23,
		Name = "Offline Earnings",
		Key = "OfflineEarningsClaimedAt",
		Reached = function(Value)
			return (tonumber(Value) or 0) > 0
		end,
	},

	-- DAY 2, and the most predictive number on the board.
	--
	-- Not "played twice" - played on a SECOND DAY. DistinctDaysPlayed is stamped once per calendar day,
	-- so two sessions in one evening do not count, which is the whole point of the measure.
	{
		Step = 24,
		Name = "Day 2 Login",
		Key = "DistinctDaysPlayed",
		Reached = function(Value)
			return (tonumber(Value) or 0) >= 2
		end,
	},

	-- THE GROUP PERK'S ACTUAL CONVERSION. Membership itself is asked live and never stored, so this
	-- watches the thing that IS on the profile: having claimed the daily at least once, which cannot
	-- happen without being a member.
	{
		Step = 25,
		Name = "Group Joined",
		Key = "GroupDailyClaimedAt",
		Reached = function(Value)
			return (tonumber(Value) or 0) > 0
		end,
	},

	-- ANY ROBUX PRODUCT. The last rung, and the only one that answers whether any of the above turns
	-- into money.
	{
		Step = 26,
		Name = "First Purchase",
		Key = "PurchaseCount",
		Reached = function(Value)
			return (tonumber(Value) or 0) >= 1
		end,
	},
}

-- STEPS THAT DO NOT FIRE A FUNNEL RUNG OF THEIR OWN (v3.9.170).
--
-- Every tutorial step used to log one automatically, which put MineStone and AxeStation on the ladder
-- alongside the Stone and Axe Level 2 milestones - the same act counted twice, and a gap between the
-- pair that read as drop-off when nobody had dropped.
--
-- THE MILESTONE IS THE ONE KEPT in both cases, because it fires for players who SKIP the tutorial as
-- well. A step event only ever measures the people who were walked through it.
--
-- The steps themselves are untouched - they still appear, still instruct, still advance. This only
-- stops the duplicate telemetry.
TutorialConfig.FunnelSkipSteps = {
	MineStone = true,
	AxeStation = true,
}

-- Whether a step should report a rung.
function TutorialConfig.StepLogsFunnel(StepId)
	return TutorialConfig.FunnelSkipSteps[tostring(StepId)] ~= true
end

-- FINISHING THE TUTORIAL, AS ITS OWN RUNG.
--
-- Reaching the last step WAS completion, with no rung that said so - so the dashboard had no single
-- number for "finished onboarding", only the last step's count, which a reader has to know to
-- interpret. It also gives the milestones below something unambiguous to hang off.
TutorialConfig.FunnelCompleteStepName = "Tutorial Complete"

-- THE BADGE FOR FINISHING THE TUTORIAL.
--
-- Awarded the moment the last step is reached, and RETROACTIVELY on join to anyone whose saved step is
-- already at the end - which is every player who beat it before the badge existed. Veterans marked
-- finished only because their profile predates the tutorial get it the same way on their next join.
-- 0 turns it off.
TutorialConfig.CompletionBadgeId = 2310422553885452

-- What the step NUMBER is for a given tutorial step index.
--
-- COUNTED OVER THE STEPS THAT ACTUALLY REPORT, not taken from the index (v3.9.170).
--
-- It used to be index + 2, which was right while every step fired a rung. Now that MineStone and
-- AxeStation are silent, that arithmetic leaves a HOLE where each of them sat and pushes everything
-- after them one too high - so the ladder had a gap at 12 and two different rungs both numbered 14.
--
-- Counting instead means the numbering closes up on its own, and stays right whichever steps are
-- silenced or added later. The base of 4 is the four rungs above the first step: Joined, Loaded in, Intro finished, First log
-- (was 2 before v3.9.220 added the last two).
function TutorialConfig.FunnelStepNumber(StepIndex)
	StepIndex = tonumber(StepIndex) or 0

	local Number = 4
	for Index, Step in ipairs(TutorialConfig.Steps or {}) do
		if TutorialConfig.StepLogsFunnel(Step.Id) then
			Number += 1
		end

		if Index >= StepIndex then
			break
		end
	end

	return Number
end

-- THE COMPLETION RUNG SITS DIRECTLY AFTER THE LAST REPORTING STEP, worked out rather than written
-- down - a hardcoded 14 collided with BuyUpgrade the moment a step stopped reporting.
function TutorialConfig.FunnelCompleteNumber()
	return TutorialConfig.FunnelStepNumber(TutorialConfig.StepCount()) + 1
end

-- How many rungs the whole funnel has, for anyone reading the dashboard.
--
-- Taken from the milestones rather than from the step count, because the ladder now ENDS on a
-- milestone - the tutorial is the first half of it, not the whole thing.
function TutorialConfig.FunnelStepCount()
	local Count = TutorialConfig.FunnelCompleteNumber()
	for _, Entry in ipairs(TutorialConfig.FunnelMilestones or {}) do
		if Entry.Step > Count then
			Count = Entry.Step
		end
	end
	return Count
end

-- SKIPPING IS NOT A FUNNEL STEP, and logging it as one was the trap worth avoiding.
--
-- Skip jumps TutorialStep straight to the end, so reporting that move as "reached the final step"
-- would count every skipper as a completion and make the funnel report the opposite of the truth. It
-- goes out as its own custom event instead, where it answers a different and also useful question:
-- how many people bailed, and at which step.
TutorialConfig.FunnelSkipEventName = "TutorialSkipped"

-- =================================================================================================
-- CASH HANDED OVER AS A STEP BEGINS (Marc, v3.9.117: "before it says 'buy your first upgrade' you
-- should give the player exactly how much cash needed for the first walk speed upgrade currently
-- it's 100")
-- =================================================================================================
--
-- Keyed by the Id of the step that is ABOUT TO START, so the money is in the wallet before the
-- instruction appears rather than arriving while they are already staring at a price they cannot pay.
--
-- THE AMOUNT IS NOT WRITTEN HERE, DELIBERATELY. Naming "100" would be a second copy of a number that
-- lives in UpgradesConfig, and the two would part company the first time that curve is retuned -
-- which has already happened once this month. AffordUpgrade names the upgrade instead and the service
-- asks UpgradesConfig what its first level costs, so the grant tracks the price for ever.
--
-- A FLAT GRANT OF THE FULL COST, not a top-up to it. It guarantees the step is completable whatever
-- they have - cost plus anything is always at least the cost - and it needs no read of their wallet,
-- so there is no "balance not loaded yet" case to get wrong. A player who is already rich simply gets
-- a small gift, which is the harmless direction.
--
-- THIS IS THE TUTORIAL'S ONLY REWARD, AND IT CHANGES THE THREAT MODEL. See the note at the top of
-- Server.GAME.Progression.TutorialService: progress used to be worth nothing, so the server trusted
-- the client's Advance. Now reaching this step is worth the price of one upgrade. It is safe because
-- TutorialStep is MONOTONIC - the grant can fire at most once per profile, ever - and because it is
-- refused for a skip and for an existing player. Anything added here later must clear the same bar.
-- REMOVED AGAIN, ONE VERSION LATER, AND THE REASON IS WORTH KEEPING [v3.9.118].
--
-- v3.9.117 granted the price of a Walk Speed level as the BuyUpgrade step began. It worked, but it made
-- tutorial progress worth money - and the server takes the CLIENT'S word for that progress, so it had to
-- be propped up with monotonic-step and Advance-only guards and a paragraph explaining the new threat
-- model.
--
-- Marc's answer was better than defending it: "instead you should start a new player with 100 cash it
-- will also prevent the exploitation issue". The money now comes from PlayerDataTemplate before anyone
-- can claim anything, so there is nothing to farm, and TutorialService is back to paying nothing at all
-- - which is the assumption the rest of that file is built on.
--
-- LEFT AS A NOTE RATHER THAN DELETED SILENTLY, so the next person who wants to pay out mid-tutorial
-- finds out that it was tried, what it cost, and where the money went instead.

-- SKIP.
--
-- Two presses, because one accidental tap on a phone should not end onboarding. The button swaps to
-- ConfirmText for ConfirmSeconds and only the second press inside that window skips.
--
-- Unvalidated on the server ON PURPOSE, and only safe because THERE IS NO COMPLETION REWARD: the
-- worst an exploiter gets from firing Skip is less guidance. Add a reward and this has to change.
TutorialConfig.SkipEnabled = true

-- NOT OFFERED UNTIL THIS STEP IS DONE (v3.9.257, Marc: "can you make it skippable after selling your
-- planks to the merchant"). By then a new player has chopped, milled, and sold once - the whole core
-- loop - so skipping past that point skips the extras, not the game. nil = skippable from the start.
--
-- THE BUTTON ONLY. The server still accepts Skip at any step, on purpose: the client's 30-minute
-- give-up (MaxRunSeconds) ends a stalled run through the same Skip remote and must keep working on the
-- early steps, and with no completion reward an early skip gains an exploiter nothing.
TutorialConfig.SkipAfterStepId = "SellPlanks"

TutorialConfig.SkipText = "Skip Tutorial"
TutorialConfig.SkipConfirmText = "Tap again to confirm"
TutorialConfig.SkipConfirmSeconds = 3

-- SPOTLIGHT
-- How far the hole is inflated around the target, as a fraction of its size.
-- HOW BIG A PART HAS TO BE BEFORE THE ARROW WILL CALL IT THE GROUND (v3.9.140).
--
-- The arrow aims at the top of a tile's land slab, found as the biggest part on the tile. On a tile
-- that is still replicating the biggest part present may be a building, and its top is a point in the
-- air - which is the "arrow above the hut" report. Below this volume nothing is accepted and the arrow
-- waits a poll rather than pointing at a roof.
--
-- Measured across all 126 authored tiles: slabs run 48,128 to 119,700 cubic studs, the largest
-- decoration is 28,190 (the Mega Tree's Leaves). This sits in the gap. Raise it and tile 0,-1's 48,128
-- slab stops qualifying; lower it past 28,190 and the bug comes back.
TutorialConfig.MinTileSlabVolume = 40000

TutorialConfig.HighlightInflate = 0.5
TutorialConfig.HighlightTweenSeconds = 0.25
-- A rect that has not moved by this many pixels is not re-tweened. nomnomnom re-tweened all five
-- frames EVERY FRAME for as long as a step was up; this is that bug not being ported.
TutorialConfig.HighlightRepositionThreshold = 2

-- How often step predicates are polled. A tutorial does not need sixty checks a second and some
-- predicates read replicated tables.
TutorialConfig.PollSeconds = 0.25

-- Seconds before the first step appears, so the header does not land on top of the join sequence.
--
-- SPENT DURING THE LOADING SCREEN, NOT AFTER IT (v3.9.114). The controller waits this out BEFORE it
-- waits for the intro to lift, so the two overlap and the join costs max(this, load time) rather than
-- their sum. On any load longer than three seconds the first step is up the instant the curtain goes.
--
-- So this is now a FLOOR on how soon the tutorial may speak, not an added pause. Raising it past the
-- length of a typical load is what would put dead time back.
TutorialConfig.StartDelaySeconds = 0

-- THE TUTORIAL GIVES UP EVENTUALLY [v3.9.98].
--
-- IT HAD NO END CONDITION EXCEPT SUCCESS. Every step polls until its Done predicate passes, forever,
-- so a player who ignores the tutorial stays "in" it for the whole session - and v3.9.88 made that
-- state PERSIST, so they are still in it next session, and the one after.
--
-- THAT IS NOT COSMETIC, because of what being in the tutorial now means:
--   v3.9.76  the server sends them NO event state at all - measured, 0 State messages
--   v3.9.80  the client force-hides the event bar and every banner - measured, held down at 60Hz
--
-- Put together: a player who never finishes step 16 NEVER SEES THE MAGIC MEGA TREE. No health bar, no
-- banner, no participation - permanently. "No events during the tutorial" was meant to keep a new
-- player's first ten minutes clean, not to lock them out of the game's biggest event for good.
--
-- Thirty minutes is well past any honest attempt at a thirteen step tutorial and far short of a
-- session, so nobody who is actually following it will ever hit this.
TutorialConfig.MaxRunSeconds = 1800

-- HOW LONG TO WAIT FOR TutorialStep TO REPLICATE before giving up on running at all.
--
-- PlayerDataClient.Get already retries ten times at two second intervals and then returns nil, which
-- the controller used to read as "step 0, never started" - so a slow join made a FINISHED player
-- replay the tutorial, and a running tutorial hides the event HUD. See the note at the read site.
--
-- 30 is comfortably past Get's own ~18 second window, so this only ever fires when the profile is
-- genuinely not coming.
TutorialConfig.DataWaitSeconds = 30

-- HOW LONG THE SERVER MAY SUPPRESS A PLAYER'S EVENTS before releasing them anyway [v3.9.99].
--
-- Being "in the tutorial" costs a player every event in the game - no meteors, no magic tree, no event
-- UI (v3.9.76, v3.9.80). Only the CLIENT can end a tutorial, by finishing or skipping it, so any
-- disagreement between the two halves leaves that flag raised with nothing able to lower it.
--
-- The client's own MaxRunSeconds normally ends things properly first. This is strictly the net for
-- when it never started, died, or disagreed - five minutes past it, so it never fires in the ordinary
-- case.
TutorialConfig.SuppressionMaxSeconds = 2100

-- THE LOADING SCREEN, waited out before the tutorial starts.
--
-- IntroRunner reparents this ScreenGui into PlayerGui and DESTROYS it when the intro finishes, so
-- its absence is the signal - no flag to read and nothing to keep in step. Deliberately NOT
-- _G.IntroCompleted, which IntroRunner also sets: this game has no _G contract and should not gain
-- one (the same call the nomnomnom port notes made about _G.GetHolding).
--
-- Named here rather than hardcoded so renaming the intro does not silently disable the wait - it
-- would just never find it, which the timeout below turns into "start anyway".
TutorialConfig.LoadingScreenName = "GameIntro"
TutorialConfig.LoadingScreenWaitSeconds = 60

-- UI HELD BACK WHILE THE TUTORIAL IS RUNNING [Marc: "when you're in the tutorial hide any event UI
-- banner, hide the exclusive shop, hide the achievements, hide the settings, hide the island helpers,
-- hide the start pack and the playtime rewards"].
--
-- ALL OF IT IS A DOOR TO SOMEWHERE ELSE. A new player being walked to the sawmill does not need a
-- daily-reward badge pulsing at them, a starter pack chest, or four more buttons to press - and the
-- spotlight's whole premise is that exactly one thing on screen matters.
--
-- RESTORED, NOT FORCED BACK ON. Each entry's visibility is recorded the first time it is hidden and
-- put back on teardown, so an event bar that was correctly hidden when the tutorial began does not
-- get flashed on at the end of it. The owning controller corrects anything stale on its next update
-- either way - every one of these has a loop or a signal behind it.
--
-- RE-ASSERTED EVERY POLL rather than hidden once, because these are not ours: RewardsController,
-- StarterPackController and both event controllers all set Visible on their own schedule and would
-- quietly undo a single pass.
--
-- NOT HIDDEN, deliberately: Inventory and Upgrades on the bottom bar, and the wallet. The tutorial
-- POINTS AT the Upgrades button on its last step (v3.9.113 - it used to point at it twice, but
-- SeeUpgrades has gone), the wallet is how a player reads whether they can afford the thing they were
-- just told to buy, and the inventory is what the materials they are gathering go into.
TutorialConfig.HideWhileRunning = {
	-- Event HUD. The server already withholds these events from a tutorial player (v3.9.76), so this
	-- is the second line rather than the first - it also covers a tutorial replayed with /tutorial on
	-- a profile the server considers finished.
	"GameUI.MagicEventBar",
	"GameUI.MagicEventBanner",
	"GameUI.MeteorEventBar",
	"GameUI.MysteryShopBanner",

	-- THE UNLOCK BANNERS [Marc: "just remove the unlocking or any banners"]. These were the reason
	-- the header was pushed down the screen in v3.9.78 - the tutorial unlocks plots at steps 2, 4, 8,
	-- 10, 11 and 12, so PlotUnlockBanner fired repeatedly right where the instruction sits. Hiding
	-- them outright is the better answer than working around them, and it let the header go back up.
	"GameUI.PlotUnlockBanner",
	"GameUI.MaterialUnlockBanner",
	"GameUI.AchievementUnlockBanner",
	"GameUI.BiomeUnlockBanner",
	"GameUI.LootBanner",

	-- Bottom bar. The Shop button here is the EXCLUSIVE shop, not the merchant - step 6 sends the
	-- player to the merchant's own menu out in the world, so hiding this does not block it.
	"RivetUI.GameBars.BottomBar.Shop",
	"RivetUI.GameBars.BottomBar.Achievements",

	-- Top right. "Invite" is the island-helpers button - IslandPermissionController binds to it.
	"RivetUI.GameBars.SettingsBar.Settings",
	"RivetUI.GameBars.SettingsBar.Invite",
	-- Decorations (v3.9.463, moved here v3.9.466): a Gem shop and a placement mode are one more door away
	-- from the tutorial.
	"RivetUI.GameBars.SettingsBar.Decor",

	-- Starter pack banner and the playtime-rewards button.
	"RivetUI.GameBars.StarterPackBanner",
	"RivetUI.GameBars.RightBar.ClampingFrame.Rewards",

	-- THE MERCHANT TELEPORT BUTTON [Marc, v3.9.105].
	--
	-- MISSED BY THE Rewards ENTRY ABOVE, which is why it survived the original sweep: this button is a
	-- SIBLING of ClampingFrame rather than a child of it (MerchantTeleportController documents why -
	-- that frame's UIListLayout centres its children, so putting a second button inside it drags
	-- Rewards out of position). Hiding the RightBar's list never touched it.
	--
	-- IT BLOCKS NOTHING. Steps 4, 5 and 6 all involve the merchant, and none of them go through this
	-- button: the arrow walks the player to the stall at "0,-1" and the menu opens from standing on
	-- the pad. The button is a convenience shortcut, and during onboarding it is one more door to
	-- somewhere else - which is the whole reason this list exists.
	"RivetUI.GameBars.RightBar.MerchantTeleport",
}

-- THE FINISH (Marc: "when you complete the tutorial there should be fireworks").
--
-- Through the same FireworkEffect the plot expansion and the merchant already use, so finishing looks
-- like the game's other celebrations rather than like a system of its own.
--
-- LAUNCHED AROUND THE PLAYER, not at any fixed point: the tutorial ends wherever they happen to be
-- standing, and a burst somewhere else reads as unrelated to anything they just did.
-- WHICH STEP COUNTS AS "FINISHED" FOR THE CELEBRATION (Marc, v3.9.119: "after you upgrade right, it
-- should say the tutorial complete text with all the effects, but it should also help the player if
-- they reach bamboo first it should guide to the axe upgrade").
--
-- The banner and the fireworks used to wait for the LAST step, and the last step is AxeStation - an
-- ArmedBy step that sits silently until the player swings at bamboo with a level 1 axe. That might be
-- twenty minutes later, or never. So a player who had done everything the tutorial actually teaches got
-- no ending at all, and the celebration was hostage to a hint.
--
-- Naming the step instead means the run can keep going afterwards. Everything past this point still
-- runs, still reports to the server, and still reaches the funnel - it simply happens after the player
-- has been told they are done.
--
-- IT COSTS NOTHING TO STAY SILENT, because AxeStation is ArmedBy: that branch already hides the header,
-- hides Skip and calls RestoreChrome while it waits. So the moment the celebration ends the HUD comes
-- back and the tutorial is invisible until bamboo actually refuses them - which is precisely "help the
-- player if they reach bamboo".
--
-- nil disables this and the celebration goes back to firing only at the very end.
TutorialConfig.CompleteAfterStepId = "BuyUpgrade"

TutorialConfig.CompleteText = "Tutorial complete - good luck out there!"
TutorialConfig.CompleteHoldSeconds = 5
TutorialConfig.CompleteFireworks = {
	Count = 10,
	SpreadStuds = 20,
	StaggerSeconds = 0.16,
}

-- ARROWS are drawn by Client.GAME.World.PlotGuideController, which already does beam-to-target, a
-- spinning marker and a pulsing tint on the destination pad. This file only names the target.

-- =================================================================================================
-- THE STEPS
-- =================================================================================================
--
-- Each entry:
--   Id         stable string, used by /tutorial and by the analytics funnel. Never renumber.
--   Text       the header line
--   Arrow      { Coords = "x,y" } a plot | { Node = "Tree" } nearest node of that type | nil
--   Highlight  dot path from a ScreenGui under PlayerGui, or a function(ctx) -> Instance?
--   HighlightRing  optional, default true. false draws the spotlight WITHOUT the outline image.
--                  The dimming and the lit hole are the spotlight itself and are not optional - a step
--                  that wants neither of those has no Highlight at all. Opt-out, so every step that
--                  does not mention it keeps its ring.
--                  CURRENTLY USED BY NO STEP (v3.9.139). It was added for SeeMiners, which then lost
--                  its Highlight entirely - so the mechanism is live and tested but idle. Kept rather
--                  than unpicked because the next target big enough for the inflated ring to look
--                  wrong will want it, and it is one key.
--   Done       function(ctx) -> boolean
--
-- ctx gives the predicate everything it needs without the config touching services:
--   ctx.Count(Item)      inventory amount
--   ctx.Cash()           wallet cash
--   ctx.Owns(Coords)     plot unlocked
--   ctx.Data(Key)        any replicated profile key
--   ctx.Visible(Path)    is that GUI frame on screen
--   ctx.Workers(TypeId)  how many of that worker type exist
--   ctx.Elapsed()        seconds this step has been showing
--   ctx.Blocked(Tool, L) has ChopBlocked fired for this tool/level since the step began
--   ctx.Processing(C)    has the machine at Coords C taken a batch since the step began
TutorialConfig.Steps = {
	{
		-- TEN LOGS, NOT ONE [Marc]. One log proves the axe works and leaves the player standing at a
		-- pad they cannot pay for; ten is EXACTLY what the Sawmill costs, so the next instruction is
		-- affordable the moment it appears. A new player owns two trees at ~6 logs a harvest, so this
		-- is one harvest and a bit rather than a grind.
		Id = "ChopTree",
		--
		-- SAYS HOW, AND KEEPS COUNT (v3.9.577) [new-player playtest on a phone]. The old line never said chopping
		-- is press-and-hold: walking up to a tree does nothing, the axe stays on your back and there is no button.
		-- COUNTS WHAT IS ON THE SAWMILL'S PAD TOO. That pad sits on the straight line between the first two
		-- trees, so a player walking between them paid logs into it without being asked and watched their count
		-- go DOWN (7 to 2) under a step that wanted 10 in the bag. Those logs were never wasted - they go towards
		-- the Sawmill, which is the very next step - so they count, and the step cannot be undone by walking.
		Text = function(ctx)
			local Have = math.min(ctx.Count("Logs") + ctx.Deposited("0,1", "Logs"), 10)
			return ctx.HoldWord() .. " to chop: " .. Have .. "/10 logs"
		end,
		-- ArriveDistance (v3.9.577): PlotGuideController hides the chevrons within 20 studs by default. The first
		-- tree is 13 studs from spawn and its marker sits above the top of the screen, so the very first thing a
		-- new player saw pointed at nothing. 9 keeps them up until the tree is in chop range (10).
		Arrow = { Node = "Tree", ArriveDistance = 9 },
		Done = function(ctx)
			return ctx.Owns("0,1") or ctx.Count("Logs") + ctx.Deposited("0,1", "Logs") >= 10
		end,
	},
	{
		-- 0,1 is orthogonally adjacent to the starting plot, so this is reachable immediately and
		-- costs 10 Logs - roughly one harvest of the two trees a new player owns.
		Id = "BuySawmill",
		Text = "Unlock the Sawmill",
		Arrow = { Coords = "0,1", ArriveDistance = 6 },
		Done = function(ctx) return ctx.Owns("0,1") end,
	},
	{
		-- v3.9.398: names the button. "Turn your logs into planks" left a new player looking for HOW; the
		-- button on the Sawmill's panel reads PROCESS. TutorialService also tops their logs up to
		-- SawmillLogTopUp as this step opens, so the press always does something.
		Id = "MakePlanks",
		-- Kept short: the header is TextScaled, and the 43-character first draft shrank it visibly.
		Text = "Press PROCESS on the Sawmill",
		-- ArriveDistance 8 (v3.9.577): the Sawmill appears up to 18 studs to the side of the pad that bought it,
		-- often off screen, and this step dims everything - with the default 20 nothing said which way to look.
		-- Chevrons rather than a camera turn: the tutorial never moves the camera (GUIDE ONLY, top of this file).
		Arrow = { Coords = "0,1", ArriveDistance = 8 },
		-- THE SAME OUTLINE THE MERCHANT'S SELL ALL GETS (v3.9.399) [Marc: "for the merchant you have a UI
		-- border ... we should also have smth like that for the process button"]. The button lives on the
		-- Sawmill's world BillboardGui, which ProcessorPanelController adopts into PlayerGui as
		-- "_ProcessorPanel_<coords>"; TutorialUtils.GetRect already places a spotlight on a button inside a
		-- billboard. Off screen or out of range, the spotlight simply hides until it is in view again.
		-- The frame, not ActualButton (v3.9.577): the button's tap area is now bigger than the art (see
		-- ProcessorPanelController.BindPanel), and the hole should stay the shape of what they can see.
		Highlight = "_ProcessorPanel_0,1.Panel.Process",
		-- DONE ON THE PRESS, NOT THE FIRST PLANK (v3.9.485) [Marc: "for pressing the 'Process' button instead
		-- of waiting for it to be done, right after you click process it should complete that stage"].
		-- Processing is true once the server has accepted the press and queued the batch - a round trip
		-- after the click - so the step no longer stays up through the first plank. The batch carries on
		-- converting on its own while the next step shows.
		--
		-- Planks stay as the fallback, so anyone who already holds some still moves on as before.
		Done = function(ctx) return ctx.Processing("0,1") or ctx.Count("Planks") >= 1 end,
	},
	{
		Id = "BuyMerchant",
		-- NeedText (v3.9.577): MakePlanks leaves them 5 of the 8 logs this costs and nothing said to go and chop
		-- more; the same gap opens on every paid unlock below. See Context.NeedText.
		Text = function(ctx) return ctx.NeedText("0,-1", "Shop", "Unlock the Shop") end,
		Arrow = { Coords = "0,-1", ArriveDistance = 6 },
		Done = function(ctx) return ctx.Owns("0,-1") end,
	},
	{
		-- Planks are the ONLY thing a new player can sell - Logs, Stone and Bamboo are not in
		-- MerchantConfig.SellPrices at all - so this step is also where they learn that processing
		-- is what makes money, not gathering.
		-- SELL ALL, NOT SELL [Marc]. The footer carries both - "SELL" and "SELL ALL" side by side - and
		-- the tutorial pointed at the first one. Sell All is the button that actually empties the bag a
		-- new player has just filled, and it is the one they will use from here on; teaching the
		-- one-at-a-time button first is teaching the slower habit.
		-- AND AN ARROW TO GET THERE [Marc, v3.9.110: "in the sell planks part of the tutorial there
		-- should be an arrow guiding the player to the shop open part"].
		--
		-- THE HIGHLIGHT ALONE COULD NOT HELP THEM. Its target lives inside MerchantMenu, and that menu
		-- only opens when the player is standing on the merchant's own pad - so until they had walked
		-- there on their own, this step was a line of text over a dimmed screen with nothing lit and
		-- nothing pointing anywhere. The same fault HireMiner was fixed for in v3.9.87.
		--
		-- "0,-1" is the merchant tile, bought one step earlier, so the arrow points AT the tile rather
		-- than at a buy pad - and ends when they arrive, which is exactly when the menu opens and the
		-- spotlight takes over.
		-- COMPLETES ON CASH GAINED, NOT CASH HELD [v3.9.118]. This was `Cash() > 0`, which was correct
		-- only while a new player started with nothing. They now start with 100 - the price of their
		-- first upgrade - so that test passed on this step's FIRST POLL and walked them straight past the
		-- one lesson that teaches where money comes from, without a plank being sold.
		Id = "SellPlanks",
		Text = "Sell your planks",
		Arrow = { Coords = "0,-1" },
		Highlight = "GameUI.MerchantMenu.Inner.SellSection.Footer.SellAllButton.ActualButton",
		Done = function(ctx) return ctx.CashGained() > 0 end,
	},
	-- SeeShop ("Check out the shop") STOOD HERE AND IS GONE [Marc, v3.9.158: "also remove check out the
	-- store stuff, just make them sell"].
	--
	-- It lit the merchant's Buy tab and completed once BuySection had been on screen for 2.5 seconds -
	-- a step that taught a tab the player is already looking at, wedged between selling their first
	-- planks and going to buy the worker hut. It had already been softened once (it used to require an
	-- actual purchase, ~75 planks of grinding); this removes it.
	--
	-- SELLING IS THE LESSON, AND IT SURVIVES INTACT. SellPlanks above is self-contained - its own arrow
	-- to the merchant tile, its own highlight on Sell All, and it completes on CashGained rather than on
	-- cash held - so nothing here was propping it up, and nothing after it was leaning on the Buy tab
	-- having been opened. BuyHut below carries its own arrow.
	--
	-- THAT CHECK IS NOT A FORMALITY IN THIS FILE: removing UpgradeWorker broke SeeMiners, and removing
	-- SeeUpgrades moved its job onto BuyUpgrade, both because the removed step was the thing that had
	-- opened a menu the next one pointed inside. Neither applies here.
	-- SeeUpgrades USED TO SIT HERE and was removed at Marc's request, v3.9.113: "after I see the shop
	-- it shouldn't prompt to check the upgrades menu". It was a textless step that lit the bottom-bar
	-- Upgrades button and completed when the menu opened - an interruption between selling your first
	-- planks and going to buy the worker hut, for a button that is on screen permanently anyway.
	--
	-- REMOVING IT MOVED ITS JOB TO BuyUpgrade, see the note there. That step always pointed INSIDE the
	-- upgrades menu, and only worked because this one had just taught the player to open it.
	{
		-- 1,2 is two plots away from anything owned, so the arrow targets the hut and the guide
		-- resolves the nearest pad on the way - the player is never pointed at a tile they cannot buy.
		Id = "BuyHut",
		Text = function(ctx) return ctx.NeedText("1,2", "Worker Hut", "Unlock the Worker Hut") end,
		Arrow = { Coords = "1,2", ArriveDistance = 6 },
		Done = function(ctx) return ctx.Owns("1,2") end,
	},
	-- SeeMiners ("Check out your workers") STOOD HERE AND IS GONE [Marc, v3.9.154: "remove the 'check
	-- out your workers' thing in the tutorial"].
	--
	-- It pointed the arrow at the hut and waited for the Miner row to be on screen for three seconds. It
	-- had already been whittled down twice - v3.9.137 took its outline off, v3.9.139 took the whole
	-- highlight - so what was left was a step that asked the player to look at something and do nothing.
	--
	-- NOTHING ELSE DEPENDED ON IT, checked rather than assumed: no code outside this file ever named it,
	-- and the steps around it stand on their own - BuyHut ends on owning "1,2" and BuyRamp begins on the
	-- ramp pad, so no step was leaning on this one to have opened a menu first. That HAD been true of
	-- SeeMiners itself, which is why removing UpgradeWorker before it broke it; this one leaves no such
	-- debt behind.
	--
	-- THE FUNNEL IS SAFE. FunnelAnalytics dedupes on the step NAME, so a removed name is simply never
	-- sent again - no renumbering and no re-opened steps for players who already passed it. The tutorial
	-- is now thirteen steps (SeeShop went too, in v3.9.158) and the funnel two shorter; do not rename
	-- the survivors to tidy the gaps.
	{
		-- THE STONE LANE, ONE PLOT AT A TIME [Marc: "the stone plot shows the wrong place, make it
		-- show the ramp button and then the top ramp plot then the stone plot"].
		--
		-- This was ONE step pointing straight at "-2,3", and it sent players the wrong way. Stone is
		-- not simply west of spawn - it is on the MIDDLE TERRACE, and the island is three flat levels
		-- where a buy pad may only offer a tile on its own level. The only way up on this side is the
		-- ramp at "-1,2".
		--
		-- So the route is three purchases, and PlotExpansionConfig already names it as "THE STONE
		-- LANE" in exactly these terms:
		--
		--   "-1,2"  Planks 10   RAMP to the middle terrace
		--   "-1,3"  Planks 20   the plot the ramp climbs onto
		--   "-2,3"  Planks 30   FOUR ROCK NODES - the nearest stone in the game
		--
		-- Splitting it also makes each arrow land on a pad the player can actually use right now,
		-- rather than on a tile three purchases away.
		Id = "BuyRamp",
		Text = function(ctx) return ctx.NeedText("-1,2", "Ramp", "Unlock the ramp") end,
		Arrow = { Coords = "-1,2", ArriveDistance = 6 },
		Done = function(ctx) return ctx.Owns("-1,2") end,
	},
	{
		Id = "BuyRampTop",
		Text = function(ctx) return ctx.NeedText("-1,3", "Ramp plot", "Unlock the plot up the ramp") end,
		Arrow = { Coords = "-1,3", ArriveDistance = 6 },
		Done = function(ctx) return ctx.Owns("-1,3") end,
	},
	{
		-- The buy pad already renders a per-material "paid/total" readout, so the amount still needed
		-- is on screen without this adding anything.
		Id = "BuyStonePlot",
		Text = function(ctx) return ctx.NeedText("-2,3", "Stone plot", "Unlock a stone plot") end,
		Arrow = { Coords = "-2,3", ArriveDistance = 6 },
		Done = function(ctx) return ctx.Owns("-2,3") end,
	},
	{
		-- Rock has NO RequiredToolLevel, so the starting pickaxe already works here.
		Id = "MineStone",
		Text = "Mine some stone",
		Arrow = { Node = "Rock", ArriveDistance = 9 },
		Done = function(ctx) return ctx.Count("Stone") >= 1 end,
	},
	{
		-- GUIDED ALL THE WAY TO THE BUTTON [Marc: "for the hire miner guide the player to worker UI
		-- button make this for anything worker hut related"].
		--
		-- THERE IS NO HUD BUTTON THAT OPENS THE WORKER MENU - checked, the hut PAD is the only way in
		-- (WorkerMenuController re-opens it from a proximity heartbeat). And HirePanel is two clicks
		-- past that: open the menu, press an empty Miner slot, and only then does its Hire button
		-- exist. This step used to point straight at that last button, so until the player had already
		-- navigated there on their own the spotlight had nothing to land on and the screen just dimmed.
		--
		-- So it now follows them in, deepest target first:
		--   panel open        -> the Hire button in it
		--   menu open         -> the empty Miner slot, which is what OPENS that panel
		--   neither           -> nothing lit, and the ARROW walks them to the hut
		--
		-- Arrow at the hut ("1,2"), which is the "anything worker hut related" half of the request. It used
		-- to read "same arrow as SeeMiners"; that step was removed in v3.9.154, so this names the pad.
		Id = "HireMiner",
		Text = "Hire a Miner",
		Arrow = { Coords = "1,2" },
		Highlight = function(ctx)
			if ctx.Visible("GameUI.HirePanel") then
				return ctx.Find("GameUI.HirePanel.Footer.HireButton.ActualButton")
			end

			-- Slots are named Hire<N> once unlocked and Locked<N> while they are not - by this step
			-- stone has been mined, so a Miner slot is hireable. Searched rather than hardcoded: the
			-- number depends on how many workers of that type already exist.
			local Cards = ctx.Find("GameUI.WorkersMenu.Inner.ScrollingFrame.Hold.Miner.Cards")
			if Cards then
				for _, Child in ipairs(Cards:GetChildren()) do
					if Child:IsA("GuiObject") and Child.Name:match("^Hire%d") then
						return Child:FindFirstChild("ActualButton") or Child
					end
				end
			end

			return nil
		end,
		Done = function(ctx) return ctx.Workers("Miner") >= 1 end,
	},
	{
		-- NOW THE ONLY UPGRADES STEP [v3.9.113]. It was the second half of SeeUpgrades, which has been
		-- removed - so this has to do both halves: get the menu OPEN, then point at the row.
		--
		-- A FIXED PATH WOULD HAVE BROKEN HERE, and this file has the receipt: removing UpgradeWorker
		-- broke SeeMiners the same way, because that step "worked only because the step BEFORE it had
		-- already put the worker menu on screen". A Highlight aimed inside a CLOSED menu lights nothing,
		-- and the player gets a dimmed screen with a line of text and no target - which is exactly what
		-- HireMiner (v3.9.87) and SellPlanks (v3.9.110) were each fixed for.
		--
		-- So it follows them in, deepest target first:
		--   menu open    -> the Walk Speed buy button inside it
		--   menu closed  -> the bottom-bar Upgrades button, which is what OPENS it
		--
		-- IT COMPLETES ON THE PURCHASE NOW [Marc, v3.9.120: "sometimes it doesn't even go to the next
		-- step and gets stuck in the first upgrade section even when you buy it"].
		--
		-- IT USED TO WAIT ON A DWELL, and that is the bug. VisibleFor counts CONTINUOUS visibility and
		-- zeroes itself the instant the thing closes:
		--
		--     if not Context.Visible(Path) then VisibleSince[Path] = nil return 0 end
		--
		-- So a player who opened the menu, bought the upgrade and closed it inside three seconds reset the
		-- clock to nothing and the step never completed - with no way to tell, because the predicate never
		-- looked at whether they had bought anything. Fidgeting with the menu reset it again, which is the
		-- "sometimes ten seconds" half of the same report.
		--
		-- The old reasoning for the dwell was that "asking for a real spend here would stall onboarding
		-- behind saving up". That was true when a new player started broke. Since v3.9.118 they start with
		-- exactly this upgrade's price, so the objection is gone and the honest test is affordable.
		--
		-- THE DWELL SURVIVES AS A FALLBACK, for anyone who has somehow spent that money before getting
		-- here: looking at the menu for three seconds still moves them on rather than stranding them.
		--
		-- ABSOLUTE, NOT "BOUGHT DURING THIS STEP", AND DELIBERATELY. A curious player can now afford Walk
		-- Speed from their first minute, so a relative test would demand a SECOND upgrade - 153 cash they
		-- would not have - and recreate the stuck bug somewhere new. If they have already bought their
		-- first upgrade, this step has nothing left to teach and passes.
		--
		-- SAFE TO READ Upgrades HERE ONLY BECAUSE IT IS NOW FORCE-SYNCED (v3.9.120). It was replicated but
		-- not pushed on join, so before the first purchase it read nil - and PlayerDataClient.Get retries
		-- for eighteen seconds on nil. In a quarter-second poll loop that would have turned a three second
		-- annoyance into a genuine freeze. See the note in PlayerDataTemplate.ForceSyncKeys.
		Id = "BuyUpgrade",
		Text = "Buy your first upgrade",
		Highlight = function(ctx)
			if ctx.Visible("GameUI.UpgradesMenu") then
				return ctx.Find("GameUI.UpgradesMenu.Inner.ScrollingFrame.Hold.WalkSpeed.BuyButton.ActualButton")
			end

			return ctx.Find("RivetUI.GameBars.BottomBar.Upgrades")
		end,
		Done = function(ctx)
			-- Bought it. The real answer, and it lands the moment the purchase replicates.
			local Levels = ctx.Data("Upgrades")
			if type(Levels) == "table" and (tonumber(Levels.WalkSpeed) or 0) >= 1 then
				return true
			end

			-- Could not, or would not. Seeing the menu is enough to move on.
			return ctx.VisibleFor("GameUI.UpgradesMenu") > 3
		end,
	},
	{
		-- ARMED BY THE GAME, NOT BY A POLL. ChopBlocked fires the instant a player swings at bamboo
		-- with a level 1 axe and carries the tool and level, so this step waits for the player to
		-- discover the wall themselves rather than announcing it.
		--
		-- DIRECTIONAL ONLY. Axe level 2 costs 2,500 cash; requiring the purchase would strand the
		-- tutorial for hours. Reaching the station is enough.
		Id = "AxeStation",
		Text = "Upgrade your axe for Bamboo",
		ArmedBy = { Tool = "Axe", Level = 2 },
		Arrow = { Coords = "3,1" },
		Done = function(ctx)
			return ctx.Owns("3,1") or ctx.Visible("GameUI.AxeUpgradeMenu") or (ctx.Data("AxeLevel") or 1) >= 2
		end,
	},
}

function TutorialConfig.StepCount()
	return #TutorialConfig.Steps
end

function TutorialConfig.GetStep(Index)
	return TutorialConfig.Steps[Index]
end

-- The index of a step by its Id, so /tutorial can take a name as well as a number.
function TutorialConfig.IndexOf(Id)
	for Index, Step in ipairs(TutorialConfig.Steps) do
		if Step.Id == Id then
			return Index
		end
	end
	return nil
end

return TutorialConfig
