-- MeteorEventConfig.luau
-- The Meteor Shower: a timed event that plays out on EACH PLAYER'S OWN ISLAND.
--
-- DELIBERATELY NOT THE MAGIC MEGA TREE'S SHAPE. That event is one shared object with one shared health
-- pool and a contribution split; this one is a personal race - your meteors, your count, your reward.
-- The scheduling is the same because a schedule is a schedule, but nothing about the progress is.
--
-- Used by:
--   Server.GAME.World.MeteorEventService       drops them, tracks each player's count, pays out
--   Client.GAME.World.MeteorEventController    the bar, the sky, the impact sound

local MeteorEventConfig = {}

MeteorEventConfig.Enabled = true

-- THE SCHEDULE, in seconds past the cycle, derived from os.time() like MysteryShopConfig and
-- MagicEventConfig. Cannot drift, survives a restart, and every server agrees.
--
-- THREE A DAY, INTERLEAVED WITH THE MAGIC MEGA TREE. Both events run on the same 8-hour cycle offset
-- four hours apart, so there is a timed event every four hours and the spacing never changes:
--
--   Magic Mega Tree   00:30, 08:30, 16:30 UTC
--   Meteor Shower     04:30, 12:30, 20:30 UTC
--
-- MATCHING CYCLE LENGTHS IS WHAT MAKES THAT HOLD. With a 6-hour tree and an 8-hour shower the two
-- drift against each other and realign every day, so whatever offset was picked, one shower a day
-- landed on top of a tree - no offset avoided it. Equal cycles cannot drift.
--
-- 4h30m past the boundary: :30 to sit clear of the Mystery Shop's hourly :00-:10, plus the four hour
-- offset from the tree.
-- EVERY TWENTY MINUTES, AT xx:00, xx:20 AND xx:40 (v3.9.67, Marc's call).
--
-- 1200 divides 3600, so with OpenAtSecond 0 the boundaries land on those real clock minutes - see the
-- fuller note in MagicEventConfig on why a cycle length that divides an hour is what makes the
-- schedule readable at all.
--
-- OpenAtSecond MOVED WITH THE CYCLE. It was 16200, thirteen times the new cycle length, and an offset
-- at or above CycleSeconds means IsWindowOpen's `Into >= OpenAtSecond` can never be true - the shower
-- would simply have stopped running, silently. THE RULE: OpenAtSecond + OpenSeconds <= CycleSeconds.
--
-- THE CYCLES ARE NO LONGER EQUAL, WHICH THE NOTE ABOVE WARNS AGAINST, AND IT IS FINE HERE. That
-- warning came from 6h against 8h, which realign only once a day - so a collision was unavoidable and
-- unpredictable. 1800 and 1200 both divide 3600, so the two repeat EXACTLY every hour and the
-- overlaps are a fixed, known pattern rather than a drifting one:
--
--   :00-:10   tree + shower together    (both open on the hour, as asked)
--   :00-:15   tree
--   :15-:20   quiet
--   :20-:25   shower
--   :25-:50   quiet
--   :50-:55   shower
--   :55-:00   quiet
--
-- NOTHING EVER OVERLAPS NOW (v3.9.69). That matters more than tidiness: the tree is 786 studs out and
-- players SAIL to it, while the shower drops meteors on their OWN island - so the two events want the
-- player in opposite places, and an overlap is not two banners sharing a slot, it is a forced choice
-- where one event is lost entirely. A colliding five minute shower is a wasted shower.
--
-- A TWENTY MINUTE SHOWER COULD NOT AVOID THIS AND A THIRTY MINUTE ONE CAN. Searched exhaustively:
-- against a tree at 1800/900, all 1200 possible offsets of a 1200-second shower collide, best case one
-- window of three. Three slots spaced ten minutes apart mod thirty always hit a fifteen-minute busy
-- region. On a 1800 cycle there are 601 clean offsets. This is why the shower moved to twice an hour
-- rather than being nudged.
--
-- 1200 = xx:20 and xx:50, which leaves five clear minutes after the tree closes and five before the
-- hour turns.
-- ALTERNATING WITH THE MAGIC MEGA TREE, three hours apart.
--
-- Both run on a SIX hour cycle; the tree sits three hours after this one, so the day reads:
--
--   00:30 Meteor   03:30 Tree   06:30 Meteor   09:30 Tree   12:30 Meteor   ...
--
-- EQUAL CYCLE LENGTHS ARE WHAT MAKE THAT HOLD. Two different lengths drift against each other and
-- realign daily, so whatever offset is chosen one event a day ends up on top of the other. Change one
-- of these and the other has to change with it.
--
-- 21600 divides 3600, so the cycle boundaries land on real clock hours (00:00, 06:00, 12:00, 18:00
-- UTC) and the offset below reads straight off the clock.
--
-- :30 past, because the Mystery Shop owns :00 to :10 of every hour.
--
-- THE RULE from v3.9.66 still applies: OpenAtSecond + OpenSeconds <= CycleSeconds, or the window is
-- cut short at the boundary or never opens at all. 1800 + 600 = 2400, well inside 21600.
MeteorEventConfig.CycleSeconds = 21600
MeteorEventConfig.OpenAtSecond = 1800

-- FIVE MINUTES (v3.9.68, Marc's call). Was 600.
--
-- THE SPAWN PACING IS NOT DERIVED FROM THIS, so halving the window does not halve the drops: the drop
-- loop tops every player up to MaxOnGround (5) every SpawnIntervalSeconds (2) until TargetCount (20)
-- is reached, and none of those read OpenSeconds. Collecting 20 inside 300 seconds is one every 15
-- seconds, which is bound by how fast a player can walk between meteors rather than by how fast they
-- fall - so the target stays reachable and the consolation floor (ConsolationMinimum 10) is easy.
--
-- OpenSeconds IS still what WindowEndsAt and the /meteor-event command measure against, so the bar's
-- countdown and a forced event both follow this number with nothing else to change.
--
-- The rule from v3.9.66 still applies: OpenAtSecond + OpenSeconds <= CycleSeconds. 0 + 300 <= 1200.
MeteorEventConfig.OpenSeconds = 600

-- Tuning override. Ignores the window entirely; not the shipping path.
MeteorEventConfig.ForceActive = false

-- THE GOAL, per player. Not shared - see the header.
MeteorEventConfig.TargetCount = 20

-- HOW MANY CAN SIT ON THE GROUND AT ONCE.
--
-- This is the whole pacing mechanism. At five, a player who wanders off comes back to five and no more
-- however long they were away, so the event rewards being present rather than being lucky. It also
-- means collecting is what unblocks the next drop.
MeteorEventConfig.MaxOnGround = 5

-- How often the server drops ONE meteor, up to MaxOnGround.
--
-- This is the pacing dial now that they arrive one at a time rather than in a batch. From empty it
-- takes MaxOnGround x this to reach a full five, and after that every collection is replaced this many
-- seconds later.
--
-- 2 seconds: ten seconds to fill from empty, and a replacement lands about as fast as you can walk to
-- the next one - so the ground stays populated without meteors piling up faster than you collect.
MeteorEventConfig.SpawnIntervalSeconds = 2

-- THE FALL.
--
-- Meteor_falling is the model in the air; Meteor_Ground is what remains. They are different models,
-- not one model restyled, so the fall is a swap at the moment of impact.
--
-- HEIGHT LOWERED FROM 220. A 5-stud meteor starting 220 studs up is a speck, and the ease means it
-- barely moves for the first half-second - so unless you happened to be looking straight up you never
-- saw it. 120 starts it inside the range you would notice from ground level.
MeteorEventConfig.FallingModelName = "Meteor_falling"
MeteorEventConfig.GroundModelName = "Meteor_Ground"
MeteorEventConfig.ModelFolderName = "FX_Assets"
MeteorEventConfig.FallHeightStuds = 120
MeteorEventConfig.FallSeconds = 2.2

-- IMPACT. SFX.Meteor_impact is authored at volume 0.20, which is inaudible next to everything else
-- happening; raised here rather than editing the asset, which other things may use.
MeteorEventConfig.ImpactSoundName = "Meteor_impact"
MeteorEventConfig.ImpactVolume = 0.7
MeteorEventConfig.ImpactSoundMinDistance = 20
MeteorEventConfig.ImpactSoundMaxDistance = 220

-- THE LANDING EFFECT (v3.9.35).
--
-- There was never one. The Impact remote fired on every landing and the client played a SOUND and
-- nothing else, so a meteor arrived with a noise and no burst - which is exactly Marc's "the meteors
-- should have landing effects but not currently visible". The smoke on Meteor_Ground is the aftermath
-- and it was working; what was missing is the moment of impact itself.
--
-- SmallExplosion is the game's existing impact burst - the rockets and the Rockets power both use it
-- through PowerConfig - so a meteor hitting the ground reads as the same world rather than a new
-- effect invented for one event.
--
-- NOT GATED ON THE PARTICLES SETTING HERE: ParticleController sweeps Workspace and enforces that
-- globally on every emitter, which is why the twenty-odd effect systems do not each check it.
MeteorEventConfig.ImpactVfxFolderName = "FX_Assets"
MeteorEventConfig.ImpactVfxName = "SmallExplosion"
-- How long the emitters stay on. They are stopped rather than deleted so the tail finishes instead of
-- blinking out, the same shape as PlaceableRocketController's blast.
MeteorEventConfig.ImpactVfxSeconds = 0.35

-- PICKING ONE UP (v3.9.35).
--
-- Collecting was silent. ShinyPrize is what the game already plays when something shiny resolves - the
-- gold farmer's gilded node and the fairy's add both use it - so a meteor uses it too.
--
-- DRIVEN BY THE SERVER-CONFIRMED COUNT, not by the prompt: the controller plays it when the collected
-- number in a State packet goes UP. That needs no new remote and it cannot fire on a press the server
-- refused, which a prompt-side sound would.
MeteorEventConfig.CollectSoundName = "ShinyPrize"

-- COLLECTION. The prompt is authored to match every other prompt in the game - Custom style, no hold,
-- PageUp as the keyboard key, which is what the garden, fairy hut and boat dock all use.
MeteorEventConfig.PromptName = "MeteorPrompt"
MeteorEventConfig.PromptActionText = "Collect"
MeteorEventConfig.PromptObjectText = "Meteor"
MeteorEventConfig.PromptDistance = 12

-- WHEN THE WINDOW SHUTS, uncollected meteors fade rather than vanishing: transparency tweens up, the
-- emitters stop, then the model goes. Popping them out of existence in front of a player reads as a
-- bug rather than an ending.
MeteorEventConfig.FadeSeconds = 1.2

-- FINDING THE SURFACE TO SEAT A METEOR ON (v3.9.90).
--
-- THE SAME BUG ItemSpawnConfig DOCUMENTS AT SurfaceProbeUpStuds, in a second service that had its own
-- copy of the placement code and so did not get the v3.9.71 fix. FindGroundSpot raycasts against
-- parts NAMED "Land" - the tile's collision slab - but the visible ground is a MESH sitting on top of
-- that slab, so every meteor was seated a mesh-thickness underground.
--
-- MEASURED on six live meteors: every bottom sat exactly on the slab, and how far each was sunk
-- matched how far the mesh stood above the slab at that spot to two decimal places - 1.00, 1.01,
-- 1.01, 1.01 on the four that landed on open terrain. That is a reported bug: "a meteor got stuck in
-- the ground".
--
-- Same numbers and same reasoning as the item spawner: start LOW so a probe cannot seat a meteor on a
-- tree canopy, and reject any hit whose surface is not facing up.
MeteorEventConfig.SurfaceProbeUpStuds = 12
MeteorEventConfig.SurfaceProbeDownStuds = 16

-- THE REWARD.
--
-- A LIST, so adding to it is a config edit rather than another branch in the service.
--
-- The Gold Potion leads because it is the reason to chase meteors: twenty nodes turned gold is worth
-- far more than the cash beside it, and this event is its only source.
MeteorEventConfig.Rewards = {
	{ Type = "Item", Name = "GoldPotion", Amount = 1 },
	{ Type = "Currency", Name = "Cash", Amount = 5000 },
	-- v3.9.548 [Marc: "for completing the meteor shower event and the mega magic tree players should also get extra
	-- 500 gems" -> "make it 250"]. Completing only - the consolation list below stays cash.
	{ Type = "Currency", Name = "Gems", Amount = 250 },
	{ Type = "Item", Name = "ResourcePotion2", Amount = 1 },
	{ Type = "Item", Name = "StrengthPotion1", Amount = 1 },
}

-- FOR NOT QUITE FINISHING. Ten of twenty is a real effort and paying nothing for it is what makes an
-- event feel punishing rather than optional. No Gold Potion here - that is the prize for finishing.
MeteorEventConfig.ConsolationRewards = {
	{ Type = "Currency", Name = "Cash", Amount = 1000 },
}

MeteorEventConfig.ConsolationMinimum = 10

MeteorEventConfig.LootTitle = "Meteor Shower Complete!"
MeteorEventConfig.ConsolationTitle = "Meteor Shower Ended"
MeteorEventConfig.LootHoldSeconds = 5

-- THE SKY, for the duration.
--
-- Applied through LighthouseController like the Magic event's, and restored to whatever the player had
-- afterwards. NOTE: the MeteorShower sky asset does not exist yet - until it is imported and a preset
-- of this name is added to LighthouseConfig, the swap is skipped and everything else still runs.
MeteorEventConfig.SkyPresetName = "MeteorShower"

-- THE MUSIC, for the duration.
--
-- SoundService.Playlists.MeteorEvent, forced through RIVET's PlaylistController and handed straight
-- back when the event ends - so the player's own region music resumes wherever it should, rather than
-- this having to remember what was playing.
MeteorEventConfig.MusicPlaylistName = "MeteorEvent"

-- PlaylistController swaps with StopAllTracks() then Play(), which is a hard cut. Fading the
-- MusicSoundGroup either side turns that into a transition. Half goes down, half comes back, so this
-- is the TOTAL.
MeteorEventConfig.MusicFadeSeconds = 1.6

-- UI
--
-- ONE WIDGET, unlike the Magic event's bar-plus-banner pair. That event swaps between them on
-- proximity - health at the tree, a countdown away from it. Nothing here is proximity-based: the
-- meteors fall on your own island and the bar matters wherever you stand, so the timer sits on the bar
-- rather than on a second thing fighting for the same strip of screen.
MeteorEventConfig.BarName = "MeteorEventBar"
MeteorEventConfig.BannerTitle = "METEOR SHOWER"
MeteorEventConfig.Subtext = "Meteors are falling on your island! Collect 20 before time runs out!"
MeteorEventConfig.SubtextSeconds = 15
-- Slides up out of the way when an unlock or shop banner needs the slot, then slides back.
MeteorEventConfig.BannerSlideSeconds = 0.35
MeteorEventConfig.BannerHiddenY = -0.28

function MeteorEventConfig.GetCycleIndex(Now)
	return math.floor((tonumber(Now) or os.time()) / MeteorEventConfig.CycleSeconds)
end

function MeteorEventConfig.SecondsIntoCycle(Now)
	return (tonumber(Now) or os.time()) % MeteorEventConfig.CycleSeconds
end

function MeteorEventConfig.IsWindowOpen(Now)
	local Into = MeteorEventConfig.SecondsIntoCycle(Now)
	return Into >= MeteorEventConfig.OpenAtSecond
		and Into < MeteorEventConfig.OpenAtSecond + MeteorEventConfig.OpenSeconds
end

-- An absolute os.time() stamp, so a client that joins mid-event has a correct countdown immediately
-- rather than one that needs re-sending every second.
function MeteorEventConfig.WindowEndsAt(Now)
	local At = tonumber(Now) or os.time()
	local Into = MeteorEventConfig.SecondsIntoCycle(At)
	return At + ((MeteorEventConfig.OpenAtSecond + MeteorEventConfig.OpenSeconds) - Into)
end

function MeteorEventConfig.SecondsUntilOpen(Now)
	local At = tonumber(Now) or os.time()
	local Into = MeteorEventConfig.SecondsIntoCycle(At)
	if Into < MeteorEventConfig.OpenAtSecond then
		return MeteorEventConfig.OpenAtSecond - Into
	end
	return (MeteorEventConfig.CycleSeconds - Into) + MeteorEventConfig.OpenAtSecond
end

return MeteorEventConfig
