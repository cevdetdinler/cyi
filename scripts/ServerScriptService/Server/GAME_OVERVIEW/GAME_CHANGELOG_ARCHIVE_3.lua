--[=[
GAME_CHANGELOG_ARCHIVE_3
Versions 2.3.7 through 2.9.9, moved out of the live log on 2026-08-04.

The live log had reached 158k of its 200k cap. A write that exceeds the cap is REJECTED, not
truncated - so history would have stopped being recorded silently rather than loudly.

ARCHIVE_1  v0.0.1 - v1.4.8
ARCHIVE_2  v1.4.9 - v2.3.6
ARCHIVE_3  v2.3.7 - v2.9.9   (this file)
live       v3.0.0 onward
]=]

--[=[
VERSION 3.0.0  -  Kiln Burns Iron Bars
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Kiln takes an IronBar instead of Coal alongside its brick. IronBar finally has a sink - it was the
  most expensive thing in the game to make and had nothing to do with it.
- Config only: the fuel system already takes any item, so this was a one-word change plus the panel
  icon.
- WORTH KNOWING: a pot now costs 80 stone, 10 iron ore and a coal, and iron ore needs a LEVEL 2
  PICKAXE - so pots are no longer an early item at all, they sit behind that upgrade.
- And the price is probably now upside down: an iron bar alone consumes 10 ore plus a coal worth 25 at
  the mine, so 500 a pot may be less than its own inputs. A balance question rather than a code one,
  but the number will need raising.
]=]

--[=[
VERSION 2.9.9  -  Kiln: Brick And Coal Into Pots
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Kiln live on 1,7. Eight Brick plus one Coal -> one Pot, 10 seconds each. Sells for 500. All
  placeholder numbers.
- Pot is a GOOD like Clothing: absent from the wallet bar and MaterialBarController, sold at the
  merchant and destined for the inventory system later.
- The kiln's three fire emitters are disabled by default and driven by the working state. No new code:
  the controller already collects every emitter on a machine model, which is the same generality that
  lit the furnace and the stonecutter for free.
- FlameIgnite one-shot per batch, matching the furnace - the clip is 3.31s against a 10s item, so
  looping would restart it mid-firing.
- Brick finally has a sink. It was made by the stonecutter and then sat there.
- BALANCE NOTE: 8 brick is 80 stone, so a pot pays about 6.25 per stone against clothing's 12 per
  bamboo. Deliberately lower, since stone needs no tool upgrade while bamboo needs a level 2 axe - but
  worth revisiting once both chains are running.
]=]

--[=[
VERSION 2.9.8  -  Workers Stay On Their Feet
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Workers fell on their backs and stayed there. Nothing managed humanoid state, so any knock - a
  player barging one, a slope, an explosion - could put a rig into FallingDown or Ragdoll. A worker
  has no client driving it, so once down it never recovered: it just lay there while its job queue
  backed up silently.
- FallingDown, Ragdoll and PlatformStanding are now disabled on every rig at spawn. Far more reliable
  than detecting a fallen worker and righting it afterwards.
- Jumping disabled and JumpPower zeroed too: nothing should ever launch a worker, and jumping only
  gives physics another way to land one awkwardly.
- Added KeepUpright as a BACKSTOP, run at the top of StepWorker. If a rig's up axis strays too far
  from world up for a second, it is stood back up WHERE IT LIES - so a worker mid-route carries on
  from roughly where it was rather than restarting its trip.
- The backstop exists because a rig lying down is invisible in the logs: it does not error, it simply
  stops working.
]=]

--[=[
VERSION 2.9.7  -  Celestial Aura On Frenzy
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Frenzy now wraps the player in FX_Assets.Celestial for its full minute.
- Parented at HumanoidRootPart, which lands it correctly with no offset maths: the asset's own VFX and
  Beam attachments sit 3 studs BELOW its origin, and that is exactly the distance from the root to the
  feet - so the base sits on the ground with the player standing inside it.
- WELDED rather than CFramed each frame. The asset carries its own client Script that orbits its L and
  R attachments, and repositioning the part every frame would fight that.
- Parented to the CHARACTER, so it is removed automatically on death rather than needing its own
  cleanup - and re-worn on respawn, since the power keeps running on the server while the character it
  was attached to is gone.
- Generic: CharacterVfxName on any power entry does this, so a future boost wears its own effect with
  no new code. Replaced the NoVisual flag, which existed only because Frenzy had nothing to draw.
]=]

--[=[
VERSION 2.9.6  -  Blasts Break Totems Outright
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- A bomb caught in range of a totem or lucky block now destroys it outright, rewarding as if it had
  been chopped down by hand. Chipping one stage off a blast read as the bomb barely working.
- Every stage is dropped before it bursts, so it does not explode with pieces still standing.
- CAUGHT MID-CHANGE: I first put this in DetonateNear, which is only called by SAWBLADES - a bomb's own
  blast goes through OnPop and would never have reached it. Extracted into BreakHitItemsNear and
  called from BOTH, so blades and bombs behave the same.
- Also removed a duplicate Character/Root declaration my earlier edit left shadowing itself in OnHit.
- NOTE ON THE ORIGINAL REPORT: a totem taking a different number of hits was not a bug. The count is
  rolled per spawn between 4 and 6, and with 3 stages a 5 or 6 hit totem shows the SAME stage twice in
  a row - so a hit lands, damage registers, and nothing visibly changes. Setting MinHits = MaxHits = 3
  would make every totem identical and every swing visible, if that reads better.
]=]

--[=[
VERSION 2.9.5  -  TotemImpact
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- The totem now plays TotemImpact on each hit instead of TreeChop. The Tree Cutting VFX stays, so it
  still splinters like wood.
- Given the same 0.08 pitch variance the lucky block uses, so four or five strikes in a row do not
  sound like one clip repeating.
- CAUGHT WHILE ADDING IT: there are TWO places a hit sound is played - one in WatchHits and one in
  WatchStages - and only the WatchHits one passed the variance through. The totem uses WatchStages, so
  it would have had a flat repeating clip while the lucky block varied. Both now pass it.
]=]

--[=[
VERSION 2.9.4  -  Totem Base Stays Until It Breaks
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- The last hits landed on an invisible totem. All FOUR pieces were listed as stages, so the base shed
  along with the rest before the hit count ran out - leaving the player swinging at nothing.
- "Fourth" is the base and is no longer a stage. Only First, Second and Third fall off; the base stays
  standing until the totem breaks and vanishes with the explosion, which PlayExplosion already handles
  by hiding every part except the burst.
- Three stages across four to six hits: the base is always still there on the final swing.
]=]

--[=[
VERSION 2.9.3  -  Explosion Particles, And The First Hit Counts
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- No burst on destroy, and NOT only for the totem: only the Bomb model actually contains a part called
  "Bomb Explosion". The lucky block and the totem both named it in config while having no such part,
  so neither has ever produced particles. That has been true of the lucky block since it was built.
- Added FX_Assets.ItemExplosion as a shared copy, and PlayExplosion now falls back to it when an item
  carries no explosion part of its own. Parented to the item, so existing cleanup removes it.
- The first hit did nothing visible. Stage progress used floor(), so a quarter of the damage had to
  land before the first piece qualified - two or three hits on an 8-12 count. Now ceil(), so hit one
  always takes the top off.
- Hit count 8-12 -> 4-6, so four stages across four to six hits reads as one piece per hit or close to
  it, rather than long gaps where nothing changes.
]=]

--[=[
VERSION 2.9.2  -  Totem Feedback, And One Hit Path
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Stage pieces now vanish outright instead of fading. A carved piece being chopped off should snap
  away on the hit that broke it; a fade read as it dissolving, which is a different thing.
- Recoil much stronger: 18 degrees, snapping in 0.06s and springing back over 0.38s. Was 7 degrees and
  barely visible.
- SAWBLADES made no sound and shed no pieces because HitNear never got the stage shedding or the lean
  direction - both were added to OnHit only, so the two paths drifted apart.
- Fixed properly rather than by copying: one ApplyHit function now defines what a hit DOES, and both
  the player swing and the blades call it. Duplicating the logic is what let them diverge, and the
  next addition would have missed a path the same way.
- The blades pass the NODE position as the hit origin, so a totem cut down by blades leans away from
  the blade rather than from the player standing elsewhere.
]=]

--[=[
VERSION 2.9.1  -  Totem Sits On The Ground And Reacts To Hits
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- The totem floated nine studs in the air and could not be reached. SpawnItem lifted every item by
  HALF ITS HEIGHT, which assumes the pivot sits at the model's centre - true for a bomb, not for a
  tall carved post whose pivot is 0.89 studs above its base while the model is 19.7 tall.
- Now lifted by the distance from the model's PIVOT to its lowest point, so anything sits on its base
  whatever its pivot. Verified the bomb and lucky block are unaffected: their pivots ARE centred, so
  the two figures match exactly for them.
- Totem scaled to 0.85.
- It now leans away from the chopper on each hit and springs back, the way a struck tree does - it was
  absorbing hits without reacting at all.
- Rotated about its FOOT, not its centre: a totem is a post in the ground, so it hinges at the base
  rather than tipping around its middle like a floating object.
- The server stamps which way the hit came from, so it leans away from the player rather than always
  the same direction.
]=]

--[=[
VERSION 2.9.0  -  Totem And The Frenzy Boost
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- New Totem spawn: 8-12 hits, shedding one of its four carved stages as damage accumulates, sounding
  and splintering like a tree. Bursts with the lucky block explosion and grants Frenzy for 60s.
- Which stage has fallen is DERIVED from damage progress rather than counted separately, so a rolled
  count of 8 or 12 still drops all four evenly instead of leaving pieces standing on a short roll.
- Stages are driven off a server attribute, not counted locally, so a client cannot knock pieces off
  early and every player watching sees the same totem.
- Pieces fall and fade rather than vanishing, so the top visibly comes off.
- FRENZY: fells any node in one hit and adds 6 walk speed for a minute.
  - The one-hit jump is applied AFTER the tool gate, so it can never open a node the player has not
    earned - a level 1 axe still cannot touch bamboo mid-frenzy.
  - The speed bonus is RECORDED separately from the speed itself, so expiry subtracts exactly what was
    added rather than resetting to a guessed default. Another effect could be changing WalkSpeed too.
  - Effects are stamped as Player attributes rather than read through a cross-module require, the same
    approach the tool levels use and for the same reason.
- Frenzy has no world visual, so the power controller skips drawing one; the timer HUD still shows it
  since that runs off the same PowerState push.
- The burst on destroy was hooked for staged items separately - it lives in WatchHits, which a staged
  item skips entirely.
- Totem had no PrimaryPart; set to its lowest part so it is placed by its BASE rather than its middle.
- NEXT: character VFX while Frenzy is up.
]=]

--[=[
VERSION 2.8.9  -  Loom Sound, Sparkles And Panel Side
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Loom panel moved to the front face, hitbox realigned with it.
- Textile plays one-shot per batch, 8 to 40 studs. The loom had NO sound before this - it was silent
  rather than using the saw; the saw belongs to the sawmill and stonecutter.
- MagicOrb sparkles burst at the loom when a batch is queued. The panel already sparkled on press, but
  that is the BUTTON reacting - this is the machine reacting, which the loom otherwise lacked entirely
  since it has no moving part and no emitters of its own.
- Emitted with Emit() for an exact count rather than enabling for a window, which gives two or three
  particles or none depending on frame timing.
- Generic: PressVfxName on any panel entry does this, so any machine can burst on press.
- CAUGHT IN VERIFICATION: I first passed State.Model, and no variable called State exists in that
  scope - the model is a local called Model. Would have silently done nothing, since the effect
  returns early on a nil model.
]=]

--[=[
VERSION 2.8.8  -  Loom: Bamboo Into Clothing
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Loom live on 1,4. Fifty Bamboo -> one Clothing, 15 seconds each. Balance placeholder.
- Clothing is a GOOD, not a Material: deliberately absent from the wallet bar and MaterialBarController.
  It is made to be sold, so it belongs in the merchant and later an inventory rather than the material
  row. First item in the game with that shape.
- Sells for 600 at the merchant - the FIRST crafted good with a price. Fifty bamboo plus fifteen
  seconds of loom time has to beat selling the bamboo raw or nobody uses the station; bamboo also
  needs a level 2 axe, so it should out-earn logs per unit.
- No fuel row on this panel, and the input and output take the space back, so it matches the sawmill's
  proportions rather than leaving a gap.
- AlwaysOnTop reset on the cloned billboard: the preview had it forced on so it could be seen through
  the world, and shipping that would make the loom panel visible through terrain.
- NOTE: the Loom model has no emitters, no sounds and no part named Spin/Wheel/Shuttle, so nothing
  animates while it works - every other machine has something. Naming a wheel in the model and adding
  SpinPart is all it would take.
- STILL WITHOUT A SINK: Brick, IronBar, Mushroom, Diamond. IronBar especially, since it is the most
  expensive thing to make in the game.
]=]

--[=[
VERSION 2.9.0  -  Earthquake Fully Reverted
Date: 2026-08-05
Collaborator: Marc
Agent: Opus 5

Edits:
- Reverted at the user's request. v2.8.8 and v2.8.9 are BOTH undone in full. Assets.GAME.FX_Assets
  .Earthquake is byte-for-byte back to how it was authored, and nothing from either entry survives.
- Dust emitter (18272465072): Color back to plain (1,1,1), Brightness 15, LightEmission 0,
  LightInfluence 0.
- Both ground-plane emitters (18454278731, 18299695075): authored colours, Brightness 15,
  LightEmission 1, and Rate back to 1 from the 6 that v2.8.9 set.
- The faint ring emitter (17644305119) was never touched by any of the three entries.
- Verified by comparing all four emitters field by field against the values recorded before any of
  this began - Color, Brightness, LightEmission, LightInfluence and Rate all match on all four.
- KNOWN AND LEFT ALONE, since the revert was explicit: at Rate 1 the ground-break crack is
  effectively never visible. Each plane trickles roughly one particle across its 1.6s life and often
  emits it too late to be seen; six overlapping planes showed ZERO cracks on camera. The quake reads
  as white dust plus screenshake. That is the authored behaviour, not a regression from these
  entries. Raising both Rates to about 6 is what makes the crack read, if it is ever wanted.
- RIVET was not modified. No code changed; PowerConfig untouched.
]=]

--[=[
VERSION 2.8.9  -  Earthquake Ground-Break Actually Appears
Date: 2026-08-05
Collaborator: Marc
Agent: Opus 5

Edits:
- PARTLY REVERTS v2.8.8, which was wrong about the two ground-plane emitters. Reported symptom: no
  ground-breaking effect at all, just brown particles and screenshake.
- v2.8.8 claimed Brightness 15 was clipping every emitter to white. That rule is only true for
  NON-ADDITIVE emitters. These two run LightEmission 1, where the particle's contribution is
  texture alpha x colour x brightness ADDED to the background - so a high Brightness makes them
  loud, not white, and they were already reading as warm brown. Only the dust emitter was genuinely
  white (1,1,1), and only its fix is kept.
- Brightness 15 and LightEmission 1 restored on both, with their authored colours. Tested the
  non-additive version on the real island: the crack vanishes COMPLETELY against bright grass and
  sand. Additive is the only reason it is visible at all here, and v2.8.8 removing it is what erased
  the effect.
- THE REAL REASON the ground-break was never visible: Rate = 1, against EffectLifeSeconds = 1.6.
  Each plane trickles roughly ONE particle across its entire life, and often emits it too late to be
  seen, so the crack almost never lands. Six overlapping planes still showed zero cracks on camera.
  This predates v2.8.8 - the bright white flash people saw was the dust, never the cracks.
- Rate 1 -> 6 on both ground emitters. At 6 the cracked-earth web reads clearly across grass and
  sand while the planes still fade out on their own timers. 3 was tried and is present but faint; 5
  and 6 both read, 6 chosen because it competes with very bright ground.
- This is a DENSITY change, not just a colour one, and is the only part of this touching how much of
  the effect there is. Nothing else moved: size, speed, lifetime, spread and all timing are authored.
- Kept from v2.8.8: the dust spray is brown, RGB(124,94,66) -> RGB(156,128,100), Brightness 1.
- The faint ZOffset ring (17644305119) has never been touched by either version.
- RIVET was not modified. No code changed; PowerConfig untouched.

Testing note, and the reason v2.8.8 got this wrong: PARTICLE EMITTERS ARE CULLED WHEN OUTSIDE THE
LIVE CAMERA'S VIEW. They stop accumulating entirely. So screen_capture with a camera override aimed
at somewhere the player's actual camera is not looking renders NOTHING, however correct the emitter
is - which reads exactly like a broken effect. Move the CHARACTER to the test spot and point the
real camera there first, then capture. A neutral test plate 60 studs above the island produced blank
frames for this reason alone.
]=]

--[=[
VERSION 2.8.8  -  Earthquake Reads As Dirt, Not Light
Date: 2026-08-05
Collaborator: Marc
Agent: Opus 5

Edits:
- The quake rendered as a spray of flat WHITE specks with no dirt in it at all. Fixed on the asset
  (Assets.GAME.FX_Assets.Earthquake); no code changed and PowerConfig is untouched.
- SEE v2.8.9: the reasoning below is WRONG for the two additive ground-plane emitters and was
  reverted there. It holds only for the dust emitter, whose fix stands.
- ROOT CAUSE was Brightness, not Color. Three of the four emitters ALREADY had brown authored
  (0.39/0.30/0.23, 0.23/0.18/0.13, 0.35/0.25/0.20) - but they ran at Brightness 15, which multiplies
  the colour before it is drawn. The darkest channel of the darkest brown is 0.129, and 0.129 x 15 =
  1.94, so EVERY channel of EVERY emitter clipped past 1.0 and drew pure white. The palette was there
  the whole time; brightness was erasing it.
- Worth remembering as a rule: above Brightness ~7 no colour survives, because any channel over 1/15
  saturates. A high Brightness is a white switch wearing a colour control.
- Brightness 15 -> 1 on the three loud emitters. The two big ground textures also dropped
  LightEmission 1 -> 0, so the dust plane sits ON the ground like soil instead of glowing through it.
- The fourth emitter (17644305119) was already Brightness 1 and is left alone - it is the faint
  ZOffset ring, and it was the only part of the effect showing any brown before this.
- The dust spray was the one genuinely white one (1,1,1). Now RGB(124,94,66) -> RGB(156,128,100) over
  its life, so it lightens as it disperses rather than sitting one flat tone. Its neighbours' authored
  browns set the range; this is not a colour picked in isolation.
- Brightness 2 was tried and rejected: it lifted the dust back toward pale tan and read as light
  rather than earth. 1 keeps it soil-coloured, which is what "earthquaky" means here.
- NOT changed: emission rate, size, speed, lifetime, spread, or any timing. Only how it is coloured.
  The effect is quite sparse close up, but that is a density question and was not what was asked.
- RIVET was not modified.

Testing note for whoever is next: particle emitters do NOT step in the Edit viewport, so an edit-mode
screen_capture of an FX asset shows the attachment gizmo and nothing else. Clone the asset in the
CLIENT datamodel during play instead - six planes at EffectScale 0.8 reproduces the real steady state
(bursts of 2 every 0.55s, each living 1.6s). No need to win the power to look at it.
]=]

--[=[
VERSION 2.8.7  -  Windmill Turns
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- The windmill on 0,7 now turns, one revolution every 13.8 seconds, with a quiet hum audible at the
  mill and gone a plot away (12 to 55 studs, InverseTapered).
- Rotates about Z: the blade assembly is 28.7 x 29.7 x 0.4, so Z is its thin axis and the only one
  that turns it in its own plane.
- Spin had no PrimaryPart. Set to its largest part so the pivot sits at the hub rather than a blade
  tip, and every blade part anchored so nothing sags while it turns.
- Rotates from a REST POSE captured once, not from the model's current pivot each frame. Compounding
  a rotation onto its own output accumulates floating point error and the blades visibly wobble off
  axis over a long session.
- The sound is parented to a PART, never the Model - a Sound on a Model plays globally with no falloff
  at all, which is the trap the minecart hit in v2.2.8.
- Looped explicitly: the asset is a 43 second clip authored UNLOOPED, so it would have played once and
  left the mill silent forever.
- Drives windmills on ANY plot, not just the local player's, and rescans every 5 seconds since plots
  are built as they unlock rather than all at once.
- Client-side and cosmetic; nothing replicates and the server never simulates a blade.
]=]

--[=[
VERSION 2.8.6  -  Coal Fuel Live, And One Place For Errors
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Coal moved INTO the conversion row beside the ore, so the furnace reads "40 ore + 4 coal -> 4 bars"
  left to right instead of a figure floating at the edge. Fuel text white, matching the rest. From, To
  and Arrow resized to make room; the four plus gaps come to 0.95 and still fit.
- The Fuel lookup is now RECURSIVE. Moving the row inside Conversion made it a grandchild, and the
  shallow FindFirstChild would have returned nil - the amount would have silently stopped updating.
- Pressing with no coal now says "Coal needed" instead of doing nothing. Built from the catalog
  DisplayName rather than a hardcoded string, so a different fuel names itself.
- NEW Client.GAME.UX.Notify: one place GAME code raises player messages. Notify.Error shows a red
  toast AND plays Error1; Notify.Info stays silent.
- Deliberately NOT a change to RIVET's ToastsService. Putting the sound there means editing framework
  code; putting it at each call site means the next one forgets. A GAME wrapper gives one place to
  change without touching RIVET - and every future refusal gets the sound by using it.
- Throttled per MESSAGE rather than globally. Refusals repeat while an input is held, so an
  unthrottled sound would stutter - but two DIFFERENT errors still both play.
- The existing tool-gate toast was moved onto it, so "Pickaxe Level 2 Required" now sounds too.
- WORTH SETTLING: IronBar still has no sell price. Coal sells for 25 at the mine, so every bar costs
  25 cash of foregone income on top of the ore - the bar has to beat that or the furnace loses money.
]=]

--[=[
VERSION 2.8.5  -  Furnace Burns Coal As Fuel
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- A bar now costs ten IronOre AND one Coal. New FuelInput / FuelPerOutput on a panel entry, so any
  machine can take a fuel without touching code.
- Fuel caps the batch as hard as the input does: two coal smelts two bars however much ore is held.
  The client applies the same cap, so the panel never advertises a bar there is no coal for.
- Fuel is spent AFTER the input succeeds, and the input is REFUNDED if the fuel spend fails - so a
  race cannot take the ore and leave the coal, or the reverse.
- A fuel row on the furnace panel shows what the press will burn. Without it the coal requirement is
  an invisible rule that silently shrinks the batch, which reads as a bug.
- CAUGHT IN VERIFICATION: I first called InventoryService.GetItemAmount, which does not exist - the
  API is GetAmount. Would have errored on the first press.
- Nice side effect: coal now has a second sink besides the mine, and iron is no longer a pure
  ore-to-bar pipe - keeping the furnace lit means keeping rock mining going.
]=]

--[=[
VERSION 2.8.4  -  Furnace: Iron Ore To Iron Bars
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Furnace live on -2,7. Ten IronOre -> one IronBar, 10 seconds per bar. Balance placeholder.
- IronBar added as a material (icon 138581018911043): catalog entry, flying pop, +N label, wallet cell
  hidden until first pickup.
- The furnace's five emitters - two Smoke on the chimneys, Fire1 and two Fire2 - are now DISABLED by
  default and driven by the working state. No new code: the controller already collects every emitter
  on a machine model, which is the same generality that lit the stonecutter for free.
- FlameIgnite plays one-shot per BATCH rather than looping, matching the saw. The clip is 3.31s
  against a 10s item, so looping would have it restart mid-smelt.
- No SpinPart on this one: the fire and smoke ARE the working state, so nothing needs to turn.
- NOTE: the catalog already contained an unused IronIngot entry from an earlier plan. IronBar is what
  the furnace makes; IronIngot is now orphaned and should probably be removed.
]=]

--[=[
VERSION 2.8.3  -  Pickaxe Upgrade Station
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Pickaxe station on -1,6, using the tile's existing Visual pad. Level 2 unlocks mining Iron, the same
  shape as the axe station unlocking Bamboo. Max level 2 for now.
- ToolUpgradeConfig now holds a table of STATIONS keyed by tool, and one service and one controller
  drive them all. Two near-identical copies would drift, and every fix already made to the axe station
  - the gradient capture, the maxed layout, the two-label split - would have needed making twice.
- Nodes now name WHICH tool gates them via RequiredTool. Without it a pickaxe node would be checked
  against the axe's level and upgrading the wrong tool would open it. Bamboo names Axe explicitly
  rather than relying on the default.
- The blocked toast reads the tool from the server too, so an iron node says "Pickaxe Level 2
  Required" rather than always saying Axe.
- The unlock line is DERIVED from whichever nodes require that tool and level, not a duplicate list -
  so gating a new material updates the panel automatically.
- New saved key PickaxeLevel, replicated and force-synced.
- The axe menu's AxeIcon was renamed ToolIcon so both menus share one contract.
- REMINDER: the RIVET Reconcile gap means PickaxeLevel will be nil for existing profiles. Either bump
  the datastore or fix Reconcile before testing.
]=]

--[=[
VERSION 2.8.2  -  Iron Node
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Alex added an Iron node under ResourceNodeAssets.Stone. Three things stopped it working:
  1. The variant carried NO TAG, so nothing would ever have registered it.
  2. DestroyedStates.Third had no PrimaryPart, so its clone could not be aligned.
  3. The catalog entry was missing Interaction, HitSound and HitVfx. Without Interaction the node is
     not mineable at all - IsInteractive returns false and every chop is refused.
- Its Third state is authored at scale 0.020 while the others are 1.0, which LOOKS like the bamboo
  regrow bug but is not: Rock's Third is identical, so that is simply how these are built.
- IronOre finished off with icon 126554714655852: item image, flying pop, +N label, and a wallet cell
  hidden until first pickup.
- STILL TO DO: Iron is not placed on any tile yet, and IronOre has no MerchantConfig.SellPrices entry -
  so it currently has no sink, same as Bamboo, Stone and Brick.
]=]

--[=[
VERSION 2.8.1  -  Infinite-Looking Ocean
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- The ocean is now a per-client plane that follows the player, so water is always underfoot no matter
  how far islands are spread. A single fixed part could never manage this: a Part caps at 2048 studs
  and the six island slots already span 1662 x 1924.
- The plane only ever moves in whole multiples of 200 studs. Texture1 tiles every 40 and Texture2
  every 25, and 200 is the lowest common multiple - so a jump lands both patterns exactly where they
  already were and the move is invisible. Snapping to an arbitrary position would shift the pattern by
  a fraction of a tile and the jump would be obvious.
- PER-CLIENT because one shared plane can only follow one player; on a full server everyone else would
  be left with no water. Not a bandwidth decision - it is a correctness one.
- The authored part stays in the workspace as the TEMPLATE and is hidden, so its Y and textures remain
  editable in Studio. Its size no longer matters, which removes the 2048 cap as a constraint.
- Live plane is 1600 studs and recentres once the player is 400 from its centre, so the edge is never
  within 400 studs of them.
- Falls back to the camera position when there is no character, so the water is still right while dead
  or still loading.
- The drift animation is unchanged and rides on top of the snapped position.
]=]

--[=[
VERSION 2.8.0  -  Ocean Surface Drift
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- OceanTop's two textures now drift in circles against each other - Texture1 clockwise over 34s at 6
  studs, Texture2 anticlockwise over 22s at 4 studs. Different speeds and radii as well as opposite
  directions, so it never resolves into a single repeating sweep.
- The PART is never moved. Only each texture's OffsetStuds is animated, so the water sits exactly
  where it is authored.
- Each texture's AUTHORED offset is used as the centre of its circle rather than assuming zero, so
  repositioning the pattern in Studio still works.
- Driven off os.clock rather than accumulated deltas, so the two layers cannot drift out of phase over
  a long session.
- Client-side and cosmetic: nothing replicates, so this costs the server nothing.
- Settings live in a new Shared.CONFIG.World.OceanConfig, including radius, loop time and direction
  per layer, so the look is tunable without touching code.
]=]

--[=[
VERSION 2.7.9  -  Miner Tool Icon
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Miner ToolIcon set to 119944047736232, the pickaxe. It was an empty string, so the Miner's roster
  card rendered a blank square where the Lumberjack showed an axe - outstanding since the roster was
  built.
- NOTE: the node CATEGORIES (Wood/Axe, Stone/Pickaxe) still carry no ToolIcon of their own. Nothing
  reads that field today, so this is not a bug - but if tool icons are ever wanted outside the worker
  roster, that is where they would belong rather than being duplicated per worker type.
]=]

--[=[
VERSION 2.7.8  -  Worker Targets Gated By Material Unlock
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Bamboo no longer appears as a Lumberjack target until the player has actually gathered some. It was
  selectable from the start, and a worker sent after it would stand idle because the axe gate refuses
  silently on the worker path - which read as broken rather than gated.
- Marked with RequiresUnlock on the TARGET in config, not by naming Bamboo in code, so any future
  gated material is one config flag.
- New WorkerUtils.TargetRequiresUnlock, shared, so the panel and the server cannot disagree about
  which targets exist.
- The server refuses a locked target outright with "TargetLocked". The panel hiding it is cosmetic; a
  client can ask for any target it likes, so the refusal is what actually holds.
- Locked targets are skipped entirely rather than greyed: offering something that would do nothing is
  worse than not showing it.
]=]

--[=[
VERSION 2.7.7  -  Normal Spawn Timing, Several At Once
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Test spawn timing removed: first roll is back to the normal 45s cycle at 12% rather than 10s
  guaranteed.
- MaxActivePerPlayer 1 -> 3, so several bombs and lucky blocks can be out at the same time.
- Placement only ever spaced new spawns away from NODES, never from other spawned items - fine while
  one existed at a time, but with three allowed they could land on top of each other. Now also keeps
  18 studs clear of anything already out.
- That check sits BEFORE the node walk, so a rejection abandons the whole placement attempt rather
  than skipping a single node - it was first written inside that loop, where continue would have
  skipped the wrong thing.
- Remaining TESTING value: the axe upgrade still costs 5 Cash instead of 1000.
]=]

--[=[
VERSION 2.7.6  -  Rockets Fell The Tree They Actually Hit
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Rockets appeared to do no damage. They DID fell a tree - just not the one they hit. The client
  picked a random target to fly at, and the server independently picked its own random node from the
  same radius. With single-target felling that meant a rocket visibly struck one tree while a
  different one fell somewhere across the plot.
- The client now reports the node it landed on via a new PowerHitNode remote, and the server fells
  THAT one. It re-checks ownership, that the power is still active, and range, and rate limits per
  player - so this is reported, not trusted.
- The timer-based clear no longer runs for single-target powers at all. Doing both would double the
  damage and keep dropping trees nothing touched.
- Rockets no longer target nodes already at their final state. A stump cannot be chopped further, so
  firing at one wasted the shot and looked like a dud.
- This desync was tolerable while the power cleared everything in reach - the visual was loose but the
  result matched. Single-target made it obvious, which is worth remembering: "the client draws, the
  server decides" only works while the two cannot disagree about WHICH thing.
]=]

--[=[
VERSION 2.7.5  -  Rockets: One Tree Per Rocket
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Runs 20 seconds instead of 12, firing every 0.5s - so 40 rockets over a longer, calmer run rather
  than a burst.
- Flight 0.45 -> 0.9s. They were crossing fifty studs in under half a second, which read as snapping
  to the target rather than travelling.
- THE REAL FIX: rockets now chop ONE node per tick, not everything within reach.
  RunAreaClear fells every node in range on each tick, which is right for blades and quakes - they
  physically sweep an area. A rocket hits ONE tree, so clearing fifty studs off the back of one impact
  made the visual a lie and the power absurd.
- New SingleTarget flag on a power entry. The target is chosen AFTER the whole walk, so every node in
  range has an equal chance rather than whichever the traversal reached first.
- Refactored the loop into collect-then-chop, which is what made both modes share one path cleanly.
  The chop origin is still the node's own position, for the ResolveChop range reason noted in 2.5.7.
]=]

--[=[
VERSION 2.7.4  -  Rocket Rate And Orientation
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Fire rate cut hard: one rocket every 0.55s instead of 0.18, so 21 a run rather than 66. Flight is
  0.45s, so each now lands before the next launches instead of a constant stream in the air.
- Felling matched to the fire rate - 1 chop every 0.5s, down from 2 every 0.18 - so what falls tracks
  what you can see hitting.
- Rockets never rotated into their arc. The mesh is 2.39 tall on Y and under 0.8 on X and Z, so its
  nose points UP in model space, while CFrame.lookAt aims the Z axis. It was flying broadside to its
  own path: roughly facing the target, never turning. Now tipped 90 degrees about X so the model's own
  long axis follows the flight.
- The launch pose uses the same orientation, so a rocket does not snap round on its first frame.
]=]

--[=[
VERSION 2.7.3  -  Rocket Range And Icon
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Rocket reach 24 -> 50 studs, and the icon set to 101819589458215 so the power timer shows it rather
  than a blank square.
- ReachStuds drives BOTH the client's target picking and the server's felling, so raising it keeps the
  two in step: a rocket never bursts on a tree that does not fall.
- Worth watching: 50 studs is more than double the quake's 20 and the blades' 18, and rockets fire for
  12 seconds. If it plays too strong, HitsPerTick or HitIntervalSeconds are better dials than the
  radius - the radius is the part the player actually sees.
]=]

--[=[
VERSION 2.7.2  -  Rockets Power
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Third lucky block power: Rockets. One fires every 0.18s for 12 seconds, arcing out of the player at
  a random live node nearby and bursting with SmallExplosion on impact. Now a 33/33/33 roll with
  Sawblades and Earthquake.
- The arc scales with DISTANCE rather than being a fixed hump, so a long shot lobs high and a short
  one barely rises. Height is a sine over the flight, which is naturally 0 at both ends.
- Each rocket noses toward where it is GOING, sampled slightly ahead on the same curve, so it tips
  over at the apex instead of flying flat the whole way.
- Targets are picked at RANDOM from what is in range, not nearest, so a volley peppers a patch rather
  than hammering one tree.
- The flight is purely visual. The server clears on its own timer through the shared RunAreaClear, so
  a rocket that lands late changes nothing and there is no per-rocket round trip.
- Shoot plays on launch from the rocket itself; the Explode clip travels WITH the rocket and is handed
  to the burst on impact, so it sounds at the target rather than back at the player.
- Rockets do NOT set off bombs: one every 0.18s chaining 30 stud blasts would clear the island from a
  single pickup.
- STILL TO DO: Rockets has no Icon, so the power timer will show a blank square until one is added.
]=]

--[=[
VERSION 2.7.1  -  Power Timer HUD
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Running powers now show bottom-left: the power's icon with its countdown overlaid, the same
  treatment the material cells use. Several run side by side, so two powers at once read clearly.
- Icons live on PowerConfig.Powers.<Name>.Icon rather than a list the HUD owns, so a new power - a
  potion boost later - brings its own and the HUD needs no change.
- Counted down LOCALLY from the seconds the server sends. PowerState only speaks on grant and on
  expiry, so a smooth per-frame countdown costs no extra traffic while the server stays the authority
  on when a power actually ends.
- Stored as an absolute end time rather than decremented, so repeated additions cannot drift - and
  because Grant EXTENDS a running power, a second pickup pushes a new total that simply replaces it.
- Entries are cleared and rebound when a fresh GameUI arrives on respawn, since every held reference
  points at a destroyed instance by then - the same trap that killed the processor panels after a
  data reset.
- The two example entries were removed; EntryTemplate is what gets cloned.
]=]

--[=[
VERSION 2.7.0  -  Earthquake Follows You
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Earthquake runs 10 seconds, up from 5, and now FOLLOWS the player.
- Planes were placed once at the start, so walking away left the quake behind while the felling
  carried on invisibly around the player. Bursts are now dropped repeatedly at wherever they are
  standing - 2 planes every 0.55s, each living 1.6s, so bursts overlap into a continuous rumble
  rather than appearing as separate stamps.
- Scattered randomly within 7 studs each burst, so standing still does not stack every plane in one
  spot.
- The sound moved OFF the planes and onto the player, replayed every 2s to match its own length. A
  plane only lives 1.6s and there are eighteen bursts over a run, so per-plane sound would both cut
  itself off and stack dozens of copies.
- Planes clean themselves up on their own timer rather than being tracked in State, so the last burst
  finishes naturally after the power ends instead of vanishing mid-effect.
- Emission stops before removal on each plane, so particles fade rather than blinking out - same fix
  as the lucky block burst.
]=]

--[=[
VERSION 2.6.9  -  Earthquake Power
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Second lucky block power: Earthquake. Three ground planes drop around the player, the asset's own
  sound plays, the camera rumbles, and everything within 20 studs is cleared over 5 seconds. 50/50
  with Sawblades.
- Clears ALL resources, not just wood - it routes through the same ChopNode path, so tool gates still
  apply.
- RunSawblades generalised into RunAreaClear, shared by both powers. They are the same idea - clear
  what is around me on a timer - differing only in reach, rate and whether bombs go off.
- The quake deliberately does NOT set off bombs. It already clears 20 studs; chaining a 30 stud blast
  off it would clear most of a plot from one pickup.
- Planes are placed once and left, unlike the orbiting blades: a quake happens in a PLACE, so it does
  not follow the player.
- Only the FIRST plane keeps its sound; the others have theirs destroyed. Three copies of a 2s clip
  stacked is a mess.
- Each plane raycasts to the ground rather than sitting at hip height.
- ShakeCamera added to PowerController, mirroring ItemSpawnController's including the CameraShake
  setting check - a flourish must not override a player who turned shake off.
- CAUGHT IN VERIFICATION: PlayerSettings was required from client RIVET, where it does not exist. It
  is in Shared.RIVET.Player. Would have errored on the first quake.
]=]

--[=[
VERSION 2.6.8  -  LootSpawn On Item Spawns
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Bombs and lucky blocks now spawn with FX_Assets.LootSpawn, replacing the Expand placeholder that has
  been standing in since v1.1.0.
- PlaySpawnVfx required the template to be an Attachment, and LootSpawn is a PART. Pointing config at
  it would have type-checked, returned early and shown nothing - silently. Same failure shape as the
  coal pop and the axe gate, so the check now accepts either.
- A Part template BECOMES the holder rather than being parented into a plain one, so its own
  attachments and offsets survive. An Attachment is still parented in as before.
- Emitters are collected from the holder either way, so both shapes light up the same.
]=]

--[=[
VERSION 2.6.7  -  Coal Pops Out Of The Rock
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Coal appeared in the inventory without ever flying out of the rock. The bonus-drop block passed a
  variable named "Position", which does not exist in that function - the origin there is
  Runtime.BasePrimaryFrame.Position, held in a local called Origin.
- MaterialPopEffect type-checks its first argument and returns early on a non-Vector3, so it failed
  SILENTLY. Nothing errored, which is exactly why it read as unimplemented rather than broken.
- Moved beside the normal material pop and given the same Origin, so coal now pops out of the rock
  exactly like the stone does, from the same height.
- The block also now sits inside the Entry.Material guard, so a worker's hit follows the same
  ShowForWorkers rule the normal yield does rather than always popping.
]=]

--[=[
VERSION 2.6.6  -  Hiring Celebrates Too
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Hiring a worker now plays the same sound, sparkles and fireworks as upgrading one.
- CelebrateUpgrade was declared inside the configure-panel wiring, so the hire handler could not see
  it. Lifted to module scope and renamed CelebratePurchase, since it now covers both - the two are the
  same moment to a player: money spent, crew improved.
- Hiring previously called ApplyResult without checking it. It now celebrates only when that returns
  truthy, so a refused hire - no money, cap reached - closes quietly rather than throwing fireworks
  for a worker that was never bought.
]=]

--[=[
VERSION 2.6.5  -  IsAtHutPad Uses The Shared Lookup
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Moving the fireworks onto the player in 2.6.4 left GetHutPad with no callers. Rather than delete it,
  routed IsAtHutPad through it - that lookup was duplicated inline there, which is what prompted
  extracting it in the first place.
- One place now decides where the hut pad is, so the proximity check cannot drift from anything else
  that needs it later.
- The 2.6.4 entry claimed IsAtHutPad already used it. That was untrue when written and has been
  corrected in place rather than left to mislead.
]=]

--[=[
VERSION 2.6.4  -  Worker Upgrade Fireworks Over The Player
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Worker upgrade fireworks now launch over the PLAYER rather than the hut, at Alex's call - the
  upgrade is theirs, so the burst follows them.
- GetHutPad was left UNUSED by that change - the claim in this entry that IsAtHutPad used it was
  wrong when written. Corrected in 2.6.5 by actually routing IsAtHutPad through it.
- Sound and sparkles stay on the button, since those belong to the press rather than the player.
]=]

--[=[
VERSION 2.6.3  -  Worker Upgrade Celebration
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Buying a worker upgrade now plays a sound, throws sparkles off the button and launches three
  fireworks over the hut.
- New SFX.WorkerUpgrade created from rbxassetid://90342128961636, so it is looked up by name the way
  every other sound in the game is rather than being referenced by id at the call site.
- Fireworks go over the HUT, not the player. The upgrade belongs to the station, and launching from
  the player would have them follow him off the plot afterwards - the same reasoning as the axe
  station.
- Added GetHutPad, shared by the proximity check and the celebration, so the two cannot disagree about
  where the hut is. IsAtHutPad previously had that lookup inline.
- Fires only on a CONFIRMED upgrade, inside the branch that already re-reads the server's result, so a
  refused purchase stays silent.
- Reuses the shared FireworkEffect with its own tuning; no new launch code.
]=]

--[=[
VERSION 2.6.2  -  Node Holders Hidden
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Every Holder part on trees, palms, bamboo and rocks set to Transparency 1 - 20 in the asset library
  and 109 already placed on the plot, so existing nodes are fixed as well as future ones.
- Also turned off CanCollide, CanQuery, CanTouch and CastShadow on each. The Holder is an alignment
  anchor: it should not block a raycast, catch a Touched event, or cast a shadow. A 1x0x1 shadow under
  every node is a real cost at 109 of them.
- Holder stays the PrimaryPart on every variant. Transparency does not affect pivots, so alignment
  between a node and its destroyed states is unchanged.
]=]

--[=[
VERSION 2.6.1  -  Particles Fade Instead Of Blinking Out
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- A bursting lucky block cut its particles off mid-flight. Two causes:
  1. The block's OWN emitters - Shine and Question Marks - are not part of the explosion part, so they
     kept spitting new particles right up until the model was removed. Now disabled the moment it
     bursts, so nothing new appears while what is already in the air finishes.
  2. The model was removed 2.4s after detonation against a 2.0s particle lifetime, which is tight
     enough that the last particles were still visible when it vanished. Destroying the model takes
     every particle with it instantly.
- Linger is now ExplosionSeconds + ParticleTailSeconds (3), a named setting rather than a bare +2, so
  it is obvious what it is protecting and it can be raised if a longer effect is ever added.
- Applies to bombs as well, since both route through the same linger.
]=]

--[=[
VERSION 2.6.0  -  Blades Break Lucky Blocks
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Sawblades now chip away at lucky blocks as well as detonating bombs. New ItemSpawnService.HitNear,
  the hit-based counterpart to DetonateNear: OnHit requires the PLAYER inside PopRange, and the whole
  point of the power is reaching further.
- HitNear applies a HIT rather than opening the block outright, so it still takes its rolled 5-10
  strikes and the reward is rolled the same way whoever broke it. Blades are just another way to land
  the hits.
- The block's own MinHitInterval still applies, so two blades passing in the same frame cannot open it
  instantly - a block caught in the blades takes 1.2 to 2.5 seconds.
- Time stacking was ALREADY correct and needed no change: Grant extends from the existing expiry
  rather than restarting, so winning Sawblades again adds its full duration to whatever is left.
  Verified rather than assumed.
]=]

--[=[
VERSION 2.5.9  -  MagicHit With Pitch Variance
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Lucky block hits now play MagicHit instead of Pop, with the pitch varied +/-8% per hit so repeated
  strikes do not read as one clip on a loop. Matches the variance the node system already uses for
  chopping.
- PlaySound takes an optional variance argument; every other caller passes none and is unchanged.
- Debris cleanup now scales with the resulting pitch, since a clip pitched down genuinely runs longer
  than its TimeLength and a fixed window would cut it off.
- WORTH WATCHING: MagicHit is 2.90s and hits land every 0.25s, so up to twelve copies can overlap on a
  fast block. The jitter stops them being identical but that is still heavy layering - if it sounds
  muddy, either the clip wants shortening or the hit sound wants a minimum gap of its own.
]=]

--[=[
VERSION 2.5.8  -  Lucky Block Jolts When Hit
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- The block now jolts on each hit: 0.35 studs and 7 degrees, decaying over 0.14s so it settles rather
  than stopping dead.
- Folded INTO the hover pose rather than applied on top. The idle step rewrites the item's pivot every
  frame, so a nudge set directly would be gone by the next one - the jolt is handed over as attributes
  and the hover multiplies it in.
- Kept small on purpose: the block is already swelling 22% on every strike, and two large motions at
  once reads as noise rather than impact.
- CAUGHT IN VERIFICATION: the first version referenced a clock variable that does not exist in that
  scope, which would have errored on the first hover frame. Declared locally.
]=]

--[=[
VERSION 2.5.7  -  Blades Actually Fell Trees; Lucky Block Hit Shake
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Sawblades swept trees without damaging them. ResolveChop runs its OWN distance check from whatever
  position is passed to it, capped at that node's chop range - 10 plus 3 tolerance for wood. The
  blades reach 18, so everything between 13 and 18 studs was silently refused.
- Now passes the NODE's own position rather than the player's, so the check measures what the blade
  actually touched instead of how far the player is standing. Raising ReachStuds alone could never
  have fixed this.
- Added a slight camera shake on each lucky block hit: 0.12 studs over 0.12s, against 0.70 over 0.35s
  for the detonation, so a hit registers without competing with the burst.
- FOUND WHILE ADDING IT: the block's EXPLOSION shake was passing the whole config entry to
  ShakeCamera, which takes two numbers. tonumber() on a table is nil, so it returned early and the
  detonation never shook the camera at all. Fixed.
]=]

--[=[
VERSION 2.5.6  -  Sawblades Set Off Bombs
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Blades now detonate bombs they sweep past.
- Needed a new ItemSpawnService.DetonateNear rather than reusing OnPop: OnPop requires the PLAYER to
  be inside the bomb's PopRange of 10, and the blades orbit at 11, so a blade sweeping a bomb would
  never have triggered it. Ownership is still checked; only the proximity rule differs.
- Routed through the spawn service rather than felling directly, so a blade-triggered blast behaves
  exactly like one the player walked into - same radius, same material multiplier, same cleanup and
  the same explosion effect.
- Skips hit-based items, so a blade cannot open a lucky block. Those have to be struck.
- Marks Exploded before doing anything, so two blades passing in the same frame cannot
  double-detonate one bomb.
- The service is resolved lazily but WARNS on failure rather than failing silently, which would just
  look like the blades not hitting bombs.
]=]

--[=[
VERSION 2.5.5  -  Wider Blades, Lucky Block Hit Effect
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Sawblades orbit 8 -> 11 studs, reach 11 -> 14. Reach is always kept past the orbit so a blade never
  visibly sweeps a tree it cannot cut.
- Hitting a lucky block now throws the same chip burst a struck rock does, so a hit reads as impact
  rather than the model quietly resizing.
- Resolved from the NODE catalog's own VFX folders rather than copying the asset reference, so it
  stays whatever a rock uses if that is re-authored later.
- Emitted with Emit() for an exact particle count rather than enabling for a window - a rate-based
  window gives two or three particles or none, which is the weakness already noted for the stone
  mining burst.
]=]

--[=[
VERSION 2.5.4  -  Blast Marker Fires On Detonation
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- The range disc now appears when the bomb EXPLODES, not while it sits waiting. Showing it beforehand
  gave the range away and left a large red circle under the player the whole time.
- Reworked from a persistent marker into a burst: it expands to the full radius and fades to invisible
  on the same curve, so it reads as a shockwave rather than a disc that appears and lingers.
- Renamed AttachRangeIndicator to PlayBlastRange, since it is now an effect rather than an attachment,
  and fires alongside PlayExplosion where the config entry is already in scope.
]=]

--[=[
VERSION 2.5.3  -  Bomb Range And Ground Marker
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Bomb blast radius 18 -> 30. PopRange stays 10, so the blast now reaches well past where you set it off.
- Added a flat red disc on the ground showing exactly what the blast will clear. Half a stud tall,
  sized on X and Z only, so it hugs the ground instead of becoming a pillar.
- A cylinder Part runs along its X axis, so it is turned on its side to lie flat - X is the THICKNESS
  and Y/Z the diameter, which is the opposite of what the shape name suggests.
- Raycast down to sit it on the ground rather than at the bomb's hover height, and it grows outward
  over 0.45s so the area fills in rather than a large red circle appearing under the player.
- Removed with the bomb however it leaves - detonation or despawn.
- CAUGHT IN VERIFICATION: first placed the call before Entry was resolved, which would have passed nil
  and errored on the radius lookup. Moved below, and a nil guard added since Entry can be nil for an
  unrecognised tag.
]=]

--[=[
VERSION 2.5.2  -  Sawblade Orientation, Size And Sound
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Blades were rolling like wheels. I had them facing OUTWARD along the radius; a circular saw cuts
  along its edge, so the flat face has to lie in the plane it moves through. They now look down the
  TANGENT of their orbit, which is the direction of travel.
- Bigger and further out: scale 0.35 -> 0.6, orbit 3 -> 5 studs, reach 6 -> 8 to match the wider ring.
- Spinning much faster: 720 -> 1440 deg/s on their own axis, orbit 220 -> 260 deg/s.
- The looping SAWBLADE sound ships INSIDE the model, so it is started on each clone rather than looked
  up in SFX - there is no SFX.SAWBLADE, only the one on the asset.
- Upgrade_X plays once on the player when the power lands, so it is audible before a blade is on
  screen.
]=]

--[=[
VERSION 2.5.1  -  Sawblades Power
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Breaking a lucky block now grants Sawblades: two blades orbit the player 3 studs out for 30 seconds,
  felling anything they sweep past. GrantPower is no longer a stub.
- New PowerConfig, Server.GAME.Powers.PowerService and Client.GAME.Powers.PowerController.
- The SERVER owns timing and felling; the client only draws. Blade positions are deliberately NOT
  synced - the server fells in a RING around the player rather than per blade, so the two can never
  disagree about whether a tree was in reach.
- Felling goes through ResourceNodeService.ChopNode, not a direct fell, so the blades obey every rule
  a hand swing does - tool tier gates included. A level 1 axe still cannot clear bamboo.
- Walks only the player's own plot rather than every node in the world, so this does not scale badly
  with players.
- Winning the power again EXTENDS the timer rather than restarting it, so a second block mid-run is
  never worth less than the first.
- Blades are anchored and non-collidable, and cleared on respawn - otherwise they orbit a root part
  that no longer exists.
- PowerService is resolved lazily from ItemSpawnService but WARNS on failure rather than silently
  granting nothing. The axe gate's silent pcall fallback cost hours; this one is loud.
- STILL TO DO: auto-equipping the axe near bombs and lucky blocks.
]=]

--[=[
VERSION 2.5.0  -  Processor Panel Polish, Compact Numbers Everywhere
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Conversion row reworked: each icon and its number are laid out as a PAIR, centred in its half of the
  row. Centring the number alone made the gap to its icon change with digit count - "620" drifted
  while "1.2k" filled the space - and left-aligning alone pinned the pair to the edge. Pairing gives
  both: tight to the icon, centred in the half.
- Icons slightly larger and padding pulled in, so the two sides sit nearer the arrow.
- Alex's frame transparency (0.30) applied to all three machines, along with the stroke and corner.
  Each keeps its OWN material icons; only layout and frame look were copied.
- COMPACT NUMBERS GAME-WIDE: 14 formatting calls across seven controllers switched from commas to
  ValueFormatUtils.FormatCompactNumber - processor panels, buy pads, merchant, workers menu, axe
  upgrade, top bar and purchases. Nothing is left on comma formatting, so 1,240 reads as 1.2k
  everywhere rather than only in the wallet bar.
- The controller writes neither BackgroundTransparency nor TextXAlignment, so this styling sticks
  rather than being stamped over on render - the lesson from the axe button gradient.
]=]

--[=[
VERSION 2.5.4  -  /spawn-powerups Developer Command
Date: 2026-08-05
Collaborator: Marc
Agent: Opus 5

Edits:
- WHY: the only way to get a Bomb or a LuckyBlock was the natural roll - one 12% chance every 45
  seconds, picking a single kind at a time - so testing a specific powerup meant waiting several
  minutes for the right coin flip, or editing the weights and remembering to put them back.
- NEW COMMAND /spawn-powerups (alias /powerups) puts ONE OF EVERY item in ItemSpawnConfig.Items on the
  caller's island at once. Built to the same shape as /reset-data: server-checked gate, client half
  that only forwards, authored TextChatCommand, pre-created remote.
- OPTIONAL ARGUMENT names one item, "/powerups bomb", matched case-insensitively against the catalog
  keys. A name matching nothing is REFUSED with a toast rather than falling back to spawning
  everything - a typo should say so, not quietly hand over a bomb nobody asked for.
- IT OWNS NO SPAWNING. Everything goes through the new ItemSpawnService.SpawnNamed, so a commanded
  item IS a rolled one - same scaling, seating, hit-count roll, tag, despawn timer and ActiveItems
  bookkeeping. A second spawn implementation would be a second thing to keep in step and the first to
  drift. It also means /reset-data's v2.5.2 teardown cleans up commanded items; confirmed, not assumed.
- THE ACTIVE CAP IS DELIBERATELY SKIPPED. MaxActivePerPlayer = 1 exists to stop the island filling up
  on its own, and a developer asking for one of everything is not that. The natural roll still checks
  it, so it adds nothing more while commanded items are out - the bypass is one-directional.
- SPACING: FindSpawnPoint holds a spawn 8-20 studs off a resource node but had no memory BETWEEN
  calls, so placing several at once could seat the bomb and the lucky block on the same square metre.
  It now takes an optional list of points already used this run, as a PREFERENCE with an unspaced
  retry behind it - same ladder as the worker separation, so a crowded island still gets its item.
- VERIFIED end to end through the real chat command, not just the remote: "/spawn-powerups" -> Bomb +
  LuckyBlock; "/powerups bomb" -> Bomb; "/powerups   LuckyBlock  " (sloppy spacing, secondary alias)
  -> LuckyBlock; "/powerups banana" -> nothing plus a toast; double press -> one set, not two. A
  commanded LuckyBlock then took its rolled 10 hits, detonated, granted Sawblades and put both blades
  in the world - so the items are genuinely usable, not just props. A following /reset-data removed
  them. Console clean.
- NOTE for future testing: TextChannel:SendAsync never returns under a Studio playtest, but the
  command still routes - Triggered fires off the parsed message, not off the send completing. Spawn it
  and move on rather than waiting on it.
- New: Shared.CONFIG.Data.SpawnPowerupsConfig, Server.GAME.Debug.SpawnPowerupsService,
  Client.GAME.Debug.SpawnPowerupsController, Communication.GAME.Debug.SpawnPowerups (RemoteEvent),
  TextChatService.SpawnPowerupsCommand (TextChatCommand). Both bootstraps wired.
- RIVET was not modified.
]=]

--[=[
VERSION 2.5.3  -  Workers Nerfed: Slower Walk, Slower Swing
Date: 2026-08-05
Collaborator: Marc
Agent: Opus 5

Edits:
- WHY: a worker's swing IS the player's swing. ChopNode is one implementation and the worker passes no
  Sink, so it gets the same 1-3 roll, the same 1-in-25 lucky double and the same fruit on the felling
  hit. Every hire is a second player who never stops. Measured on the authored island, a crew of five:
  321 Logs/min at level 1 and 518 at level 5 - the latter 1,554 Cash/min of pure idle income, and 82
  trees felled a minute off an island that holds 57.
- BOTH KNOBS MOVE, because the bottleneck changes with level. A level 1 crew splits its time evenly
  between swinging and walking; a level 5 crew is TRAVEL-bound at 60% walking, 33% chopping. Slowing
  only the swing would have left the top end - the end that needed it - nearly untouched.
- WALKING SLOWER PARTLY PAYS FOR ITSELF, which is why the first attempt missed. Scaling WalkSpeed down
  and ChopInterval up by the same 1.5 should stretch the cycle by 1.5 and cut a clean third; measured,
  it cut only 18% at level 1 and 14% at level 5. The island is a BUFFER - a slower crew strips fewer
  trees, so more are left standing nearby, so the walk gets SHORTER. Walking's share of the cycle FELL
  from 47% to 38% even though the rigs were moving slower. Travel is self-correcting; swing time is
  not, because nothing about the world changes how long a swing takes. So the weight went onto
  ChopInterval (~2.2x the old values), with WalkSpeed carrying the visible half.
- WorkerConfig.Levels, WalkSpeed / ChopInterval: 12/1.2 -> 8/2.4, 14/1.0 -> 9/2.05, 16/0.85 -> 11/1.8,
  18/0.7 -> 12/1.55, 20/0.6 -> 13/1.35. Top levels stretched slightly harder because they resist the
  nerf most, which flattens the level 1 -> 5 swing gain from 2.0x to 1.8x - a deliberate trade.
- TargetTimeoutSeconds 20 -> 30, and this one is REQUIRED, not tuning. It is a range budget wearing a
  clock: what it bounds is timeout x WalkSpeed studs of travel. Left at 20 it would have cut a level 1
  worker's reach from 240 studs to 160 on an island whose routes run to 143 studs, re-opening the
  v1.8.4 abandon-cool-retry loop. 30 x 8 restores exactly the old 240 - holding reach still, not
  extending it. The v1.8.4 note in GAME_OVERVIEW asked for this recheck if a slower worker ever
  appeared; this is that recheck.
- LANDED: level 1 321 -> 229 Logs/min (-28.7%), level 5 518 -> 374 (-27.8%). Even across the curve.
  Trees felled a minute at level 5 went 82 -> 61. Idle time FELL (6.4% -> 4.2%) rather than rising - a
  crew that is not outrunning the regrow spends less time hunting - and rigs still ranged 66-139 studs
  from the hut, so nothing lost reach. Walk clip plays at 0.75-0.81x via WalkAnimationBaseSpeed, so
  rigs step slower rather than moonwalking. Console clean.
- Measured like-for-like: same 88-tile island, same crew of five on Logs, same 60s windows, rebuilt
  from a reset profile for each pass. Counted at the source - every accepted chop stamps
  LastChopAmount and LastChopAgent on the node - rather than off the inventory.
- CONFIG-ONLY. No logic changed, no service touched. RIVET was not modified.
]=]

--[=[
VERSION 2.5.2  -  Fix: /reset-data Left The Processors And The Spawned Items Running
Date: 2026-08-04
Collaborator: Marc
Agent: Opus 5

Edits:
- THE GENERAL TRAP, stated once because it will happen again: wiping the SAVE does not stop anything
  already RUNNING. /reset-data cleared the profile and rebuilt the island, but any service holding
  per-player state in module scope carried straight on. Two were doing exactly that.
- PROCESSORS. ProcessingService.Queues is module state with a live RunQueue loop behind it, owned by
  the session rather than the profile, so the wipe never touched it. The machine kept converting
  through the reset and paid the OLD queue's output into the BRAND NEW profile. Measured: a reset
  fired with 22 logs queued ran on for another 10.3 seconds and left the player holding 21 Planks with
  every other material at zero.
- New ProcessingService.UnloadPlayer clears the queues and the tick clocks, and pushes a cleared state
  to every panel at once so a machine does not sit showing its pre-wipe count until something else
  happens to push - which at the mine is ten seconds.
- A generation counter retires a RunQueue that is already inside its task.wait. It is checked AFTER
  the wait and BEFORE anything is spent or granted, which is exactly where a clear lands; without it
  the loop would only notice on its next tick and could still pay out once.
- SPAWNED ITEMS. Bombs and lucky blocks are parented to the PLOT FOLDER, beside Land rather than
  inside it. A reset deliberately keeps that folder alive and empties only Land (the KeepIsland path,
  which exists because the client resolves LandFolder once and holds it), so the sweep walked straight
  past them. Confirmed: a LuckyBlock was under the plot before AND after a reset while the island
  collapsed from six tiles to one - left hanging in the air over the hole where its tile had been.
- New ItemSpawnService.UnloadPlayer destroys them outright rather than reusing the existing cleanup
  paths, which are the blast and the pop and both pay a reward FIRST - on a reset that reward would
  land in the profile just wiped, i.e. the very bug being fixed. Nothing is owed for an item taken
  away by a reset.
- Both are called from ResetDataService step 2, beside the worker and plot teardown and BEFORE the
  wipe, so no grant can reach the new profile. Both also now back their own PlayerRemoving handler, so
  there is one implementation of "forget this player" per service rather than two.
- SWEPT the rest of Server.GAME for the same shape. ResourceNodeService holds only a per-node hit
  debounce and EquippedTool, and EquippedTool is already cleared on CharacterAdded which a reset
  triggers - nothing to do. ItemSpawnService's CountActive already self-heals against destroyed
  instances, so the active cap was never the problem; the orphaned MODEL was. PlotService,
  WorkerService, ProcessingService and ItemSpawnService now all expose UnloadPlayer.
- VERIFIED in one run: 33 items queued at the moment of the reset, queue stops dead, all panels pushed
  to 0 within 0.2s, the Bomb under the plot is gone, the island is back to one tile, and every
  material reads 0 - Planks included, where it read 21 before.
- RIVET was not modified.
]=]

--[=[
VERSION 2.5.1  -  Same-Resource Workers Spread Out
Date: 2026-08-04
Collaborator: Marc
Agent: Opus 5

Edits:
- Workers pointed at the SAME resource stood inside each other. Not breaking anything - ClaimedNodes
  already stops two workers sharing a trunk and the Workers collision group already stops them shoving
  - but it looks wrong, and it gets worse with the crew, which is 5 PER TYPE with two types live.
- CAUSE 1, target picking: AcquireTarget took purely the nearest free node. Two workers standing near
  each other therefore took the two nearest trees, and the island authors trees 11.0 studs apart
  (median; p25 9.1, p75 13.5, near-identical for Bamboo and Stone). The claim kept them off one trunk;
  nothing kept them out of one thicket.
- FIX: the scan now runs in tiers - full separation, then half, then none - and takes the nearest node
  that clears the current tier, stopping at the first tier that matches anything. Same ladder
  ResolveSpawnCFrame already walks at the hut. The last tier IS the old rule, so separation can never
  be what leaves a worker with nothing to walk to; it only decides WHICH free node is taken.
  WorkerSeparationStuds = 16, chosen off the measurement above: it clears a node's neighbours and the
  pair beyond them, and room is not the constraint - at 16 the island seats 29 Logs workers, 16 Stone
  and 12 Bamboo pairwise apart, against a cap of 5.
- Keyed on TargetItem, so a Lumberjack on Logs and one on Bamboo never push each other around. A
  worker holding a claim is counted at its StandPoint, not its live position: one halfway through a
  walk is not where it will end up.
- CAUSE 2, idling: every worker with no LastWorkPoint waited on Runtime.HutPoint, which is index 1's
  spawn frame - ONE point shared by the whole crew. A type pointed at a resource the island has none
  of (a Miner on Iron or Diamond) parked its entire crew on one square metre. It now waits on its own
  SpawnCFrame, already fanned by index and already ground-checked. HutPoint keeps its other two jobs,
  fall recovery and WalkHome, which are correctly shared.
- FOUND WHILE VERIFYING, and fixed: the v1.8.7 spawn fan collapses past seven workers. It marched one
  line sideways, so slot 8 wanted to sit 16 studs out, found no floor, and the {full, half, 0} ladder
  dropped it onto 8 - slot 4's ground. With a full crew of ten, slots 8 and 10 both landed on occupied
  ground and the closest pair was 1.8 studs. Invisible until now because the fan was only ever used at
  SPAWN, where rigs walk off immediately; parking idle workers on those slots is what exposed it.
  The fan now WRAPS INTO ROWS (SpawnRowSlots = 5), so the widest column is 8 studs out instead of 20.
- Rows extend IN FRONT of the pad, which was measured, not assumed: in front is open terrain at every
  offset out to 10 studs either side, while 4 studs BEHIND the pad centre is the coolhouse doorway -
  the probe lands on the ROOF 17.2 studs up, is correctly rejected as "not ground", and the slot falls
  all the way back onto worker 1. Eight studs behind is roof across almost the whole width. Alternate
  rows are staggered half a slot sideways so a row-1 slot never lines up with its row-0 neighbour.
  All ten slots now sit exactly SpawnSpacingStuds apart; the minimum gap went 0.0 -> 4.0.
- MEASURED, A/B on an identical world (8 trees, 5 Lumberjacks, settled samples only - the number you
  actually look at). Separation OFF: closest pair min 0.7, MEDIAN 0.7, 6.5% of pairs within 6 studs -
  two rigs literally inside each other more than half the time. ON: min 9.2, median 18.7, 0.0% within
  6 studs. The remaining sub-6-stud moments are Walking + Walking, two rigs crossing paths in transit.
- STARVATION, the case the tiers exist for: 3 trees against 4 workers, 88 samples, ZERO with a free
  node and an idle worker, longest such run 0.0s. Over 70s all four rotate through the work - a
  different one waits each window, so nobody is systematically excluded.
- Idle fan: 5 Miners on Diamond (no such node exists anywhere) each park on their own slot, 0.0 studs
  off it, 4.0 apart. Was 1.8. Cross-resource: the Bamboo worker ran 100% busy alongside the Logs crew.
- WorkerSeparationEnabled = false restores the pre-2.5.1 behaviour exactly, and was verified doing so.
- RIVET was not modified.
]=]

--[=[
VERSION 2.5.0  -  Fix: PROCESS Restarted The Progress Bar Mid-Item
Date: 2026-08-04
Collaborator: Marc
Agent: Opus 5

Edits:
- Pressing PROCESS while a machine was already working snapped its progress bar back to empty. The
  item in the machine had NOT restarted - the server keeps converting it on its own clock - so the
  bar then ran a whole fresh sweep while the machine finished the item it was already on. Reported
  on a batch of several items; worst on the Mine, where one item takes ten seconds.
- Cause, in ProcessorPanelController's ProcessState handler: it reset the bar's clock whenever the
  queue count MOVED. A press stacks onto the queue, so the count moves UP - which is not a new item
  starting, it is more work queued behind the one already running.
- Now the clock is reset when the count FALLS (one converted, so the next begins) or when the queue
  starts up from nothing. A press that only adds to a running queue leaves the sweep alone. Also
  reset when there is no clock at all, which covers binding a panel to a machine already working.
- MEASURED, driving the real remotes and reading the real bar. Before: the Mine's bar sat at 0.358
  and a second press dropped it to 0.008. After: the same press ran 0.383 -> 0.448 straight through,
  and a full end-to-end sawmill run showed all 10 bar resets landing on a conversion (peaks 0.86 to
  1.00 before each) and none on a press.
- The bar is still ONE SWEEP PER ITEM, which is unchanged and deliberate - a bar spanning the whole
  batch would run backwards every time a press made the batch longer.
- RIVET was not modified.
]=]

--[=[
VERSION 2.4.9  -  Fix: Test Spawn Timing Was Never Wired
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Nothing spawned. I added FirstRollSeconds and FirstRollGuaranteed to the config in 2.4.8 and never
  read them in the roll loop, so it was still waiting the full 45 seconds at 12% chance.
- The loop now treats the FIRST roll separately: it waits FirstRollSeconds and skips the chance when
  FirstRollGuaranteed is set, then falls back to the normal interval and chance.
- CAUGHT WHILE FIXING: rewriting the loop dropped the CountActive check, which would have let spawns
  stack past MaxActivePerPlayer. Guaranteed means the CHANCE is skipped, not the limit. Restored.
]=]

--[=[
VERSION 2.4.8  -  Lucky Block: Hit To Break
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- LuckyBlock now spawns alongside the bomb and is BROKEN BY HITTING rather than walked into. New
  Interaction = "Hit" on a config entry keeps the two behaviours apart; proximity items skip the hit
  path and hit items skip the pop path.
- 5-10 hits, rolled ONCE on the server when the item spawns. Rolling per hit would let the count
  drift; rolling client-side would let a player pick themselves an easy block.
- Swings are rate limited server-side at 0.25s per item, so a client cannot send a hit every frame and
  open a block instantly.
- The block swells 9% per hit, tweened with a Back ease so it reacts like a chopped tree. Growth is
  RELATIVE to the scale stamped at spawn, never absolute - the trap that blew bamboo up 160x.
- Bursts on the last hit with the model's own explosion, sound and camera shake, driven off the
  Exploded attribute so it fires however the block was cleared.
- Reward rolled server-side from a weighted table; Sawblades is the only entry. GrantPower is a STUB
  that stamps PendingPower on the player - nothing acts on it yet.
- Hitting works by proximity, matching how TryChop auto-swings at a nearby tree rather than waiting
  for a click.
- TESTING: first spawn roll at 10s and guaranteed, instead of 45s at 12%. Marked in config.
- STILL TO DO: the Sawblades power itself, and auto-equipping the axe near bombs and blocks.
]=]

--[=[
VERSION 2.4.7  -  Two-Column Material Grid
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Wallet materials moved into a two-column scrolling grid under the cash, laid out by Alex. Cash stays
  where it was as a direct child of ClampingFrame.
- Each cell is SELF-CONTAINED - icon fills it, number overlaid on the bottom. The old rows put the
  number outside the icon at x=1.07, five icon-widths wide, which is why they could never sit two
  across: the left column's number would land on the right column's icon.
- MaterialBarController.FindRow now checks MaterialScroll as well as ClampingFrame, since cash is
  still a direct child and materials are not. Still returns Row, Label as callers expect.
- Amounts now use FormatCompactNumber: 691, 6.1k, 109k, 1.5M. Matches what the cash label already did.
- Gated materials start hidden and are revealed on first gather, as before.
- The original single-column rows are still parked in ClampingFrame._OldRows, hidden, until this is
  confirmed working in play.
]=]

--[=[
VERSION 2.4.6  -  Stonecutter VFX, Doubled Saw Sound
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Saw played twice. Two causes, both fixed:
  1. The old _ProcessLoop was only cleared from the host part it was about to be parented to. A rebind
     can resolve a DIFFERENT host, leaving the previous sound alive alongside the new one. Now cleared
     across the whole machine model.
  2. A one-shot replayed on any working transition even while still sounding, layering a second copy.
     Now guarded on IsPlaying.
- Copied the sawmill's three emitters onto the stonecutter's blade - the blade emitter directly, and
  the two attachment ones onto a fresh attachment centred on the cutter's blade rather than reusing
  the sawmill's offsets, since the machines are different sizes.
- No config needed: the controller already collects any ParticleEmitter on a machine model, so they
  run with the blade automatically.
]=]

--[=[
VERSION 2.4.5  -  Stonecutter Fixes
Date: 2026-08-04
Collaborator: Alex
Agent: Alex

Edits:
- Pressing PROCESS did nothing at most stone counts. The 10:1 ratio combined with taking HALF the
  stock meant you needed twenty stone before a press produced anything - at fifteen, half is seven,
  under one brick's worth, so it silently refused and looked broken.
- Now: if the half-share is under one output but the player HOLDS enough for one, it takes exactly
  one output's worth. Ten stone makes a brick, as expected. The client mirrors the same floor so the
  panel never reads 0 while the machine would accept the press.
- Panel moved to the opposite side of the cutter (-Z), hitbox realigned with it.
- Removed the unused "Visual" pad from the tile; nothing referenced it.
- Changelog dates: earlier entries this session were stamped 2026-07-31 in error. Today is
  2026-08-04. Correcting from here rather than rewriting history.
]=]

--[=[
VERSION 2.4.4  -  Fix: Upgrade Button Never Turned Green
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- The button stayed grey even when affordable. Two causes, both mine.
- FIRST: when I showed the maxed-state preview I wrote grey onto the SOURCE asset in StarterGui and
  never restored it. So the "authored" colour the controller reads WAS grey. Restored to the green it
  was built with, along with the button label and Level text I also left on their maxed values.
- SECOND: the controller captured the authored colour from the LIVE gradient, which is order
  dependent - a render that greyed the button before the capture would bank grey permanently. It now
  reads from the StarterGui source, which is never written to at runtime, so ordering cannot matter.
- LESSON: previewing a state by mutating the source asset leaves that state behind. Preview on a
  CLONE, or restore explicitly - the same mistake left the menu visible on screen earlier.
]=]

--[=[
VERSION 2.4.3  -  Stonecutter: Stone To Brick
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Stonecutter live on -2,5. Ten Stone -> one Brick, blade spins and the Saw plays one-shot per batch,
  same as the sawmill.
- Brick added as a real material (icon 115807340329783): catalog entry, flying pops, +N label icon,
  HUD row hidden until unlocked, unlock banner on first pickup.
- Renamed the blade mesh from "Meshes/sawmill4d_Cylinder" to SAWBLADE so config could reference it.
- New InputsPerOutput on a panel entry, defaulting to 1 so the sawmill and mine are unchanged. The
  QUEUE counts outputs, not inputs, so the bar and the "N left" readout mean bricks rather than a
  stone count that only divides evenly by accident.
- A press rounds DOWN to a whole output, so nothing is taken that cannot produce something - under ten
  stone the press does nothing rather than eating the remainder. The client rounds identically, so the
  panel never promises a brick the machine will refuse to make.
- Everything else came free from the existing processor: queueing, stacking, the per-item bar, click
  sound, sparkles, spend-at-press-time.
]=]

--[=[
VERSION 2.4.2  -  Lumberjacks Can Target Bamboo
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Bamboo added to the Lumberjack's target list, so it appears as an option in the Configure panel
  alongside Logs. Config only - the panel builds its tiles from Definition.Targets, and the icon
  resolves through GetTargetIcon from the ItemCatalog entry.
- Workers inherit the axe gate for free: they do not implement chopping, they call
  ResourceNodeService.ChopNode with the owning Player, which routes through the same ResolveChop that
  checks RequiredToolLevel. So a level 1 player cannot farm bamboo through a worker.
- KNOWN GAP: the option is selectable at axe level 1, and the worker will then stand there doing
  nothing, because the gate refuses silently on the worker path (the "Axe Level 2 Required" toast is
  driven by the player's own swing). Either the option should be hidden or greyed below level 2, or
  the worker should fall back to its default target. Worth deciding before this ships.
]=]

--[=[
VERSION 2.4.1  -  Data Store Bumped To 07
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- TIMBERLIKE_06 -> TIMBERLIKE_07, so AxeLevel starts back at 1 and the gate fix can be tested in both
  directions: blocked at level 1, allowed after upgrading.
- Bumped because DataStores are live here, so the level 2 bought during testing persisted across
  sessions - which is why bamboo chopped at what looked like level 1.
]=]

--[=[
VERSION 2.4.0  -  Fix: Axe Gate Read Level 1 On A Level 2 Profile
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Upgrading the axe never unlocked bamboo. The DATA was correct the whole time - a live read showed
  AxeLevel = 2 replicated to the client and the panel reading FULLY UPGRADED. The bug was in the gate:
      local Level = Marker and Marker.GetLevel(Player) or 1
  Marker came from a pcall'd require of ToolUpgradeService. When that require failed the expression
  fell through to 1, and the pcall swallowed the error, so a correct level 2 profile read as level 1
  and nothing appeared in the console.
- Two mistakes in one line: a silent failure, and a default that fails CLOSED with no way to notice.
- Replaced with a Player attribute. ToolUpgradeService publishes AxeLevel on join and on upgrade, and
  the gate reads Player:GetAttribute("AxeLevel"). No cross-module require, nothing to fail halfway,
  readable from anywhere on the server.
- Removed the now-unused lazy resolver rather than leaving it to be reused the same way.
- NOTE: the TIMBERLIKE_06 bump in v2.3.9 was NOT needed - the profile was fine. The Reconcile gap in
  RIVET is still real and still worth fixing before launch, but it was not this.
- Earlier diagnostics via require() from the Assistant returned nil for EVERY key including Wallet,
  which is an artefact of that execution context, not the game's state. Read replicated client values
  instead when checking live data.
]=]

--[=[
VERSION 2.3.9  -  Data Store Bumped To 06 (fixes the axe gate)
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Upgrading the axe never unlocked bamboo. Cause: RIVET never calls Profile:Reconcile. ProfileStore
  implements it, RivetStore reads Profile.Data[Key] directly, and ProfileBackend.StartSession returns
  the session without reconciling - so ANY key added to the template after a profile was first saved
  stays nil forever for that profile. AxeLevel was exactly that, so GetLevel read nil, floored to 1,
  and the gate blocked bamboo. The "Axe Level 2 Required" toast confirmed the gate was being reached.
- Bumped TIMBERLIKE_05 -> TIMBERLIKE_06 rather than patching RIVET, at Alex's call. Fresh profiles are
  built from the current template, so AxeLevel exists and the upgrade works.
- THIS IS A WORKAROUND, NOT A FIX. Every future template key will break the same way and need another
  bump. The real fix is one guarded line in ProfileBackend.StartSession calling Profile:Reconcile()
  before returning - Reconcile only fills in MISSING keys, so it cannot damage a live save. Noted in
  MasterConfig too.
- Also explains earlier oddities with PlotDeposits, which was added the same way.
]=]

--[=[
VERSION 2.3.8  -  Axe Upgrade Celebration
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Upgrade cost 1000 -> 5 FOR TESTING. Marked in the config so it cannot ship unnoticed.
- Buying a level now fires: 30 sparkles off the button, the AxeUpgrade sound, and 3 fireworks.
- Fireworks go over the STATION, not the player. The upgrade belongs to the machine, and launching
  from the player would follow them off the plot.
- Sound is parented to the pad with an 8-60 stud rolloff rather than played globally - the same fix
  the minecart needed, applied up front this time.
- Added GetStationPad, shared by the proximity check and the celebration, so the two cannot disagree
  about where the station is.
- Reuses the shared FireworkEffect with its own tuning, so no new launch code.
]=]

--[=[
VERSION 2.3.7  -  Axe Station Polish
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- OpenRange 12 -> 6. The pad is 7x7, so 12 opened the menu from well off it; 6 keeps it to standing on
  the pad and its edge.
- Upgrade button greys when the player cannot afford it, not just when maxed. Balance is read live and
  the panel re-renders on wallet changes, so it turns colour the moment they can afford it rather than
  waiting for a reopen.
- The AFFORDABLE colour is no longer hardcoded. It is captured from whatever the gradient is authored
  as in Studio, so recolouring the button there sticks - previously Render stamped its own green over
  it every time the menu opened, which is why the colour changed on load. Only the grey denied state
  lives in code now.
- Re-captured on rebind, so a colour change mid-session is picked up.
- Menu set back to hidden; it is opened by the controller.
]=]

-- Entries older than v2.3.7 are in GAME_CHANGELOG_ARCHIVE_2, and older still
-- in _ARCHIVE_1. New entries always go at the TOP of this file.
