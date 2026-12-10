-- GAME_CHANGELOG_ARCHIVE_2
-- Older changelog entries, moved out when GAME_CHANGELOG approached Roblox's 200,000 character
-- script limit for the second time. Newest first, same as the live log.
-- Covers v1.4.9 through v2.3.6.
-- Read-only history: new entries always go in GAME_CHANGELOG.

--[=[
VERSION 2.3.6  -  Processor Panels Rebind After A Data Reset
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Sawmill and mine buttons went dead after a data reset. TryBindAll skipped any coord that already had
  an entry in Panels, without checking whether the instances it stored were still alive. A reset
  destroys every tile inside Land and rebuilds them, so afterwards the stored Panel, Anchor, HitPart
  and ClickDetector all pointed at destroyed instances - and the click handler was connected to a
  detector no longer in the world.
- Now treats an entry as stale when its Panel or HitPart is no longer a descendant of workspace,
  clears it, and rebinds. The loop already runs every second, so a rebuilt machine comes back within a
  second of the reset - no rejoin.
- Exactly the trap ResetDataService already documents for LandFolder, which showed up there as buy
  pads that never came back. Worth remembering as a general rule: anything the client caches by
  instance needs a liveness check, not just a nil check.
- ToolUpgradeController is unaffected - it re-resolves its tile and pad on every poll rather than
  caching them.
]=]

--[=[
VERSION 2.3.5  -  "Axe Level 2 Required"
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Chopping a node your tool cannot handle now says "Axe Level 2 Required" instead of doing nothing.
- The server stamps TWO attributes, not one: the required level, and a tick that changes every
  attempt. Stamping only the level meant a second blocked swing wrote the same value, no change signal
  fired, and the player was told once and then got silence.
- Throttled to one message every 2 seconds (Settings.BlockedToastSeconds). Chopping is held down, so
  without it a blocked node stacks a toast per swing and buries the screen.
- Message is built from the node's own RequiredToolLevel, so a future gated material says the right
  number with no extra wiring.
]=]

--[=[
VERSION 2.3.4  -  Axe Upgrade Station
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Axe upgrade station live on tile 3,1. Standing on VisualUpgradeAxe1 opens the menu; 1000 Cash buys
  level 2, which unlocks chopping Bamboo. Max level 2 for now.
- New saved key AxeLevel (replicated and force-synced, so the panel and the gate both read it).
  Existing profiles come back nil, so the read floors at 1 rather than 0.
- New ToolUpgradeService owns the cost, cap and spend. New ToolUpgradeController renders and asks.
- Bamboo is gated by RequiredToolLevel on the NODE, not a list in the upgrade config - so a future
  gated material is one line on that node rather than two files kept in step.
- The gate is checked SERVER-side in TryChop, before anything is spent or granted, so a client cannot
  chop what it has not earned. Resolved lazily so Resources does not hard-depend on Tools loading.
- CAUGHT BEFORE SHIPPING: I required GameStore from Shared.RIVET.Data, where it does not exist - it is
  server-side under Server.RIVET.Data. Would have compiled and then failed on first use.
- The panel reads MAXED with no price and hides the unlock row at level 2, rather than advertising a
  purchase it cannot make.
- STILL TO DO: a blocked chop stamps LastChopBlocked but nothing shows it yet, so chopping bamboo at
  level 1 currently does nothing visible - it needs a "Needs Axe Lvl. 2" message or it reads as broken.
]=]

--[=[
VERSION 2.3.3  -  Fix: Regrow Blew Bamboo Up 160x
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Chopped bamboo regrew larger than the map. PulseSize used ScaleTo, which sets an ABSOLUTE scale, so
  every node pulsed 0.8 -> 1.0 regardless of its own size. Fine for a tree authored at 1.0; bamboo is
  authored at 0.005, so regrow set it to full size and LEFT it there - 160x too big, permanently.
- Now captures the model's own scale first and pulses RELATIVE to it, settling back on that scale
  instead of on 1. A tree still goes 0.8 -> 1.0; bamboo goes 0.004 -> 0.005.
- Third time this exact trap has appeared: the bomb in v1.1.3, the pickaxe in v1.6.4, now this. Swept
  every GAME module for other absolute ScaleTo calls - none left.
- Also means node models can now be authored at any scale without regrow destroying them, which is
  what makes per-placement sizing viable later.
]=]

--[=[
VERSION 2.3.2  -  Bamboo Icon
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Bamboo icon set to 104207822167274 in all three places the log placeholder was standing in:
  ItemCatalog, MaterialPop.Images (flying pops and the +N label) and the HUD row.
- Placeholder comments removed so nothing reads as still pending.
]=]

--[=[
VERSION 2.3.1  -  Bamboo Wired Up
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Fixed the imported asset: Third's Holder was 4.6 studs above the model base while every other stage
  sat at 0.03, which would have made the final stump jump on breaking. Moved to match.
- Tagged the variant ResourceNode_Bamboo so copies register, and moved the folder under Wood, which
  gives it the Axe and the existing chop range with no new category machinery.
- Added Nodes.Bamboo (Wood/Chop, 2-3 per hit) and an ItemCatalog entry, reusing Tree's sounds and VFX.
- HUD row added and tracked, hidden until unlocked. Unlock banner works automatically, since gathering
  marks materials unlocked.
- PLACEHOLDER: no bamboo icon exists, so the LOG icon stands in on the item entry, the flying pops and
  the HUD row. Three places to swap when one is imported.
- Being a Wood node, bamboo can drop fruit like trees and palms. Correct by default; needs a category
  split if that is unwanted.
- Nothing places bamboo on a plot yet - the variant is tagged, so copying it onto a tile is enough.
- Not sellable: no MerchantConfig.SellPrices entry.
]=]

--[=[
VERSION 2.3.0  -  Material Icon On The +N Label
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- The "+3" popup that appears on a chop or a mine now shows the material's icon beside the number.
- AmountLabel widened to 2.9 studs, text right-aligned in the left 56% and the icon in the right 36%,
  so the number sits tight against the icon rather than floating apart from it.
- The icon comes from MaterialPop.Images, the same table the flying icons use, so the two can never
  show different artwork for the same material. Logs, Planks, Stone and Coal all have one.
- A material with no icon hides it rather than leaving the previous one showing, and the label falls
  back to just the number.
- The icon fades on the same curve as the text, or it would be left hanging in the air after the
  number had gone.
- PlayImage (money pops) passes no material, so those keep the plain number - they already fly their
  own icon.
]=]

--[=[
VERSION 2.2.9  -  Chop Sounds Stay Local
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Node hit and destroy sounds were audible from anywhere on the map. TreeChop and Pickaxe sit on
  Roblox's default 10000 stud rolloff, so every worker chopping on every plot was reaching the whole
  server. Tree_Fall was already capped at 200, which is why felling sounded fine and chopping did not.
- Capped at 10 to 70 studs with an InverseTapered rolloff. A plot is 30 studs across, so that covers
  your island and a neighbour's edge but not the map.
- Applied to the CLONE at play time rather than editing the SFX assets, so the imported sounds stay as
  authored and the range is one config value: Settings.HitSoundMinDistance / HitSoundMaxDistance.
]=]

--[=[
VERSION 2.2.8  -  Minecart Sound Positional And One-Shot
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- The cart sound was not localised because SoundPart names MINECART, which is a MODEL - and a Sound
  parented to a Model is not positional at all, it plays at full volume everywhere. The host is now
  resolved down to a BasePart inside it, so the rolloff finally applies.
- Sound now plays only as the cart sets off IN and again as it comes OUT, rather than looping for the
  whole batch. It fires on the working-state transition, which the toggle block already runs on, so it
  plays exactly twice per batch.
- The sawmill is unaffected: its Saw is also one-shot, and looped machines still start and stop with
  their work.
]=]

--[=[
VERSION 2.2.7  -  Cart Stays In The Mine
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Cart now makes ONE trip in, stays there for the whole batch, and makes one trip out when the queue
  empties. It was shuttling back and forth continuously, which read as indecision rather than hauling.
- It fades out as it enters, so it reads as being inside the mine instead of clipping through the
  wall, and fades back in on the way out.
- Each part's AUTHORED transparency is captured at bind, so fading back in restores exactly what was
  set rather than forcing everything opaque - the Gems part in the cart is already partly transparent.
- Transparency is only written when the fade value actually changes, not every frame per part.
]=]

--[=[
VERSION 2.2.6  -  Cart Direction, Sound Range, Panel Placement, Click Target
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Cart went diagonally because I moved it along WORLD X. The cart is rotated - its own RightVector is
  what points at the mine - so it now travels in its OWN space and runs straight down the rails.
- Minecart SFX was audible off the plot. Given a Linear rolloff, 8 to 40 studs, so it stays local to
  the machine. Configurable per panel.
- Panel moved to sit just above the cart's resting position rather than out in front of the mine.
- FOUND THE CLICK PROBLEM. The hitbox WAS aligned with the button - but a BillboardGui always rotates
  to face the camera while a Part does not. So the drawn button swung round with the player and its
  hitbox stayed on a fixed plane, and from any angle except head-on they pointed different ways. That
  is why clicks landed on the wrong part of the panel.
- The hit part is now re-posed every frame: centred on the button's offset measured along the CAMERA's
  up axis, the same axis the billboard lays out along, and rotated to face the camera. It now tracks
  the drawn button from every angle.
]=]

--[=[
VERSION 2.2.5  -  Mine Rebalance And Minecart SFX
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Mine now pays 25 cash per coal, so 20 coal makes 500.
- 10 seconds per coal, up from 0.5, so the cart's journey is actually visible - about 6 round trips
  per coal against a 1.6s trip.
- SecondsPerItem, SoundName and looping are now PER PANEL rather than global. The two machines needed
  different values on all three, and the sawmill keeps 0.5s and its one-shot Saw untouched.
- Minecart SFX plays from the MINECART part itself via a new SoundPart setting, rather than whichever
  part the model happened to list first.
- The mine's sound LOOPS where the saw's does not: at 10s per coal a one-shot would leave the machine
  silent for most of a run, while the saw is over in moments and should not grind. Only looped sounds
  are stopped when work ends, so the saw is still never cut off mid-clip.
- NOTE: 20 coal is now a 200 second run, and coal drops at 10% per rock - worth watching whether that
  reads as steady income or as too long to bother with.
]=]

--[=[
VERSION 2.2.4  -  The Mine: Coal To Cash
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Mine on plot -2,4 is now a second processor: Coal -> Cash at 10 cash per coal. Panel cloned from the
  sawmill's so the styling matches, titled "Mine", placed at the mine mouth with its click hitbox
  aligned.
- Needed one real code change rather than config alone: Cash lives in the WALLET, not the item
  inventory, so a new OutputCurrency flag routes the payout through GrantCurrency instead of
  GrantItem. Nothing is marked unlocked for a currency, since it is never a discovered material.
- MINECART now runs the rails while the queue has work and parks at its authored pose when idle,
  driven from the same step as the sawmill blade. Rest pivot captured once so it always returns
  exactly where it started.
- Movement is one continuous in-and-out on a sine rather than a trip per item: items convert every
  half second and a trip takes 1.6s, so per-item trips would stutter.
- Minecart collisions removed, all parts.
- Everything else came free from the existing processor: half-per-press queueing, the stacking queue,
  the per-item bar, click sound, sparkles and the spend-at-press-time rule.
- Coal still has no merchant sell price, which is now fine - the mine IS its sink.
]=]

--[=[
VERSION 2.2.3  -  Coal Drops From Rock
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Coal added as a real material (icon 78252994141047): catalog entry, HUD row hidden until unlocked,
  and a NEW MATERIAL banner on first pickup.
- Drops from Rock at 10% when fully mined, 1 per drop.
- New per-node BonusDrop on the catalog, separate from the fruit table: fruit is a shared weighted
  pool across wood nodes, this is a single rarer yield belonging to one node type. Adding a second one
  later is a config entry.
- No model and no orb, unlike fruit - the material's ICON flies into the player using the same
  MaterialPopEffect a normal yield uses. So a future bonus material needs only a catalog image.
- Granted through Award, which also marks it unlocked, so the banner and HUD row work with no extra
  wiring.
- The stamp is cleared on a miss, or the client would replay the previous drop's icons on the next
  rock felled.
- NOT sellable yet - Coal has no MerchantConfig.SellPrices entry.
]=]

--[=[
VERSION 2.2.2  -  Saw Sound Once Per Batch
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Saw no longer loops. Looping meant it ground continuously for the whole batch, which is far too much
  for a machine converting an item every half second.
- Saw is no longer stopped when the queue empties. Stopping it cut the 2.38s clip off partway through
  - a half-second batch would start the saw and kill it almost immediately, which is the "stops
  midway". It now plays out, so a press always produces one complete sound.
- Net effect: one saw per batch, starting when work begins. Pressing mid-batch finds it playing and is
  ignored; pressing after it has finished plays it again.
- Blade and particles still run for the whole batch - only the audio is one-shot now.
]=]

--[=[
VERSION 2.2.1  -  Bar Fills Per Log
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- The bar now sweeps empty to full for EACH log, then empties and sweeps again for the next. I had it
  as progress through the whole batch, which is not what was asked for.
- Animated every frame in StepSpin rather than only on server updates, since it has to move smoothly
  between conversions.
- The sweep clock restarts from the server's state push, not free-running, so it stays in step with
  actual conversions instead of drifting over a long batch. Clamped, so a late conversion parks the
  bar full rather than overrunning.
- Empty bar and "Ready" when idle, "No Logs" with none held. Number under it is still the queue.
]=]

--[=[
VERSION 2.2.0  -  Saw Loop While Processing
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Saw SFX now plays while the machine is working rather than once per press.
- Playing it per click would have sounded bad: the clip is 2.38s, so spamming the button would stack a
  dozen overlapping copies into a mush, and a short batch would leave the saw still running after the
  work finished.
- Instead one looped Sound is created per machine at bind time and started/stopped on the WORKING
  state, the same transition that drives the blade and the emitters. Repeat presses during a batch
  find it already playing and leave it alone, so spamming cannot layer it.
- Parented to the blade so it is positional, and any previous loop on that part is destroyed first so
  a rebind cannot leave two running.
- The Click sound still fires per press, so a press is still audible - only the SAW is tied to the
  machine.
]=]

--[=[
VERSION 2.1.9  -  Sawmill VFX While Processing
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- The sawmill's three emitters (blade spray plus two slash effects) now run while its queue has work
  and stop the moment it empties, alongside the blade spin.
- Collected by walking the machine model for any ParticleEmitter rather than naming them, so
  re-authoring the mill with different effects needs no config change.
- Toggled only when the working state CHANGES, not every frame - otherwise an idle machine would be
  writing Enabled sixty times a second per emitter for no reason.
- All emitters are forced off at bind time, so a machine never starts up already smoking.
]=]

--[=[
VERSION 2.1.8  -  Panel Reads The Backpack; Blade Spins
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Cursor was the legacy Roblox arrow. I had used rbxasset://textures/ArrowCursor.png, which is the old
  texture; now on the current Cursors/KeyboardMouse path.
- The arrow row now always shows what is IN THE BACKPACK and what this press would make: 2 -> 1. It
  used to switch to the queued amount mid-batch, which double-counted logs that had already left the
  inventory.
- Confirmed logs DO leave the inventory on press: SpendItem runs before the queue is created and the
  request bails if it fails, so nothing is ever queued that was not paid for.
- SAWBLADE now spins while a queue has work and returns to its rest pose when idle, so the mill
  visibly runs. Rotated from a CFrame captured at bind time so it cannot drift over a long batch.
- Driven from one Heartbeat across all bound panels rather than a loop each, so a second machine costs
  nothing extra. SpinPart and ModelName are per-panel config, since a crafter will have its own
  moving part.
- SFX for the spin still to come.
]=]

--[=[
VERSION 2.1.7  -  Sawmill Panel: Button-Only Click, Stacking Queue
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Cursor no longer turns into a pointing hand. ClickDetector defaults to that; set to the arrow.
- Click target is the PROCESS BUTTON only, not the whole board. Moved the ClickDetector onto its own
  part sized to the button (4.03 x 0.96 studs) and positioned from the button's own scale values, so
  it stays aligned if the panel is resized.
- Presses now STACK instead of being ignored mid-batch, so the queue number climbs on each click as it
  should. Was wrong: I had blocked repeat presses to keep the display simple.
- Bar now fills one notch per plank ACTUALLY MADE, measured as Processed / (Processed + Remaining).
  Pressing again backs the bar off rather than jumping it, which is correct - there is genuinely more
  to do than a moment ago.
- Number under the bar is the QUEUE: up on press, down as items convert.
]=]

--[=[
VERSION 2.1.6  -  Sawmill Panel: ClickDetector, Press Feedback, Cleaner Numbers
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Switched the press to a ClickDetector on the panel part. Proved in a live session that the GUI
  button never received even a MouseEnter despite correct size, ZIndex, Active and AlwaysOnTop, while
  firing RequestProcess by hand worked - so world-space GUI input was the problem, not the wiring.
  The whole board is now the click target.
- That also explains the missing press animation: Buttonize hangs off GUI input, which was never
  arriving. Press feedback is now done by hand - Click sound, squash-and-rebound on the UIScale, and
  MenuController.Sparkles off the button, the same call the merchant SELL buttons use.
- Numbers now show the TRADE this press makes: 20 -> 10 from held stock, switching to what is still in
  the machine while a batch runs, so both figures count down as it works.
- Bar label is just the count being processed - no slash, no fraction - and reads "Ready" or
  "No Logs" when idle. Bar fills one notch per item.
- New config: ClickSoundName, ClickSparkleCount.
]=]

--[=[
VERSION 2.1.5  -  Sawmill Panel: Clickable, Other Side
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- PROCESS still unclickable after 2.1.4. Active alone was not enough: the panel sat against the mill
  with AlwaysOnTop false, and a BillboardGui does not receive input where geometry occludes it. Set
  AlwaysOnTop true, which fixes the clicking and the visibility together.
- Also raised the button to ZIndex 20 and set the PROCESS label Active false so it cannot swallow the
  press.
- Moved to the opposite side of the sawmill (back face, -Z) and lifted to 8.9 studs, 2 studs clear of
  the model.
]=]

--[=[
VERSION 2.1.4  -  Sawmill Panel Fixes
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- PROCESS was unclickable: a BillboardGui only passes input to its buttons when Active is true, and it
  defaults false. Set Active, plus CanQuery on the anchor part.
- Planks figure read NaN. The line was "Held > 0 or Remaining > 0 and Pending * Ratio or 0", which
  parses as (Held > 0) or (...) or 0 - so holding any logs made it the boolean true. Rewritten as
  plain branches.
- Panel moved from above the roof to the front face at head height (7.9 studs up, spanning roughly
  eye level), and shrunk from 8x5 to 6.5x4. It is meant to be walked up to, not looked up at.
]=]

--[=[
VERSION 2.1.3  -  Sawmill Panel: Click To Process
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Processing moved off the pad and onto a BillboardGui above the sawmill. Alex's panel edits kept.
- PROCESS queues half of held logs (min 1, so the last one can always be cleared) and converts one
  every 0.5s. Bar fills toward done with "N left" over it.
- Input is spent AT PRESS TIME, not per item, so a queued batch cannot be sold out from under itself.
- One queue per machine per player; pressing mid-batch is ignored rather than stacking.
- Pad conversion loop removed. Pad hidden but kept, since ProcessingService still uses it for the saw
  sound and log VFX.
- New ProcessorPanelController, RequestProcess/ProcessState remotes, and a ProcessingConfig.Panels
  table keyed by coord so a second machine is config not code.

NOTE: 500 logs is a 250 second wait. Fine if the Robux instant-finish is the point, but worth a look.
]=]

--[=[
VERSION 2.1.2  -  Bombs Spawn Near Trees, Not On Building Plots
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Bombs no longer spawn on plots with buildings (sawmill, merchant, worker hut). Placement only ever
  avoided resource nodes, so they could land inside a structure. Read from PlotExpansionConfig.
  NotablePlots, so future special plots are excluded automatically.
- Bombs must now spawn WITHIN 20 studs of a resource node, as well as at least 8 away. Previously any
  clear spot qualified, including empty corners with nothing to blow up.
- New config: MaxDistanceFromNodes, SkipNotablePlots.
- Checked against real tiles: 17-59% of random points still qualify per tile, against 12 placement
  attempts per spawn.
]=]

--[=[
VERSION 2.1.1  -  Three Fireworks On Sales And Expansions
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Selling and expanding now fire three rockets instead of one.
- Added a Count option to FireworkEffect rather than calling Play three times from each caller. Three
  rockets launched from the same point at the same instant read as ONE firework drawn thicker, so the
  extras need scattering and staggering to look like three - and doing that at the call sites would
  have duplicated the same logic in two files.
- The extras vary: scattered horizontally, delayed slightly, and given different climb heights and
  durations so they do not burst in unison. The FIRST rocket still launches exactly on the origin with
  the caller's own settings, so the main burst lands dead centre and a Count of 1 behaves exactly as
  it did before.
- Tuned per caller, which is the point of passing timings in rather than baking them into the effect:
    expansion  spread 7 studs, 0.13s apart, +/-30% height - a plot is bought once, so it can afford a
               bigger moment
    sale       spread 4 studs, 0.09s apart, +/-28% height - tighter and quicker, since it fires on
               every sale and should read as a flourish rather than a display
- Options are copied per rocket before being varied, so one rocket's height cannot leak into the next.
- Forward-reference sweep run over all 26 modules afterwards: clean.

CHANGELOG SPLIT:
- This file hit Roblox's 200,000 character script limit and would not accept another entry. Moved the
  older two thirds to GAME_CHANGELOG_ARCHIVE_1 (v0.0.1 through v1.4.8, 107 entries), leaving 53 here
  and about 77,000 characters of headroom.
- The archive is a disabled Script, read-only history. New entries always go in GAME_CHANGELOG; when
  it fills again the next archive becomes _2.
- Verified nothing was lost: 160 entries in, 160 across the two files after.
- RIVET framework code was not modified.
]=]

--[[
VERSION 1.8.9
Date: 2026-08-02
Collaborator: Marc
Agent: Opus 5
Edits:
- BUY PAD PLACEMENT REBUILT. Reported as: pads land on grass and decorations, 7 in 10 spawn under the
  map or under the wedges, and sometimes they are not at the land edges at all. The previous fix
  attempt - BuyPromptMaxGroundRise plus a per-coord BuyPromptGroundNames allowlist - was explicitly
  called unsuitable, and both keys are now DELETED. Do not reintroduce a name list: the names that
  mattered were Roblox defaults ("Part", "Union") carried by the ground and by half the props alike.
  RIVET was NOT modified.

- THE BIGGEST CAUSE WAS NOT THE SURFACE RULE AT ALL - IT WAS A REPLICATION RACE.
  SetupBuyPrompts is driven from LandFolder.ChildAdded, which fires the moment the tile MODEL is
  parented, and a Model replicates before its BaseParts do. Every measurement placement made - which
  part is the slab, where its edges are, what is under each pad - was taken against a tile that was
  still arriving, so the answer depended on which parts had landed that frame. That is why pads were
  wrong most of the time and wrong DIFFERENTLY on each reload, and no amount of tuning the surface rule
  could ever have fixed it. Placement now waits (WaitForTileSettled) for ExpectedParts, or for the part
  count to stop changing, before it measures anything. Caught only because the first rewrite still
  measured 40% wrong and the failures made no geometric sense - four pads sitting at their ring pivot
  height, 51 studs down, on tiles whose slab was perfectly ordinary.

- FOUR MORE CAUSES, EACH MEASURED BEFORE IT WAS FIXED:
    * NO RespectCanCollide. All 246 grass/foliage parts on the island are already CanCollide = false;
      the placement ray was the only thing left treating them as ground. Third appearance of this exact
      root cause after the v1.8.7 player-spawn and worker-spawn fixes.
    * ONE RAY, NOT A FOOTPRINT. The visible ground is a mesh about a stud above the Land slab, and
      where it did not quite reach a pad the single ray fell through to the slab and the pad rendered
      under the lip. On the starter tile "0,0" this had +X floating 0.97 studs and -Y buried 0.93 -
      2 of 4 pads wrong on the simplest tile in the game.
    * THE HEIGHT CUTOFF WAS ON THE WRONG SIDE OF A GAP. Measuring rise above the Land slab at every pad
      spot gives a BIMODAL distribution with an empty band: 78 tiles at <=3 studs, NOTHING between 3
      and 8, then 8 tiles at 11-13 (the plateau ramps) and the MegaTree alone at 47.3. The old cutoff of
      3 sat at the bottom edge of the lower cluster, so genuine plateaus read as structures and pads
      rendered under the ramp. The new ceiling (14) sits in the empty band, so it is not a judgement
      call. Rays are cast FROM the ceiling rather than filtered after the fact - filtering threw the
      whole sample away and left every MegaTree-tile pad on the bare slab, a stud under its own terrain.
    * THE RING CENTRE AND THE HEIGHT REFERENCE WERE DIFFERENT PARTS. The ring used PrimaryPart while the
      cutoff used largest-by-volume; on 6 tiles those are not the same part, and on "0,-1" they are
      12.5 studs apart. ResolveLandSlab is now the single answer for both - the part named "Land" (87 of
      88 tiles), else largest-by-volume, which correctly resolves "-4,6" whose slab is a proper
      30x101x30 block that was simply never renamed.

- WHAT REPLACED THE NAME LISTS:
    * CONTINUITY. A 3x3 sample grid over the pad's own footprint, and a surface only counts if enough
      samples agree on it. Every genuine plateau surface is 14 studs across and covers a pad; the palm
      trunk on "-3,1" is 3.1 studs and cannot. This is what the per-coord allowlist was approximating.
    * MEDIAN, not the top of the agreeing cluster. The top perched pads up to 2 studs in the air on
      every sloped plateau edge; the bottom sank them back under the terrain lip. The median is the only
      one of the three that survives both cases - it took a measured pass to find that.
    * RING REACH from the slab's own footprint (half-extent minus BuyPromptEdgeInset) instead of the
      template's hardcoded 12. Identical on a standard 30-stud tile; it fixes the odd ones, such as
      "2,0" which authors its slab 10.9 studs off the tile centre - the "not at the land edges" case.
    * ESCAPE HATCH: an optional BuyPadAnchors folder in an authored tile holding parts named +X/-X/+Y/-Y.
      Where one exists that pad uses it verbatim and no detection runs. Fixing a bad pad is now dragging
      a part, not editing config. Verified with a deliberately offset test anchor on "1,0" - the pad
      landed on the anchor's XZ at its top + the surface offset while the other three used detection -
      then removed. NO tile currently needs one.
    * A pad is now ALWAYS placed. With no confident surface it falls back to the slab top instead of
      returning early and leaving the pad at its template position, which is how pads ended up floating
      in mid-air or far under the map.

- THREE MORE CAUSES FOUND AFTER THE FIRST SWEEP, from the report that "-3,3" put its +X prompt on top
  of the water. All three were mine, introduced by the reach change above:
    * REACH WAS READ OFF Slab.Size BUT APPLIED ALONG THE RING'S AXES. The ring takes its rotation from
      the island Origin while tiles are authored at their own yaw, so the two only agree on a SQUARE
      slab - which is every tile except two, and is why this passed a full 352-pad sweep. "-3,3" has a
      30x20 slab turned 90 degrees to the ring: the code claimed 15 studs of reach where the land
      actually stops at 10, and put the pad two studs past the shoreline. Reach is now projected onto
      the ring's axes (SlabExtentAlong); on "-3,3" that flips 12/7 to the correct 7/12.
    * A PAD WITH NO GROUND UNDER IT WAS STILL PLACED, at slab height, which reads as floating on the
      sea. Pads are now walked inward in BuyPromptInwardStep studs until they find ground.
    * THE WALK STOPPED ONE STEP SHORT OF THE CENTRE, leaving the pad wherever the last step landed.
      "0,-1" authors its slab CanCollide = false, so its edge has no solid ground anywhere and the
      search ran out mid-air. It now always ends at the ring centre if nothing else works.
  And one that was not a regression but a gap: THE PAD'S OWN CENTRE MUST BE OVER SOMETHING. Enough
  outer samples catching an edge used to qualify a pad that was only half on a surface, which is how
  both "0,-1" side pads sat at dock height with their middles over open water. The cluster test decides
  whether a surface is broad enough to stand on; the centre test decides whether the pad is on it.

- RESULT, all 352 pads across all 88 tiles, measured against a CanCollide-respecting ray:
    out of tolerance (+-0.43 studs): 141 (40.1%) -> 0
    pads with no solid ground under them: -> 0
    resting on non-collidable decoration: 6 -> 0
    climbed above the walkable ceiling: 0
  Every pad on the island now sits exactly +0.08 above real collidable ground - including all four on
  "-3,3", all four on "0,-1" (three on the dock, one on terrain), and "-3,1" -X which the first pass
  had left a stud low. Verified visually too: all four "0,0" pads flush on grass and sand, and the
  "0,4" pad flush on walkable ground with the plateau behind it rather than buried in the cliff.

- New config: BuyPromptInwardStep (2). Note two authoring quirks this uncovered, both handled in code
  rather than by editing the art: "0,-1" has a non-collidable Land slab, and "-3,3"/"5,6" have
  non-square slabs authored at 90 degrees to the pad ring.

- Config: BuyPromptMaxGroundRise and BuyPromptGroundNames DELETED. Added BuyPromptWalkableCeiling (14),
  BuyPromptFootprintSamples (3), BuyPromptMinFootprintSamples (6), BuyPromptSurfaceAgree (2),
  BuyPromptEdgeInset (3), BuyPromptSettleSeconds (5), BuyPadAnchorsName ("BuyPadAnchors").
  BuyPromptIgnoreNames stays - those parts are COLLIDABLE and genuinely need naming.

- Testing note: FreePlotUnlocks was set true to walk all 88 tiles and has been set back to false.
]]

--[[
VERSION 1.8.8
Date: 2026-08-02
Collaborator: Marc
Agent: Opus 5
Edits:
- NEW /reset-data DEVELOPER COMMAND. Wipes the caller's profile back to PlayerDataTemplate.Template and
  rebuilds their island and workers IN PLACE - no kick, no disconnect, no rejoin. RIVET was NOT modified.
  Requested because there was no way back to a fresh save: testing the first plot purchase, the
  first-material unlock, the free hut worker or a deposit fill meant hand-editing keys through
  execute_luau. It had already cost us - the v1.8.7 deposit chunk ramp could not be verified end to end
  because every costed plot on this save was already owned.

- WHY NOT A REAL REJOIN: TeleportService is blocked in Studio playtests, which is the one place this
  command is for. So the server runs the same teardown + load path a genuine rejoin runs, on a player
  who is still sitting in the server.

- SCOPE is the ENTIRE profile, by user decision. The wipe loops over PlayerDataTemplate.Template rather
  than a hand-written key list, so a key added to the template later is reset without anyone having to
  come back here. Settings, AchievementData, TotalPlaytime and RobuxSpent go with it, which is why the
  command is gated to Studio + ResetDataConfig.AllowedUserIds and not shipped open.

- ORDER OF OPERATIONS IS THE WHOLE TRICK, and getting it wrong is silent. Teardown BEFORE the wipe,
  wipe BEFORE the rebuild. PlotService caches the unlocked plot list in SessionUnlockedPlots and reads
  it in PREFERENCE to the save; only its teardown clears that cache. Wiping first would clear the
  profile and then rebuild the old 46-tile island straight back out of memory.

- BUG FOUND AND FIXED DURING TESTING - the reset left the player with no buy pads, ever again.
  The first version destroyed the whole Plot folder, exactly as a real leave does. But the CLIENT
  resolves its LandFolder exactly once, at startup (PlotExpansionController: LandFolder =
  Plot:WaitForChild("Land")), and never looks again - so replacing the folder left every client-side
  reader holding a dead instance. Buy pads were the visible symptom; the deposit poll and the
  standing-tile lookup read the same variable and would have gone with them.
  Fixed by adding a KeepIsland argument: a RESET removes only the TILES inside Land and leaves the Plot
  folder, its Origin, the Land folder and the island slot claim alone, while a real LEAVE still
  destroys everything and frees the slot. LoadPlayerIsland now REUSES an existing Plot folder rather
  than always building one, which is the half that honours that.

- NEW PUBLIC API on two services, both promoted from existing local OnPlayerRemoving bodies so the
  reset and the leave share one implementation rather than drifting apart:
    * PlotService.UnloadPlayer(Player, KeepIsland) / PlotService.LoadPlayer(Player)
    * WorkerService.UnloadPlayer(Player) / WorkerService.LoadPlayer(Player)
  LoadPlayer is deliberately NOT OnPlayerAdded: that also connects Player.CharacterAdded, and a reset
  does not tear that connection down, so re-calling it would leave two handlers teleporting the same
  character on every future spawn.

- NOTHING ELSE NEEDED CHANGING, which is worth recording because it was not obvious up front:
    * ResourceNodeService re-registers by itself. Nodes bind through CollectionService's
      GetInstanceAddedSignal / GetInstanceRemovedSignal, so destroying the tiles releases their runtime
      and rebuilding re-inits it. Verified: 2 trees on the rebuilt 0,0 with ResourceState set.
    * ItemSpawnService self-heals - CountActive already prunes entries whose Item.Parent is gone.
    * ProcessingService holds only LastTick[Player], harmless to leave.

- New instances (all AUTHORED via MCP, never built at runtime):
    Shared.CONFIG.Data.ResetDataConfig, Communication.GAME.Debug.ResetData (RemoteEvent),
    Server.GAME.Debug.ResetDataService, Client.GAME.Debug.ResetDataController,
    TextChatService.ResetDataCommand (TextChatCommand, aliases /reset-data and /resetdata).
  Both GameBootstraps updated; ResetDataService starts LAST, after the services it drives.

- VERIFIED LIVE:
    * End to end through the real chat path: SendAsync("/reset-data") -> Triggered -> remote -> server.
    * 46 tiles -> 1 ("0,0"). Inventory 1485 Logs -> []. MaterialsUnlocked 6 entries -> [].
      WorkerData 3 rigs -> 0 with HutGranted false. PlotDeposits -> [].
    * 15 of 16 replicated keys deep-equal the template. The 16th is PlotsUnlocked reading ["0,0"]
      rather than [], which is correct: the wipe sets [], the rebuild self-heals to StartingPlots, and
      that is what a genuine first join produces too.
    * Character lands clean - Y=-11.50, vY=0.00, Running, zero frames overlapping solid parts, 0.3
      studs horizontally from the tile centre, standing on the tile's own SpawnLocation with
      RespawnLocation repointed.
    * Re-runnable: three resets back to back plus a double-fire all left exactly 1 plot folder, 1 tile,
      5 pad parts and the character at -11.50. Six fires produced five log lines - the debounce
      swallowed the duplicate silently, as intended.
    * Access gate: all 7 branches pass (Studio on/off x on/off allowlist, Enabled=false beating
      everything), plus BadPlayer for a non-Player argument.

- AND IT IMMEDIATELY PAID FOR ITSELF: with a costed plot reachable again, v1.8.7's deposit chunk ramp
  was finally measured on a live fill rather than simulated - 15 Logs banked in 1.09s, 13.8 units/sec
  from a cold ramp, with PlotDeposits written and the inventory spent. That closes the one item v1.8.7
  had to ship unverified.

- KNOWN LIMITATION, NOT FIXED: RIVET's in-memory per-player caches (AchievementManager,
  DailyChallengeManager, PurchaseManager) are not re-initialised. Their saved keys are wiped correctly
  and the managers re-read on next interaction or next real join. Fixing it needs RIVET edits.
]]

--[[
VERSION 1.8.7
Date: 2026-08-02
Collaborator: Marc
Agent: Opus 5
Edits:
- Three reported bugs, all diagnosed live in play rather than from reading. RIVET was NOT modified.

- PLAYER SPAWNS LODGED IN THE MAP AND GLITCHES (Server.GAME.World.PlotService.MoveCharacterToIsland).
  Reproduced on a real join and traced end to end. The character is unanchored from the moment it
  spawns at the default Roblox spawn, so by the time the island teleport lands it has been falling for
  a second. MoveCharacterToIsland anchors it before placing it - but ANCHORING FREEZES A VELOCITY, IT
  DOES NOT CLEAR ONE, and nothing ever zeroed it. The character therefore came off the anchor still
  carrying about -100 studs/s, moved roughly two studs per frame downward, and tunnelled through the
  tile it had just been placed on.
    Captured trace of the bug: appeared at Y=-11.50 with vY=-98.9 in Freefall -> Y=-18.56 with no
    ground under it at all (through the floor) -> ejected back up to Y=-16.2, overlapping THREE solid
    parts, jittering there in Freefall for ~2s -> finally squeezed out and Landed at t+2.9s.
  Fixed by zeroing AssemblyLinearVelocity and AssemblyAngularVelocity at the anchor and again at the
  release, and by seating the character on the surface the ground probe actually found (at
  HipHeight + root half-height) instead of leaving it at the authored pad height to settle.
  Same trace after: arrives with vY=0.0, Landed 0.19s later, zero frames overlapping solid geometry,
  never below the map. Verified across three separate joins.

- SECOND DEFECT FOUND WHILE FIXING THE FIRST: a raycast hits NON-COLLIDABLE parts by default, and the
  island is full of them - decals, hitboxes, the spawn pad itself. The ground probe was returning a
  surface the character cannot stand on, so the first fix seated it 3 studs above nothing and it
  popped up 3.1 studs and dropped again. RaycastParams.RespectCanCollide = true on the probe. The
  probe also now casts from above the SPAWN POINT rather than from the root, since the root is the
  thing that may already have sunk into the floor by the time it is measured.
  New config: PlotExpansionConfig.SpawnGroundProbeHeight (30), SpawnGroundProbeDepth (200).

- WORKERS FALL WHEN THEY SPAWN IN (Shared.GAME.Workers.WorkerUtils.ResolveSpawnCFrame). The index fan
  that separates rigs marched ONE WAY - (Index-1) * SpawnSpacingStuds - and was never checked against
  the ground. Measured on the live island: indices 1-4 land on the hut tile "1,2", index 5 lands
  sixteen studs out on "0,2". A player who owns the hut but not its neighbour had their fifth worker
  spawn over the gap between tiles with nothing beneath it.
  The fan now ALTERNATES (0, +1, -1, +2, -2), halving the worst-case reach to 8 studs, and every
  candidate is raycast for ground before use - full offset, then half, then the pad itself. A crowded
  hut gives up spacing before it gives up a floor. The winner is seated on the surface found rather
  than held at the pad height, with RespectCanCollide (the WorkerSpawn pad is non-collidable, so
  without it the fan seats rigs on decoration) and the same OpenGroundRise "structures are not ground"
  rule the ring search and the buy pads use.
  The ring-search fallback had the same shape of bug and got the same fix: it applied the offset to a
  candidate it had ALREADY proved was ground, sliding the rig off the point it had just validated. The
  fan is now applied and re-checked inside the loop.
  After: all 5 fan positions land on the hut tile with a stand gap of 0.00 studs.

- DEPOSIT SPEED-UP DOES NOT GET FAST ENOUGH (PlotExpansionConfig + PlotService.OnDepositPlot).
  The ramp was interval-only, and an interval ramp has a hard ceiling: one unit per tick against a
  frame-rate floor is about 28 units a second no matter how long the player stands there. So a fill
  flattened off instead of building.
  Two changes:
    * Interval ramp retuned - DepositIntervalSeconds 0.14 -> 0.10, DepositRampAfterUnits 5 -> 3,
      DepositRampFactor 0.88 -> 0.80. Bites sooner and harder, which is the part that is FELT on the
      small plots this island actually authors.
    * NEW CHUNK RAMP, server-side: past DepositChunkRampAfterUnits (8) each tick carries one more unit
      per DepositChunkRampEveryUnits (6) banked, up to DepositMaxPerTick (20). This is the half with
      no ceiling. Scaled from what is already banked on THAT PLOT, computed on the server from
      GetRemainingCost's cost table, so the client only ever chooses how often to ask and never how
      much it gets - the rate stays server-authoritative.
  Simulated fill times, old -> new: 5 units 0.70s -> 0.44s, 20 units 1.62s -> 0.89s (1.8x), 150 units
  6.17s -> 1.41s (4.4x), 1000 units 35.92s -> 2.88s (12.5x).
  NOT verified end to end on a live fill: every costed plot (1,0 / -1,0 / 0,1 / 0,-1) is already owned
  on this save and FreeUnauthoredPlots is true, so there is no plot left on the island that charges
  anything. The numbers above are simulated against the live config values, and the code path itself
  is unexercised until a costed plot exists. Re-check the feel once real costs are authored.

- Diagnostic scaffolding (a temporary _SpawnProbe LocalScript) was added to capture the join traces
  above and has been deleted.

- STILL OPEN, found while testing, NOT fixed (no user report, out of scope): destroying a worker rig
  outright does not respawn it. Record.Alive goes false but SyncWorkers only reconciles when the
  ROSTER changes, so the slot stays empty until the player hires, upgrades or rejoins.
]]

--[=[
VERSION 2.1.0  -  Data Store Bumped To 05
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Player profile store bumped for another clean run:
    DataStoreKey        TIMBERLIKE_04        -> TIMBERLIKE_05
    StudioDataStoreKey  TIMBERLIKE_04_STUDIO -> TIMBERLIKE_05_STUDIO
- Config-only and reversible: profiles are looked up BY STORE NAME, so the old data still exists and
  is simply no longer read.
- Worth a clean profile for testing the v2.0.9 deposit ramp specifically, since the acceleration is
  easiest to judge on a full 20 log fill from zero rather than topping up a plot that is already
  most of the way there.
- Same standing caveat: this Studio place has no DataStore API access, so Studio sessions already
  start fresh. The bump only matters on the live place.
- RIVET framework code was not modified; MasterConfig is game config.
]=]

--[=[
VERSION 2.0.9  -  Deposits Accelerate As They Build
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- A long fill now speeds up instead of plodding at one rate. The first five units go in at the base
  0.14s so a small deposit still reads as individual logs; past that each further unit multiplies the
  interval by 0.88, compounding, down to a 0.035s floor.
- In practice: steady to unit 5, 0.074s by unit 10, 0.039s by unit 15, floored around unit 20. A 20
  log plot takes 1.6s against 2.8s flat.
- Compounding rather than linear on purpose - a linear ramp eases off as it goes, where this keeps
  gathering pace, which is the feel Alex was after.
- The pops need no separate handling: one plays per delivery, so they tighten with the interval
  automatically.
- The ramp counts CONFIRMED deliveries reported by the server, not ticks elapsed. Standing on a pad
  with an empty inventory therefore never winds the speed up - the ramp rewards a real deposit rather
  than just standing there, which also means arriving with one log and then gathering more restarts
  gently rather than resuming at full tilt.
- Reset per feed, so walking off and back on restarts the build-up.
- New config: DepositRampAfterUnits, DepositRampFactor, DepositMinIntervalSeconds.
- Ran the forward-reference sweep from v2.0.8 over all 24 GAME modules afterwards: clean. That check
  is now part of finishing an edit rather than something to remember.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 2.0.8  -  Fix: Feed Loop Called IsStandingOnPad Before It Existed
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Expanding stopped working entirely after v2.0.6. Console: PlotExpansionController:1118 attempt to
  call a nil value, repeating on every feed tick.
- Cause: v2.0.6 factored the footprint test into a shared IsStandingOnPad and placed it above
  PollDepositPads - but StartDepositing, which also uses it, sits ABOVE that. So the feed loop called
  it before it was declared, hit a nil global, and errored out on its first tick. Nothing ever
  deposited.
- Moved IsStandingOnPad above StartDepositing, its first caller.
- ADDED A REAL CHECK RATHER THAN ANOTHER PROMISE. This is the sixth forward-reference bug this
  session, and eyeballing has clearly not been enough. Wrote a sweep that walks every local function
  in a module and reports any called before its definition line, then ran it across all 24 GAME
  modules on both server and client. PlotExpansionController was the only offender; everything else is
  clean. That sweep is the thing to run after any edit that moves or adds a function.
- Worth naming the pattern plainly: extracting shared logic is exactly when this happens, because the
  new function gets placed next to the caller I was thinking about rather than above ALL of them.
  v2.0.6 had two callers and I only checked one.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 2.0.7  -  Data Store Bumped To 04
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Player profile store bumped again for a clean test run:
    DataStoreKey        TIMBERLIKE_03        -> TIMBERLIKE_04
    StudioDataStoreKey  TIMBERLIKE_03_STUDIO -> TIMBERLIKE_04_STUDIO
- Config-only and reversible: profiles are looked up BY STORE NAME, so the old data still exists and
  is simply no longer read.
- Sensible before testing v2.0.6, since the pad-feeding fixes are easiest to judge from an empty
  PlotDeposits and a single starting plot rather than a partly filled one carried over from the
  previous run.
- Same standing caveat: this Studio place has no DataStore API access, so Studio sessions already
  start fresh. The bump only matters on the live place.
- RIVET framework code was not modified; MasterConfig is game config.
]=]

--[=[
VERSION 2.0.6  -  Feeding Is Continuous Again
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Alex reported multi-material plots needing him to shuffle around on the pad. Not his Studio: two
  compounding bugs, and multi-material plots hit them hardest simply because they take longer to fill
  so there was more time to trip over them.
- CAUSE 1, the pad was resizing under him. Every deposit reply called RefreshCurrentPlotPads, which
  re-ran ShowPad on EVERY pad, restarting its 0.2s Visual.Size tween every 0.14s. The pad was
  therefore permanently mid-tween - and since the standing check measures against that Size, the
  pad's effective footprint was pulsing while he stood on it. Replaced with UpdatePadAmounts, which
  rewrites only that pad's progress numbers and touches no tweens.
- CAUSE 2, a stopped feed could not restart. StartDepositing was only ever called from Touched, and
  Touched does not re-fire for a character standing still. So any momentary break - a pulsing
  footprint, a hidden frame during a refresh - stranded the feed until he stepped off and back on.
  That is exactly the "move around it weirdly" symptom.
- Added PollDepositPads on a throttled Heartbeat: if the player is stood on a pad and no feed is
  running for it, start one. The feed is now self-healing rather than depending on a single event
  that fires once on arrival.
- The footprint test is now one shared IsStandingOnPad used by both the poll and the feed loop, so the
  two can never disagree about what counts as standing on a pad.
- Worth noting the two bugs fed each other: cause 1 broke the loop, cause 2 meant it stayed broken.
  Fixing either alone would have improved it and left it still unreliable.
- Having only one of two required materials was NOT a factor - the server already takes each material
  independently and banks whatever it can. Alex's instinct that it might be was reasonable, but the
  real link was just that those plots take longer.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 2.0.5  -  Feed Only While Stood On The Pad; No Grey State
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Depositing now requires STANDING ON the pad. The loop was checking a 10 stud radius from the pad's
  centre, so the player could wander several studs away and materials kept flowing. It now tests the
  pad's actual FOOTPRINT - inside its width and depth in the pad's own object space, plus a vertical
  band - and stops the moment they step off.
- Measured against the pad's own Size rather than a fixed radius, so a larger or smaller pad needs no
  retuning. On today's 4x4 pads that is a 3.5 stud reach from centre against the previous 10.
- New DepositEdgeMargin (1.5) so the very rim of the pad still counts rather than cutting out a step
  early, and DepositHeightTolerance (8) so standing on something directly above a pad does not count
  as standing on it. DepositRange is gone.
- REMOVED THE GREY STATE. Pads no longer grey out when the player cannot afford the plot. It was
  carried over from when a pad was an instant purchase and being short meant refusal; now a plot is
  FILLED, so being short is an ordinary mid-progress state. Greying it read as "you cannot use this"
  when in fact the player can always put in whatever they have.
- Affordable is hardcoded true rather than the check being deleted outright, so the colour and icon
  tint paths stay intact and a grey state can be restored in one line if it is ever wanted for a
  different reason.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 2.0.4  -  Data Store Bumped To 03
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Player profile store bumped for a fresh test run:
    DataStoreKey        TIMBERLIKE_02        -> TIMBERLIKE_03
    StudioDataStoreKey  TIMBERLIKE_02_STUDIO -> TIMBERLIKE_03_STUDIO
- Config-only, and reversible: profiles are looked up BY STORE NAME, so the old data still exists and
  is simply no longer read.
- Useful timing given the last few changes touch spawn placement and the deposit fill. A clean profile
  means testing an empty PlotDeposits and a single starting plot rather than whatever half-filled
  state the previous run left behind.
- Reminder that still applies: this Studio place has no DataStore API access, so Studio sessions were
  already starting fresh every run. The bump only changes anything on the live place.
- RIVET framework code was not modified; MasterConfig is game config.
]=]

--[=[
VERSION 2.0.3  -  Right Pad, And Nothing Falls On Spawn
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- DEPOSITS ANIMATE THE PAD YOU ARE ON. A coord can be offered by up to four pads at once, one on each
  owned tile beside it, and they all feed the same shared deposit - correct on the server, which keys
  by coord. The client then resolved the pad back FROM that coord with FindPadForCoords, which returns
  the first match in tile order, so icons flew to whichever pad happened to come first. The pad being
  fed is now claimed in FeedingPad when the loop starts and used directly; the coord lookup is only a
  fallback if that pad has gone. The pad particle effect was keyed by coord too and had the same bug,
  so it is now keyed by pad.
- A claim is only released if it is still ours, so stepping straight from one pad to another for the
  same coord cannot strand the new one.
- WORKERS NO LONGER DROP ON SPAWN. The rig was UNANCHORED and only then pivoted into place, so for a
  moment physics owned a rig still sitting at the asset's position and it visibly fell into position.
  Reordered: position first, release second, so the first thing physics ever sees is a rig already
  standing where it belongs. The +3 stud spawn height was fine - an R15 root sits about 3 studs above
  its feet - the ORDER was the bug.
- PLAYERS NO LONGER SPAWN UNDER THE MAP. A character is unanchored from the moment it spawns, so
  between appearing at the default spawn and MoveCharacterToIsland's teleport landing it is already
  falling - and on a slow load the plot geometry has not replicated yet, so there is nothing to catch
  it. The root is now anchored across the placement and released only once a downward raycast finds
  ground.
- That release has a 5 second deadline and fires either way. A stuck wait must never leave a player
  frozen: falling is recoverable, being unable to move is not.
- Explains why it was rare - it only happened when replication lost the race, which is exactly the
  kind of timing bug that shows up occasionally and never reproduces on demand.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 2.0.2  -  Faster, Nicer Deposit Flight
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Materials fly in quicker: 0.28s -> 0.18s per icon, stagger 0.05 -> 0.035.
- Three things added to make it land better, since a straight lerp between two points reads as a slide
  no matter how fast it goes:
    ARC       each icon bows out up to 3.5 studs along its own randomised lean, biased upward, so a
              batch fans out instead of every icon tracking the same line. The offset uses
              sin(alpha * pi), which is zero at both ends, so the bow closes exactly on target and
              cannot leave an icon landing off the pad.
    SPIN      220 degrees across the flight, direction randomised per icon.
    SCALE     pops to 1.35x on leaving the player and shrinks to 0.45x on arrival, which is what sells
              the pad swallowing it rather than the icon just vanishing.
- The easing stays eased-IN, so an icon hangs for a moment then accelerates into the pad - it reads as
  being pulled in rather than thrown.
- The pad's own emitter needed no change: its duration comes from DepositFlyEffect.GetDuration, so
  shortening the flight shortened the effect automatically. That is the payoff from deriving it in
  v2.0.1 rather than hardcoding a number.
- Verified Billboard and Icon are both declared before the loop that now animates them, per the
  recurring nil-reference problem.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 2.0.1  -  Pad Particles While Materials Fly In
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- The pad now emits its Expand particles for exactly as long as materials are flying into it, so it
  reads as visibly receiving rather than sitting inert while icons arrive.
- Duration comes from the fly effect itself. New DepositFlyEffect.GetDuration(Count) returns how long
  a batch is actually in the air - last icon's stagger plus its flight - so the pad effect matches by
  derivation instead of a hardcoded number that would drift the moment those constants change.
- ONE emitter per pad, extended rather than restacked. Deposits land every 0.14s and each batch flies
  for 0.28s, so a fresh burst per tick would spawn a new emitter every tick and leave a pile of them
  cleaning up separately - twenty emitters for a twenty log fill. Instead the running emitter's
  deadline is pushed out by each new batch, so the effect is continuous while feeding and stops
  shortly after the last icon lands. A twenty log fill runs one emitter.
- Keyed by coord, so two pads being fed in sequence do not share or cancel each other's effect.
- Cleanup outlives the longest particle rather than cutting it at the deadline.
- Checked every name the new function references against this file before shipping, per the recurring
  problem noted in v1.9.8: ReplicatedStorage, PlotExpansionConfig, RunService, Debris,
  DepositFlyEffect and ItemCatalog are all declared here.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 2.0.0  -  Slower Fill, And The Expand Splash Restored
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Deposits slowed right down: DepositPerTick 4 -> 1 and DepositIntervalSeconds 0.08 -> 0.14, so one
  unit moves at a time and each icon reads as its own log rather than a blur. Fill times go from 0.1s
  to 0.7s for a 5 log plot, and 0.4s to 2.8s for a 20 log one.
- RESTORED the Expand splash sound and the pad burst. Alex was right to suspect they were gone: v1.9.7
  replaced the whole purchase block in OnPadTouched with StartDepositing, and both calls went with it.
  They were still DEFINED, just never called, which is why nothing looked broken.
- Both now fire when the plot actually completes rather than on a pad touch. Touching a pad used to BE
  the purchase; now it only starts a fill, so firing there would have played the splash on every tick.
  The sound plays as the bought tile arrives, and the burst goes over the finished tile alongside the
  firework.
- PlayExpandVfx now takes a position instead of a pad, matching PlayFireworkVfx. It fired on the pad
  before, but a completing plot may already be refreshing its pads, so the tile surface is the reliable
  anchor - and it is the same surface fix from v1.9.5.
- The ordering trap caught BEFORE shipping this time: moving the call into RunRiseTween put it above
  PlayExpandVfx's definition. Verified by line number, then the function was moved above RunRiseTween.
  That is the fifth instance this session, and the first found by checking rather than by Alex hitting
  it.
- Full sequence now: fill the pad, then on completion the splash sound, the rise, then the burst and
  firework over the finished land, then the unlock banner for notable plots.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.9.9  -  Data Store Bumped To 02
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Player profile store bumped again, so everyone starts clean:
    DataStoreKey        TIMBERLIKE_01        -> TIMBERLIKE_02
    StudioDataStoreKey  TIMBERLIKE_01_STUDIO -> TIMBERLIKE_02_STUDIO
- The numbering added in v1.9.2 is doing its job: the bump is mechanical and it stays obvious which
  reset is current. The "was" comment now records both previous names.
- Timely, given PlotDeposits was added to the template this session. A profile saved before that key
  existed would come back without it, and the deposit fill reads it on every pad refresh, so a clean
  slate removes that whole class of half-migrated profile.
- As before, nothing is deleted. A profile is looked up BY STORE NAME, so the old data still exists
  and is simply no longer read - putting the old name back would restore it.
- Still invisible in Studio: this place has no DataStore API access, so Studio sessions were already
  starting fresh. This matters on the live place.
- RIVET framework code was not modified; MasterConfig is game config.
]=]

--[=[
VERSION 1.9.8  -  Fix: Deposit Wiring Broke Plot Spawning
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- The map did not spawn at all after v1.9.7. Both halves of the deposit wiring referenced a variable
  called PlotsFolder, which does not exist in either file. PlotService errored on line 835 inside
  Start, so it never reached AddPlot and no plot was ever created; PlotExpansionController errored the
  same way, so no pads either.
- The remote folder is held as PlotsCommunication on the server, and the client resolves it inline
  from Communication. Corrected both.
- Also fixed a scoping error on the server: the DepositRemote declaration had been inserted INSIDE
  Start, next to BuyPlotRemote which is local to that function. OnDepositPlot reads it at module scope,
  so it would have been reading a nil global even once the name was right. Moved the declaration to
  module scope and left only the assignment in Start.
- LESSON, and this is the fourth variant of it this session: none of these were compile errors. Luau
  accepts an unknown name as a nil global, so "it compiles" says nothing about whether a name resolves.
  Anchoring an edit on a variable name I have not actually read in that file is the recurring cause -
  GetRootPart and GetPads in v1.9.7, ApplyAppearance and PlayFireworkVfx ordering before that.
  Checking that inserted code only references names present in the SAME file would have caught all of
  them.
- Both files verified in place afterwards rather than by compile alone.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.9.7  -  Deposit Fill (CLIENT HALF) - now testable
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Second half of the expansion rework. Pads are now fed rather than bought: stand on one and materials
  fly out of the player into it, the readout fills, and the plot unlocks when it is fully paid.
- Pad readout is now PROGRESS, not price: "12/20" beside the material's icon rather than "20". A
  part-filled plot reads as part-filled from across the island. Icons only, no material names, as
  asked.
- New Client.GAME.Effects.DepositFlyEffect - the mirror of MaterialPopEffect. Kept as its own module
  rather than a direction flag on that one, because the two differ in more than direction: this has no
  arc-out phase, no amount label, and lands on a fixed point instead of a moving character. Eased IN,
  so icons creep away from the player then snap into the pad, reading as being pulled in.
- Icons flown are exactly what the SERVER reports it took, not what the client hoped to spend, so the
  visual can never disagree with the inventory.
- Capped at 6 icons per tick. A tick can move several units of several materials and one icon per unit
  would bury the screen.
- The feed is driven by a LOOP, not by Touched. Touched fires unreliably for a character standing
  still, so a touch-driven fill would stall the moment the player stopped moving. The loop ends when
  they walk out of DepositRange, when the pad hides, or when the plot completes.
- The old all-or-nothing affordability check is gone from the pad. Being short is now a valid outcome
  rather than an error, so there is no "not enough materials" toast on a pad - you simply put in what
  you have.
- Debounce cut from BuyPadDebounceSeconds to 0.2s, so stepping off and back on can restart a feed.
- Everything about COMPLETING a plot is untouched: the server still routes through OnBuyPlot, so the
  rise tween, unlock banner, firework and expand sound all fire exactly as before.
- Two nil-call traps caught in verification: GetRootPart and GetPads, neither of which exists in this
  module. Replaced with GetCharacter and a walk of each Land's BuyPrompts, matching how RefreshPads
  already finds pads.
- Fill times at the current rate: 5 logs ~0.1s, 20 logs ~0.4s. Likely too fast to read - DepositPerTick
  and DepositIntervalSeconds are the dials once Alex has seen it.
- STILL UNVERIFIABLE IN STUDIO: PlotDeposits is a saved key and this place has no DataStore access, so
  leaving mid-fill and returning in a LATER SESSION cannot be tested here. Within one session it works.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.9.6  -  Plot Expansion Becomes A Deposit Fill (SERVER HALF)
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- First half of reworking expansion from an instant all-or-nothing purchase into a FILL. Standing on a
  pad feeds materials in a chunk at a time, whatever is put in is SAVED, and the plot unlocks the
  moment it is fully paid. A player can part-fill a plot, leave to gather, and come back to it.
- New saved key PlotDeposits: { ["1,0"] = { Logs = 50 } }. Replicated and force-synced, because the
  client has to render the fill on the pad. Cleared for a coord once that plot is bought.
- New Communication.GAME.Plots.DepositPlot RemoteEvent, used BOTH ways: client asks to feed the pad,
  and the server fires back exactly what moved so the client can fly those materials in.
- New config: DepositIntervalSeconds (0.08), DepositPerTick (4 units per material), DepositPopSoundName.
  A 20-log plot fills in roughly 0.4s of standing there, so it reads as fast rather than a grind.
- Deposits are deliberately PARTIAL. Each tick takes up to DepositPerTick of each material the player
  actually holds and banks it, so someone with 3 of the 20 logs needed still makes progress. Materials
  are spent one at a time rather than through PayCost, which is all-or-nothing and would refuse the
  whole deposit when the player is short on any single item.
- On completion the banked materials are handed back and OnBuyPlot runs as before, so there is still
  exactly ONE place that owns unlocking a plot, its adjacency and bounds checks, and the JustBought
  path that drives the rise, banner and firework. The existing expand effects are untouched.
- A free plot short-circuits straight to OnBuyPlot, since there is nothing to fill.
- OnBuyPlot is now forward-declared. OnDepositPlot completes a purchase by calling it and is defined
  above it, so without the forward local the name would resolve to nil and a completed fill would
  error instead of unlocking - the same ordering trap hit three times on the client this session.
- NOT YET DONE, next: the client half. The pad still needs its fill readout (material icons with
  N/Total), the repeat-deposit loop while standing on it, and materials flying OUT of the player into
  the pad with the pop sound. Until that lands, pads behave as before.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.9.5  -  Plot Firework Was Launching Underground
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- ROOT CAUSE, finally. The firework launched from the tile's PIVOT. A tile's PrimaryPart is a 101 stud
  deep ground slab, and a Model's pivot sits at its CENTRE - so the launch point was about 50 studs
  BELOW the surface the player walks on. Climbing 9 studs from there left the burst roughly 40 studs
  underground, inside the slab. It was never a timing problem and never intermittent; it was invisible
  every time, and the earlier fixes were chasing the wrong thing.
- Measured per tile: pivot at Y -66.08 against a walkable surface at -15.58, so the burst peaked at
  -56 where it needed to be above -15.
- This is also why the merchant's firework worked immediately: GetStationPosition returns a pad part
  that physically sits on the surface, so its origin was correct by accident of what it reads.
- Replaced ResolveSettledPosition with ResolveSettledSurface, which returns the top face of the ground
  slab - the PrimaryPart's centre plus half its own height - keeping the tile's X and Z. Every buyable
  tile now launches from about -15.58 and bursts at -5.58, in the open.
- Dropped the RisePivot preference entirely. It was correct as a pivot but useless as a launch point,
  and since this now runs at the END of the rise every part is already present, so nothing needs
  waiting for.
- LESSON worth keeping: GetPivot on a plot tile is NOT ground level, and the discrepancy is large
  enough to put an effect completely out of sight. Anything positioned on a plot should be measured
  from the slab's top face.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.9.4  -  Firework On A Merchant Sale
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Selling at the merchant now launches a firework from the merchant pad, alongside the money pops and
  the button sparkles.
- Lifted the launch logic out of PlotExpansionController into a new shared
  Client.GAME.Effects.FireworkEffect rather than copying it. Two copies of a hand-stepped climb, a
  trail cut, two sounds and a cleanup window would have drifted apart the first time either was tuned.
  This adds an Effects category to the client GAME folder for world effects shared across systems,
  alongside the UI category added in v0.8.7.
- Every timing is passed IN as options rather than read from one system's config, so the two callers
  tune independently:
    plot expansion  climb 9 studs over 0.45s, burst 0.25s, fly cut 0.50s
    merchant        climb 7 studs over 0.35s, burst 0.20s, fly cut 0.35s
  The merchant's is deliberately smaller and quicker: a plot is bought once, but selling can happen
  repeatedly in a few seconds, so it needs to get out of the way rather than dominate.
- Fires only inside the same TotalValue > 0 branch as the sell sound and sparkles, so pressing SELL
  with nothing selected stays completely quiet.
- Origin is the merchant station via the existing GetStationPosition, which already falls back to the
  player's own position if the station cannot be resolved.
- PlotExpansionController now delegates to the shared effect and keeps only its config mapping; the
  launch loop exists in exactly one file.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.9.3  -  Firework Waits For The Plot To Finish Rising
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Still inconsistent after v1.9.1, and the remaining cause was timing rather than position. The tile
  spends 0.35s RISING into place while the firework takes 0.45s to reach its apex, so launching on
  arrival put the rocket over ground that had not appeared yet. Depending on camera angle the burst
  either happened above empty space or was hidden behind the rising land.
- Moved the launch to the END of RunRiseTween, after RiseTween.Completed:Wait() and after the rising
  visual clone is removed, so it only fires once the plot is finished and standing where it belongs.
- Both helpers were moved above RunRiseTween, which is now their caller. They previously sat below it,
  which would have resolved to nil globals - the same ordering trap hit in v1.8.8 and v1.9.0, so this
  was checked by line number before shipping rather than by eye.
- Sequence is now: pad burst at 0.00s, rise finishes at 0.35s, firework launches, apex and burst at
  0.80s, unlock banner at 0.85s. The burst lands just before the banner, which reads as a build-up
  into it.
- Still once per plot: RunRiseTween only runs from the JustBought branch, which is guarded by
  AnimatedPlots, so a tile streaming back in cannot re-fire it.
- ResolveSettledPosition is kept even though the pivot is now certain to be settled. It prefers the
  RisePivot attribute and returns immediately, so it costs nothing and keeps the position resolved in
  one place.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.9.2  -  Fresh Player Data Store
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Alex wanted saved data to start from scratch. Bumped the player profile store names in
  Shared.CONFIG.Core.MasterConfig:
    DataStoreKey        RIVET_FRESH        -> TIMBERLIKE_01
    StudioDataStoreKey  RIVET_FRESH_STUDIO -> TIMBERLIKE_01_STUDIO
- A profile is looked up BY STORE NAME, so changing the name means every player gets a brand new
  profile built from PlayerDataTemplate. The old data is not deleted - it is simply no longer read -
  so this is reversible by putting the old names back, and nothing is destroyed by trying it.
- Numbered rather than renamed, so the next reset is a bump to _02 rather than inventing a new name
  and losing track of which is current.
- These two keys are the ONLY things naming the profile store. PlayerDataService defaults from them,
  and GameBootstrap passes no DataStoreName override, so there is no second place to keep in step.
- The only remaining mention of RIVET_FRESH is the note in MasterConfig recording what it used to be.
- WORTH KNOWING: this Studio place has no DataStore API access (recorded repeatedly in this log), so
  Studio sessions were already starting fresh every time. The change matters for the live place, and
  will not look like anything has happened when testing in Studio.
- RIVET framework code was not modified; MasterConfig is game config.
]=]

--[=[
VERSION 1.9.1  -  Fix Inconsistent Firework Placement
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- The firework only appeared over the plot occasionally. Cause: v1.9.0 read Land:GetPivot() inline in
  HandleLandArrived, which runs on ChildAdded - BEFORE the tile's parts have replicated. A Model's
  pivot is meaningless until then, so most purchases launched the rocket from a partial or default
  frame, somewhere off in the world where it was never seen. It looked intermittent because it only
  landed correctly when replication happened to beat the handler.
- RunRiseTween already waits for ExpectedParts before reading the pivot, for exactly this reason. The
  firework was not doing the same.
- New ResolveSettledPosition. It prefers the server's RisePivot attribute, which is stamped BEFORE the
  model is parented (PlotService line 506 against 510) and therefore replicates WITH it - correct
  immediately, no waiting. If that is ever absent it falls back to waiting for the tile's parts and
  then reading the settled pivot, the same wait RunRiseTween uses, with a 5 second deadline.
- Resolution is spawned rather than run inline, so a slow tile cannot hold up the rise tween or the
  unlock banner queued behind it.
- Returns nil if the tile is removed mid-wait, so a plot that disappears produces no firework rather
  than an error.
- Unchanged: still fires once per plot via the AnimatedPlots guard, so it does not repeat when a tile
  streams back in.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.9.0  -  Firework Over The New Plot, Lower, Shorter Fly
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Moved the firework off the pad and onto the TILE. It now fires from HandleLandArrived using the new
  Land model's pivot, so it goes up over the plot that was just unlocked. The pad sits on the EDGE of
  the plot the player ALREADY owned, so launching from there put the burst off to one side of the new
  land rather than above it - which is what Alex was seeing.
- Much lower: climb 26 -> 9 studs and start height 2 -> 1, so the burst peaks about 10 studs up
  instead of 28. A plot tile is 35 studs across, so the whole thing now sits comfortably in frame at
  normal camera distance instead of leaving the top of the screen.
- Climb time 0.70 -> 0.45s to match the shorter distance, so it still reads as a launch rather than a
  slow float.
- New FireworkFlySeconds (0.5): the Fly sound is stopped after half a second. The clip is 7.54s long,
  so it was whistling for seven seconds after the rocket had already burst.
- PlayFireworkVfx now takes a Vector3 rather than a pad, since its origin is no longer tied to one.
- CAUGHT IN VERIFICATION, twice over: the function first sat BELOW HandleLandArrived, which is now its
  caller. Luau compiles that - the name resolves to a nil global - so it would have errored on the
  first purchase. Moved above the caller and confirmed by line number rather than by eye.
- Firing from HandleLandArrived also means it inherits the AnimatedPlots guard, so it plays once per
  plot and does not re-fire when a tile streams back in - the same protection added for the rise tween
  and the unlock banner in v0.8.9.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.8.9  -  Firework On Land Purchase
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Buying a plot now launches FX_Assets.Firework from the pad, on top of the existing Expand burst.
- Launched rather than popped in place. The asset is not a static burst: it carries a Trail across its
  A1/A2 attachments and its own Fly and Explode sounds, which only make sense if it RISES and then
  detonates. Treating it like the other pad effects - enable everything where it stands - would have
  wasted the trail, fired both sounds at once and burst it at ground level.
- Sequence: emitters stay OFF during the climb so only the trail draws, it eases 26 studs up over
  0.70s with the Fly sound, then at the apex the Explode sound plays, the trail is cut so it stops
  drawing to a stationary rocket, and all seven emitters fire for 0.25s.
- Stepped by hand on Heartbeat rather than tweened, so the climb, the burst and the two sounds share
  one clock instead of being chased with separate delays.
- Cleanup at 2.95s: launch plus burst plus the longest 1.50s particle plus margin, so nothing is cut
  mid-flight.
- Fires only inside the affordable branch, alongside the pad burst, so an unaffordable pad stays quiet.
- New config: FireworkVfxFolderName, FireworkVfxName, FireworkStartHeight, FireworkLaunchStuds,
  FireworkLaunchSeconds, FireworkBurstSeconds.
- TIMING NOTE: the plot unlock banner is held 0.85s, so on a notable plot the firework bursts at 0.70s
  and the banner lands just after it. That reads as a build-up rather than a clash, but if it feels
  crowded the banner delay is the dial.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.8.8  -  Workers Get Dressed
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- Workers were spawning bare. They now take their look from Alex's five reference models, in order:
  worker #1 looks like Worker1, #2 like Worker2, and so on.
- Copied only the APPEARANCE into ReplicatedStorage.Assets.GAME.Workers.Appearances.<1-5>, not the
  rigs. The five source models were identical to the base Worker rig apart from clothing, accessories
  and face, so keeping whole copies would have duplicated roughly twenty parts each and left five rigs
  to update whenever the base one changed.
- Each set holds its Shirt, Pants, Accessories and Face decal:
    1  shirt 74090731563392, CrazyDevHair2
    2  shirt 74090731563392, Ginger Messy High Bun
    3  shirt 138014983420855, Hair
    4  shirt 86893508297554, Black Messy Buns
    5  shirt 114456318792114, beard + Hair
  All five share pants 100196351448958.
- New WorkerService.ApplyAppearance, called on spawn with the worker's Record.Index. Accessories go
  through Humanoid:AddAccessory rather than being parented, because parenting alone does not weld the
  handle to its attachment point. The face replaces any existing Decal on the Head rather than
  stacking, and Shirt/Pants clear their existing counterpart first, so nothing doubles up.
- The set index WRAPS, so a sixth worker reuses the first look rather than spawning naked. MaxWorkers
  is 5 today, but that is a config value and this should not break when it changes.
- Each piece is applied in its own pcall, so a malformed entry costs that one item instead of leaving
  a worker half-dressed and aborting the spawn.
- CAUGHT IN VERIFICATION: ApplyAppearance was first placed BELOW its call site. Luau compiles that
  happily - the name simply resolves to a nil global - so it would have errored on the first worker
  spawn. Moved above every caller.
- Alex can now delete his temporary WorkerClothing folder; nothing references it.
- Miners are unchanged and still use the base look; Alex asked to handle those separately.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.8.7  -  Miner Gets The Current Pickaxe
Date: 2026-07-31
Collaborator: Alex
Agent: Alex

Edits:
- The Miner rig was still holding an old pickaxe. Assets.GAME.Workers.Miner shipped its OWN authored
  Pickaxe Tool, built on mesh 15059231047, and WorkerService only attaches from Assets.GAME.Tools when
  a rig carries no Tool of its own - so the miner never reached the shared model the player uses.
- Removed that authored Tool rather than re-meshing it. The miner now falls through to
  ToolAttachUtils.GetToolTemplate("Pickaxe") and picks up Assets.GAME.Tools.Pickaxe (PICKAXE_2026),
  exactly as the Lumberjack picks up the shared Axe. One source of truth, so any future change to the
  pickaxe reaches the miner without being applied twice.
- Left every other rig's authored tool alone: Fisherman keeps its Fishing Rod, WellWorker its Bucket,
  FarmWorker its Watering Can. Those have no shared equivalent in Assets.GAME.Tools, so removing them
  would have left those workers empty-handed.
- WORTH CHECKING IN PLAY: ToolScales.Pickaxe (0.85) is applied by the PLAYER's equip path, and
  AttachModelTool does not read ToolScales - it takes an explicit scale. So the worker's pickaxe may
  render slightly larger than the player's. Not changed, since the intended worker scale may well be
  different to the player's.
- ALSO NOTED, not changed: WorkerConfig.Types[2].ToolIcon is an empty string, so Miner roster cards
  will show no tool icon where Lumberjacks show the axe (112545356134058). The pickaxe needs its own
  icon id.
- SEPARATELY: two Studio instances were connected this session and the ACTIVE one was "Timber! 🌲"
  (placeId 6897226634) - a different project entirely, with no RIVET, no GAME folder and no changelog.
  Nothing was run against it. All work above was done after switching back to placeId 128028564713363.
  Worth checking which instance is active before any tooling runs.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.8.6  -  Street Lamps And Stalactites Join The Walk-Through Set
Date: 2026-08-01
Collaborator: Marc
Agent: Opus 5

Edits:
- Street lamps and stalactites are now in WorkerPassableScenery alongside the rocks and trees, so workers
  walk through them too. Two prefixes added - Meshes/street_lamp and Meshes/stalactites3 - plus the model
  name "Streetlamp". No code changed; this is entirely WorkerConfig.PassableScenery.
- Meshes/street_lamp covers ALL 75 lamp parts in the place - post, arm, base and torus - so the lamp is
  passable at every height a worker occupies.
- Meshes/stalactites3 covers all 14, across all three mesh variants. No ambiguity there at all.
- WHAT WAS DELIBERATELY LEFT OUT, and why it took measuring rather than guessing: the lamp's bulb is
  Meshes/cool9rr_Plane.001, and the obvious move - a "Meshes/cool9rr" prefix - would also have caught
  Meshes/cool9rr_Plane.002, which is 22 fence planks up to 16.3 studs long belonging to a completely
  different prop. Checked by distance: of the 18 cool9rr_Plane.001 parts, 15 sit within 0.5 studs of a
  lamp part and 3 sit 77 studs from the nearest one. So the bulbs are covered only where the lamp is
  grouped under a model actually named "Streetlamp"; the rest stay solid, which costs nothing because a
  bulb sits on top of a 10.8-stud post and cannot block anything walking underneath.
- VERIFIED on the owned tiles: street lamp 30 passable / 0 solid, stalactite 10 / 0, rocks 27 / 0, and
  the fence planks 0 passable / 11 solid - the over-reach that was avoided, confirmed avoided.
- PHYSICALLY TESTED, walking both a worker and the player straight at each: worker through the lamp post
  and through the stalactite; PLAYER STILL BLOCKED BY THE STALACTITE; worker still BLOCKED by a fence
  plank, which is the check that the group did not spread further than intended.
  The player also passes the lamp post, but that is pre-existing and not this change: A/B'd the whole
  5-part lamp assembly in the new group and forced back to Default, ending +9.3 vs +9.5 studs past it
  with zero sideways drift both times. A 0.7-stud-thin decorative post was never stopping anyone.
- Workers sampled for 40s afterwards: 136 / 130 / 61 studs travelled, 17 chop sessions between them,
  ZERO three-second wedges. Console clean.

RIVET was NOT modified.
]=]

--[=[
VERSION 1.8.5  -  Rocks And Trees Are Walk-Through For Workers Only
Date: 2026-08-01
Collaborator: Marc
Agent: Opus 5

Edits:
- NEW COLLISION GROUP "WorkerPassableScenery", non-collidable with the Workers group and with nothing
  else. Every rock and every tree - resource nodes AND decoration - goes into it, so a worker walks
  through them and the player still bumps into all of it exactly as before.
- WHAT THIS FIXES: a worker stops ChopStandOffset (6) studs from a node's CENTRE and a rock is 6.6 studs
  across, so two rocks standing close together leave a stand point in the gap between them that the
  navmesh calls walkable and a humanoid cannot fit into. The rig wedged and stayed wedged - measured by
  commanding a stalled worker 25 studs sideways and watching it move 0.4 studs in 2 seconds, with two
  Meshes/rocky parts overlapping its root. This was the rest of the slow-miner problem left over after
  v1.8.4 fixed the routing half.
- WHAT GOES IN THE GROUP, and why it is matched three ways:
    * Any part under an instance tagged ResourceNode_* - every node is a tree or a rock, and the tag is
      the one thing guaranteed to be on all of them including types added later. No hand-kept list.
    * Any part under a model named exactly Rock / Rock1 / MossRock / DarkMossRock / MegaTree - the
      decoration, which carries no tag.
    * Any part whose name starts with Meshes/newrocks43, Meshes/rocky, Meshes/mega_tree6,
      Meshes/TREE_BARK or Meshes/leaves34d - loose scenery not under one of those models. This caught a
      stray newrocks43 rock parented straight to a model called "Model" that the name list would have
      missed.
  PREFIXES, NOT SUBSTRINGS, deliberately: "street_lamp" contains "tree", and this island has 75 street
  lamp parts that a substring match would have silently turned into ghosts.
- Applied over the player's Land folder with one initial pass plus ONE DescendantAdded connection, not a
  one-shot sweep. A bought tile's parts replicate progressively and node models are swapped on regrow, so
  a single pass would miss most of the island's scenery in practice. Verified by cloning a rock into a
  tile at runtime and finding both its parts already regrouped.
- The three collidable-with-everything-else pairings are set EXPLICITLY rather than left to the
  default-on behaviour of a freshly registered group, because this runs against whatever collision matrix
  the place file was saved with; a group left half-configured by an earlier session would turn every rock
  and trunk into a ghost for the player too.
- Pathfinding is unaffected - a navmesh has no notion of collision groups - so routes are still planned
  around trunks and boulders. Passability only decides what happens when a rig ends up overlapping one
  anyway, which is exactly the case that used to strand it.
- MEASURED, both miners started at the hut, 90s, same trial as v1.8.4: Worker2 went from 12 abandons and
  a first swing at 60.4s (pre-1.8.4) to 9 / 45.2s (post-1.8.4) to 1 / 16.4s here, travelling 322 studs
  against 226 before. ZERO stalls of three seconds or more for either miner, against wedges of 13.5s,
  12.4s and 10.1s observed before.
- PLAYER COLLISION PROVEN UNCHANGED, not assumed: walked the character straight at a rock with the rock
  in the new group, then again with the same rock forced back to Default, on both a depleted and a live
  node. Identical end position to 0.1 studs each time. (Worth recording: the player already walks over
  these rocks - Meshes/rocky at CollisionFidelity.Default gives a hull a humanoid steps onto - so the
  wedging was always workers being pinched BETWEEN two rocks, not blocked by one.)
- Regression checked: the player still chops normally with trees in the new group, and workers still
  collide with the ground, structures and everything else.

RIVET was NOT modified.
]=]

--[=[
VERSION 1.8.4  -  Workers Gave Up On The Ramp Because The Ramp Points The Wrong Way First
Date: 2026-08-01
Collaborator: Marc
Agent: Opus 5

Edits:
- WORKERS NO LONGER ABANDON NODES THEY ARE WALKING TO PERFECTLY WELL. The stuck detector asked whether
  the worker had got StuckProgressStuds NEARER the target since claiming it, which quietly assumes routes
  run roughly straight at the goal. Over a ramp they do not. It now measures DISPLACEMENT - has this rig
  moved at all - which is the question it was always meant to be asking.
- Why it showed up on the ramps, and only with one unlocked: the hut sits on 1,2 and the upper terrace is
  reached through the ramp on -1,2, whose foot is at the SOUTH end of that tile. So the route out of the
  hut starts by walking away from anything up top. Measured on the real path: the first waypoint leg is 29
  studs long and ENDS FARTHER from the target than it began (102.4 -> 105.2 studs), and straight-line
  distance does not beat its starting value until 41 studs in, about 3.5s at WalkSpeed 12. The old rule
  allowed 3s. With several ramps unlocked there is usually one near the straight line, the first leg closes
  distance, and the check never fires - which is exactly why this only ever appeared on a one-ramp island.
- The consequence was not just a slow walk. Abandoning calls ReleaseTarget with NodeCooldownSeconds, so
  every false positive also locked that node away from EVERY worker for 10s, and the worker rotated onto
  another node with the same geometry and the same outcome.
- PROVEN AS A COUNTERFACTUAL ON REAL DATA rather than by argument. A miner was traced from the hut to a
  rock 107 studs away one terrace up; the recorded trajectory reads 107 -> 109 -> 108 studs for the first
  three seconds (walking to the foot of the ramp) and then closes steadily to a swing at 13.7s. Replaying
  the OLD rule against that same trajectory abandons at 3.1s with the worker still 106 studs out.
- Before/after, both miners started at the hut, 90s: 12 abandons and a first swing at 60.4s became clean
  crossings at 13.5s and 15.8s with 0-1 abandons over a 118-stud route. Three placement trials reached the
  upper terrace in 6.7-9.9s with zero abandons during the climb.
- Circling - moving but never arriving - is now solely TargetTimeoutSeconds' job, which is the correct
  split. Measured route lengths on this island top out at 143 studs, about 12s at WalkSpeed 12, so the 20s
  timeout still has headroom; it is worth revisiting if the island grows or a slower worker type appears.

STILL OPEN, found while measuring and NOT fixed here: miners get physically wedged in the rock meshes on
the upper terrace. ChopStandOffset is 6 studs from the node centre and a Rock1 is 6.6 studs wide, so where
two rocks sit close together the stand point lands in the gap between them and the rig jams - confirmed by
commanding a stalled worker 25 studs sideways and watching it move 0.4 studs in 2 seconds, with two
Meshes/rocky parts overlapping its root. That is a stand-point/collision bug, not a routing one, and it is
what is left of the slow miners after this fix.

RIVET was NOT modified.
]=]

--[=[
VERSION 1.8.3  -  The Stone Counter Was Never Going To Appear
Date: 2026-08-01
Collaborator: Marc
Agent: Opus 5

Edits:
- THE WALLET BAR NOW SHOWS A STONE COUNTER. It always had one - a fully authored StoneHold row with the
  right icon, already listed in MaterialBarController.TrackedItems, already counting correctly - but it
  is gated on the material appearing in MaterialsUnlocked, and nothing ever put it there. The row sat at
  Visible = false forever while the label behind it tracked the real amount.
- ROOT CAUSE, in ResourceNodeService.GetMarkUnlocked: it resolved ProcessingService through a module-level
  `GameFolder` that DOES NOT EXIST in this file. Only Shared and SharedGameFolder are declared at the top;
  GetInventoryService derives its own copy inside the function. So the lookup indexed nil, the surrounding
  pcall swallowed the error, the function returned nil, and Award's `if Marker then` quietly skipped every
  time. Fixed by resolving the folder from `script` the same way GetInventoryService does.
- The blast radius was wider than one row: NOTHING GATHERED FROM A NODE HAS EVER BEEN RECORDED in
  MaterialsUnlocked. Logs went unnoticed because its row is ungated, and Planks only ever unlocked because
  ProcessingService marks its own output directly. Anything else gated on gathering a material was dead.
- The pcall is what made this invisible for so long. It was there to keep a missing Processing folder from
  taking chopping down with it, and it did that job - it also turned a nil-index typo into a permanent
  silent no-op with no console output. Kept the pcall, but the resolution inside it is now correct.
- Verified live end to end. Before: mined 4 Stone, label read "4", MaterialsUnlocked stayed [], row stayed
  hidden. After: mining granted 8 Stone, MaterialsUnlocked became ["Stone"], StoneHold flipped Visible and
  rendered at the bottom left under Logs with icon 140197229314771, and the NEW MATERIAL banner fired once.
  Chopping a tree then appended "Logs", confirming the fix is not Stone-specific. Console clean.
- Worker-gathered material unlocks the row too, with no extra code: WorkerService routes through the same
  ResourceNodeService.ChopNode, and since v1.8.0 it passes no Sink, so a Miner's Stone goes through Award.
- Stone stays UNLOCK-GATED rather than being shown from the start, matching Planks. Every rock node in the
  world sits on an unbought plot tile, so a new player genuinely cannot get Stone yet and a permanent 0 row
  would be noise. It now appears the moment they mine their first one.

RIVET was NOT modified.
]=]

--[=[
VERSION 1.8.2  -  Idle Workers Wait In The Trees, Not At The Hut
Date: 2026-08-01
Collaborator: Marc
Agent: Opus 5

Edits:
- A worker that runs out of its resource now waits AT THE SPOT IT LAST WORKED instead of walking back to
  the hut. The node it just cleared is usually the first one to regrow, so going home and coming back
  spent an entire round trip to end up exactly where it started - and left the hut ringed with idle
  workers while the trees regrew unattended.
- Record.LastWorkPoint is stamped with the worker's own ROOT POSITION on every swing, not the node's
  pivot: it is where the worker stands to work, and standing inside a trunk is not a place to wait.
- The hut is now only the FALLBACK, for a worker with no work spot yet - a fresh hire, or one pointed at
  a resource this island has none of. Those still gather at the hut, which is the right place for a
  worker that has nothing to do anywhere.
- Repointing a worker CLEARS the spot. It belonged to the resource it was on; aimed at something else,
  the old patch means nothing and the hut is the honest answer until it has worked the new one.
- An unreachable wait spot falls back to the hut and forgets the spot, rather than letting WalkHome's
  last-resort PivotTo teleport the rig onto ground that may no longer be walkable - a tile replaced
  underneath it, say. WalkHome teleporting is a sane last resort for the HUT and not for an arbitrary
  remembered point.
- Verified live: 45 idle samples averaging 52.4 studs from the hut (max 54.0) where the old rule pinned
  an idle worker within ~6, each of those standing 8.6 studs from the nearest tree - a chop stand-off,
  so it is waiting at the tree it just felled. Across five wait-and-resume cycles it travelled 0.0 studs
  while waiting and went straight back to Walking -> Chopping. A fresh hire spawned at the hut.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.8.1  -  Resource Icons Back On The Roster Cards And Target Tiles
Date: 2026-08-01
Collaborator: Marc
Agent: Opus 5

Edits:
- Marc spotted that the Logs icon had vanished from the lumberjack. A v1.8.0 regression, and mine.
- v1.8.0 moved icon lookup to WorkerUtils.GetTargetIcon, which resolves a target's own Icon as an
  OVERRIDE and otherwise falls through to ItemCatalog.Items[<item>].Image - and it removed the now
  redundant Icon fields from every target in WorkerConfig.Types. Two call sites in WorkerMenuController
  were still reading Target.Icon directly, so both fell to their `or ""` fallback and rendered an empty
  square: the ResourceIcon on every worker card, and the Icon on every tile in the configure panel.
- Both now resolve through GetTargetIcon, which is also what the rig's overhead badge uses - so a card,
  a target tile and the worker they describe cannot show different art.
- The overhead badge itself was never broken. Confirmed by eye at close range: the log icon over the
  head with "Lvl. 1" beneath it.
- WORTH KNOWING WHEN DEBUGGING THIS AGAIN: a BillboardGui's descendants report AbsoluteSize 0,0 whenever
  the billboard is not currently being rendered - out past its MaxDistance (60 here), or simply not on
  screen. It reads exactly like a collapsed icon and it is not one; move the camera next to the rig
  before believing the number.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.8.0  -  The Hut Economy Is Gone; Workers Wear Their Level And Their Resource
Date: 2026-08-01
Collaborator: Marc
Agent: Opus 5

Edits:
- A worker's yield now goes STRAIGHT INTO THE PLAYER'S INVENTORY, on the swing that earned it. No
  carrying, no walking back, no hut storage, no capacity, nothing to collect.
- Removed with it: CarryCapacity and the carry counter, the Returning / Depositing / Full states,
  StorageCapacity and the full-hut leash, the Collect pad and its poll, WorkerService.Collect, the
  27-log pile that revealed as the hut filled, the hut's storage billboard, the Collected remote, and
  WorkerHutController in its entirety. About 500 lines net.
- THE MECHANISM WAS A DELETION, not a rewrite. ChopNode's Award already granted to the chopper's
  inventory unless it was handed a Sink, and the worker was the only caller that passed one. Dropping
  the Sink is the whole payout change - the roll, the lucky double, the fruit-on-fell roll, the
  first-time unlock banner, the state advance and the regrow were always shared code. No granting logic
  was written to replace it, which is also why the unlock banner did not have to be re-hooked.
- SAID PLAINLY, because it is the point rather than a side effect: nothing caps accumulation any more
  and nothing asks the player to come back. The full hut was the only thing that ever did.
- The rig's overhead billboard was Timber 2's carry counter reading "0 / 6". With nothing left to carry
  it is the worker's ID badge: its LEVEL in the TextLabel, the RESOURCE it collects in the Icon. Both
  elements were already in the authored asset, so this drives what was there rather than building
  anything.
- Only the lumberjack rig ships that badge. The others came from elsewhere and carry unrelated
  billboards - the miner has an "Overhead" name tag reading "OnlyTwentyCharacter's Miner". EnsureBadge
  clones the badge onto any rig without one and disables the rig's other billboards, so every type wears
  the same badge. The clone lands on the runtime rig; the asset is untouched.
- The badge icon resolves through WorkerUtils.GetTargetIcon: a target's own Icon as an override, else
  ItemCatalog.Items[<item>].Image. That is where every material's art already lives, so the miner shows
  the Stone image with no asset id typed into WorkerConfig and no new art.
- MINER IS LIVE. Everything it was waiting on had already shipped in 1.6.2-1.6.7 - Rock carries
  Interaction = "Mine", the rocks are tagged, ResourceNodeAssets.Stone.Rock has its DestroyedStates, and
  the Pickaxe has its idle and two swings. Its RigAsset was also BROKEN: the rig was renamed Minor ->
  Miner between versions, and SpawnWorker warns and returns nil rather than spawning, so it would have
  failed quietly the first time anyone hired one.
- ToolAnimations.Pickaxe declares a LIST of swings (right, then left), not a single Swing. BuildTracks
  only read .Swing, so a miner would have mined in silence. It now loads every swing and PlaySwing
  rotates through them, with the index on the RECORD - ToolAnimator keeps its equivalent at module
  scope, which on the server would have every worker sharing one counter.
- Iron and Diamond stay listed as Miner targets even though no such nodes exist, so the progression
  reads. A miner pointed at either stands idle, which GetTargetNodes already expresses as an empty set
  and the brain already treats as "nothing to do".
- Removed the Forager type added in v1.7.0. There is no forager in this game; it was invented rather
  than asked for.
- FRUIT NOW PLAYS for a worker's hit. It was suppressed because that fruit went into hut storage and
  flying it into the player would have been a lie - a correctness rule that is simply not true any more.
  At 5% per tree felled it is a moment, not noise.
- THE MATERIAL POP STAYS OFF, but by config now rather than by rule: MaterialPop.ShowForWorkers. Five
  level-5 workers swing about eight times a second and each hit can throw three icons. The material HUD
  bar reports that income instead. One word to flip.
- A pre-v1.8.0 profile can still be holding hut stock. DrainLegacyStorage pays it out into the inventory
  ONCE on load and clears it, and NormalizeWorkerData drops the key on the way past so it cannot repeat.
  Deleting the key outright would have destroyed materials the player had already earned, which the
  deposit code always went out of its way not to do.
- Levels are thinner now and knowingly so: CarryCapacity and StorageCapacity both died with the hut, so
  a level buys only walk speed and swing rate. Whatever replaces the progression the storage cap carried
  belongs in WorkerConfig.Levels.
- Verified live: 36 Logs arrived in 36 seconds with the player parked on the far side of the island and
  never collecting; 45 seconds of state sampling produced only Chopping / Idle / Walking and never
  Returning, Depositing or Full; a hired Miner spawned from the Miner rig with its Pickaxe, walked to a
  tagged Rock and granted 9 Stone; both pickaxe swings loaded and alternated (WorkerSwing1 ->
  WorkerSwing2); badges read "Lvl. 1" with the Logs image on the lumberjack and the Stone image on the
  miner, with the miner's own name tag disabled beside it; upgrading worker #2 twice took it to Lvl. 3
  while #1 stayed at Lvl. 1; repointing the miner to Iron blanked the icon (Iron has no catalog image)
  and back to Stone restored it.
- Data checks: a legacy { Count = 2, Level = 3, Stored = {...} } normalizes to two level-3 lumberjacks
  with NO Stored key, and re-normalizing still has none, so the migration payout cannot repeat. A
  per-worker level of 99 clamps to 5, a record with no level inherits the old crew-wide value, and the
  derived crew Level reads the highest.
- No regressions: 255 walking samples at a mean of 11.19 with 208 near full speed and ZERO in the 2-4
  braking band, all rigs alive, worker parts in the Workers collision group and character parts in
  PlayerCharacters.
- NOT verified: the legacy Stored payout end to end. Studio has no DataStore API access on this place,
  so a profile carrying old hut stock cannot be seeded - only the halves that can be proven without one
  (the normalizer dropping the key, and the drain running before the first sync) were checked.
- LEFT FOR MARC: two authored instances in Assets.GAME.Plot."1,2" are now inert. The Logs pyramid is
  invisible anyway (all 27 parts ship at Transparency 1), but the Collect column's Visual child still
  shows a ring decal and a "Collect Logs" billboard with nothing behind it. Not deleted, because it is
  authored geometry.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.7.1  -  Per-Worker Levels, A Hire Panel, And Hovering That Scales The Right Way
Date: 2026-08-01
Collaborator: Marc
Agent: Opus 5

Edits:
- UPGRADING ONE WORKER NO LONGER UPGRADES THE CREW. Level moved onto each worker record, so the panel's
  UPGRADE raises exactly the worker whose panel is open and prices from THAT worker's level. The
  top-level WorkerData.Level is now derived - the highest any one worker has reached - and nothing
  writes it. A record saved without a level inherits the old crew-wide value, so an existing crew comes
  back at the level it was paid up to rather than reset to 1.
- HOVERING SCALED THINGS DOWN. Buttonize tweens a UIScale's Scale if you hand it one and the target's
  SIZE otherwise, capturing that size when it runs. Every card here was handed the FRAME: the templates
  are authored 100x100, LayoutSections then resizes each card to a measured ~103px, and Buttonize had
  already captured the 100 - so hovering tweened a 103px card down to 110% of 100. Every card and button
  in this menu authors a UIScale for exactly this reason; they are all handed it now. Measured 1.000 at
  rest, 1.100 hovered, with the card's own size untouched.
- BUYING A WORKER GETS ITS OWN PANEL. Clicking a "+" slot opens a HirePanel cloned from the configure
  panel - same shell, header treatment and footer styling - showing which type is being bought, which
  roster slot it fills, and what it costs, with HIRE and BACK. Money no longer leaves on a single click
  of a card that never named a price. Reads "FREE" while WorkerConfig.FreeHiring is on, which is what
  will actually happen; the ladder reappears the moment that flips.
- COLLECTING LOGS OPENED THE ROSTER. The menu pad used a 12 stud RADIUS and the Collect button stands
  9.56 studs away, so walking up to bank your logs was inside it. It now tests the pad's FOOTPRINT, the
  same contract the Collect pad and every Processing and Merchant station use - the two footprints are 7
  and 6 studs wide and 9.56 apart, so they cannot overlap. Verified: standing on the old Collect button
  leaves the roster closed, standing on the pad opens it.
- The hire panel's tile falls back to the type's default resource icon when the type has no tool icon,
  so a panel asking you to buy something never shows an empty square.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.6.8  -  Stone Mining VFX
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Nodes.Rock.HitVfx set to "StoneMineVFX", so mining a rock throws chips the way chopping throws wood.
- The asset needed a lookup change to be reachable. Hit VFX resolve from Assets.GAME.Particles, where
  "Tree Cutting VFX" lives, but every effect added since - TreeBreakVFX, Expand, MagicOrb, and now
  StoneMineVFX - sits in FX_Assets. Rather than move Alex's asset or split the convention further,
  added Settings.HitVfxFallbackFolderName (FX_Assets): the name is looked for in Particles first and
  in FX_Assets if it is not there. Old and new effects both resolve without either being relocated.
- Nothing else was needed. PlayHitVfx already clones the template, forces its emitters on, applies
  HitVfxSizeScale, makes the clone inert so it cannot fall or block a raycast, positions it on the
  face being struck via LastChopDir, and cleans up after the longest particle finishes. It also
  already handles a Model as well as a Part.
- StoneMineVFX is a Part with two emitters (Rock Particles and Hit), both shipped disabled, which is
  exactly the shape the code expects.
- WATCH: HitVfxSeconds is 0.12 and both emitters run at rate 20, so the burst is roughly 2-3 particles
  each. That is the same thinness noted for the chop VFX in v0.4.7 and for the pad bursts in v0.9.3.
  If it reads weak, raise the rate in the asset rather than lengthening the window, or switch to
  Emit(n) for an exact count independent of duration.
- Stone still has no DestroySound or DestroyVfx, so a rock breaking is silent where a tree falling is
  not.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.6.7  -  Buy Pads Show Material Icons, Not Names
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Expansion pads showed their cost as text - "15 Logs" over "5 Planks". Now they show the amount
  beside the material's ICON instead, one row per material.
- Each pad's billboard gained a Costs frame and a CostRowTemplate { Amount, Icon }. The Amount label
  is a CLONE of the existing Price label, so it keeps the font, stroke and gradient Alex styled -
  including the gradient the controller recolours green or grey for affordable versus not.
- Icons come from ItemCatalog.Items[Material].Image, the same source the HUD rows and merchant slots
  use, so a pad and the rest of the UI can never show different artwork for the same material.
- Rows split the available height evenly, so a single-material cost fills the space and a two-material
  cost stacks neatly rather than needing per-case sizing.
- Materials are sorted before building, so a two-material cost always lists in the same order instead
  of whatever pairs() happens to return that frame.
- Unaffordable now greys the ICON as well as the amount text. Without that the artwork stayed bright
  next to greyed-out numbers and the pad read as half-affordable.
- The plain Price label is kept and used for the FREE case, which is the one state with no material to
  show. It is hidden whenever rows are in use.
- CAUGHT BEFORE SHIPPING: the new code called ValueFormatUtils, which this module had never required.
  Luau compiles that happily - it would have been a nil global and errored on the first pad shown.
  Added the require and swept the module for any other module or service used but not required (none).
  Same class of miss as the TweenService one in v1.0.0.
- Verified every material currently used in a plot cost has a catalog icon, so no pad will render a
  blank square.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.6.6  -  Rocks Stop Dropping Fruit; Stone Joins The HUD
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- FRUIT NO LONGER FALLS OUT OF ROCKS. The roll fired on ANY node reaching its final state, with no
  check on what the node was, so a mined rock could drop an apple. New FruitDrop.Categories
  { Wood = true }, checked before the roll so a stone node never enters the weighted pick. Keyed by
  category rather than node name, so a new wood type is covered and a new stone type excluded without
  touching it again. Tree, Palm and Mushroom drop fruit; Rock, Iron and Diamond do not.
- STONE NOW APPEARS IN THE MATERIAL BAR. New StoneHold row cloned from PlanksHold, so it inherits the
  row sizing, font and stroke, and hidden until unlocked exactly as Planks is. Added to
  MaterialBarController.TrackedItems.
- STONE NOW GETS AN UNLOCK BANNER, and the reason it did not is worth recording: MarkUnlocked was only
  ever called by ProcessingService (on a recipe output) and WorkerService (on a hut collect). A
  material you can only MINE or CHOP was never marked at all, so it never announced and never
  satisfied a RequiresUnlock row. Hooked into ResourceNodeService's Award helper, which is the single
  point every gathered yield passes through, so chopping, mining and worker hauls all record it.
- Award resolves MarkUnlocked lazily and caches it, rather than requiring Processing at the top of
  Resources. A hard require would make gathering depend on Processing loading first, and a missing
  Processing folder would take chopping down with it.
- Logs and fruit are now marked on gather too, but both sit in ProcessingConfig.UnlockBannerExclude,
  so they record silently and no banner fires - which is the v1.4.9 behaviour Alex asked for, still
  intact.
- BIGGER STONE PICKUP: MaterialPop icons were one shared size for every material. Added
  MaterialPop.IconSizes as a per-material override with Stone at 1.35 against the default 1.0, so the
  rock reads larger without inflating logs, planks or money. PlayImage has no material name so it
  keeps the default, which is what money uses.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.6.5  -  Pickaxe Animations, Rock Hit Sound, Stone Icon
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Pickaxe animations wired: Idle 15060060870, and the two swings as an ALTERNATING pair rather than a
  single motion - 15060065997 (right) then 15060064814 (left), in that order, so consecutive hits
  mirror each other the way Alex authored them.
- New ToolAnimations shape: a tool may declare EITHER a single "Swing" or a list of "Swings" played in
  turn. ToolAnimator.PlaySwing picks the next from the list when one exists and falls back to the
  single form otherwise, so the axe is untouched.
- The swing index is tracked PER TOOL, so switching between axe and pickaxe cannot leave either
  resuming mid-sequence.
- Rock.HitSound set to "Pickaxe". Alex had already imported 100262507597088 under that name in
  SoundService.SFX, so nothing new needed creating - it resolves through the same recursive-by-name
  lookup every other sound uses.
- ItemCatalog.Stone.Image set to 140197229314771, so stone finally shows an icon anywhere it appears.
- Added Stone to MaterialPop.Images with the same icon, so mining throws stone icons into the player
  exactly as chopping throws logs. Without it mining would have felt emptier than chopping for no
  reason other than a missing config line.
- Verified end to end: interaction Mine, tool Pickaxe, model present and scaled 0.85, range 10 under
  the equip range of 13, hit sound resolving, all three destroyed states resolving.
- STILL MISSING for stone to match wood: HitVfx, DestroySound and DestroyVfx are all unset where Tree
  has all three, so mining has no chips, no collapse sound and no break effect. Stone is also not in
  MerchantConfig.SellPrices, so it cannot be sold yet.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.6.4  -  Pickaxe Scaled Like The Axe
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- ToolScales.Pickaxe 1 -> 0.85, matching the axe, so both tools read the same size in hand instead of
  the pickaxe looking oversized next to it.
- Applied at equip time and relative to the model's authored scale, about the Handle, so the grip
  point does not move and the source asset is untouched - same mechanism as the axe (v0.3.19).
- Sizes: pickaxe 4.71 -> 4.01 studs on its longest axis, against the axe's 5.37 -> 4.56.
- WORTH KNOWING: the two meshes are NOT the same proportions. The axe is long and thin (1.00 x 2.33 x
  5.37) while the pickaxe is shorter and much taller through the head (1.01 x 3.97 x 4.71). Matching
  their longest dimension exactly would have wanted 0.968 rather than 0.85, so at 0.85 the pickaxe
  ends up slightly shorter than the axe but noticeably deeper through the head. Used 0.85 because Alex
  asked for the same treatment and a shared number is easier to reason about later - if the pickaxe
  reads small in play, 0.95 is the value that matches the axe's finished length.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.6.3  -  Stone Mining Switched On
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Nodes.Rock.Interaction set to "Mine", so ResourceNodeUtils.IsInteractive now returns true and a
  placed rock can actually be mined. That was the single blocker; everything else was already wired.
- Categories.Stone.ChopRange 6 -> 10, matching Wood. At 6 against a ToolEquipRange of 13 there was a
  ~7 stud gap where the pickaxe was already in hand but swinging did nothing, which reads as broken
  input rather than being out of range. That is the exact problem fixed for Wood in v0.3.18.
- Confirmed the Pickaxe MODEL was already present and correctly set up: Assets.GAME.Tools.Pickaxe,
  Handle as PrimaryPart, Handle invisible as a grip anchor (v0.3.20), ToolGrips entry matching the
  axe's -90 X correction. Nothing needed doing to it.
- STILL MISSING for stone to feel finished:
    ToolAnimations.Pickaxe Idle and Swing are both "", so mining plays no animation. The axe uses
    14976963454 / 14976966717 and the pickaxe needs its own pair.
    Nodes.Rock has no HitSound, HitVfx, DestroySound or DestroyVfx, so mining is silent and effectless
    where chopping has all four. No stone-specific SFX exists yet - Blacksmith_1/2 are the closest
    imported sounds but are not really impact hits.
    ItemCatalog.Stone has no Image, so stone shows blank anywhere it appears in UI.
    Stone is not in MerchantConfig.SellPrices, so it cannot be sold.
- ToolScales.Pickaxe is 1 while the Axe is 0.85. The pickaxe mesh is a similar size to the axe, so it
  will read noticeably larger in hand. Left alone since it is a look call, not a bug.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.6.2  -  Stone/Rock Assets Made Node-Ready
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Alex added ResourceNodeAssets.Stone.Rock with a Rock1 variant and First/Second/Third destroyed
  states. The folder shape matches Wood/Tree exactly, so the system finds all three states by name.
- FIXED: DestroyedStates.Third had a Holder but it was never assigned as PrimaryPart, unlike First and
  Second. EnsurePrimaryPart would have fallen back to the first BasePart it found - the Plane mesh -
  and aligned the final stage against a reference partway up the rock instead of its base, so the
  stump would have sat at the wrong height. Same failure as v0.3.15. Assigned Holder.
- Tagged Rock1 with ResourceNode_Rock, matching how the tree variants carry their tag, so anything
  copied out of Variants arrives already registered.
- Verified end to end: all three states resolve, the tag maps to node "Rock", and the category resolves
  its tool as Pickaxe.
- STILL BLOCKED, not changed: Nodes.Rock.Interaction is nil, so ResourceNodeUtils.IsInteractive
  returns false and a placed rock cannot be mined at all. That is a one-word config change but it
  turns stone mining on, so it is Alex's call rather than something to flip silently.
- ALSO OUTSTANDING for stone to feel right:
    Categories.Stone.ChopRange is 6 against a ToolEquipRange of 13. That is the exact dead zone fixed
    for Wood in v0.3.18 - the pickaxe would appear roughly seven studs before mining actually engaged.
    Wood sits at 10 for this reason.
    ToolAnimations.Pickaxe Idle and Swing are both "", so there is no mining animation yet.
    Nodes.Rock has no HitSound, HitVfx, DestroySound or DestroyVfx, where Tree has all four.
    ItemCatalog.Stone has no Image, so it would show blank anywhere it appears in UI.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.7.0  -  Worker Types, And A Roster That Was Never Actually Being Built
Date: 2026-08-01
Collaborator: Marc
Agent: Opus 5

Edits:
- Worker TYPE is now a real, saved, server-owned property. WorkerConfig.Types is the single source for
  each type's id, rig, tool, card icon, per-type caps and hire ladder, and the resources it may be
  pointed at. The roster's sections, the configure panel's options and the server's validation all read
  that one table, so they cannot drift. Adding a type is a config entry, not a code branch.
- Targets name an ITEM, not a node. WorkerUtils.GetTargetNodes derives which nodes yield an item from
  ResourceNodeCatalog, so "Logs" resolves to Tree + Palm and a third wood node would be picked up with
  no edit here. BuildNodeList now buckets the plot's nodes by material and AcquireTarget only walks its
  own bucket - that IS the filter, and it is less work than the old flat scan over every node.
- Only Lumberjack is live. Miner and Forager ship defined but locked, because their nodes do not exist:
  Rock / MossRock / Mushrooms are authored models with no PrimaryPart, no ResourceNode_ tag and no
  DestroyedStates, Stone has no Interaction, and ToolAnimations.Pickaxe is two empty strings. A miner
  hired today would stand at the hut forever. Flipping Available is the LAST step of making a type
  real, not the first - the node work comes first.
- Buying the worker hut now grants your first lumberjack free. Granted in SyncWorkers rather than at
  the buy pad, so it also lands for a player who already owned the tile, and WorkerData.HutGranted
  makes it once-only. It fills slot 1, so HireCosts[1] is never charged and the first hire you pay for
  is HireCosts[2].
- Removed the two TEMP flags, DebugStartingWorkers and DebugHutFallbackCoords. The free hut worker is
  what they were faking. WORTH KNOWING: workers now require genuinely owning tile 1,2, and Studio has
  no DataStore access here, so every play session starts at "0,0" and the route must be bought with
  Logs before any worker exists.
- WorkerData gained Workers = { { Type, Target } } as the roster and HutGranted. Count is still written
  on every normalize (always #Workers) so older readers keep working. A profile saved before this
  expands its Count into records of the default type, so an existing crew comes back as lumberjacks
  rather than vanishing. Level stays crew-wide.
- THREE BUGS THAT HAD MADE THE MENU DECORATIVE. BuildRoster looked up Menu.ScrollingFrame when the path
  is Menu.Inner.ScrollingFrame, so Hold resolved nil and the whole function returned early EVERY time -
  the roster on screen was the placeholder authored into StarterGui, never generated output.
  OpenConfigure called LayoutSections, which is declared BELOW it, so the call compiled as a global
  read and was nil at runtime - clicking Configure errored. And the worker count only ever moved on a
  successful hire, so workers you already owned were invisible on join.
- The roster now reads WorkerData through PlayerDataClient, which is what fixes the join case. No new
  "get state" remote: the key was already replicated and force-synced.
- Read MERGED, never replaced. A replicated WorkerData update does not always carry the whole table - a
  deposit can arrive as a payload holding only Stored - and normalizing that would read as "this player
  owns no workers" and wipe the roster on the next log a worker banked. A payload that says nothing
  about the roster is no news about the roster.
- New SetWorkerTarget RemoteFunction (pre-created in Studio, never at runtime). Repointing a worker
  releases its claimed node immediately, so it abandons the tree it was mid-swing on instead of
  finishing it. BACK in the configure panel writes the original back through the same remote, since
  each pick has already been saved by then.
- Rigs come from the type. A tool is attached from Assets.GAME.Tools only when the rig does not already
  carry one - Minor ships a Pickaxe and FarmWorker a Watering Can, the base Worker rig ships none.
- FOUND WHILE TESTING, fixed here: one click on UPGRADE bought TWO levels. Client.GAME.GameBootstrap
  has RunContext = Client while living in StarterPlayerScripts, so Roblox runs it twice - once for the
  template in StarterPlayer and once for the copy cloned into PlayerScripts. Those are different
  Instances, so they get their own module instances, every controller's IsStarted guard is bypassed and
  every handler ends up connected twice. Guarded with an early return for the StarterPlayer copy. This
  affected EVERY GAME controller, not just the worker menu. Studio prints this exact warning at
  startup. Client.RIVET.Bootstrap.GameplayBootstrap has the same problem and was left alone.
- FOUND WHILE TESTING, fixed here: the log pile developed permanent holes - logs 2, 3 and 10 stuck
  invisible while 4-9 showed, and seven hidden logs still casting shadows. The hut tile is cloned in at
  runtime when bought and its 27 logs replicate progressively, so WorkerHutController was caching a
  PARTIAL pile and never driving the logs that arrived afterwards. Latent all along, but unreachable
  until DebugHutFallbackCoords went and the hut became something you buy mid-session. EnsurePile now
  re-resolves when the model has grown, not only when it is gone.
- Verified live: legacy Count=3 migrates to three lumberjacks; a corrupt roster (unknown type, illegal
  target, non-table entry, 8 over a cap of 5) is scrubbed without throwing; buying the hut yields
  exactly one lumberjack with an Axe, chopping; Hire("Miner") is refused as WorkerTypeLocked and
  Hire(12345) as UnknownWorkerType; the generated roster reads 3 worker cards + 2 hire slots + two
  locked sections of SOON; Configure opens as "CONFIGURE #2" with no error; one UPGRADE click is one
  level; picking a target and pressing BACK reverts it on the server and on the rig.
- Verified the filter is real rather than cosmetic: with a temporary second target added to Lumberjack,
  a worker pointed at a resource with no nodes on the island went Idle in 27 of 28 samples with zero
  Chopping, while its neighbour on Logs kept working - and it resumed the moment it was repointed. The
  temporary target was removed afterwards.
- No regressions: 198 settled samples of the pile were an exact 1..N prefix with one single-frame
  sampling race (22 of 22 were WRONG before the fix), zero hidden logs casting shadows, the CountBBG
  label reading "55 / 270", collect banking 35 logs through the authored pad, 115 walking samples at a
  mean of 10.90 against WalkSpeed 12 with 104 near full speed and ZERO in the braking band, and rig
  parts in Workers / character parts in PlayerCharacters.
- NOT verified: restore-from-save on rejoin. Studio has no DataStore API access on this place.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.6.1  -  Roster And Configure Panel Are Mutually Exclusive
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Alex rescaled and restyled the configure panel, and asked for the two menus to hide each other.
  Everything he changed was preserved: header, level label, the target tile, and the red BACK /
  orange UPGRADE / green DONE gradients he set.
- Alex was right that it needed reparenting. ConfigurePanel was a CHILD of WorkersMenu, and a hidden
  parent hides everything beneath it, so the panel could never be shown while the roster was hidden.
  Moved out to sit beside it under GameUI.
- Its Size was 0.82 of the MENU. Against the screen that same number renders far larger, so the scale
  was recomputed from the pixel size it was actually drawing at: 811x451px before the move, 811x451px
  after, zero drift.
- Replaced five scattered Menu:FindFirstChild("ConfigurePanel") lookups with a single ResolvePanel
  that caches and re-resolves, matching how the menu itself is resolved.
- Behaviour now: stepping on the hut pad shows the roster; Configure hides the roster and shows the
  panel; BACK or DONE hides the panel and brings the roster back; walking away mid-configure closes
  BOTH and clears the tracking; walking back shows the roster with the panel still closed.
- Two edge cases handled rather than left to chance. Closing the panel only reopens the roster if the
  player is still at the hut, so walking away while it is open does not pop the menu back up. And
  OpenMenu returns early when the panel is already visible, so the proximity poll cannot draw the
  roster underneath it.
- CloseMenu now clears ConfigureIndex and ConfigureOriginal too. Without that, walking away mid-
  configure and returning would leave BACK restoring a target from the previous session.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.6.0  -  Level To The Top, Cost On The Upgrade Button
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Worker level moved out of the upgrade button and up to the top of the configure panel, sitting
  right-aligned opposite the CONFIGURE header. Cloned from the Header, so it inherits the same font,
  stroke and gradient rather than being a new style.
- The upgrade button's second line now shows what the NEXT level COSTS instead of the current level:
  $500, $2,000, $8,000, $25,000, then MAX at level 5.
- MAX is the nil case from WorkerUtils.GetUpgradeCost, which returns nothing once MaxLevel is reached,
  so the button stops advertising a price it cannot charge.
- Both readouts are filled by one RefreshUpgradeReadout, called when the panel opens and again after a
  successful upgrade. Splitting them across two call sites is how the header and the button would
  end up disagreeing after an upgrade.
- The cost comes from WorkerUtils rather than being recomputed in the controller, so the curve and the
  cap stay defined in exactly one file. Formatting goes through RIVET's ValueFormatUtils, matching
  how Cash is displayed everywhere else.
- The old "Level" child on the button was renamed to "Cost" rather than left behind, so nothing stale
  remains for a future reader to wire up by mistake.
- Worker cards still show the level, so the roster and the panel agree.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.5.9  -  Configure Panel Matches The Menu; Upgrade Button
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- The configure panel was a plain box sitting on top of a styled menu. Rebuilt from the WORKERS menu
  shell, so it carries the same background gradient, corner radius, outer stroke, padding and header
  treatment. Its title is now a Header reading CONFIGURE rather than a loose label.
- Enlarged from 0.62 to 0.82 of the menu (765x425px) to make room for the upgrade row below the
  targets.
- Footer is now BACK | UPGRADE | DONE, centred. Upgrade is the wide one at 305x108px against 152x77px
  for the other two, so it reads as the primary action with the other two flanking it.
- The upgrade button carries two lines - UPGRADE over LVL. N - with the level filled from the crew's
  CURRENT level whenever the panel opens, so it reads as "upgrade from where I am" rather than a fixed
  string.
- Wired to the existing UpgradeWorker RemoteFunction. No new backend: WorkerService.Upgrade,
  UpgradeCosts (500/2000/8000/25000) and MaxLevel 5 were already there. The server owns the cost and
  the cap; the client asks and re-reads the returned level.
- WORTH KNOWING: Level lives on WorkerData as a single value per PLAYER, not per worker. So this
  button upgrades the whole crew even though it sits inside one worker's panel. If per-worker levels
  are ever wanted, that is a WorkerData shape change - the same change per-worker targeting needs.
- BACK and DONE were preserved through the rebuild rather than recreated, so any colouring already
  applied to them survived. All three buttons have their own UIGradient and can be coloured
  separately.
- Worker cards now show the crew level too, so the card and the button cannot disagree.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.5.8  -  Configure Panel: Back + Done Footer
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- The configure panel had a single button, named "Back" but labelled DONE. Replaced with a proper
  footer holding BACK on the left and DONE on the right, centred along the bottom of the panel.
- Both are clones of the original button, so they start with identical styling and Alex can colour
  them independently without one of them being a different shape or size to begin with.
- Gave the two buttons DIFFERENT behaviour rather than making BACK a second DONE. Picking a target
  applies immediately, so:
    DONE  keeps whatever is now selected
    BACK  restores whatever the worker was pointed at when the panel opened, then leaves
  Without that they would have been the same button twice and the pair would be decorative.
- The original target is captured only on a FRESH open, guarded on the worker index. OpenConfigure
  re-enters itself after every pick to redraw the check marks, so capturing unguarded would have
  overwritten the original with the choice just made and left BACK undoing nothing.
- Closing by either route clears the tracking and rebuilds the roster, so the card's resource icon
  reflects the final choice.
- Options row shortened slightly to make room for the taller footer.
- On screen now for colouring: ConfigurePanel.Footer.BackButton and .DoneButton, each with its own
  UIGradient. Both currently share the green the old single button had.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.5.7  -  Plus Back To Text
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Reverted the plus from the two-frame geometry of v1.5.5/1.5.6 back to a TextLabel. Alex was right
  that the outlined version looked bad, and the reason is structural: with two overlapping Frames
  there is no way to outline the union of the shape. Every option traces each bar separately, so the
  outline either cuts through the centre of the cross or has to be faked with a second layer behind
  it - which is what v1.5.6 did, and it read as a heavy double-shape rather than a clean plus.
- A UIStroke on a TextLabel traces the GLYPH, so the outline follows the plus itself and the middle
  stays clean. That is the thing the frame version could not do at any setting.
- Accepted the tradeoff Alex called: the glyph renders smaller than its box because the font bakes
  whitespace around "+" (the v1.5.4 finding), so text tops out visibly smaller than geometry could.
  He would rather have it smaller and clean.
- Box 0.78 x 0.64 of the card, 3px black stroke, Heavy weight to match the menu's other headings.
  Colour is carried over from whatever the previous form used, so Alex's white survived the round trip.
- Everything else from this run is intact: row centred, 5 cards at 163px, his white/green Configure
  button, his white/blue-gradient hire cards.
- If a bigger plus is ever wanted WITH a clean outline, the answer is an ImageLabel of a plus glyph -
  no font bearing and no seam - not more geometry.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.5.6  -  Smaller Outlined Plus
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Plus reduced from 0.72 to 0.60 of the card - 97px on a 163px card - and given a black outline.
- The outline is NOT a UIStroke on the bars. A stroke traces each Frame individually, so with two
  overlapping bars it would have drawn its border along the edges that sit INSIDE the cross, putting
  two lines through the middle of the plus. Border mode does not help; the bars are separate objects
  and neither knows about the other.
- Built instead as two layers: a slightly larger black plus behind a white one. The two silhouettes
  union, so the outline follows the outside of the whole shape and the centre stays clean. 27px white
  bars over 36px black ones gives a 4px outline all the way round.
- Both layers are generated from one helper with a fill colour and a padding amount, so thickness,
  size and outline weight stay in proportion if any of them is retuned.
- Set on HireCardTemplate and rebuilt on the four live cards.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.5.5  -  Plus Rebuilt As Geometry; Row Centred
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- WHY THE PLUS WAS NOT GETTING BIGGER: it was a TextLabel, and TextScaled fits the glyph to its box
  but the font bakes whitespace around the "+" character that no box size can remove. Growing the box
  past ~0.9 of the card was mostly adding invisible padding, which is why two increases in a row
  barely showed.
- Rebuilt the plus as actual geometry - a Frame holding two rounded bars crossed at the centre. No
  bearing, so its size on screen is exactly its size in the layout. Now 117x117px of solid shape on a
  163px card with 30px thick bars, against a glyph that was rendering far smaller than its box.
- The bars inherit the old TextLabel's colour, so Alex's white stays.
- Cards row alignment Left -> Center. That was why the whole group sat toward the left of the panel
  rather than in the middle of it.
- Cards enlarged: CARD_FRACTION 0.165 -> 0.185, so 163px each. Five cards plus gaps come to 855px in
  an 885px body, leaving 15px each side - filled without spilling.
- Alex restyled the Configure button on Worker1 (white background, bright green gradient 26,255,0 ->
  200,255,0). Diffed against the template and carried both changes onto WorkerCardTemplate, so every
  worker card gets it rather than only the one he edited.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.5.4  -  Hire Plus Bigger Again
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Hire plus enlarged a second time: 0.92 x 0.78 -> 1.06 x 1.00 of the card. On the current 146px card
  that is a 154x146px box, slightly wider than the card itself, giving a 100px glyph.
- Overhanging the card is safe here because the card does not clip its descendants. If clipping is
  ever turned on, this crops.
- The "Hire" label was pulled tighter to the bottom edge (0.90 -> 0.98, height 0.18 -> 0.16) to free
  the vertical room the larger glyph needed.
- Set on HireCardTemplate and pushed onto the four live preview cards.
- NOTE for any further increase: TextScaled already fits the glyph to its box, and the box now exceeds
  the card. Beyond this the limit is the font's own bearing - the whitespace baked around the "+"
  character - not the box. Getting it visibly larger from here means swapping the TextLabel for an
  ImageLabel of a plus, which has no bearing padding.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.5.3  -  Bigger Hire Plus
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Hire card plus enlarged again: 0.64 x 0.52 -> 0.92 x 0.78 of the card, so it fills the slot rather
  than sitting as a small mark in the middle of it. On the current 146px card that is a 134x113px
  glyph, 92% of the card's width.
- Set on HireCardTemplate so every future clone inherits it, and pushed onto the four live preview
  cards so what is on screen matches.
- The "Hire" label still sits clear below it at 0.90 height; the plus is anchored centrally at 0.42 so
  the two do not collide.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.5.2  -  Workers Menu: Alex's Hire Styling Propagated
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Alex restyled the Hire2 card by hand into the blue slot from his reference. Diffed it against the
  template rather than copying just the gradient, and carried across everything he actually changed:
  BackgroundColor3 to white, BackgroundTransparency to 0, the Label text to white, and the blue
  UIGradient (0,153,255 -> 0,213,255 at -90). Applied to HireCardTemplate, so every hire slot matches
  instead of only the one he edited.
- Bigger plus: 0.50 x 0.40 -> 0.64 x 0.52 of the card.
- Bigger section title: 22px -> 34px, with the controller's TITLE_HEIGHT allowance moved 24 -> 38 to
  match, so the row below is not crowded.
- MaxWorkers 4 -> 5, giving one more hire slot. CARD_FRACTION 0.185 -> 0.165 so five cards still fit
  the body width without spilling.
- CAUGHT WHILE DOING IT: HireCosts only had four entries. WorkerUtils.GetHireCost returns nil past the
  end of that list and Hire refuses on a nil cost, so the fifth slot would have rendered but been
  unhireable - a dead button. Added a fifth entry (30000). FreeHiring is still true so nothing is
  charged yet, but the entry has to exist for the hire to be permitted at all.
- Alex's other edits to the menu were left untouched.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.5.1  -  Workers Menu Rebuilt From The Merchant Menu
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Alex: the v1.5.0 draft looked awful, the background was far too big for its contents, and it did not
  sync with the rest of the UI. All fair - it was built from scratch instead of from the menu he had
  already styled.
- Rebuilt as a CLONE of MerchantMenu, so the frame size, 1.8 aspect, background gradient, corner
  radius, outer stroke, header treatment, padding and Close button are identical by construction
  rather than by eye. Header reads WORKERS.
- Card templates are now copies of the merchant's SlotTemplate with its merchant-specific children
  stripped, so a worker card is the same dark slate, same corner radius and same stroke as a sell
  slot instead of the flat purple of the first draft.
- Removed the "Workers work while offline!" subtitle.
- The oversized empty background is gone: the body is a vertical stack of sections whose height is
  computed from the card size, so the panel is filled by its content rather than one small row
  floating in a large void.
- Cards are sized in PIXELS from the measured container width (0.185 of it) rather than in scale.
  Scale sizing inside a vertical AutomaticSize stack goes circular, and the merchant hit the same
  class of problem in v0.6.2 when a zero-height grid cell made every slot invisible.
- Configure button restyled after the merchant's SELL button - same green, corner, stroke and
  downward gradient. The configure panel is a smaller copy of the menu frame rather than its own look.
- Unchanged from v1.5.0: hiring is real and free through the existing HireWorker remote, one worker
  to start, opens on the hut tile's Visual pad, lives in GameUI so it survives respawn.
- Still client-only: per-worker targeting is not persisted. See the v1.5.0 note.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.5.0  -  Workers Menu (Lumberjacks) - DRAFT FOR EDITING
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- New workers roster menu, drafted for Alex to restyle. On screen now in StarterGui.GameUI.WorkersMenu.
- Hiring needed NO new backend: WorkerService.Hire, the HireWorker RemoteFunction and FreeHiring were
  already built. The Hire buttons invoke that remote and re-read the roster, so hires are free and
  real, up to MaxWorkers (4).
- DebugStartingWorkers 2 -> 1, so the player starts with exactly one lumberjack and the other three
  slots show "+ Hire", per Alex.
- New WorkerConfig.Menu holds the section list, so adding Miner and later Crafter is a config entry
  plus a tool icon rather than a UI rewrite. Only Lumberjacks is live.
- Card layout follows Alex's reference: #N top-left, the axe as the main element with the targeted
  resource beside it, Lvl.N, and a Configure button along the bottom. Axe icon
  rbxassetid://112545356134058, resource icon from the section's target list.
- Configure opens a panel listing what that worker can be pointed at, with a check on the current
  choice. Only Logs exists today; Mushroom is one config line once it is choppable.
- Opens by standing on the hut tile's own Visual pad. That is a SEPARATE part from the Collect pad, so
  browsing the roster never competes with collecting logs.
- Lives in GameUI, not RivetUI.Menus, for the same reason as the merchant menu: RivetUI resets on
  spawn and MenuController's registration is never rebuilt, so a menu parented there cannot be opened
  after a death. Open/close is a local slide.
- KNOWN GAP, deliberate: per-worker targeting is CLIENT-ONLY for now. WorkerData is { Count, Level,
  Stored } with no per-worker field, so a chosen target is not saved and does not yet change what a
  worker actually chops. Wiring that needs a WorkerData shape change plus a remote - worth doing once
  there is a second resource to point at, since with only Logs the choice has no effect either way.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.4.9  -  No "New Material" Banner For Logs Or Fruit
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Collecting from the worker hut fired a NEW MATERIAL / Logs banner for a material the player had been
  stockpiling since their first minute.
- Cause: nothing marks Logs as unlocked when they are CHOPPED. MarkUnlocked is only called by
  ProcessingService (on a recipe output) and by WorkerService (on a hut collect), so the first hut
  collection of the session was genuinely the first time Logs were ever marked - and the transition
  fired the banner exactly as designed. The design was wrong, not the code.
- New ProcessingConfig.UnlockBannerExclude: Logs, Apple, Banana, Coconut. The banner is meant for a
  genuine discovery - something the player MADE for the first time - and those four are gathered
  directly, so announcing them always reads as a bug.
- Excluded materials are still RECORDED in MaterialsUnlocked. Only the announcement is suppressed, so
  the record stays accurate and anything gating on it (the Planks HUD row today, a collection screen
  later) keeps working. MarkUnlocked also still returns true on the transition, so callers reading its
  result are unaffected.
- Gated inside MarkUnlocked rather than at either call site, so every current and future caller gets
  the same behaviour without having to know about the exclusion list.
- Planks still announces, as do Stone, IronOre, IronIngot, Mushroom and Diamond when they arrive.
- RIVET framework code was not modified.
]=]