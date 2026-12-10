-- MagicEventConfig.luau
-- The centre-island event tree: ONE tree, ONE health pool, SHARED BY THE WHOLE SERVER.
--
-- THIS IS NOT A MEGA TREE, and deliberately does not go through MegaTreeService. That service keys
-- progress Player -> Biome -> Hits because every island is a private clone and every player has their
-- own copy of the tree. Here the opposite is true: there is exactly one tree in the world and every
-- swing from every player lands on the same number. Sharing code between the two would mean bending a
-- per-player system into a global one, which is how you end up with a boss that quietly tracks six
-- separate health bars.
--
-- It is also NOT a ResourceNode, for the same reason a Mega Tree is not: tool tiers, lucky doubles and
-- Frenzy's one-hit rule would let one levelled player erase a fight that is supposed to need everybody.
-- EVERY SWING IS WORTH THE SAME, from a fresh player's starting axe to a maxed one. That is the whole
-- point of a co-op boss - a new player has to be able to meaningfully help.
--
-- Used by:
--   Server.GAME.World.MagicEventService      owns the health, the kill, and who contributed
--   Client.GAME.World.MagicEventController   sends swings, draws the bar

local MagicEventConfig = {}

MagicEventConfig.Enabled = true

-- WHERE IT LIVES. The island model sits at the centroid of the six island slots, so it is equidistant
-- from every player's home.
MagicEventConfig.ModelName = "MagicEvent"
MagicEventConfig.TreeName = "Magic_Tree"

-- HEALTH, shared by the entire server.
--
-- SIX PLAYERS IS THE MAX, so a full server is the fastest this can ever be felled - there is no
-- population above six to tune for, and the top of the table below IS the ceiling.
--
-- At the 0.45s swing cadence below, one player lands about 2.2 hits a second, so 2000 is roughly:
--
--   1 player    ~15 minutes
--   2 players   ~7.5 minutes
--   3 players   ~5 minutes
--   4 players   ~3.75 minutes
--   6 players   ~2.5 minutes    <- a full server, the floor
--
-- Solo is deliberately POSSIBLE but punishing rather than impossible. A wall a lone player cannot
-- dent at all is a wall they walk away from; fifteen minutes alone against two and a half together
-- makes the point without locking anyone out.
--
-- THE WINDOW LENGTH IS WHAT REALLY DECIDES THIS. Whatever the event window ends up being, it sets
-- how many players are actually REQUIRED: a ten minute window makes solo fail and two succeed, a five
-- minute window means three or more. Retune here once that number exists, not before.
MagicEventConfig.TotalHealth = 1250

-- Damage per swing. A separate number from the health so the two can be tuned independently, and so a
-- future "everyone hits harder while the server is full" style bonus has somewhere to land WITHOUT
-- reintroducing per-player damage differences.
MagicEventConfig.HitDamage = 1

-- WHAT A GALAXY TOOLS OWNER HITS FOR INSTEAD (Marc, v3.9.28).
--
-- THE PASS OTHERWISE DOES NOTHING HERE, WHICH IS THE POINT OF THIS NUMBER. Everything Galaxy Tools
-- buys is about hitting SEVERAL NODES AT ONCE - ExtraTargets, ChainRadiusStuds, InstantFell - and the
-- Magic Mega Tree is one model with one shared health pool. There is nothing to chain to, so a pass
-- owner was swinging for exactly the same 1 as everybody else at the biggest fight in the game.
--
-- This is the one place the event pays attention to who is swinging. The header's "flat 1 damage per
-- swing regardless of axe tier, so a new player can help" still holds for TOOL TIER - an Axe 3 hits
-- for the same as an Axe 1 - and this is a PASS, which is a different promise.
MagicEventConfig.GalaxyHitDamage = 3

-- TWO DEBOUNCES, copied from MegaTreeConfig for the reason documented there.
--
-- HitRequestSeconds is what the CLIENT waits between requests and matches the 0.45s swing cadence, so
-- one swing is one hit. HitDebounceSeconds is what the SERVER enforces and is deliberately SHORTER -
-- the gap is the cushion for network jitter. Set them equal and any jitter pushes a request inside the
-- window where it is silently dropped, which reads to the player as swings that do not register.
MagicEventConfig.HitRequestSeconds = 0.45
MagicEventConfig.HitDebounceSeconds = 0.36

-- CHOP RANGE, measured FLAT on XZ from the tree's centre - the same trick MegaTreeUtils uses, and for
-- a stronger reason here.
--
-- This trunk mesh is 75 studs across. Its SURFACE is therefore ~38 studs from the centre the distance
-- is measured to, so a player standing with their face against the bark already reads as 38 away. The
-- Mega Tree's range of 20 would refuse every hit anyone could physically land.
--
-- 47 IS DERIVED, NOT PICKED [v3.9.91, reported: "the hitbox of the magic tree is a bit too big and
-- can be chopped from a farther range than usually expected"].
--
-- MEASURED, because the number only means anything next to the trunk's own radius:
--
--   trunk mesh MYSTIC_TREE_Cylinder.003   75.1 x 74.8   ->  radius 37.4
--   an ordinary Tree1                      9.0 x  8.8   ->  radius  4.4, chopped at ToolEquipRange 13
--
-- So an ordinary tree is chopped from about 8.6 studs OFF THE BARK. At 55 this tree was chopped from
-- 55 - 37.4 = 17.6 studs off the bark, twice as far, which is exactly the report. (The server's +6
-- jitter slack made the outer limit 23.6, though the client refuses past ChopRange so only a lagging
-- player ever saw that.)
--
--   47 - 37.4 = 9.6 studs off the bark, which lines up with every other tree in the game.
--
-- RE-DERIVE THIS IF THE MODEL IS EVER RESCALED. The distance is measured to the BOUNDING CENTRE, so
-- the playable range is (ChopRange - trunk radius) and a wider trunk silently tightens it.
--
-- Still comfortably inside the island's 115x131 footprint - more so than 55 was - so you cannot chop
-- from the water.
-- BACK TO 55, AND IT NO LONGER DECIDES ANYTHING ON ITS OWN [v3.9.95].
--
-- TrunkReachStuds below is the real gate now, so this is only a cheap bounding test to skip the
-- raycast for someone nowhere near the island. It has to be LOOSER than the true rule or it would
-- clip legitimate hits: a player at the bark is 37.4 from the trunk centre, the reach adds 12, and
-- the tree's BOUNDING centre (what this is measured to) sits ~4 studs off the trunk's because the
-- 99-stud canopy drags it - so a real trunk hit can read up to ~53 here. 47 would have refused it.
MagicEventConfig.ChopRange = 55

-- HOW FAR OUT THE AXE ARMS ITSELF, read by ToolEquipController.
--
-- Wider than ChopRange, so the axe is in hand before you are close enough to swing rather than after
-- your first swing at nothing. Much wider than the Mega Tree's 30 for the same reason ChopRange is:
-- the trunk surface alone is ~38 studs from the centre this is measured to.
MagicEventConfig.ToolEquipRange = 80
MagicEventConfig.Tool = "Axe"

-- YOU MUST BE STANDING ON THE ISLAND [v3.9.94, Marc: "the tree's hitbox is massive"].
--
-- A RADIUS CANNOT EXPRESS THIS RULE, and the geometry is why. Measured, the island reaches 38 studs
-- east of the trunk, 41 west, 47 north and 58 south - it is not round. To exclude every water tile a
-- radius would have to be <= 38; to keep every patch of land usable it would have to be >= 58. No
-- single number does both.
--
-- So at ChopRange 47 you could float off the east, west or north shore and chop the boss without ever
-- landing - VERIFIED, the client's own gate allowed a chop from OceanTop at 40, 44 and 46 studs out on
-- three different sides. Tightening the radius until that stopped would have made most of the island
-- unchoppable instead.
--
-- The range stays as the cheap early-out; THIS is the rule. How far below the root to look for ground:
-- the root sits ~3 studs up, and the slack covers a jump without letting someone chop from a boat.
MagicEventConfig.GroundCheckStuds = 12

-- HOW FAR A SWING REACHES INTO THE TRUNK [v3.9.95, Marc: "currently you can hit it at a radius i just
-- want to be able to hit its trunk"].
--
-- A RANGE CHECK ANSWERS THE WRONG QUESTION. "Am I within N studs of the middle of the model" is a
-- circle, and on a tree whose canopy is 99 studs across that circle has little to do with the wood -
-- you could stand off to one side, facing nowhere near it, and swing.
--
-- The rule is now: a ray from the swinger, along the way they are FACING, must land on the trunk
-- part. Flattened onto XZ so looking up or down does not matter, and include-filtered to the trunk
-- alone - the canopy and the VFX part are both CanQuery and both BIGGER than the trunk, so an
-- unfiltered ray is stopped by leaves before it ever reaches the bark.
--
-- 12 studs is measured against the rest of the game: an ordinary tree is chopped from about 8.6 studs
-- off its bark, and this leaves a little more for a trunk you cannot get flush against on every side.
--
-- AND THE BOUNDING BOX LIES ABOUT THIS TREE, which is the whole reason a range check felt so wrong.
-- The trunk MeshPart measures 75 studs across, but that box is mostly splayed roots and branch stubs.
-- Cast a ray inward and the REAL surface sits about SEVEN studs from centre at the height a player
-- stands - a trunk roughly 14 studs wide inside a 75 stud box.
--
--   worldY  4.07   surface at  7.6 studs from centre
--   worldY  8.07   surface at  7.2
--   worldY 12.07   surface at  6.9
--
-- So the old range of 55-to-the-bounding-centre let a player chop from about FORTY-EIGHT studs from
-- the actual wood, anywhere on the island, facing any direction. With this rule the reachable zone is
-- ~20 studs from the trunk centre and you have to be looking at it. MEASURED after the change:
-- facing the trunk succeeds at 10-20 studs from centre and fails from 22 out; facing away always
-- fails.
MagicEventConfig.TrunkReachStuds = 12

-- THE DEATH SEQUENCE, reusing the Mega Tree's effects with this tree's proportions.
--
-- The Mega Tree's own numbers do NOT transfer. Its canopy is 34 studs across and these are authored
-- against that; this canopy is 98 wide and 56 tall, so a burst tuned for the smaller tree is swallowed
-- whole by the leaves. Scale and burst points both go up.
MagicEventConfig.DestroyVfxNames = { "TreeBreakVFX", "ItemExplosion" }
MagicEventConfig.DestroyVfxFolder = "FX_Assets"
MagicEventConfig.DestroyVfxSeconds = 0.9
-- Emitters fill their part's VOLUME, so scaling the part is what widens the burst. 5 was tuned for a
-- 34 stud tree; this one is nearly three times that.
MagicEventConfig.DestroyVfxScale = 12
-- Spread up the trunk rather than fired once at the pivot - the pivot sits inside the canopy, where a
-- burst is hidden by the leaves.
MagicEventConfig.DestroyVfxBurstPoints = 5
MagicEventConfig.DestroySoundNames = { "Tree_Fall", "MagicExplosive", "MagicReveal" }

-- FIREWORKS, launched around the PLAYER rather than the tree.
--
-- By the time they fire the tree is gone, and a burst centred on empty ground reads as unrelated to
-- anything. Everyone who is there gets their own.
--
-- NO WHITE FLASH AND NO CUTSCENE. Those are the Mega Tree's FIRST-KILL moment; this event repeats,
-- and a full-screen wash every few hours would go from spectacle to nuisance fast.
MagicEventConfig.FireworkCount = 8
MagicEventConfig.FireworkDelay = 0.35
MagicEventConfig.FireworkSpreadStuds = 16
MagicEventConfig.FireworkStaggerSeconds = 0.14

-- HOW OFTEN THE SERVER TELLS EVERYONE THE NUMBER.
--
-- NOT once per hit. A full six-player server swinging at 2.2/sec is ~13 hits a second, and firing
-- all six clients on each one is ~80 remote messages a second for a bar that moves in single digits.
-- The health is accumulated and flushed on a fixed tick instead.
--
-- The KILL always sends immediately regardless of the tick, because "it died" is the one update that
-- must not arrive late.
MagicEventConfig.BroadcastPerSecond = 10

-- THE SCHEDULE, in seconds past the hour.
--
-- Derived from os.time() % CycleSeconds rather than from a timer, which is the shape MysteryShopConfig
-- already proved out: it cannot drift, it survives a server restart, and a server that has been up for
-- nine hours agrees with one that started thirty seconds ago. That last part is what makes this a
-- GLOBAL event rather than a per-server one - players will say "it spawns at half past", and that has
-- to be true everywhere.
--
-- OPEN AT :30, DELIBERATELY. The Mystery Shop runs :00 to :10. Landing the event on top of it would
-- split attention between the two things in the game that are both time-limited and both worth
-- dropping everything for. Half past puts twenty clear minutes between them.
--
-- SHIPPING VALUES.
--
-- Three times a day, at :30 past an 8-hour boundary, for fifteen minutes, against 2000 health.
--
-- EIGHT HOURS, NOT SIX, SO THE METEOR SHOWER CAN INTERLEAVE. Both events run on the same cycle length
-- offset four hours apart, which puts a timed event on the clock every four hours forever:
--
--   Magic Mega Tree   00:30, 08:30, 16:30 UTC
--   Meteor Shower     04:30, 12:30, 20:30 UTC
--
-- Cycle length is what makes that stable. On a 6-hour tree and an 8-hour shower the two drift against
-- each other and realign daily, so whatever offset was chosen one shower a day landed on top of a
-- tree. Same cycle, different offset, and the spacing can never drift.
--
-- Fifteen minutes is the window because the island is ~786 studs out and players SAIL to it, so a real
-- slice of it is travel rather than chopping. At ten, someone who noticed the banner late could spend
-- most of their window at sea and arrive to a fight already lost.
--
-- TO TEST, DO NOT EDIT THESE. Use /magic-event, which spawns one immediately whatever the clock says,
-- and /magic-event stop to end it. That command exists precisely so these numbers stop being touched
-- and left wrong.
-- EVERY THIRTY MINUTES, ON THE HOUR AND THE HALF HOUR (v3.9.67, Marc's call). Was 28800 - three
-- times a day - which is why the v3.9.65 bug survived so long: it was only observable for fifteen
-- minutes, twice a day.
--
-- WHY THIS LANDS ON A READABLE CLOCK TIME. GetCycleIndex is floor(os.time() / CycleSeconds) and
-- os.time() is seconds since midnight UTC, so a cycle whose length DIVIDES AN HOUR always has its
-- boundaries on real clock minutes. 1800 divides 3600, so the tree opens at xx:00 and xx:30 exactly,
-- with OpenAtSecond 0. Pick a cycle length that does not divide 3600 and the windows will wander to
-- arbitrary minutes past the hour.
--
-- OpenAtSecond MOVED WITH THE CYCLE, and it had to. It was 1800 against an 8-hour cycle; IsWindowOpen
-- asks `Into >= OpenAtSecond` where Into can only reach CycleSeconds - 1, so an offset at or above the
-- cycle length means the window NEVER OPENS AGAIN, silently, with nothing logged. THE RULE: keep
-- OpenAtSecond + OpenSeconds <= CycleSeconds, or the window either never opens or is cut off at the
-- boundary.
--
-- THE SHOWER RUNS ON A DIFFERENT LENGTH NOW (1200) AND THAT IS SAFE, which reverses the warning
-- further up this file. That warning was about 6h against 8h, where the two realign only once a day
-- and no offset avoids a collision. 1800 and 1200 both divide 3600, so the pair repeats EXACTLY every
-- hour: the overlaps are fixed, known and listed in MeteorEventConfig rather than drifting.
-- ONCE AN HOUR, ON THE HOUR (v3.9.69, Marc's call). Was 1800 - twice an hour - which put the tree up
-- 50% of the time and made the biggest event in the game routine.
--
-- SCARCITY IS THE POINT. At once an hour the tree is up 15 minutes in 60, so seeing the island rise is
-- an occasion rather than the default state of the sea.
-- ALTERNATING WITH THE METEOR SHOWER, three hours apart.
--
-- Both run on a SIX hour cycle; this one sits three hours after the shower, so the day reads:
--
--   00:30 Meteor   03:30 Tree   06:30 Meteor   09:30 Tree   12:30 Meteor   ...
--
-- EQUAL CYCLE LENGTHS ARE WHAT MAKE THAT HOLD. Two different lengths drift against each other and
-- realign daily, so whatever offset is chosen one event a day ends up on top of the other. Change one
-- of these and MeteorEventConfig has to change with it.
--
-- OpenAtSecond is 3h30m = 12600: three hours of offset from the shower, plus the :30 that keeps both
-- clear of the Mystery Shop's hourly :00-:10.
--
-- THE RULE: OpenAtSecond + OpenSeconds <= CycleSeconds, or the window is cut short at the boundary or
-- never opens at all and nothing is logged. 12600 + 900 = 13500, well inside 21600.
MagicEventConfig.CycleSeconds = 21600
MagicEventConfig.OpenAtSecond = 12600
MagicEventConfig.OpenSeconds = 900

-- The shipping schedule is :30 every 6 hours rather than hourly, which is why CycleSeconds exists as a
-- number at all: the whole schedule moves by editing it, and nothing else has to agree.

-- OVERRIDE for working on the fight itself. With this true the window is ignored and the tree is
-- always up. It is not the shipping path - leave it false unless you are actively tuning.
MagicEventConfig.ForceActive = false

-- HOW FAR THE ISLAND DROPS when the event is not running.
--
-- The island top sits 101.6 studs above the waterline, so 100 leaves the treetop 1.6 studs PROUD of
-- the surface - from a boat that reads as a small object poking out of the sea rather than as nothing
-- at all. 120 puts it 18 studs under, which is properly gone.
-- HOW FAR THE ISLAND DROPS when the event is not running.
--
-- MEASURED AGAINST THE SEABED, NOT THE WATERLINE - that was the mistake the first time. 120 put the
-- treetop 18 studs under the surface, which sounded hidden, but the OceanFloor meshes under this
-- island top out at y=-37.5 and the treetop landed at -35.3. So it sat two studs PROUD OF THE SAND and
-- you could see it poking out of the seabed.
--
-- 150 puts the top at -65.3, roughly 28 studs into the sand. Being buried well past the surface also
-- means an uneven seabed cannot expose it somewhere the sample missed.
MagicEventConfig.HiddenDropStuds = 150

-- How long the island stays up after the tree falls, before it sinks.
--
-- Not zero: the kill is the payoff, and dropping the ground out from under everyone the instant it
-- lands would cut off the moment people came for. The rest of the window is NOT waited out - once the
-- tree is down there is nothing left to do there.
MagicEventConfig.LingerAfterKillSeconds = 20

-- Which cycle we are in. Anything that needs to be the same for everyone this hour is seeded from it.
function MagicEventConfig.GetCycleIndex(Now)
	return math.floor((tonumber(Now) or os.time()) / MagicEventConfig.CycleSeconds)
end

-- Seconds since this cycle began.
function MagicEventConfig.SecondsIntoCycle(Now)
	return (tonumber(Now) or os.time()) % MagicEventConfig.CycleSeconds
end

function MagicEventConfig.IsWindowOpen(Now)
	local Into = MagicEventConfig.SecondsIntoCycle(Now)
	return Into >= MagicEventConfig.OpenAtSecond
		and Into < MagicEventConfig.OpenAtSecond + MagicEventConfig.OpenSeconds
end

-- The wall-clock moment this window shuts. Sent to clients for the countdown, so it has to be an
-- absolute os.time() stamp rather than a remaining duration - a duration would need re-sending every
-- second and would still be wrong for anyone who joined between sends.
function MagicEventConfig.WindowEndsAt(Now)
	local At = tonumber(Now) or os.time()
	local Into = MagicEventConfig.SecondsIntoCycle(At)
	return At + ((MagicEventConfig.OpenAtSecond + MagicEventConfig.OpenSeconds) - Into)
end

function MagicEventConfig.SecondsUntilOpen(Now)
	local At = tonumber(Now) or os.time()
	local Into = MagicEventConfig.SecondsIntoCycle(At)
	if Into < MagicEventConfig.OpenAtSecond then
		return MagicEventConfig.OpenAtSecond - Into
	end
	return (MagicEventConfig.CycleSeconds - Into) + MagicEventConfig.OpenAtSecond
end

-- THE RISE.
--
-- The island is welded into ONE assembly at startup and moved by a single anchored root, so the tween
-- is one part's CFrame rather than 81 separate property changes replicating every frame.
MagicEventConfig.RiseSeconds = 6

-- THE SAME SPEED GOING DOWN. It was quicker on the way out on the theory that nobody watches the
-- sink, but the two movements read as one mechanism and a fast retreat after a slow rise looks like
-- the island being yanked rather than settling back under.
MagicEventConfig.SinkSeconds = 6

-- SOUND OF IT COMING UP. SFX.Rumble is 117 seconds long - far longer than the rise - so it is faded
-- out rather than left to run, or it would still be playing several minutes into the fight.
-- THE MUSIC, for the duration of the event.
--
-- SoundService.Playlists.MagicEvent already exists with three tracks, and RIVET's PlaylistController
-- discovers playlist folders automatically - so this only has to force and unforce it by name.
MagicEventConfig.MusicPlaylistName = "MagicEvent"

-- PlaylistController swaps playlists with StopAllTracks() then Play(), which is a hard cut. Fading the
-- MusicSoundGroup either side of the swap turns that into a transition. Half the fade is spent going
-- down and half coming back, so this is the TOTAL.
MagicEventConfig.MusicFadeSeconds = 1.6

MagicEventConfig.RumbleSoundName = "Rumble"
MagicEventConfig.RumbleFadeSeconds = 3
MagicEventConfig.RumbleVolume = 0.6

-- THE SKY, applied through the lighthouse rather than by writing Lighting directly.
--
-- LighthouseController is the ONLY thing in the game allowed to touch Lighting - that is what makes
-- day and night per player instead of per server. So the event borrows Lighting the same way the Mega
-- Tree cutscene borrows it: Apply("Magic") on the way in, Apply(GetMode()) on the way out. Handing it
-- back through GetMode is what returns a player who chose Night to NIGHT rather than to the default
-- Day - a snapshot-and-restore would get that wrong for everyone who had touched the lighthouse.
MagicEventConfig.SkyPresetName = "Magic"

-- How long the sky takes to change. Not instant: a hard cut between skyboxes reads as a glitch.
MagicEventConfig.SkyFadeSeconds = 2

-- SOUND. Same rolloff shape as the Mega Tree, but audible much further out: this is a server event and
-- hearing it from your own island is part of the draw.
-- REACTION PER HIT, scaled across the fight so the last swings land harder than the first. Ported
-- from MegaTreeConfig - the numbers are its numbers, since the feel was already tuned there.
-- PER-HIT IMPACT PARTICLES, the same burst an ordinary tree throws.
--
-- Same asset the Mega Tree uses, but the placement numbers do NOT transfer. Its trunk is 19 studs
-- across and it steps the burst 9 studs back toward the chopper to land it on the face being hit;
-- this trunk is 75 across, so its SURFACE is ~38 studs from centre. At 9 the burst would go off deep
-- inside the trunk where nothing is visible.
MagicEventConfig.HitVfxName = "Tree Cutting VFX"
MagicEventConfig.HitVfxFolderName = "Particles"
MagicEventConfig.HitVfxFallbackFolderName = "FX_Assets"

-- HOW FAR INSIDE THE BARK the burst sits.
--
-- The burst is placed on the trunk's surface facing whoever swung, worked out from the trunk part's
-- own radius rather than a fixed distance. It used to step a flat 34 studs back from the tree's
-- BOUNDING centre, which the 99-stud canopy drags 3.8 studs off the trunk's - so the burst buried
-- itself in the wood on one side of the tree and appeared out behind the player on the other.
MagicEventConfig.HitVfxSurfaceInset = 3
-- HEIGHT ABOVE THE BASE OF THE TRUNK, exactly as an ordinary tree measures it [v3.9.92].
--
-- THREE READINGS OF THIS NUMBER IN TWO VERSIONS, so the history is worth keeping short and straight:
--   it was 5 "above the chopper's feet", but the code added it to the ROOT part, 3 studs higher
--   v3.9.91 set it to 0.5 to sit at the swing - still measured from the PLAYER
--   v3.9.92 measures it from the TREE instead, which is what normal chopping does, so it is 3 again
--
-- ResourceNodeCatalog.Settings.HitVfxHeight is 3, measured up from the node's own base. This is now
-- the same number measured the same way, from the trunk's base - so the burst is at the foot of the
-- trunk where an axe lands, and does not move because the chopper is standing somewhere higher.
MagicEventConfig.HitVfxHeight = 3
MagicEventConfig.HitVfxSizeScale = 3.2
MagicEventConfig.HitVfxSeconds = 0.12

-- CAMERA SHAKE PER SWING [v3.9.94, Marc: "reduce the screenshake when hitting the magic mega tree it
-- becomes a headache"].
--
-- THE NUMBERS CAME FROM THE MEGA TREE AND DO NOT BELONG ON AN EVENT THIS LONG. A Mega Tree is felled
-- in a handful of swings, so 0.3 studs of kick reads as impact. This tree is 1250 health at 1 damage
-- a swing and a 0.45s cadence - about NINE MINUTES of uninterrupted shaking, escalating to
-- 0.35 x 2.6 = 0.91 studs by the end, which is when people are swinging hardest.
--
-- For reference, an ORDINARY tree has no camera shake at all - ResourceNodeCatalog.Settings has no
-- shake keys. So the right answer here is "barely there", not "a smaller headache".
--
-- 0.1 with the escalation capped at 1.4 gives a peak of 0.14 studs against the old 0.91: an 85% cut,
-- still a perceptible tick on each hit.
MagicEventConfig.HitShakeStuds = 0.1
MagicEventConfig.HitShakeSeconds = 0.16
-- THE SHAKE STOPS GROWING, THE REST OF THE ESCALATION DOES NOT.
--
-- Escalation runs 1 -> 2.6 across the fight and drives BOTH the hit particles and the shake. The
-- particles growing is good feedback - the tree visibly giving way - but the shake growing is the
-- part that turns into a headache exactly when the fight is busiest. Capped separately so the two
-- can disagree.
MagicEventConfig.HitShakeEscalationMax = 1.4
MagicEventConfig.EscalationStart = 1
MagicEventConfig.EscalationEnd = 2.6
-- Above 1 the curve is slow early and steep late, so the tree feels like it is giving way at the end
-- rather than ramping evenly.
MagicEventConfig.EscalationExponent = 1.7

-- THE REWARD, placeholder until the potion exists.
--
-- Paid through InventoryService.GrantReward as a Currency reward, the same path every other payout in
-- the game takes, and shown through RewardsController.ShowLoot so it looks like every other reward
-- moment rather than inventing its own.
-- THE REWARD.
--
-- A LIST, so adding to it is a config edit rather than another branch in the service. It used to be one
-- item plus a cash amount in two separate fields, which meant every new reward needed code.
--
-- The Magic Processing Potion leads because it is the reason to be here - felling this tree is one of
-- the few ways to get one. The rest is a payout worth sailing 786 studs for: an event that needs a
-- server working together for fifteen minutes should beat a couple of minutes of chopping.
MagicEventConfig.Rewards = {
	{ Type = "Item", Name = "MagicProcessingPotion", Amount = 1 },
	{ Type = "Currency", Name = "Cash", Amount = 5000 },
	-- v3.9.548 [Marc: "... and the mega magic tree players should also get extra 500 gems" -> "make it 250"].
	{ Type = "Currency", Name = "Gems", Amount = 250 },
	{ Type = "Item", Name = "ResourcePotion2", Amount = 1 },
	{ Type = "Item", Name = "StrengthPotion1", Amount = 1 },
}

-- HOW MANY HITS EARN A PAYOUT.
--
-- The contribution gate. Set to 1 while testing with a 10 health tree; on the real 2000 health tree
-- this is what stops someone sailing over at the last second, tapping it twice and being paid the
-- same as the people who spent ten minutes on it.
MagicEventConfig.MinContributionHits = 1

MagicEventConfig.LootTitle = "Magical Mega Tree Destroyed!"
MagicEventConfig.LootHoldSeconds = 5

MagicEventConfig.HitSoundName = "TreeChop"
MagicEventConfig.HitSoundPitchVariance = 0.06
MagicEventConfig.SoundMinDistance = 40
MagicEventConfig.SoundMaxDistance = 400

-- Pitch climbs across the fight, which is the clearest progress cue there is - you can hear how close
-- the tree is without looking at the bar.
MagicEventConfig.HitPitchStart = 0.92
MagicEventConfig.HitPitchEnd = 1.18

-- BAR AND BANNER, both authored in StarterGui.GameUI rather than built in code.
--
-- MegaTreeController builds its bar at runtime, and that was the right call there because there was
-- nothing on screen to restyle. There is now: MagicEventBar is a clone of the shipped MegaTreeBar and
-- MagicEventBanner a clone of MysteryShopBanner, so both already match the game and can be edited in
-- Studio without touching this file.
MagicEventConfig.BarName = "MagicEventBar"
MagicEventConfig.BannerName = "MagicEventBanner"
MagicEventConfig.BarTitle = "MAGIC MEGA TREE"

-- THEY SHARE ONE SLOT at the top of the screen, deliberately. Near the tree you want the health; from
-- your own island you want to know the event is running and how long is left. Showing both would mean
-- stacking two banners in the busiest part of the screen.
--
-- BarShowRange is where the bar takes over. 250 puts it well inside the trip out to the island, so the
-- swap happens on approach rather than the moment you can swing.
MagicEventConfig.BarShowRange = 250

-- HOW MUCH FURTHER you have to walk back before the banner returns.
--
-- Without this the two widgets swap on a single distance, and a player standing on that exact line
-- watches them trade places every frame. The margin means crossing in once commits until you are
-- properly clear again.
MagicEventConfig.BarHideMargin = 40

MagicEventConfig.BarFadeSeconds = 0.25

-- HOW THE BANNER GETS OUT OF THE WAY when an unlock or shop banner needs the same slot.
--
-- It SLIDES up off the top of the screen rather than vanishing: appearing and disappearing on the
-- spot reads as a glitch, while sliding reads as the thing deliberately stepping aside. Coming back
-- is the same move reversed.
MagicEventConfig.BannerSlideSeconds = 0.35
-- Where it goes when hidden, in scale. Far enough above the top edge that the whole frame clears it
-- including its shadow, rather than leaving a sliver stuck to the ceiling.
MagicEventConfig.BannerHiddenY = -0.28

-- How long the "it has spawned" line stays up. Measured from the START OF THE WINDOW, not from when
-- the player first sees the bar - someone who joins at minute eight is not told it just spawned.
--
-- ZERO WOULD MEAN "FOR THE WHOLE WINDOW", which UpdateTimer supports. Left at 15: it was briefly set
-- to 0 while chasing the wrong bug and Marc confirmed the complaint was the HEALTH bar never showing,
-- not this line going. One number if that is ever wanted.
MagicEventConfig.SubtextSeconds = 15

-- HOW OFTEN THE STATE IS RE-SENT WHILE THE WINDOW IS OPEN, even with nothing happening (v3.9.65).
--
-- The broadcast tick used to send only when a HIT had made the state dirty, so a tree nobody was
-- swinging at produced no messages at all - and a client that missed the join sync had no way back
-- in. Together with the Ready handshake this is what stops a dropped update lasting the whole window.
-- One remote per second per server, against a fifteen minute event.
MagicEventConfig.KeepaliveSeconds = 1

return MagicEventConfig
