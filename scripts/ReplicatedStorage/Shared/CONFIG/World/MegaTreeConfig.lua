-- MegaTreeConfig.luau
-- The per-biome boss tree: a fixed-length chop with a crack for every couple of hits.
--
-- NOT a ResourceNode. It deliberately does not go through that system: nodes have destruction states,
-- tool-tier gates, lucky doubles and a Frenzy one-hit rule, and every one of those would break the
-- promise that a Mega Tree takes the SAME number of hits for everybody.
--
-- The model lives on the biome's Mega Tree plot and is named <ModelPrefix><Biome>, so
-- "MegaTree_Grasslands" on plot 3,7. Inside it are Stage1..StageN crack meshes, authored INVISIBLE,
-- revealed one at a time as it takes damage.
--
-- Used by:
--   Server.GAME.World.MegaTreeService      counts hits, owns the kill
--   Client.GAME.World.MegaTreeController   draws cracks, bar, shake, flash, fireworks

local MegaTreeConfig = {}

MegaTreeConfig.Enabled = true

MegaTreeConfig.ModelPrefix = "MegaTree_"
MegaTreeConfig.StagePrefix = "Stage"
-- The inner model holding the trunk and leaves, and the trunk that carries the Highlight.
MegaTreeConfig.InnerModelName = "MegaTree"
MegaTreeConfig.TrunkName = "Trunk"

-- FIXED. Not scaled by axe level, and Frenzy does not apply - a boss that a levelled axe fells in four
-- swings is not a boss.
--
-- 20 hits against 20 crack meshes, so EVERY hit reveals one. At 40 with a crack every other hit, half
-- your swings changed nothing on the tree and the fight ran sixteen seconds.
MegaTreeConfig.TotalHits = 20
MegaTreeConfig.HitsPerStage = 1

-- Range is measured FLAT against the trunk, not to the model pivot - see MegaTreeUtils. These are
-- therefore horizontal distances from the trunk centre, and the trunk itself is ~10 studs of that.
--
-- TWO DEBOUNCES, deliberately, copying what the node system does.
--
-- HitRequestSeconds is what the CLIENT waits between requests, and matches ResourceNodeController's
-- 0.45 swing cadence exactly, so one swing is one hit. HitDebounceSeconds is what the SERVER enforces,
-- and is deliberately SHORTER - the gap is the cushion for network jitter.
--
-- With both at 0.4 the client fired exactly on the server's limit, so any jitter pushed a request
-- inside the window and it was silently dropped. That, plus a 0.45 swing against a 0.4 request, is why
-- chopping registered on some swings and not others.
MegaTreeConfig.HitRequestSeconds = 0.45
MegaTreeConfig.HitDebounceSeconds = 0.36
MegaTreeConfig.ChopRange = 20 -- ~10 studs of trunk plus 10 of standing room
MegaTreeConfig.ToolEquipRange = 30 -- wider, so the axe is in hand well before you can swing
MegaTreeConfig.Tool = "Axe"

-- SOUND
MegaTreeConfig.HitSoundName = "TreeChop" -- every hit, same as any tree
MegaTreeConfig.HitSoundPitchVariance = 0.06
MegaTreeConfig.StageSoundName = "Crackle" -- every hit now, since every hit cracks
-- Played together the moment it falls.
--
-- A LIST rather than a named field each, so adding another layer is one entry here instead of another
-- branch in the controller.
MegaTreeConfig.DestroySoundNames = {
	"Tree_Fall", -- the normal tree destruction sound
	"MagicExplosive",
	"MagicReveal",
}
MegaTreeConfig.SoundMinDistance = 20
MegaTreeConfig.SoundMaxDistance = 250 -- a boss should be audible from most of the island

-- IMPACT PARTICLES, the same effect a normal tree throws. Without these a hit landed with nothing
-- happening at the point of contact, which is most of why chopping felt dead.
MegaTreeConfig.HitVfxName = "Tree Cutting VFX"
MegaTreeConfig.HitVfxFolderName = "Particles"
MegaTreeConfig.HitVfxFallbackFolderName = "FX_Assets"
MegaTreeConfig.HitVfxSeconds = 0.12
-- Larger than a normal tree's 1.35: this trunk is 19 studs across, so a normal-sized puff is lost
-- against it.
MegaTreeConfig.HitVfxSizeScale = 2.2
-- Placed on the face being chopped rather than dead centre in a 19 stud trunk.
MegaTreeConfig.HitVfxTowardChopper = 9
MegaTreeConfig.HitVfxHeight = 5

-- REACTION per hit, at the START of the fight. Everything below is multiplied by the escalation curve.
MegaTreeConfig.HitShakeStuds = 0.3
MegaTreeConfig.HitShakeSeconds = 0.16
MegaTreeConfig.HitWobbleDegrees = 0.9
MegaTreeConfig.HitWobbleSeconds = 0.28

-- ESCALATION. Feedback is scaled from Start to End as damage climbs, so the last few hits land far
-- harder than the first. Forty identical hits was the other half of why it felt flat.
MegaTreeConfig.EscalationStart = 1
MegaTreeConfig.EscalationEnd = 2.6
-- Above 1 the curve is slow early and steep late, so the tree feels like it is giving way at the end
-- rather than ramping evenly.
MegaTreeConfig.EscalationExponent = 1.7
-- The hit sound also climbs in pitch across the fight, which is the clearest progress cue of all.
MegaTreeConfig.HitPitchStart = 0.92
MegaTreeConfig.HitPitchEnd = 1.18

-- HIGHLIGHT. Authored fully transparent; walked to opaque in step with the cracks so the tree reads as
-- whiting out just as the last crack lands.
MegaTreeConfig.HighlightFrom = 1
MegaTreeConfig.HighlightTo = 0
MegaTreeConfig.HighlightTweenSeconds = 0.25

-- DEATH SEQUENCE, in order.
MegaTreeConfig.DestroyVfxNames = { "TreeBreakVFX", "ItemExplosion" }
MegaTreeConfig.DestroyVfxFolder = "FX_Assets"

-- A SECOND FOLDER FOR THE SAME LOOKUP, mirroring HitVfxFallbackFolderName above. Older effects live
-- in Particles, newer ones in FX_Assets, and the destruction burst only ever searched the latter.
--
-- That matters because this burst is ALSO the regrow burst: the controller swaps RegrowVfxNames into
-- DestroyVfxNames and calls the same function, and RegrowVfxNames is { "Tree Cutting VFX" } - which
-- lives in Particles. So every mega-tree regrow warned "missing or not a BasePart" and skipped its
-- effect entirely.
MegaTreeConfig.DestroyVfxFallbackFolder = "Particles"
MegaTreeConfig.DestroyVfxSeconds = 0.7
-- Those emitter parts are authored for a normal tree or a dropped item - 4x10x4 and 5 cubed - against
-- a Mega Tree that is 34x48x34. Emitters fill their part's VOLUME, so scaling the part is what widens
-- the burst. Unscaled it was a puff lost inside the canopy.
MegaTreeConfig.DestroyVfxScale = 5
-- Spread up the TRUNK rather than fired once at the model pivot. The pivot of this tree sits at the
-- middle of its own bounding box, which is INSIDE the leaves - a burst there is hidden by the canopy,
-- which is why nothing was visible.
MegaTreeConfig.DestroyVfxBurstPoints = 3
MegaTreeConfig.DestroyShakeStuds = 1.6
MegaTreeConfig.DestroyShakeSeconds = 0.6

-- The explosion is given a beat to read BEFORE the screen starts whitening, or the flash swallows it.
MegaTreeConfig.FlashLeadSeconds = 0.55

-- The white flash. Tweened UP and back DOWN across this total, never snapped - a hard cut to white is
-- unpleasant to look at.
MegaTreeConfig.FlashSeconds = 5
MegaTreeConfig.FlashInFraction = 0.3 -- share of the total spent brightening
MegaTreeConfig.FlashHoldFraction = 0.15 -- held at full white

-- Fireworks go AFTER the flash, so they are not lost inside it.
--
-- Launched around the PLAYER rather than the tree: by the time they fire the tree is gone, and a burst
-- centred on empty ground reads as unrelated to anything.
MegaTreeConfig.FireworkCount = 6
MegaTreeConfig.FireworkAroundPlayer = true
MegaTreeConfig.FireworkDelayAfterFlash = 0.1
MegaTreeConfig.FireworkAssetFolder = "FX_Assets"
MegaTreeConfig.FireworkAssetName = "Firework"
MegaTreeConfig.FireworkStartHeight = 2
-- Kept LOW. These used to launch from the tree base and needed 30 studs to clear a 48 stud canopy;
-- now they go off around the player, where that height put the burst above the camera entirely.
-- Plot unlocks use 9 for the same reason.
MegaTreeConfig.FireworkLaunchStuds = 12
MegaTreeConfig.FireworkLaunchSeconds = 0.5
MegaTreeConfig.FireworkBurstSeconds = 0.3
MegaTreeConfig.FireworkFlySeconds = 0.6
MegaTreeConfig.FireworkSpreadStuds = 14 -- around the player, so they ring rather than stack
MegaTreeConfig.FireworkStaggerSeconds = 0.16
MegaTreeConfig.FireworkHeightVariance = 0.3

-- REGROW.
--
-- The tree is HIDDEN rather than removed when it falls: MEGA_TRUNK is a child of the tree model, so
-- deleting the model would take the stump with it - and keeping the tree around means the regrow can
-- tween the real thing back rather than re-cloning it.
MegaTreeConfig.RespawnSeconds = 30 * 60
-- Persisted, so the timer keeps running while the player is away rather than handing them a fresh
-- tree the moment they rejoin.
MegaTreeConfig.RespawnStoreKey = "MegaTreeRespawnAt"
MegaTreeConfig.TrunkName = "MEGA_TRUNK"
MegaTreeConfig.TrunkBillboardName = "RespawnBillboard"

-- THE FELLED STATE, WRITTEN WHERE STREAMING CANNOT LOSE IT.
--
-- Stamped on the tree MODEL by MegaTreeService while the tree is down, carrying the respawn
-- timestamp. Hiding the tree is a client job - it has to happen at the exact white frame of the
-- flash, which only the client knows - but a client-side transparency change is not replicated, and
-- this game runs with StreamingEnabled. Walk far enough away and the model streams out; come back
-- and it streams in FRESH FROM THE SERVER, with every client-side change gone.
--
-- The cutscene does exactly that on purpose: it moves the player 6000 studs up. So the first kill -
-- the only one that plays the cutscene - always came back to a whole, visible tree that the server
-- still considered dead and refused every hit on.
--
-- An attribute set on the server is part of the instance's replicated state, so it rides back in
-- with the model. The client re-reads it and re-hides the tree.
MegaTreeConfig.DownAttribute = "MegaTreeDownUntil"
MegaTreeConfig.TrunkTimeLabelName = "Time"

-- THE GROW BACK. Springs up from nothing on a Back ease so it overshoots and settles, rather than
-- simply appearing.
MegaTreeConfig.RegrowSeconds = 1.6
MegaTreeConfig.RegrowStartScale = 0.04
MegaTreeConfig.RegrowSoundName = "Tree_Grow"
MegaTreeConfig.RegrowShakeStuds = 0.9
MegaTreeConfig.RegrowShakeSeconds = 0.5
MegaTreeConfig.RegrowVfxNames = { "Tree Cutting VFX" }
MegaTreeConfig.RegrowVfxScale = 5
MegaTreeConfig.RegrowVfxSeconds = 0.6
MegaTreeConfig.RegrowVfxBurstPoints = 3

-- The seed flying out of the felled tree and into the player.
--
-- AFTER the flash, not during: the whole point is watching it arrive, and a white screen would hide it.
-- Reuses MaterialPopEffect, which is exactly this - icons arcing from a world point into the character.
MegaTreeConfig.SeedPopDelayAfterFlash = 0.15
MegaTreeConfig.SeedPopHeight = 6
-- The toast lands just AFTER the seed does, so the text confirms something the player has already
-- watched arrive rather than announcing it behind the flash.
--
-- Measured from the kill, so it has to cover the flash lead, the flash itself and the seed's flight.
MegaTreeConfig.SeedToastDelay = 6.5

-- HEALTH BAR (StarterGui.GameUI.MegaTreeBar). Built in code the first time it is needed so there is
-- something on screen to restyle; the controller only writes Fill.Size and the label.
MegaTreeConfig.BarGuiName = "MegaTreeBar"
MegaTreeConfig.BarShowRange = 60 -- studs; the bar appears when you are this close
MegaTreeConfig.BarFadeSeconds = 0.25
MegaTreeConfig.BarLingerSeconds = 1.5 -- stays up briefly after the kill rather than vanishing mid-flash

return MegaTreeConfig
