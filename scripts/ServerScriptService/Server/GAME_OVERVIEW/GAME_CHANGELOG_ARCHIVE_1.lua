-- GAME_CHANGELOG_ARCHIVE_1
-- Older changelog entries, moved out when GAME_CHANGELOG reached Roblox's 200,000 character
-- script limit. Newest first, same as the live log. Read-only history: new entries always go in
-- GAME_CHANGELOG, and when that fills again the next archive becomes _2.
-- Covers v0.0.1 through v1.4.8.

--[=[
VERSION 1.4.8  -  Preload Unlock Banner Icons
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Unlock banner icons were only ever requested at the instant the banner appeared, so the FIRST
  unlock of a session showed the text with an empty icon slot that filled in a beat later - exactly
  the moment it most wants to look finished.
- New PlotExpansionController.PreloadUnlockIcons pulls every NotablePlots icon resident at startup:
  Sawmill, Merchant and Worker Hut.
- Same fix applied to the material banner. ProcessingController.PreloadMaterialIcons preloads every
  ItemCatalog image - 5 unique today (Logs, Planks, Apple, Banana, Coconut) - so the first NEW
  MATERIAL banner is complete too. Those same images back the merchant sell slots and the flying
  collection icons, so both benefit.
- Preloaded through throwaway ImageLabels rather than by passing id strings. PreloadAsync resolves the
  content properties of INSTANCES reliably, and a hidden 1x1 label costs nothing. They are parented
  to the banner's own ScreenGui so they share its rendering context, then destroyed.
- Both calls are task.spawn'd rather than awaited: PreloadAsync yields on the network, and nothing
  after it - plot setup, remote wiring - should wait on an icon download to finish.
- Both are pcall-wrapped, so a bad or unavailable asset id cannot take the controller's startup down
  with it.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.4.7  -  Worker Hut Plot Unlock
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Added "1,2" to PlotExpansionConfig.NotablePlots as { Name = "Worker Hut",
  Icon = rbxassetid://91481359943921 }, so buying the hut plot announces itself like the sawmill and
  the merchant: icon, UNLOCKED / Worker Hut, star burst, bubbly pop and the AreaUnlock sound.
- Config-only. No code written - the v0.7.2 banner reads NotablePlots by coord, which is what that
  table exists for. It also inherits the 0.85s hold that keeps the cue clear of the Expand sound and
  its BannerQueue slot at PlotUnlock priority, so it cannot collide with a material unlock.
- Verified 1,2 is genuinely the hut tile: WorkerConfig.HutCoords is "1,2", and the tile carries the
  WorkerSpawn point, the Collect pad, the CountBBG storage billboard and the Logs pile.
- NOTE: 1,2 has no authored cost, so it is currently FREE. Every other notable plot is priced, and an
  unlock banner on a plot that costs nothing is a slightly hollow moment - worth pricing it, likely in
  Logs + Planks, since it gates the entire worker economy.
- Behaviour check on the pairing with v1.4.6: buying this plot is what gives workers something to do,
  and because starting plots are excluded they will take 1,2's trees rather than the player's spawn
  trees.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.4.6  -  Workers Back, But Off The Starting Plot
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Workers stopped spawning because v1.4.4 set DebugStartingWorkers to 0. That fixed the spawn plot
  being permanently stripped, but only by removing workers entirely - trading one problem for another.
  Restored to 2 and fixed the actual competition instead.
- New WorkerConfig.ExcludeStartingPlots (true): workers ignore nodes on the plots the player STARTS
  with. Enforced in WorkerService.BuildNodeList, so an excluded node never enters the candidate list
  at all and nothing downstream - claiming, cooldowns, pathing - has to know about it.
- Why this is the right cut rather than a smaller radius: at join the starting plot is the ONLY land
  owned, and WorkRadius = 0 means the whole island, so any number of workers converge on its two
  trees. The starting plot is the player's own patch; everything they expand into is fair game for
  the workforce. It also holds up later, when the same rule keeps a bit of guaranteed hand-chopping
  next to spawn.
- Node-to-tile resolution walks up to the ancestor that is a direct child of the Land folder rather
  than assuming a depth, because nodes sit anywhere from one to several Models deep inside a tile
  (0,0 has trees at both Tree3 and Model.Tree1).
- The starting-plot set is built once and cached, so this is a hash lookup per node rather than a
  linear scan of StartingPlots for every node on every cache rebuild.
- Verified against a simulated 4-tile plot: 11 nodes total, workers offered the 9 on 1,0 / -1,0 / 2,1,
  and both trees on 0,0 reserved for the player.
- STILL OPEN, unchanged: WorkRadius is 0 (whole island), so once a player owns a lot of land, workers
  will range across all of it. Fine for now; worth revisiting if travel time becomes the bottleneck.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.4.5  -  New Log Icon Everywhere
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- Replaced every log icon in the game with rbxassetid://74848446966924.
- Worth knowing there were THREE different log icons in use, not one, so a search-and-replace on the
  obvious id would have missed two of them:
    102585639785901  ItemCatalog.Logs.Image, ResourceNodeCatalog.MaterialPop.Images.Logs, and the
                     WalletBar LogsHold row
    130520378072861  the hut's storage billboard (Plot.1,2.Model.Table.CountBBG.Frame.Icon)
    96892925783001   the worker carry counter (Assets.GAME.Workers.Worker.Head.CountBBG)
  All three now point at the new asset, so the HUD, the flying collection icons, the merchant sell
  slot, the hut's stored/capacity readout and the counter above a worker's head all match.
- Also updated the live Workspace.Worker copy, which carries its own CountBBG and would otherwise have
  kept the old icon in any session using it.
- The GAME_CHANGELOG still contains the old id in v0.4.0 and v0.9.6. Left alone deliberately: those
  entries are a record of what the id WAS at the time, and rewriting history would make the log lie.
- Verified no instance property or config source anywhere else still references any of the three old
  ids.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.4.4  -  Bomb Test Mode Off; Workers Were Eating The Spawn Plot
Date: 2026-07-30
Collaborator: Alex
Agent: Alex

Edits:
- ItemSpawnConfig back out of test mode: SpawnChance 1.0 -> 0.12 and RollIntervalSeconds 10 -> 45, so
  bombs are back to roughly one every 6 minutes. The TEST MODE warning block is gone with it.
- FIXED: trees on the spawn plot were never choppable. They were not broken - they were already
  chopped. Four things compounded:
    WorkerConfig.DebugStartingWorkers = 2   every player got two workers on Play, no hiring needed
    WorkerConfig.WorkRadius = 0             which WorkerUtils treats as "the whole island"
    WorkerConfig.HutCoords = "1,2"          not owned at join, so workers fall back to...
    DebugHutFallbackCoords = "0,0"          ...the spawn plot itself
  The spawn plot has exactly 2 trees on a 33 second regrow. Two workers against two trees keeps both
  permanently at their felled state, so the player always arrives at stumps.
- Set DebugStartingWorkers to 0, which is the off switch WorkerService's own comment points at
  ("TEMP: free top-up so pressing Play shows workers without a hire UI... set this to 0 and this whole
  branch stops existing"). Workers now appear only when actually hired, and FreeHiring stays true so
  hiring still costs nothing.
- Verified the assets were never the problem: 0,0's trees are structurally identical to the ones on
  -1,0 that work - top-level ResourceNode_Tree tag, Holder as PrimaryPart, same inner Model layout.
- LEFT FOR MARC TO DECIDE, not changed: WorkRadius = 0 means hired workers will still target the
  player's starting trees once a hut exists, which will feel like the same bug on a plot that small.
  Options are a real radius around the hut, or excluding StartingPlots from worker targeting.
- ALSO NOT ADDRESSED, logged by Marc in v1.1.5 and still open: each node builds TWO co-located
  destroyed-state clones, i.e. two runtimes per node. Worth chasing - it is the most likely cause of
  the duplicate fruit drop reported earlier, which was previously misdiagnosed as an orb offset.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.4.3  -  Smooth Again, And The Hut Counts Its Own Logs
Date: 2026-07-30
Collaborator: Marc
Agent: Opus 5

Marc: the storage values are wrong, the pathfinding "feels very stuttering and previously it was all
fine", and the workers keep colliding into each other and into him. He is right on all three - the
stutter is a regression I introduced in v1.4.2.

Edits:
- THE STUTTER, three compounding causes, all mine:
    1. ReleaseTarget cleared the route - and the returning and full branches call ReleaseTarget on EVERY
       tick. So walking home threw the path away and ran ComputeAsync again 5 times a second, restarting
       the walk at a point ~4 studs ahead each time. This was the big one. A route's lifetime belongs to
       its DESTINATION, not to a target node, so it is now cleared only where intent changes: acquiring
       a target, starting or finishing a trip home, or being recovered from a fall.
    2. The stand point was recomputed each tick from the worker's LIVE position, so it orbited the trunk
       as the worker closed in. The destination therefore never stopped drifting and the path was rebuilt
       the whole way to every tree. Now fixed once in AcquireTarget and held on the Record - which is
       also just more correct: an approach point should not move while you walk to it.
    3. Every waypoint is a MoveTo, and Humanoid:MoveTo DECELERATES as it arrives. At the default 4-stud
       spacing the hut-to-0,0 route is 12 waypoints, so the worker braked eleven times crossing it.
       WaypointSpacing = math.huge returns corner-only waypoints: same 44.2 studs, 3 waypoints, mean leg
       22 studs instead of 4.
  MEASURED after: mean horizontal speed 10.5 against a WalkSpeed of 12, and the distribution is cleanly
  bimodal - 88% of samples at full speed, the remainder near zero at the ends of a leg, and ZERO samples
  in the 4-10 band that constant braking would have filled.
- WORKERS NO LONGER BARGE EACH OTHER OR THE PLAYER. Rig parts go into a "Workers" collision group,
  player characters into "PlayerCharacters", and both pairings are set non-collidable. CanCollide = false
  was not an option - a rig would drop straight through the island. The whole point of groups here is
  staying solid against the WORLD while passing through other rigs and through characters, so
  Workers-vs-Default MUST stay collidable. Registration is idempotent and pcall-wrapped.
  Applied to a rig AFTER the axe is welded on, or the tool's parts stay in the default group. Player
  characters are tagged on CharacterAdded plus a DescendantAdded hook, because the equipped axe arrives
  later - it is non-colliding today, but a future colliding attachment would silently reintroduce this.
- THE HUT NOW COUNTS ITS OWN LOGS. The hut model authors a CountBBG billboard - log icon plus a
  "stored / capacity" label - which shipped reading "15.36K / 783.36K" and had never once moved. Those
  were the wrong "storage values". It is now written from the same two attributes the pile reads.
  Formatted with plain commas below StorageLabel.CompactThreshold and ValueFormatUtils.FormatCompactNumber
  above it, because FormatCompactNumber renders 270 as "270.00" and an empty hut would have read
  "0.00 / 270.00". Reads "0 / 270" now and "1.35k" at level 5. Written even at zero, unlike the pile:
  "0 / 270" is the answer to "is it worth walking over".
  Searched for inside the TILE only - every worker rig carries a CountBBG of its own (the carry counter)
  but those live in the Workers folder, never in a Land tile.
- TESTING GOTCHA that cost me a wrong conclusion here: the counter is a CLIENT-side write, so reading the
  label from the Server datamodel shows the authored placeholder forever and looks like a total failure.
  It read "15.36K / 783.36K" on the server and "68 / 270" on the client at the same instant. Client
  property writes do not replicate upward - check client visuals from the Client VM.
- New config: WorkerConfig.CollisionGroups { Enabled, Workers, PlayerCharacters },
  WorkerConfig.StorageLabel { Enabled, BillboardName, LabelName, Format, CompactThreshold,
  CompactDecimals }, and Pathfinding.WaypointSpacing.
- RIVET framework code was not modified (ValueFormatUtils is required, not changed).
]=]

--[=[
VERSION 1.4.2  -  Workers Walk Around The Hole, And The Button Is Actually Pressable
Date: 2026-07-30
Collaborator: Marc
Agent: Opus 5

Two bugs Marc reported: "I can't collect the logs" and "the workers can't pathfind properly and always
fall through the map". Both were real and both were mine.

Edits:
- COLLECT WAS A 2 x 2 STUD TARGET. IsAtCollectPad tests the character's ROOT POSITION against the
  authored Collect part, so that part's footprint IS the button - and it shipped at 2 x 2 while its own
  visible ring is 4 x 4 and every other station in this game uses 7 x 7. The player had to stand within
  1 stud of the exact centre of a 4-stud ring. I never caught it because my v1.4.0 test drove the
  character there with PivotTo, landing dead centre every time; a human walks up and stops wherever.
  Widened to 6 x 6 - 9x the area, reaching 1 stud past the ring. Position, visuals and label untouched.
  Verified collecting at 0, 1.5 and 2.5 studs off centre; all three bank.
  RULE: size a walk-on trigger to its visual or slightly past it, NEVER under it.
- WORKERS FELL THROUGH THE MAP BECAUSE THEY WALKED IN STRAIGHT LINES. This was documented as a known
  limitation since v1.3.0 and treated as acceptable because IsRigHealthy recycled the casualties. It is
  not acceptable: a plot is rarely a solid rectangle, and the normal route to the hut (0,0 + 1,0 + 1,1 +
  1,2) is an L whose direct hut-to-0,0 line cuts the corner across tiles the player does not own.
  MEASURED on that plot: 15% of the direct line has NO GROUND UNDER IT. Workers were not glitching
  through geometry - they were walking into open air, exactly as instructed.
- Movement now follows PathfindingService waypoints. Same route, measured after: 20% longer, and 0 of
  its 16 waypoints are over open air. AgentCanJump is deliberately FALSE, since a jumping agent is
  permitted to path off a ledge - which is the behaviour being fixed.
- The important part is not the waypoints, it is that UNREACHABLE is now a distinguishable answer.
  Straight-line MoveTo could not tell "far away" from "across a hole", so it walked at both identically.
  A failed path now cools the node down for NodeCooldownSeconds and the worker takes another tree.
- Throttled properly, because ComputeAsync YIELDS and this runs per worker per 0.2s tick: a path is
  rebuilt only once the destination has drifted DestinationMoveStuds, and never more often than
  RecomputeSeconds. Conversely MoveTo is re-issued the instant a waypoint is reached rather than on the
  RepathSeconds beat, or the worker pauses at every corner waiting for the next tick.
- RecoverIfFallen: new safety net for what pathfinding cannot cover - a rig shoved off by physics, or one
  standing on a tile at the moment it is replaced. More than FallRecoveryStuds below the hut point and
  the worker is placed back at the hut mid-fall, WITH ITS CARRY. IsRigHealthy is now the last line of
  defence instead of the first, so a fall costs a few seconds rather than a rig and its load.
- All movement is funnelled through MoveAlongPath / WalkHome; no Humanoid:MoveTo call survives outside
  that layer. Path state lives on the per-worker Record like everything else, never at module scope.
- New config: WorkerConfig.Pathfinding { Enabled, AgentRadius, AgentHeight, AgentCanJump,
  WaypointReachedStuds, RecomputeSeconds, DestinationMoveStuds } and WorkerConfig.FallRecoveryStuds.
  Enabled = false restores the old straight-line behaviour.
- VERIFIED LIVE: 2 workers for 60s crossing the L in both directions - ZERO rigs lost (2 distinct rig
  instances across the entire run, where the old build lost them regularly), lowest Y reached -11.8
  against a fall threshold of -27.6, storage climbing 24 -> 79 the whole time, states cycling
  Walking/Chopping/Returning/Idle normally.
- PathfindingService is now used in this place for the first time. Prior entries saying it is unused
  anywhere are superseded by this one.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.4.1  -  The Pile Fills In The Order You Numbered It
Date: 2026-07-30
Collaborator: Marc
Agent: Opus 5

Edits:
- Marc: "why the order of logs is not start from 1 to 27 and it randomly shows". Correct, and it was my
  call in v1.4.0, not a bug. WorkerUtils.GetPileLogsOrdered sorted by HEIGHT, which runs the bottom row
  back-to-front (7, 6, 5, 4, 3, 2, 1) - so the first log to appear was named 7 and the sequence looked
  arbitrary to the person who did the numbering.
- Why height was chosen, and why that reason is gone: when v1.4.0 was written the pile had NO part named
  24 and TWO named 27, so name order was neither complete nor unique and sorting by it meant a gap and a
  tie. Marc has since renumbered the pile to a clean 1..27 - verified, no duplicates, no gaps - which
  removes the whole objection.
- Now sorted BY NAME. The authored numbering IS the fill order, which is the property an author actually
  wants: renumber two logs in Studio and they swap places in the reveal with no code change. It is also
  still bottom-up for this pile - every row ascends with no step to a lower row - so nothing was traded
  away to get it.
- Height survives as the TIEBREAK for two logs sharing a number, and as the entire fallback for a pile
  whose parts are not numbered at all. Numbered logs always fill before unnumbered ones, so adding an
  unnamed log puts it last rather than throwing "invalid order function for sorting".
- VERIFIED: the new comparator returns exactly 1..27 on the real pile, and a synthetic worst case
  (duplicate numbers, blank name, "Part", "apex") sorts to 1, 2, 2, 3, 10, <blank>, Part, apex without
  throwing. Live in play across 16 samples from 18 to 53 stored, the visible set was ALWAYS exactly
  1..N - never a gap, never out of order.
- TESTING NOTE for the next agent: the first live check of this appeared to FAIL, showing the old
  7,6,5,... order. That was the execute_luau module cache - WorkerUtils had already been required in
  that VM earlier in the session, so the require returned the pre-edit table. The give-away was the
  synthetic case sorting into pure height order. Verify module edits either against .Source, by
  re-implementing the logic inline, or in a fresh play-mode VM. Never trust a require in a VM that has
  already required that module.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.4.0  -  The Pile IS The Gauge
Date: 2026-07-30
Collaborator: Marc
Agent: Opus 5

Edits:
- The hut's stock was being reported by two things, NEITHER of them the hut: a 6-log pile spawned on
  the ground beside it and a collect pad cloned from the plot buy prompt, both from v1.3.1. Meanwhile
  Marc had authored the real thing inside the tile - a 27-log pyramid and a "Collect Logs" button - and
  set all 27 logs to Transparency 1 waiting for a reveal system. The code was inventing visuals the
  world already had. Both invented visuals are now DELETED and the authored ones drive everything.
- HUT STOCK IS NOW THE AUTHORED PILE. Client.GAME.Workers.WorkerHutController fades the tile's own
  Logs model in bottom-up, one log per (StorageCapacity / log count) stored. Nothing is cloned or
  spawned any more: the CollectPad and StorageProps config blocks, the _WorkerHutVisuals folder,
  EnsurePad, UpdatePadText, GetPropCFrame and UpdateLogPile are all gone.
- STORAGE CAPACITY x~5: 270 / 540 / 810 / 1080 / 1350 by level, up from 50 / 90 / 140 / 190 / 250.
  Every value is a multiple of 27 - the pile's log count - so one revealed log is always a whole number
  of stored items (10 / 20 / 30 / 40 / 50) instead of a fraction that makes the pile step at odd
  totals. 27 reveal steps only reads as a filling pile if there is headroom for each step to mean
  something, which is why the capacity moved with the feature rather than separately.
- The authored Collect button now IS the trigger. WorkerUtils.ResolveCollectHitbox already fell through
  to "pad authored as a bare part, no Hitbox child", so adopting Marc's 2 x 13 x 2 column was a
  one-word config change (CollectPartName "WorkerCollect" -> "Collect"). No new resolution code.
- DECISION: the button's "Collect Logs" label is AUTHORED CONTENT and no code writes to it. The pile
  reports the amount instead. That deleted the whole label-driving path rather than porting it, and it
  means restyling the button in Studio can never be undone by a format string in config.
- ORDERED BY GEOMETRY, NEVER BY NAME. The authored pile numbers its parts 1..27 but SKIPS 24 and uses
  27 TWICE, so name order is neither complete nor unique. WorkerUtils.GetPileLogsOrdered sorts by
  height (bucketed 0.35 studs, then Z). Better than renumbering the parts: add or remove logs in Studio
  and the granularity follows with no code or config edit.
- THE CASTSHADOW TRAP, worth remembering for any hide-by-transparency: a part at Transparency 1 still
  casts a full shadow. Hiding logs by transparency alone left shadows of an empty pile hanging inside
  the hut. Hidden now means Transparency 1 AND CastShadow false, with each log's authored CastShadow
  recorded and restored on reveal.
- Two of the authored logs ship CanCollide true, and an invisible collidable log is a wall the player
  walks into. The controller forces every pile log non-colliding / non-query / non-touch on first sight
  rather than relying on the authoring staying correct.
- Only the DELTA between shown and wanted is touched, so a deposit fades exactly one log rather than
  restyling 27 parts. The first pass for a pile snaps instead of fading, so joining a part-full hut
  does not play a 27-log animation at you.
- The 1s poll now also calls Refresh, because buying the hut tile mid-session makes a pile appear that
  no attribute change announces. Refresh early-returns when nothing moved, so it doubles as repair for
  a missed attribute signal.
- New pure helpers in WorkerUtils, so the reveal rule has one home a future hut UI can quote:
  ResolveLogPile, GetPileLogsOrdered, GetRevealCount. ResolveLogPile keys off the REAL HutCoords rather
  than GetHutTile, which honours DebugHutFallbackCoords - the pile is authored geometry that exists
  only on tile "1,2", so a fallback tile has nothing to reveal.
- WorkerService was NOT touched. Capacity flows from config through WorkerUtils and the trigger swap is
  a config rename, so the entire change is config + one shared module + one controller.
- VERIFIED LIVE: GetRevealCount exact on 9 cases including 0, 1, boundary 10/11, and saturation at
  269/270. In play with 2 workers: stored 26 -> 3 logs, 32 -> 4, 43 -> 5, 61 -> 7, 73 -> 8, 101 -> 11,
  every one matching the formula; bottom row (7 logs) filled before row 2 began; zero hidden logs
  casting shadows; no _WorkerHutVisuals created; label still exactly "Collect Logs" after fill, collect
  and empty; walking onto the authored button banked 101 within 1s and hid every log; no pile part left
  solid or queryable.
- NOT re-verified: the full-hut leash at the new 270. Reaching it takes ~4.5 minutes of accumulation
  and the Full-stop path is untouched v1.3.0 code, so it was left to the next long session.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.3.2  -  The Hut Pile Wears Our Own Log
Date: 2026-07-30
Collaborator: Marc
Agent: Opus 5

Edits:
- MAP CHANGE, NO CODE. The authored 27-log pyramid inside the worker hut
  (Workspace.Plot["1,2"].Logs) was still built out of the two imported Timber 2 log meshes
  (14452958147 / 14452956811). Every one of the 27 is now a clone of Assets.GAME.FX_Assets.Log
  (92058548203950) - the game's own log, the same mesh the sawmill rides and the same one the
  v1.3.1 storage props stack. Nothing in code referenced that pile; it is pure decoration.
- Each new log inherited its predecessor's exact CFrame and Size, so the pile's silhouette is
  untouched: bounding box centre drifted 0.000 studs and its size changed by less than 0.0001 on
  every axis. Verified by GetBoundingBox before and after.
- THE AXIS TRAP, which is why this could not be a straight copy: the old logs' long axis is local
  Z (~4.0-4.3 studs) while the new mesh's long axis is local Y (4.479). Cloning in place would
  have left 27 logs standing on end. Each clone is placed at OldCFrame * CFrame.Angles(-pi/2, 0, 0),
  which maps the new mesh's Y onto the old log's Z, and Size is remapped the same way -
  Vector3.new(Old.Size.X, Old.Size.Z, Old.Size.Y). The -90 (rather than +90) matches the
  orientation Marc had already used on the two logs he placed by hand.
- Sizes were matched per log rather than dropped in at the asset's authored size, so the pile keeps
  its varied log lengths. Cost of that choice: the new mesh's cross-section is squeezed about 8%
  off its natural aspect, which is not visible at this scale, and the logs read thinner and longer
  than the standalone asset because the old logs were.
- The source asset carries a Highlight (it is the sawmill's prop). Stripped from all 27 clones, same
  trap the v1.3.1 storage props hit - a raw clone glows.
- Removed two now-redundant logs Marc had placed by hand while starting this job manually
  (Workspace.Plot["1,2"].Log, both at size 1.609/3.909/2.153, orient -90/-90/0, positions
  638.735, -11.132, -852.327 and -853.846). They sat 0.47 and 0.66 studs off pile logs "1" and "2"
  and physically intersected 3 and 5 of the new logs. Nothing referenced a tile child named "Log".
- Both steps ran inside ChangeHistoryService recordings, so Studio undo reverses them.
- OPEN QUESTION, not acted on: this static pile is permanently full and sits INSIDE the hut, while
  the v1.3.1 storage props sit beside the hut and scale with what workers have actually deposited.
  A hut that always looks full may undercut the dynamic pile's feedback. Left as authored.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.3.1  -  The Hut You Can Actually See
Date: 2026-07-28
Collaborator: Marc
Agent: Opus 5

Edits:
- Carry can no longer read 7 / 6. v1.3.0 deliberately accepted overfill on the felling swing so no
  material was wasted, but a counter reading more than its own capacity just looks broken. The Sink
  now clamps intake to the room left, so the surplus of that last roll stays in the tree rather than
  being carried. Verified live: highest carry seen across a full session is exactly 6 / 6.
- The hut's stock is now PHYSICAL. Client.GAME.Workers.WorkerHutController stacks clones of
  Assets.GAME.FX_Assets.Log (the same mesh the sawmill rides) beside the hut, 3 / 2 / 1, with the
  count scaling to how full the hut is - one log appears with the first deposit, six at capacity. The
  props are inert local scenery: anchored, non-colliding, non-query, and stripped of the sawmill's
  Highlight.
- Collecting now looks like every other interactable in the game instead of a bare number. The pad is
  a clone of the AUTHORED buy prompt (Assets.GAME.BuyPrompts.<PadSource>.Visual) - the same ground
  ring Decal and two-line billboard used to expand a plot - reading "Collect" / "N Logs". Restyling
  the buy prompt restyles this for free. The old FX_Assets.AmountLabel readout is gone.
- Two traps found while wiring it up, both worth knowing before cloning that asset again:
    1. The authored pad ships with its CanvasGroup at GroupTransparency 1, because buy prompts FADE
       IN and PlotExpansionController drives that. A straight clone is therefore a perfectly correct
       label that is completely invisible. The controller now fades it in itself (CollectPad.FadeSeconds).
    2. At the authored StudsOffset of 3 studs the label landed exactly on the workers' "0 / 6" carry
       counters - idle workers stand ON the collect pad - and neither could be read. CollectPad.LabelHeight
       lifts it clear above the hut roof.
- Pad and pile both appear only while the hut holds something. A ring reading "Collect 0 Logs" is an
  invitation to press something that does nothing.
- All tuning is in WorkerConfig.CollectPad and WorkerConfig.StorageProps - asset names, prop count,
  scale, spacing, stack offset, label height and text format.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.3.0  -  Hut Storage: Workers Carry, You Collect
Date: 2026-07-28
Collaborator: Marc
Agent: Opus 5

Edits:
- Replaces the per-hit payout shipped in v1.2.0. Workers now CARRY what they chop up to a per-level
  CarryCapacity, walk back to the hut, and deposit into hut storage; the player banks it by walking
  onto the hut collect pad. A FULL HUT STOPS EVERY WORKER until it is collected, which is the whole
  reason storage has a cap - without it there is never a reason to walk back.
- This turns the rig's Head.CountBBG billboard into the feature it was authored as. It shipped with
  the imported Timber 2 rig reading "0 / 6" and has been dead weight since v1.2.0; the server now
  writes it live (the rig is server-owned, so it replicates with no client code) and level 1's
  CarryCapacity is 6 specifically to match the text it already had.
- ResourceNodeService gained Options.Sink: a function called INSTEAD of GrantItem, covering both
  grant sites (the per-hit material and the fruit rolled on the felling swing). It is the only
  difference between a worker's swing and a player's - the roll, lucky double, fruit chance, state
  advance and regrow are still one implementation. Also stamps Options.Agent as LastChopAgent.
- Client fix that would otherwise be a lie: ResourceNodeController popped material icons into the
  local player on EVERY hit. With worker yield going to the hut, that claimed materials the player
  never received. MaterialPopEffect and FruitDropEffect are now skipped when LastChopAgent is
  "Worker". Everything else - tilt, hit sound, hit VFX, destroyed-state swap, destroy VFX - still
  plays, because that is feedback about the TREE, not about the payout.
- Overfill is accepted, never clamped: one swing rolls 1-3 logs and the lucky double can make that 6,
  so the felling hit routinely overshoots carry capacity. A deposit into a nearly-full hut banks what
  fits and the worker keeps the rest. Collect grants item by item and clears only what actually
  landed, so a stack-cap rejection leaves that material in the hut. Nothing the player earned is ever
  destroyed to keep a number tidy.
- New: Shared.CONFIG.World.WorkerConfig carry/storage/collect tuning, WorkerData.Stored (saved,
  replicated), Client.GAME.Workers.WorkerHutController (the "24 / 50" readout cloned from the
  authored FX_Assets.AmountLabel billboard, hidden while the hut is empty, plus the collect burst),
  and Communication.GAME.Workers.Collected. Collect is a polled walk-on pad using the same
  Visual+Hitbox contract as Processing and the Merchant, with a CollectRadius fallback so the hut is
  collectable before any pad is authored.
- NOT ProducerService: its Manual-claim producers are the same shape (accumulate to a Capacity, claim
  through a remote) but are time-cycle driven and single-reward; this is event-driven and
  multi-material.
- BUG FOUND AND FIXED WHILE TESTING: a worker walked off the island, its Humanoid died, its joints
  broke and its parts fell past FallenPartsDestroyHeight - leaving a Model that still existed with no
  Head and no root. Record.Model.Parent was still truthy, so the record stayed "Alive" forever,
  holding a worker slot and doing nothing. Observed live: one of two workers was a shell that never
  chopped once in 65s. IsRigHealthy now retires a lost rig (checked BEFORE the parts are destroyed)
  and the reconcile pass respawns it at the hut - verified by throwing a worker to y=-400 and watching
  a healthy replacement appear 1 second later. DestroyWorker banks its carry first, so falling in the
  sea costs time, not materials.
- Verified in play on the real hut tile with the player parked 57 studs away: carry climbed 0/6 ->
  6/6 (and 7/6 on an overfilling felling hit), deposits landed as storage 8 -> 14 -> 21 -> 27, and the
  player's Logs stayed frozen at 34 the entire time. The readout showed "7 / 50" over the hut; walking
  onto it banked exactly 7 Logs (16 -> 23), emptied storage and hid the readout. With the cap
  temporarily dropped to 8, both workers parked in "Full" - one still holding 6/6 it could not deposit
  - and resumed on their own within 3s of collecting. Regression: the player's own chopping still pays
  per hit and still stamps LastChopAgent = "".
- TESTING NOTE: WorkerConfig.DebugHutFallbackCoords = "0,0" resolves the hut to the CENTRE of the
  starter tile, which is where the player spawns - so the collect pad is permanently underfoot and
  storage is banked the instant it is deposited. Hut storage cannot be observed in that mode; buy the
  route to "1,2" to see it.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.2.2  -  Workers Show Up On Play
Date: 2026-07-28
Collaborator: Marc
Agent: Opus 5

Edits:
- Pressing Play showed no workers, and nothing was broken - the gates were all doing their job. This
  Studio place has no DataStore API access (console: StudioAccessToApisNotAllowed, "data will not be
  saved"), so every session resets the profile to PlotsUnlocked = {"0,0"} and WorkerData.Count = 0.
  No "1,2" tile means no hut means no workers, and Count 0 means nothing to spawn even with one.
  With no hire UI, the remotes were the ONLY way to produce a worker. v1.2.0 and v1.2.1 were both
  verified by driving those remotes by hand, which left a build that looks dead to anyone who just
  hits Play.
- Two TEMP flags in WorkerConfig, in the spirit of PlotExpansionConfig.FreePlotUnlocks:
      DebugStartingWorkers   = 2      -- free top-up to N workers on join; 0 = off
      DebugHutFallbackCoords = "0,0"  -- stand-in hut tile when HutCoords is not owned; "" = off
  WorkerUtils.GetHutTile falls back to the second, and SyncWorkers tops the count up to the first.
  Set them to 0 and "" and the shipping rules return exactly: hut required, hire remote required.
  They are the only thing bypassing the gate.
- Verified on a completely fresh Play with no remote calls, no plot buying and no chopping: two
  workers spawn on the starter tile and earned 10 Logs in 40s unattended. They idle a lot there -
  tile "0,0" has 2 trees against a 30s regrow, so two workers outpace the supply. Content limit, not
  an AI stall.
- REAL FIX, not code: enabling Game Settings -> Security -> Enable Studio Access to API Services
  makes plots and WorkerData persist between sessions, at which point both flags can go off and the
  one thing still unverified from v1.2.0 - restore-from-save on rejoin - becomes testable.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.2.1  -  Workers Actually Walk
Date: 2026-07-28
Collaborator: Marc
Agent: Opus 5

Edits:
- Fixed workers sliding around the island in their idle pose. The Walk track was loaded and wired
  from the rig's own Animations folder the whole time; the problem was the test for whether a worker
  is moving. WorkerService.UpdateLocomotion read Humanoid.MoveDirection, which is populated for a
  PLAYER's character but reads 0 for an NPC walked by Humanoid:MoveTo. Measured live: MoveDirection
  0.000 while the root was travelling 12 studs/sec. IsMoving was therefore never true and Idle never
  gave way.
- Movement is now measured by the rig's own horizontal speed (AssemblyLinearVelocity with Y dropped,
  so falling off a ledge does not read as walking), against WorkerConfig.MoveAnimationThreshold.
  MoveDirection is kept as a secondary signal rather than the only one. This also stays correct for
  anything that moves a rig later - pathfinding, knockback, a lift.
- Walk playback rate now follows real speed: Speed / WorkerConfig.WalkAnimationBaseSpeed (16, what
  the clip is authored for), clamped 0.5-2, so an upgraded worker steps faster instead of moonwalking
  at its level-5 WalkSpeed of 20.
- Locomotion moved off the 0.2s think tick onto RunService.Heartbeat, one connection per worker,
  disconnected in DestroyWorker. On the tick, every walk started with up to a fifth of a second of
  sliding before the legs caught up. The handler only reads a velocity and flips two tracks.
- Idle and Walk tracks are now explicitly forced Looped. The rig ships plain Animation instances and
  nothing guaranteed the imported clip kept its own loop flag; a walk cycle that plays once and stops
  is the same visual bug as no walk animation at all.
- Verified over 2400 sampled frames with 3 level-5 workers: 624 moving frames, 4 without the Walk
  track (single-frame transitions); 6567 stationary frames, 2 still playing Walk (the 0.15s fade
  out). Walk playback rate averaged 1.24 against the expected 20/16 = 1.25.
- NOTE for whoever styles workers next: the imported rig carries a leftover Timber 2 billboard at
  Worker.Head.CountBBG reading "0 / 6" with a tree icon - its old carry-capacity counter. Nothing in
  this build increments it, because the payout is per-hit and workers never carry anything, so it
  sits at 0/6 above every worker's head. Left in place pending a call on it.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.2.0  -  Worker Hut Backend
Date: 2026-07-28
Collaborator: Marc
Agent: Opus 5

Edits:
- New system: hired NPC lumberjacks. Own the "1,2" tile (the authored coolhouse hut), hire up to 4
  workers, and they walk your island chopping trees and feeding Logs into your inventory while you
  play. Backend only - no menu yet; the remotes and a FreeHiring test flag stand in for one.
- PAYOUT IS PER HIT, chosen over Timber 2's carry-back-and-deposit loop: each worker swing grants
  materials exactly like a player swing, so there is no hut storage, no collect interaction and no
  new UI surface.
- Workers do NOT implement chopping. ResourceNodeService's local TryChop body was extracted into
  ResolveChop(Player, Node, FromPosition, Options); TryChop is now the thin remote wrapper that
  passes the character root, and the new public ResourceNodeService.ChopNode is the entry point for
  agents that are not a character. One implementation of the material roll, the lucky double, the
  fruit-on-fell roll, the LastChop* stamps, state advance and regrow - not two.
- The per-chopper debounce is now keyed by Options.DebounceKey (the Player for a swing, the worker
  Model for a worker) instead of the Player, so a player and their own worker on the same tree stop
  eating each other's cooldown. The per-NODE ResourceHitLockUntil is untouched and still serializes
  every chopper on one tree.
- ZERO client changes needed: ResourceNodeController.AnimateHit reacts to ResourceState and never
  checks who chopped, so worker hits already render the tilt, hit sound, hit VFX, destroyed-state
  swap, destroy VFX and material pops. Verified in play.
- New Shared.GAME.Resources.ToolAttachUtils holds the Model-tool grip math lifted out of
  ResourceNodeService.EquipModelToHand, so the player character and the worker rigs weld an axe
  through one implementation. EquipModelToHand now delegates to it.
- New Server.GAME.Workers.WorkerService (new GAME category), Shared.GAME.Workers.WorkerUtils,
  Shared.CONFIG.World.WorkerConfig, and the WorkerData profile key ({ Count, Level }, replicated +
  force-synced). Remotes: Communication.GAME.Workers.HireWorker / UpgradeWorker (RemoteFunctions,
  pre-created via MCP). GameBootstrap starts WorkerService after ResourceNodeService.
- AI is one think loop per worker: Idle -> Walking -> Chopping -> Idle, nearest available node under
  the owner's Land, claimed so two workers never target one tree, straight Humanoid:MoveTo re-issued
  every 2s with a stuck/timeout check that abandons unreachable trees and cools them down. Idle
  workers walk home. No pathfinding - PathfindingService is still unused anywhere in this place.
- Every mutable value lives on the per-worker record. Timber 2's worker module keeps UpdateLocks /
  CollectDebounce / UpgradeDebounce at MODULE scope, so they are shared by every player on the
  server; that bug was deliberately not ported.
- Rigs are parented to workspace.GAME.Plots.<Player>.Workers, never into a Land tile (tiles are
  static authored geometry that gets anchored and serialized), and their network ownership is forced
  to the server so their walk does not depend on whoever is standing nearest.
- Fallback spawn point fixed during testing: raycasting down at the tile centre put workers on the
  HUT ROOF, because the topmost hit at the middle of a tile with a building on it IS the building.
  WorkerUtils.ResolveSpawnCFrame now ring-tests candidate points and accepts a hit only within
  WorkerConfig.OpenGroundRise of the tile floor - the same "structures are not ground" rule the buy
  pads use. Authoring a "WorkerSpawn" part in the 1,2 tile still overrides it and is recommended.
- Verified in play mode. Hire before owning 1,2 returns HutNotOwned; after buying it a rig spawns at
  the hut, armed with the Axe, and cycles Idle -> Walking -> Chopping. With the player parked and not
  chopping, one level-1 worker earned 22 Logs in 35s and three earned 23 in 30s (the 4-tile test
  island only has 4 trees, so extra workers idle on regrow - content, not a bug). Hire caps at 4
  (WorkerLimitReached) and upgrade at level 5 (MaxLevelReached), with WalkSpeed changing on the LIVE
  rig (12 -> 14 -> 20), not just in saved data. Server-side animation check shows Idle playing with
  WorkerSwing layered on each chop. 20 samples found zero double-claimed trees. Post-fix spawns sit
  4 studs above the tile floor; the hut roof is 20.6 studs up.
- NOT verified: restore-from-save on rejoin. This Studio session has no DataStore API access, so
  plots and WorkerData reset every play - the restore path (SyncWorkers on PlotLoaded) is the same
  code the hire flow exercises, but it has not been seen end to end.
- Deliberately not built: hire/upgrade UI, mining workers (Stone interaction is still TBD), the other
  five rigs in Assets.GAME.Workers, offline production, carry-back hauling, pathfinding.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.1.6  -  Buy Pads Stop Climbing Buildings
Date: 2026-07-27
Collaborator: Marc
Agent: Opus 5

Edits:
- Fixed buy pads spawning on top of structures - the Mystery Shop pad being the one that got noticed,
  plus -3,5 and -1,2. Regression from the ramp fix (v0.8.4), which added BuyPromptGroundNames as ONE
  global list of part names exempt from BuyPromptMaxGroundRise. The list contained "Part" and
  "Union": Roblox's default names, which half the authored props still carry. So any building with a
  default-named part was exempt from the rise cutoff and captured the pad on its roof.
- PlotExpansionConfig.BuyPromptGroundNames is now keyed BY COORD. Only tiles that actually author
  walkable raised ground get an exemption, and only for the names that tile needs:
      ["0,5"] = { "Part", "Union" }
      ["3,2"] = { "Part", "Union", "Meshes/stonepath9wad" }   -- plateau + the stone ramp
      ["4,8"] = { "Part", "Union" }
      ["4,9"] = { "Part", "Union" }
  "-3,5" and "-1,2" carry the same 14x12x30 blockout but use it as a BUILDING, so they are out.
  A tile with no entry gets no exemption, which is the safe default: worst case is one pad buried
  under authored ground on one tile, not pads on rooftops island-wide.
- Client.GAME.World.PlotExpansionController.BuildGroundParts resolves the list per tile via
  Land.Name (the coord - the same key RefreshPads and LandFolder already use) instead of reading a
  global array. One line; everything downstream is unchanged.
- Also de-fanged for free: the old global list exempted structure parts named "Part" on 2,4 (inside
  Meshes/GOLDEN_WELL3_Cylinder), 1,9 (under Cauldron, 13.4 studs up), 1,2 and 0,4. None had a pad on
  them yet; all four were one authoring nudge from the same bug.
- Verified two ways. Static: simulated BuildGroundParts + the four pad rays against every authored
  tile - 8 pads sat above the cutoff before, 5 after, and all 5 are on the ramp tiles. Live: parented
  client-side clones of the authored tiles into the local Land folder so the real ChildAdded ->
  SetupBuyPrompts path ran, then measured each pad against its tile floor. -3,5 and -1,2 went from
  ~13 studs to 1.08 on all four pads; 3,4 reads 1.08-2.93; the ramp tiles still place one pad at
  9.4-11.2 as intended. Screenshots confirm no pad on the Mystery Shop roof.
- Known gap, not fixed here: a pad whose XZ lands inside a building footprint now sits on the ground
  UNDER that building rather than on its roof. That is the correct behaviour for this system but can
  read as buried - 3,4's -Y pad is inside the shop's 19x14 footprint. It belongs to authoring (move
  the pad or the structure), not to the ground classification.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.1.5  -  Chopped Trees Collide Like They Look
Date: 2026-07-27
Collaborator: Marc
Agent: Opus 5

Edits:
- Fixed collision not following the chop stages. The authored full tree was hidden with
  LocalTransparencyModifier and nothing else, so at states 1-3 an invisible, full-size, fully solid
  tree was still standing: players could jump onto a tree that had been chopped down to a stump and
  hover in mid-air where the canopy used to be.
- Client.GAME.Resources.ResourceNodeController now captures CanCollide/CanQuery/CanTouch alongside
  LocalTransparencyModifier for every authored part and takes them down when the model is hidden.
  They are restored from the CAPTURED values, not assumed true, so parts authored as non-colliding
  (foliage) stay non-colliding through a full chop/regrow cycle. CanQuery is included so the camera
  and raycasts agree with what is drawn.
- The other half of the same bug: destroyed-state clones were forced CanCollide/CanQuery = false, so
  the visible stump had no collision at all - you walked straight through it. Clones now keep their
  template's authored collision (all Wood DestroyedStates parts are authored solid). CanTouch stays
  forced off: they are local visual clones and must never fire Touched handlers that belong to the
  real, server-owned node.
- The clone's "Holder" part is now always made inert. It is the alignment marker every state model is
  built around, not geometry; left solid it would put a 1x1 plate at the node's reference frame, and
  on a node whose reference part is not at the base that plate floats.
- Verified in play mode on Plots.<player>.Land.0,0.Tree3: felled to state 3, dropped from canopy
  height beside the stump and landed on the ground plane (previously caught mid-air); dropped onto
  the stump and landed on _State3's trunk mesh. After regrow, TREE_BARK returned to CanCollide=true
  and the authored non-colliding foliage part stayed false.
- Server-side collision is unchanged: this is a client visual/physics concern and the server never
  hid the model to begin with. Worth knowing if server-side NPC pathfinding is added later - the
  server still sees every tree as full.
- Not fixed here (pre-existing, logged for follow-up): each node renders TWO identical, exactly
  co-located destroyed-state clones under one _ResourceVisual folder, so two runtimes are being
  built per node. Harmless in play (same geometry, same position) but it doubles the parts.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.1.4  -  Bomb Polish: Lingering Orb, Radius, Shake, Float Height
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Fixed the ambient sparkle hanging in the air after detonation. PlayExplosion hid every BasePart and
  disabled Highlights, but the ambient orb's ParticleEmitters and Trail are not part of the explosion
  part, so they kept emitting over the blast and lingered after the bomb was gone. The orb is now
  explicitly silenced (emitters AND Trail) and destroyed the moment the bomb goes off.
- BlastRadius 40 -> 18 studs. 40 reached well past a single 30 stud tile and levelled most of the
  island in one go: the densest cluster paid 132 logs. At 18 it catches 4 trees at best and about 2-3
  typically, so roughly 31-48 logs - a good find rather than a whole session's income.
- Added camera shake on detonation: 0.7 studs decaying to nothing over 0.35s. Applied as an additive
  offset in RenderStepped AFTER the default camera has positioned itself, so it layers on top rather
  than fighting for control, and because it decays to zero the camera always returns exactly where it
  was. Nothing like this existed before - RIVET's ShakeOnHover is a UI element effect, not a camera one.
- The shake honours RIVET's existing "CameraShake" player setting, so anyone who has turned it off in
  their settings is left alone. A cosmetic flourish should not override an accessibility preference.
- Fixed the bomb clipping through the ground while hovering. The server seats the model with its base
  ON the surface, so bobbing around that point buried it for half of every cycle. New HoverBaseStuds
  (2.2) lifts the client-side resting pivot, leaving the lowest point of the bob 1.6 studs clear of
  the ground.
- Test mode is still active (SpawnChance 1.0, roll every 10s).
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.1.3  -  Bomb Presence: Axe, Hover, Sparkle, Size
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- The axe now equips on approach. ToolEquipController.GetDesiredTool considers spawned props with a
  Tool set alongside resource nodes, so walking up to a bomb arms you exactly like walking up to a
  tree. Only the local player's own un-detonated spawns count. Bomb.PopRange 12 -> 10, under the
  13 stud equip range, so the axe is in hand three studs before the bomb can actually be set off.
- The bomb now hovers and spins. Driven from ONE shared Heartbeat in ItemSpawnController rather than a
  task per item, so several spawns cannot compete for frame budget. The rest pivot is captured once at
  spawn and every frame is measured from it, so the bob cannot drift from its own output. Client-only
  motion; the server's placement stays the authoritative position for both range checks.
- Ambient sparkle attached to the bomb while it waits to be found, centred on the model and made
  invisible so only its particles show - same approach as the fruit orb. Positioned BEFORE parenting,
  since PivotTo is rigid and any offset would be carried for the item's whole life.
- Bomb scaled to 0.75.
- SCALE BUG CAUGHT IN VERIFICATION: Model:ScaleTo sets an ABSOLUTE scale, not a multiplier. This bomb
  ships authored at scale 0.147, so passing 0.75 straight in scaled it UP roughly fivefold - from 5.3
  studs wide to 26.9. Now multiplies by the model's current scale, giving the intended 5.29 -> 3.97.
  Worth remembering for any future scaled asset.
- PLACEHOLDERS: both the spawn burst (Expand) and the ambient sparkle (MagicOrb) point at existing
  assets because the place has no dedicated star effect. Each is one config line to swap.
- Test mode is still active (SpawnChance 1.0, roll every 10s).
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.1.2  -  Fix Bombs Never Spawning
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Bombs never appeared. ItemSpawnService.FindSpawnPoint looked for tile Models among the plot's DIRECT
  children, but a player plot is { Origin (Part), Owner (ObjectValue), Land (Folder) } and every coord
  Model hangs off Land. So the tile list was always empty, FindSpawnPoint always returned nil, and
  nothing ever spawned.
- The merchant and processing stations were unaffected because they resolve with GetDescendants(),
  which does not care how deep the tile sits. Mine walked one level and missed everything.
- Fixed to resolve Plot.Land and iterate that. Verified by building a plot with the real runtime shape
  in Edit mode and running the placement logic against it: 10 out of 10 attempts now find a spot, and
  the bomb seats with its base on the ground surface.
- Also hardened the placement randomiser: math.random requires INTEGER bounds, and the tile half-size
  was being multiplied by 100 without flooring. A tile whose half-size had a fraction would have
  thrown, and since SpawnItem is called inside a pcall the error would have been swallowed silently -
  exactly the same invisible-failure shape as the bug above.
- Test mode is still active (SpawnChance 1.0, roll every 10s), so a bomb should now appear about 10
  seconds after joining.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.1.1  -  Bomb Spawn Test Mode
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- TEMPORARY, for testing: ItemSpawnConfig.SpawnChance 0.12 -> 1.0 and RollIntervalSeconds 45 -> 10,
  so a bomb appears about 10 seconds after joining instead of once every 6 minutes.
- MaxActivePerPlayer stays at 1, so it is still one at a time - a fresh bomb appears roughly 10s
  after popping the last one rather than the island filling up.
- A TEST MODE warning block is left in the config above the values, so this cannot ship unnoticed.
  Restore SpawnChance = 0.12 and RollIntervalSeconds = 45 when testing is done.
- For reference while testing: the densest 40 stud cluster on the current island is 11 trees, which
  would pay about 132 logs from a single bomb at the x2 multiplier.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.1.0  -  Item Spawns: The Bomb
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- First of the rare props that appear on plots the player owns. A Bomb spawns occasionally with a
  particle burst; chopping it detonates it, felling every tree in a 40 stud radius and paying double
  what chopping those trees by hand would have.
- Rarity: one roll per player every 45s at 12%, so roughly one bomb every 6 minutes, capped at one
  active at a time and despawning after 3 minutes if ignored. Meant to be a surprise, not scenery.
- New Shared.CONFIG.World.ItemSpawnConfig holds the rate, cap, placement rules and a weighted Items
  table, so a second prop is a config entry rather than new code.
- New Server.GAME.ItemSpawns.ItemSpawnService. Picks a random point on a tile the player actually
  owns, retrying up to 12 times and rejecting any spot within 8 studs of a resource node so a bomb
  never spawns buried inside a tree. Tags the model and stamps SpawnOwner.
- New Client.GAME.ItemSpawns.ItemSpawnController. Plays the spawn burst, fires the pop request while
  the player holds the chop input near one of their own spawns, and plays the explosion.
- CHOPPING IT NEEDS NO NEW CONTROL: the controller listens to the same InputService hold that drives
  chopping, so swinging at a bomb just works. No changes to the chop path.
- New public ResourceNodeService.FellNodesInRadius. Routed through the same runtime state and regrow
  machinery as a normal chop rather than poking attributes directly, so blasted trees get correct
  destroyed-state visuals, correct regrow timing, and no client/server desync. It pays for the hits
  that were skipped, so a blast is worth a full tree times the multiplier: 12 logs per tree instead of
  6, or about 96 logs from a bomb with 8 trees in range.
- Server owns everything: what spawns, where, who owns it, whether a pop is legitimate (ownership,
  not-already-exploded, and range are all re-checked), and the payout. The client grants nothing.
- Detonation sets an "Exploded" attribute rather than firing a VFX remote, and the server leaves the
  model in place for a couple of seconds afterwards - the explosion emitters live INSIDE the bomb, so
  removing it immediately would take the effect with it.
- The Exploded flag is set BEFORE anything else in the pop handler, so two requests in the same frame
  cannot double-detonate and pay twice.
- PLACEHOLDER: Alex asked for star particles on spawn. There is no star asset in the place, so
  SpawnVfxName points at FX_Assets.Expand for now - one config line to swap once a star effect is
  imported.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.0.1  -  Processing Pad Burst Config
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Alex asked for the FX_Assets.Expand particles on the sawmill's station pad. Found this ALREADY
  IMPLEMENTED by a parallel session: ProcessingController has ResolveStationPad and PlayPadVfx, and
  PlayPadVfx is already called from the Processed handler alongside PlaySawSound and PulseSawmill.
  Nothing was rebuilt.
- What WAS missing: every config key it reads. PadVfxFolderName, PadVfxName, PadVfxSeconds and
  PadVfxHeight did not exist in ProcessingConfig, so the burst only worked at all because of the
  hardcoded `or "FX_Assets"` / `or "Expand"` fallbacks in the function. It fired, but nothing about it
  could be tuned and its behaviour was invisible from config.
- Added the four keys with the same values the fallbacks were using, matching the equivalent block on
  the buy pad (PlotExpansionConfig.ExpandVfx*). Behaviour is unchanged; it is now tunable and
  discoverable.
- Verified end to end: the asset resolves as an Attachment with 3 emitters, the pad resolves to
  0,1.VisualProcess (ResolveStationPad matches on name AND IsA BasePart, so it takes the pad rather
  than the Hitbox child), cleanup lands at 1.00s, and both pads use the same Expand asset.
- Naming note for the record: the sawmill PROCESSES logs into planks. Selling happens at the merchant
  on 0,-1. This change is on the processing station.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 1.0.0  -  Merchant Menu Survives Respawn
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- The merchant menu still would not open after v0.9.9. Rebinding was not enough: the real blocker is
  in RIVET.
- MenuController.OpenUI returns early unless the menu is in its OriginalMenuPositions table. That
  table is filled ONCE in MenuController.Start, behind an IsStarted guard, and is keyed by INSTANCE.
  RivetUI has ResetOnSpawn = true, so every respawn destroys and re-clones every menu instance while
  the table keeps pointing at the dead ones and is never rebuilt. After a single death NO RIVET menu
  can be opened - the merchant was just the one being used.
- Not patched in RIVET, per AGENT_RULES_GAME. Sidestepped GAME-side instead: MerchantMenu moved from
  RivetUI.Menus to GameUI, which has ResetOnSpawn = false and therefore survives death intact, and
  MerchantController now does its own open/close slide rather than going through MenuController.
- The menu is self-contained (its own UICorner, UIStroke, UIPadding and aspect constraint), so moving
  it changed nothing about how it looks. MenuController.Buttonize is still used for the buttons - it
  needs no registration.
- RestPosition is captured once at bind time so the slide always returns to the authored spot, and
  CloseMenu re-checks IsOpen before hiding so reopening mid-close cannot hide the menu out from under
  itself.
- CAUGHT BEFORE SHIPPING: the new slide used TweenService, which this module had never required. Lua
  compiles that fine - it would have been a nil global and errored on the first open, exactly the
  failure being fixed. Added the require and swept the module for any other service used but not
  required (none).
- STILL OPEN, needs Alex's call: the RIVET bug itself. Every other menu (PersonalUpgrades, the
  examples, anything added later) is still unopenable after a respawn. Smallest patch would be to
  re-run MenuController's menu registration when a new RivetUI appears, the same way its
  TopBarController already rebinds the wallet bar. That is framework code, so it was NOT changed.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.9.9  -  Fix UI Breaking On Respawn
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Dying or resetting broke most of the UI. Cause: RivetUI has ResetOnSpawn = true, so the entire
  ScreenGui is DESTROYED and re-cloned on every respawn. Any controller that resolved something out
  of it once at startup was left holding a dead instance.
- This is not a RIVET bug - it is deliberate, and RIVET's own TopBarController already handles it by
  listening on PlayerGui.ChildAdded for a new "RivetUI" and re-running its wallet bar setup. The GAME
  controllers simply never followed that pattern. RivetUI's ResetOnSpawn was left alone.
- MerchantController: setup moved into a re-runnable BindMenu, re-run when a fresh RivetUI appears.
  Previously WireFooter and WireClose ran once, so after a respawn the menu still opened but was
  completely dead - SELL, SELL ALL and Close had no handlers, and KeepCellsSquare had not run so the
  grid cells were back to zero height and every slot invisible. BindMenu also clears the cached menu,
  slots, selection and open state so nothing carries over from the destroyed instance.
- MaterialBarController: bindings moved into a re-runnable BindAll. Previously the Cash, Logs and
  Planks rows bound once and silently froze on whatever they read at the moment of death, because
  their Apply closures held labels that no longer existed.
- BindAll now tracks its connections and disconnects them before rebinding. Without that every
  respawn would stack another full set of listeners on the same signals, all writing to dead labels.
- Both rebinds are task.defer'd so the new GUI's children have finished replicating before anything
  is resolved out of it.
- Unaffected and checked: GameUI has ResetOnSpawn = false, so the plot-unlock and material-unlock
  banners survive a respawn, and both controllers re-resolve their banner on every call anyway.
  ToolEquipController and ToolAnimator already handle CharacterAdded.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.9.8  -  Fix Phantom Second Fruit
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Alex reported two fruits coming out of a tree. Only one ever dropped - the second object was the
  MagicOrb flying alongside it.
- Cause: BuildFruit cloned the orb but never positioned it. The pickup is moved with Model:PivotTo,
  which treats the model as a RIGID BODY, so whatever offset the orb had from the fruit at clone time
  is preserved for the entire flight. Cloned straight out of the Assets folder it inherited the gap
  between the two assets sitting side by side there: 2.19 studs for Apple, 0.74 for Banana, 2.36 for
  Coconut. The orb's particles and trail then travelled a couple of studs away from the fruit, reading
  as a second pickup.
- Fixed by setting Orb.CFrame = Fruit.CFrame before parenting it into the model, so the offset is
  zero and the orb is genuinely centred on the fruit as intended. Verified the offset stays at 0.0000
  studs through a PivotTo move.
- Verified the drop itself was never doubled: one FruitDropEffect.Play call site, one GrantItem, one
  LastChopFruit stamp, one AnimateHit spawn, no duplicate tags in the tag list and no node carrying
  two ResourceNode_ tags.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.9.7  -  Fruit Priced By Rarity
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Banana 9 -> 20 Cash, Coconut 9 -> 50 Cash. Apple stays at 9. Rarer fruit now pays better, so a
  coconut reads as a real find rather than another apple.
- Per 100 trees felled the three are worth roughly the same in total - Apple $27, Banana $30,
  Coconut $25 - so no single fruit dominates income; the difference is purely how it FEELS to find
  one. That is a reasonable place to sit until fruit has a use beyond selling.
- Fruit adds about 5% on top of milling a tree ($0.82 average per tree against $18 of planks), so it
  stays a pleasant bonus rather than a reason to skip the sawmill.
- Config-only change; no code touched.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.9.6  -  Fruit Icons + Sellable At 3x Planks
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Added Alex's icons to the ItemCatalog fruit entries: Apple 109711003300500,
  Banana 104204562032841, Coconut 70634006280285.
- Fruits are now sellable at 9 Cash each, 3x a plank. Added to MerchantConfig.SellPrices, which is
  the only gate on what the merchant will buy.
- No wallet-bar row for them, as requested. Rows are explicit entries in
  MaterialBarController.TrackedItems (still just Logs and Planks), so adding something to SellPrices
  does NOT create a bottom-left counter. Verified the authored bar is still Cash / Logs / Planks only.
- Nothing else was needed for them to appear in the sell menu: merchant slots are built from
  SellPrices, take their icon from the item's ItemCatalog Image, and only appear for materials the
  player actually holds. So a fruit slot appears the moment one is picked up and disappears when sold.
- Confirmed picking up a fruit does NOT fire the NEW MATERIAL banner - MaterialsUnlocked is written
  only by ProcessingService, and fruit is granted by ResourceNodeService.
- BALANCE NOTE: all three fruits sell for the same 9 despite very different drop rates (roughly 1 in
  34 trees for an apple vs 1 in 200 for a coconut). Per Alex, 3x planks across the board for now.
  Pricing by rarity later would make coconuts feel worth finding.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.9.5  -  Rare Fruit Drops
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Felling a tree now has a 5% chance to drop a fruit. It arcs out of the tree, hovers and spins just
  above the ground, then homes into the player and vanishes with the Upgrade_2 sound.
- Weighted rarity, relative rather than percentage-based so a fourth fruit can be added without
  rebalancing the others: Apple 60, Banana 30, Coconut 10. Verified over 200,000 simulated fells -
  4.97% drop rate, and roughly 1 apple per 34 trees, 1 banana per 67, 1 coconut per 200.
- SERVER rolls, grants and stamps "LastChopFruit" on the node, alongside LastChopAmount and
  LastChopBonus. The client only renders the pickup, so the fruit is already in the inventory before
  it visually reaches the player: walking away still leaves you with it, there is no collect remote,
  and nothing about the drop is client-decided.
- New Client.GAME.Resources.FruitDropEffect. The fruit and its orb live in one Model moved by PivotTo,
  so the orb's three emitters and its Trail follow the fruit without per-frame updates of their own.
  Three phases share one clock - arc, hover with a sine bob, then an eased magnet lerped against the
  CURRENT root position so it tracks a moving player rather than flying at where they used to be.
- The MagicOrb clone is made transparent so only its particles and trail show, centred on the fruit.
- New ResourceNodeCatalog.FruitDrop config holds the chance, weights, asset names and every timing.
- Added Apple / Banana / Coconut to ItemCatalog as Materials (Common / Uncommon / Rare) so the grant
  has somewhere to land. They have NO Image yet, so they would show an iconless unlock banner - worth
  adding icons before they are shown anywhere in UI.
- Renamed the apple mesh from its raw import name "Meshes/apple5 (1)" to "Apple" so the config key
  matches the asset.
- BUG CAUGHT IN REVIEW: the drop check first used Runtime.State >= MaxState, but the state advance
  happens further down in TryChop, so Runtime.State was still the previous value and fruit would never
  have dropped. Corrected to (CurrentState + 1) >= MaxState.
- Fruits are not sellable and have no use yet - they are collectibles until something consumes them.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.9.4  -  Fix Unanchored Buy Pads (regression from 0.9.2)
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Expanding was completely broken by v0.9.2. My fault: when copying Alex's restyled Visual onto the
  four pads I set Anchored = false on the clones.
- There are NO welds or joints anywhere in BuyPrompts - every part is held in place purely by being
  anchored. So an unanchored Visual looks fine sitting in ReplicatedStorage and falls through the
  world the instant the model is cloned onto a plot, taking the decal and the price billboard with it.
- Restored on all four pads: Anchored = true, CanCollide = false, CanQuery = true (matching the pad
  parts; ground raycasts exclude BuyPrompts by name anyway), CanTouch = false (the Touched handler
  lives on the PAD, not the Visual), Massless = true.
- Verified nothing unanchored remains anywhere in BuyPrompts, and that all four pads still resolve the
  full contract: Visual, Decal, BillboardGui, CanvasGroup, Price, Price.UIGradient.
- Alex's styling is untouched - fonts, strokes, decal, gradients and the resting state are all as
  authored.
- The v0.9.3 particle burst on purchase is unaffected and still wired.
- LESSON: when replacing an authored part, copy its physical properties across rather than setting
  them from scratch. Anchoring in particular is invisible in ReplicatedStorage and only fails once
  the asset reaches the world.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.9.3  -  Expand Pad Particle Burst
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Buying a plot now bursts the FX_Assets.Expand particles on the pad you stepped on.
- New PlotExpansionController.PlayExpandVfx. The asset is an ATTACHMENT, which cannot exist in the
  world on its own, so the clone is parented to a throwaway anchored holder part positioned at the
  pad's Visual. The holder is forced inert (no collision, query, touch or shadow) so it cannot
  interfere with pad raycasts or the player.
- Its three emitters ship Enabled = false, so the clone forces them on for ExpandVfxSeconds then off.
  Cleanup is at 1.00s (0.15 burst + 0.60 longest lifetime + margin) so no particle is cut mid-flight.
  Emitters are found by class, so editing the asset needs no code change.
- New config: ExpandVfxFolderName, ExpandVfxName, ExpandVfxSeconds (0.15), ExpandVfxHeight (0.5).
- Fires immediately after the BuyPlot remote rather than after the sound's 0.1s wait, so the pad
  reacts on the same frame the player steps on it.
- Only fires inside the affordable branch, so a pad you cannot afford still shows the toast and stays
  visually quiet - the burst reads as confirmation, not as feedback for a rejected purchase.
- WATCH: at rate 35 a 0.15s window emits roughly 5 particles per emitter. If the burst reads as thin,
  raise the rate in the asset rather than lengthening the window, or switch to Emit(n) for an exact
  count independent of duration - the same tradeoff noted for the chop VFX in v0.4.7.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.9.2  -  Restyled Buy Pads
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Alex restyled the expand pad. Brought one pad out to workspace to edit (the authored pads sit fully
  hidden, so editing them in place means working blind), then copied the finished Visual over all four
  pads in Assets.GAME.BuyPrompts. Each pad keeps its own local placement rather than inheriting the
  preview's world position.
- Restored the authored resting state on the template: decal visible, CanvasGroup transparent, price
  text a neutral placeholder. The pad is snapped hidden at setup anyway (v0.5.4), but the template
  should not ship mid-preview.
- TWO HARDCODED VALUES would have silently overridden the restyle, both fixed:
- ShowPad tweened Visual.Size to a literal Vector3.new(4, 0.001, 4). SnapPadHidden now records the
  authored size as an attribute before shrinking the pad, and ShowPad grows back to that, so resizing
  the pad in the asset actually takes effect. The current size happens to match 4x4, so this changes
  nothing today - it stops the next resize being silently reverted.
- RefreshPads overwrites Price.UIGradient.Color on every refresh, so Alex's brighter green would have
  been replaced by the code's duller one. GreenSequence updated to the edited colours
  (10,202,0 -> 157,255,0). GreySequence, the unaffordable state, is unchanged.
- Only Price.UIGradient's COLOUR is driven by code; its rotation and the Expand label's own gradient
  are untouched, so those edits survive as authored.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.9.1  -  Merchant Plot Unlock
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Added "0,-1" to PlotExpansionConfig.NotablePlots as { Name = "Merchant",
  Icon = rbxassetid://123628937688417 }, so buying the merchant plot announces itself exactly like the
  sawmill: icon, UNLOCKED / Merchant, star burst, bubbly pop and the AreaUnlock sound.
- Config-only. No code was written or changed - the v0.7.2 banner already reads NotablePlots by coord,
  which is what that table was for. Adding future stations stays a one-line change.
- Verified 0,-1 exists, carries the merchant station (Visual + HITBOX), and is a priced plot
  (15 Logs + 5 Planks) rather than a free one, so the unlock is a real moment.
- Inherits everything shared: the 0.85s hold that keeps the cue off the Expand sound, and the
  BannerQueue slot at PlotUnlock priority, so it cannot collide with a material unlock.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.9.0  -  Align Chop Impact To The Swing (EXPERIMENT - easy revert)
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Trying one fix for chopping feeling subtly off, with a single config value to back it out.
- Diagnosis: the swing plays INSTANTLY on input (client-side), but the entire reaction - tilt, chop
  sound, chips, state swap, log pops - waits for the server round trip. So the tree reacted at
  whatever the player's ping happened to be, typically 30-150ms after the swing STARTED, which is
  earlier than the contact frame of the swing animation. The tree was reacting before the axe reached
  it, and the offset drifted with ping so it never felt consistent.
- New Settings.ImpactAlignSeconds (0.18): AnimateHit now holds the reaction until that long after the
  swing that caused it, so impact lands at the same point in the animation regardless of ping.
- Only ever DELAYS toward the contact frame. If the round trip already took longer than the window,
  nothing is added and the reaction plays immediately, so high-ping players are never made worse.
- TryChop stamps Runtime.LastSwingClock for LOCAL swings only, so another player's chop still reacts
  immediately on confirm - there is no local animation to line it up with.
- The wait sits before every visual, re-checks TransitionId afterwards so a regrow or a newer hit
  cannot be overwritten by a stale one, and is bounded to one alignment window so a stale clock cannot
  cause a long stall. AnimateHit is already task.spawn'd, so yielding is safe.
- 0.18 is a GUESS at the swing animation's contact frame - it cannot be measured from the asset
  without playing it. If impact now feels late, lower it; if the tree still reacts before the axe
  arrives, raise it.
- TO REVERT: set Settings.ImpactAlignSeconds = 0. That restores the previous behaviour exactly; no
  code needs removing.
- NOT done, still on the table if this is not enough: exact-count Emit() for the impact chips (they
  are only ~2-3 particles today), camera shake and hit-stop on impact, driving the swing cadence from
  the animation's real length instead of a hardcoded 0.45, and softening the state swaps.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.8.9  -  Fix Chop Delay On Owned Plots (Streaming)
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Alex reported trees sometimes taking a moment before they could be chopped, usually on a plot that
  had been there a while. Root cause is StreamingEnabled interacting with two attributes that have
  different owners.
- "JustBought" is set by the SERVER on purchase and is never cleared. "Tweening" is set by the CLIENT
  around the rise animation, so it does NOT survive a stream-out. Walk away from an owned plot and
  back, and the tile streams in with JustBought = true but Tweening gone.
- ResourceNodeUtils.WaitForOwningTileSettled blocked node registration while Tweening was `~= false`,
  which treats a MISSING attribute as "still tweening" - so every tree on that tile waited the full 5
  second deadline before it could be chopped. That is the delay.
- Fixed on both sides.
- PlotExpansionController: new HandleLandArrived runs for every tile that appears and ALWAYS ends with
  Tweening set - true synchronously before the rise is spawned, or false immediately when there is no
  rise to wait for. No tile can now arrive with the attribute missing.
- ResourceNodeUtils.WaitForOwningTileSettled now waits only while Tweening == true, so a missing
  attribute means "not tweening" rather than "wait 5 seconds". Registering during a rise is harmless
  anyway: since v0.3.14 the real tile sits at its server-final pivot for the whole animation and only
  a clone moves, so the pivot captured at registration is correct either way.
- ALSO FIXED, found while tracing this: the ChildAdded handler replayed the rise tween AND re-fired
  the unlock banner every time a bought tile streamed back in, because JustBought is permanent. New
  AnimatedPlots set keyed by coord makes the rise and the announcement once-per-session.
- RIVET framework code was not modified. ResourceNodeUtils is GAME code (Shared.GAME.Resources).
]=]

--[=[
VERSION 0.8.8  -  Authored "+N" Amount Label
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- The "+N" collection label is now an authored asset (Assets.GAME.FX_Assets.AmountLabel, styled by
  Alex) instead of a TextLabel built in code. ShowAmountLabel clones it and writes only the number, so
  restyling it needs no code change.
- The preview was seeded from the CURRENT live values rather than a fresh guess, so Alex was editing
  exactly what was already on screen. His version keeps the 2.2 x 1.1 billboard but moves to GothamSSm
  with a UIGradient and a thicker dark stroke.
- Structure matches BonusLabel (Billboard > Label), so both floating popups are authored the same way
  and resolve through the same lookup shape.
- Split of ownership: the ASSET owns the look (size, font, colour, gradient, stroke), CONFIG owns the
  motion and text. AmountLabel config is now { Enabled, AssetFolder, AssetName, LabelFormat,
  RiseStuds, Seconds }; the old Size and Color keys are gone, since the asset supplies both.
- LabelFormat ("+%d") makes the prefix configurable rather than hardcoded in the concatenation.
- The UIStroke fades with the text, so no outline is left hanging once the text has gone - the same
  bug that hit the unlock banner in v0.5.3.
- The workspace preview part was MOVED into FX_Assets rather than copied, so no stray editing copy is
  left in the place file.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.8.7  -  Banner Queue: Never Two At Once
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Alex restyled MaterialUnlockBanner; verified its contract still resolves (Content, Icon, Title,
  Material) and put it back to hidden.
- Alex was right to suspect a collision. The material-unlock banner fires when a material is obtained
  for the first time (processing a log into planks), and the plot-unlock banner fires on buying a
  notable plot. Those are different moments, but buying the sawmill plot and immediately stepping onto
  the station is enough to overlap them - and both banners are anchored top-centre, 0.05 and 0.06,
  so they would have drawn on top of each other.
- New Client.GAME.UI.BannerQueue, a small client-side queue that runs announcement banners one at a
  time. This adds a UI category to the GAME folder scaffolding, alongside World / Inventory /
  Resources / Processing / Merchant, for client UI shared across systems.
- Ordering is by priority, PlotUnlock = 1 before MaterialUnlock = 2, so when both are pending the plot
  unlock is always seen first. Equal priorities keep insertion order via a sequence tiebreak, since
  table.sort is not stable.
- A running banner is never preempted; a newcomer waits. Cutting an announcement short to show another
  reads worse than a short wait. A 0.35s gap separates them so they do not look like one swapping
  into the other. Each slot is its own hold time plus its 0.45s fade.
- Entry.Show is pcalled, so a broken banner cannot wedge the queue and silence every later
  announcement.
- The plot banner's UnlockBannerDelay is applied BEFORE queueing rather than inside the slot, so the
  queue is not held open while waiting for the Expand sound to finish.
- Fixed ProcessingController not hiding its banner at Start, unlike PlotExpansionController. The
  banner is left visible in StarterGui during design work, so without this a design session leaked
  straight into play as a permanently visible banner.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.8.6  -  Slightly Bigger Flying Icons
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- MaterialPop.IconSize 0.8 -> 1.0 studs, making the flying logs, planks and money icons 25% larger.
- One value covers all three: logs and planks go through MaterialPopEffect.Play, money through
  PlayImage, and both route into RunOnePop which sizes the billboard from Config.IconSize.
- Sits between the two sizes already rejected - 1.6 as authored read too big (halved in v0.4.1), 0.8
  as too small - and is still 38% under 1.6.
- Config-only change; no code touched. Count, spread, stagger, arc height and timings are unchanged,
  as are the "+N" amount label and the 2X bonus label, which have their own sizes.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.8.5  -  Fix The Cash Counter
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- The Cash row in the WalletBar never updated. It sat on the authored placeholder "$123,456,789"
  forever, so the money counter was decorative rather than accurate.
- Cause is in RIVET, not GAME code. TopBarController.FindWalletLabel resolves labels with a
  NON-recursive ClampingFrame:FindFirstChild("Cash"), which expects the label to be a DIRECT child of
  ClampingFrame. This game's bar nests each label inside its icon row as ClampingFrame.CashHold.Cash,
  so the lookup returned nil every time and the Cash write was a silent no-op. Verified directly:
  ClampingFrame:FindFirstChild("Cash") is nil while ClampingFrame.CashHold.Cash is a valid TextLabel.
- Fixed GAME-side rather than by patching RIVET. Per AGENT_RULES_GAME, framework changes need Alex's
  approval first, and other games on RIVET may rely on the flat layout that lookup assumes.
  Client.GAME.Inventory.MaterialBarController now owns the Cash row through the same
  <Name>Hold.<Name> contract its material rows already use.
- New TrackedCurrencies list and BindCurrency: reads the "Wallet" profile key, formats with the
  currency's prefix, and rebinds on every Wallet update. Wallet is a single replicated key, so binding
  to it catches every balance change - selling, and any future spend.
- Cleared the authored "$123,456,789" placeholder to "$0" so there is no flash of fake money before
  the first update lands.
- TopBarController is UNCHANGED and still owns the bar's visibility. Its Cash write remains a harmless
  no-op, as do its writes to the removed Strength and Punch rows.
- IF RIVET SHOULD BE FIXED PROPERLY: the smallest patch is making FindWalletLabel search recursively,
  or fall back to <Name>Hold.<Name> when the flat lookup misses. That is a framework change and was
  NOT made - it needs Alex's approval.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.8.4  -  Money Pops On Sale
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Selling at the merchant now bursts money icons from the station that fly into the character, each
  playing the Pop sound on arrival and advancing the same rising-pitch streak used by log and plank
  collection.
- NOTE: this was found ALREADY IMPLEMENTED in the place when Alex requested it - built by a parallel
  session, using the exact asset id Alex specified. Nothing was rebuilt. This entry documents it,
  since it had shipped undocumented and the changelog stopped at v0.8.3.
- What exists: MerchantConfig.SellPop { Enabled, Image = rbxassetid://82522579374502, Count = 6,
  HeightOffset = 3 }; MerchantController.PlaySellPop and GetStationPosition;
  MaterialPopEffect.PlayImage, a variant of Play that takes an image directly rather than looking one
  up by material name, so currency reuses the material pop path without needing a fake catalog item.
- Verified end to end: every module compiles, the image id matches, the Pop sound resolves, pops fire
  only on a sale that actually returned value, and the origin is the station hitbox with the
  character as fallback if the station cannot be resolved.
- Count 6 is under MaterialPop.MaxIcons (8), so a sale always produces 6 icons and 6 pops regardless
  of how much was sold. Deliberate: sale values reach the thousands and the icon count is feedback,
  not a quantity readout.
- PlayImage is called without ShowLabel, so money pops carry no "+N" text. The wallet row already
  shows the new balance.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.8.4  -  Buy Pads Sit On Ramps Instead Of Under Them
Date: 2026-07-26
Collaborator: Marc
Agent: Opus 5

Edits:
- Fixed buy prompt pads spawning UNDERNEATH the ramps on tiles that author raised ground. The pads
  were placed roughly 11-12 studs too low, inside the hillside rather than on it.
- Cause was the BuyPromptMaxGroundRise cutoff added for the structure fix. It skips any part standing
  more than 3 studs above the tile floor, which correctly rejects the sawmill roof and tree canopies,
  but ALSO rejected genuinely raised ground: the plateau block (Part, +12.00), its cap (Union, +13.00)
  and the stone ramp plates (Meshes/stonepath9wad, +12.11). With every one of those skipped, the pad
  raycast passed straight through the hillside and landed on the base land block beneath it.
- Added PlotExpansionConfig.BuyPromptGroundNames = { "Part", "Union", "Meshes/stonepath9wad" }, an
  allowlist of terrain part names exempt from the rise cutoff. BuildGroundParts checks it before
  applying the cutoff; resource-node tags and BuyPromptIgnoreNames are unaffected.
- Chose an allowlist over removing the cutoff or denylisting structures because it fails SAFE: newly
  authored structures stay excluded by default. A denylist would put a pad on the roof of any
  structure nobody remembered to list.
- Audited all 88 tiles at all four pad positions first. Everything above the cutoff at a pad position
  is either raised ground (the three names above, on tiles 3,2 -1,2 4,9 -3,5 0,5 4,8) or structure
  geometry that must stay rejected: shop meshes on 0,-1 (up to +31), MegaTree on 3,7 (+47), mystery
  shop on 3,4 (+11), palms on -3,1 and -1,0 (+15).
- Verified with real raycasts in play mode, not just bounding-box math, since the pads land on mesh
  and union surfaces. Tile 3,2 pad -Y moved -14.58 -> -3.79 onto the ramp; pad +Y moved -14.58 ->
  -13.39, correctly lower because the ramp has barely started to rise at that corner. The flat -X/+X
  pads did not move. Ground parts for that tile went 6 -> 14.
- Regression-checked the structure tiles with the same live raycasts: every pad on 0,-1, 3,7, 3,4,
  -3,1 and 0,1 resolves to exactly the same surface as before. 8 pads changed in total, 344 did not.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.8.3  -  Skip Into The Tree Fall Clip
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- New Settings.DestroySoundStartSeconds (0.03): the destruction sound now starts that far into the
  clip, skipping a slow attack or near-silent head so the audible part lands with the swing.
- TimePosition is set AFTER Play(), which is the only ordering Roblox honours - setting it beforehand
  is discarded once playback starts.
- If the clip has not streamed in yet, TimePosition is ignored outright, so the seek waits on
  Sound.Loaded and applies once playing rather than silently starting from zero. Matters most on the
  first fell of a session, which is exactly when a sound is least likely to be resident.
- The offset is ignored if it would land past the end of the clip, and the Debris window is shortened
  to the remaining duration rather than the full length.
- Tree_Fall is 2.88s, so it now plays 2.85s from 0.03s in.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.8.2  -  Tree Fall Sound On The Swing, Not The Confirm
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- The Tree_Fall sound now plays the instant the felling swing is sent, instead of waiting for the
  server-confirmed state change alongside the particles. The round trip put it audibly behind the
  swing that caused it.
- Split the old PlayDestroyCue into PlayDestroySound and PlayDestroyVfx, because they now fire at
  different moments. The VFX still waits for the confirmed state change so the particles stay in step
  with the visual swap; only the sound is predicted.
- TryChop plays the sound when the swing it is about to send would take the node to its final state
  (PendingState + 1 >= MaxState), before FireServer rather than after.
- Runtime.DestroySoundPredicted guards the confirmed state change from playing it a second time. It
  is also cleared on any non-felling swing, so a rejected chop cannot leave the flag stuck and
  silence the next tree that node ever drops.
- The confirmed path still plays the sound when the prediction did NOT happen, which is how another
  player felling the tree is heard - there is no local swing to predict from in that case.
- Mispredict cost is only an early sound if the server rejects that chop; the client has already
  checked range and debounce, so it is rare, and no material is ever involved.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.8.1  -  Tree Destruction Cue
Building on the destroyed-state system from v0.3.x.
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Felling a tree now fires Tree_Fall and the TreeBreakVFX particles together, on the hit that takes
  the node to its FINAL state (3rd hit, trunk left). Both start in the same call so they land on the
  same frame.
- New per-node DestroySound and DestroyVfx in ResourceNodeCatalog.Nodes, set on Tree and Palm. A node
  with neither falls silently, so Mushroom/Rock/Iron/Diamond are unchanged.
- New Settings.DestroyVfxFolderName (FX_Assets), DestroyVfxSeconds (0.25), DestroyVfxHeight and
  DestroyVfxUseVolumeCentre.
- The authored TreeBreakVFX part is a 10-stud-tall emitter VOLUME, so placing it at the node base
  would bury half of it underground. DestroyVfxUseVolumeCentre lifts the clone by half its own height
  so the volume sits ON the base. Set it false to position by centre instead.
- Its four emitters ship Enabled = false, so the clone forces them on for DestroyVfxSeconds then off,
  with cleanup at 1.70s (0.25 burst + 1.20 longest lifetime + margin) so no particle is cut off
  mid-flight. Emitters are found by class, so adding or removing them in the asset needs no code
  change.
- The clone is forced inert on spawn (anchored, no collision/query/touch/shadow, locked), matching the
  hit VFX. The authored part is already anchored, but the clone should not depend on that.
- Driven by the replicated state change rather than by whose chop it was, so nearby players see and
  hear another player's tree come down.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.8.0  -  Lucky Double Chop
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Each accepted hit now has a 1 in 25 chance of doubling that hit's material, announced by a "2X"
  popup above the usual +N and the Upgrade_1 sound.
- New ResourceNodeCatalog.MaterialBonus config: Enabled, BonusOneIn (25), Multiplier (2), asset
  folder/name, label format, height offset, rise, duration and sound name.
- Rolled SERVER-side in ResourceNodeService.TryChop, immediately after the amount roll and before the
  grant, then stamped on the node as "LastChopBonus" beside LastChopAmount. The client is never
  trusted to decide whether a bonus happened - it only reads the attribute and renders it. Same
  pattern as LastChopAmount/LastChopDir, so no new remote.
- The doubled amount flows through the existing grant, so the +N label and the icon count already
  reflect the real number without extra work.
- New MaterialPopEffect.ShowBonus CLONES the authored asset
  (Assets.GAME.FX_Assets.BonusLabel, styled by Alex) rather than building a label in code, so
  restyling it needs no code change. Only the multiplier text is written in. Its UIStroke fades with
  the text so no outline is left hanging, which was the v0.5.3 banner bug.
- The 2X sits MaterialBonus.HeightOffset (2.2 studs) above the material pop so the two labels never
  overlap, and rises slightly further and slower than the +N so it reads as the rarer event.
- Yield effect is deliberately small: average logs per hit 2.00 -> 2.08, about +4%. This is a moment
  of delight, not an economic lever - the exponential growth is still meant to come from higher-value
  materials and crafting.
- The workspace preview part was moved into FX_Assets rather than copied, so there is no stray editing
  copy left in the place file.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.7.7  -  HUD Cleanup + Expand Sound Consistency
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Removed the StrengthHold and PunchHold rows from RivetUI.GameBars.WalletBar. They were leftovers
  from a previous game, are not Timberlike concepts, and sat on every player's screen permanently
  reading "000,000,000". The HUD is now Cash, Logs, and Planks once unlocked.
- Deleted rather than hidden: RIVET's TopBarController writes to those rows BY NAME on every wallet
  update, so hiding them would have left it repopulating dead UI. It resolves them through
  FindWalletLabel, which returns nil for a missing row and is skipped, so nothing errors and no RIVET
  edit was needed.
- PlotExpansionController.PlayExpandSound now clones the sound onto the character instead of playing
  the SFX template directly, matching every other sound in the game. Playing the template meant a
  second purchase restarted the clip mid-play rather than letting the first finish, so quick
  back-to-back expansions cut each other off. Cleaned up via Debris like the rest.
- LEFT IN PLACE at Alex's request, all inert and unreferenced by GAME code: Client.GAME.EmptyScript,
  and the empty Communication.GAME.RollStats and Communication.GAME.Sync folders.
- STILL OPEN for a later pass: Stone nodes auto-equip a Pickaxe that has no animations and no mining
  interaction, which will be confusing the moment a stone node is placed (none exist on the island
  yet); the merchant has no empty-state message since the Total line was removed in v0.6.2; and
  Stone/IronOre/IronIngot/Mushroom/Diamond still have no ItemCatalog icons.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.7.6  -  Unlock Delay Nudged To 0.85
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- UnlockBannerDelay 1.0 -> 0.85. Lands 59% of the way through Expand instead of 70%, overlapping its
  last 0.53s of decay rather than 0.38s. Still clear of Expand's attack, which is what made the two
  cues read as one doubled sound.
- Getting close to the floor on this: much under ~0.7 starts landing on the louder part of Expand and
  the doubling is likely to return.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.7.5  -  Shorter Unlock Delay
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- UnlockBannerDelay 1.5 -> 1.0. Waiting for Expand to fully finish left too long a pause between
  buying the plot and being told what it was.
- The unlock now overlaps only the last 0.38s of Expand, landing 70% of the way through the clip -
  its quiet decay rather than its attack. It was the two attacks stacking ~0.1s apart that made them
  read as one doubled sound, so clipping the tail should be fine.
- Raise toward 1.4 if the doubling comes back; 0 announces immediately.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.7.4  -  Sequence The Unlock Cue After Expand
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Alex reported the plot unlock sound seeming to play more than once. It does not: verified a single
  Sound named AreaUnlock, one PlotExpansionController, one Client.GAME folder, one LandFolder
  ChildAdded connection and one PlayUnlockSound call site. What was actually happening is two
  DIFFERENT sounds overlapping - Expand (1.28s) on the pad touch, then AreaUnlock (4.23s) about a
  tenth of a second later when the tile arrived. Overlapped like that they read as one doubled cue.
- New PlotExpansionConfig.UnlockBannerDelay (1.5s): the unlock announcement is held back until Expand
  has finished, so the two land in sequence. Set 0 to announce immediately.
- The delay covers the WHOLE announcement - banner, star burst and sound - rather than the sound
  alone, so the visual and audio stay in step instead of the stars firing 1.5s before the sound.
- 1.5 rather than 1.28 because Expand does not start until 0.1s after the touch (OnPadTouched waits
  before playing it), so it really ends nearer 1.38s. 1.5 leaves a small breath between the cues.
- Resulting timeline: touch at 0.00, Expand 0.10-1.38, tile rise 0.35s, banner + stars + AreaUnlock
  at 1.50, banner fades from 4.00.
- NOTED, not changed: PlayExpandSound plays the SFX template directly instead of cloning it, unlike
  every other sound in the game, so rapid purchases restart it mid-play rather than layering.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.7.3  -  Cheaper Opening Plots
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Cut the authored spine costs to speed up the opening. 43% cheaper overall, 100 log-equivalents
  down to 57:
    "1,0"   10 -> 5 Logs
    "-1,0"  20 -> 12 Logs
    "0,1"   35 -> 20 Logs                (Sawmill)
    "0,-1"  25 Logs + 10 Planks -> 15 Logs + 5 Planks   (Merchant)
- Recorded the PACING RULE these numbers follow: each early plot must cost LESS than one full harvest
  of the trees the player already owns, so they never sit through a 33s regrow cycle to afford the
  next step. A tree yields ~6 logs, so the budget at each step is roughly (trees owned x 6).
- Verified against the real tree counts per tile: 2 trees at start (12 a harvest) vs 5 to buy "1,0";
  5 trees (30) vs 12 for "-1,0"; 8 trees (48) vs 20 for "0,1"; 8 trees (48) vs 20 log-equivalents for
  "0,-1". No step stalls on regrow.
- Note on the earlier estimate: v0.7.0 priced the spine at ~4 minutes using a flat 2-tree income rate.
  That was pessimistic - "1,0" and "-1,0" carry 3 trees each, so income more than quadruples across
  the spine. Timings should always be figured against the tree count owned AT that step.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.7.2  -  Plot Unlock Banner Wired
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Buying a plot listed in the new PlotExpansionConfig.NotablePlots now announces it: the icon, the
  word UNLOCKED and the plot's name, with a star burst, a bubbly entrance and the AreaUnlock sound.
  Plots not listed unlock silently, so this is reserved for plots that add a FUNCTION to the island
  rather than just more ground. Seeded with "0,1" = Sawmill; more added one at a time as each
  station's icon exists.
- NO new remote. The client already receives the tile with its coord as the Model name and the
  server's JustBought attribute set, so it announces the unlock itself. Purely cosmetic feedback for a
  purchase the server already validated and committed.
- Star burst uses MenuController.Sparkles, not ShinyStars: ShinyStars is a continuous loop that keeps
  emitting for as long as the target exists, which is wrong for a one-shot appearance.
- Sparkles are parented to the Banner ROOT rather than Content. Content is a CanvasGroup, which
  renders children into a canvas its own size, so stars flying outward would have been clipped at its
  edge.
- Bubbly entrance is a UIScale springing from UnlockPopScale (0.55) to 1 on Back easing so it
  overshoots and settles, with the CanvasGroup fading in underneath it over 0.18s.
- The AreaUnlock sound is cloned to the character rather than played on the template, so two unlocks
  in quick succession cannot cut each other off.
- The banner is left visible in StarterGui for design work and hidden by the controller at Start, so
  it can keep being edited without leaking into play.
- A token guards the hide timer, so a second unlock mid-animation cannot be hidden by the first one's
  timer.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.7.1  -  Fix Invisible Banner Icons + Plot Unlock Banner Mockup
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- Fixed the banner icon rendering at 0x0 pixels. The Icon was sized {0, 0}, {1, 0} and relied on a
  UIAspectRatioConstraint to square it, but a UIListLayout reserves space from the Size property
  rather than the post-constraint size, so the icon collapsed to nothing and got no room in the row.
- This was live in MaterialUnlockBanner since v0.5.3, meaning the material icon has never actually
  been visible on an unlock. Icon is now 0.26 scale wide with the constraint fitting the largest
  square inside that box: 0x0 -> ~156x156 px. Labels rebalanced to 0.68 to match. Both banners fixed.
- New StarterGui.GameUI.PlotUnlockBanner, cloned from MaterialUnlockBanner so both banners share one
  structure and the same single-CanvasGroup fade. Icon rbxassetid://79510589733693 on the left,
  "UNLOCKED" over the plot name. Enlarged and left visible for Alex to restyle; not wired yet.
- MaterialUnlockBanner temporarily hidden so the two do not stack at the same top-centre spot while
  the mockup is being edited.
- PENDING: the controller will read Content / Icon / Title / PlotName by name, fire on purchase of a
  plot listed as notable in config (0,1 Sawmill, 0,-1 Merchant, axe stands later), and play the
  AreaUnlock sound, which is present in SFX. Ordinary plots stay silent.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.7.0  -  Plot Costs Enabled (Spine Authored, Rest Free)
Date: 2026-07-26
Collaborator: Alex
Agent: Alex

Edits:
- FreePlotUnlocks false. Expansion now costs materials, closing the last disabled link in the core
  loop and giving logs a second use besides planks-for-cash.
- New PlotExpansionConfig.FreeUnauthoredPlots (true): a coord with no entry in PlotCosts is FREE.
  PlotExpansionUtils.GetPlotCost returns an empty cost for those before reaching the fallback formula.
- The distance formula is deliberately bypassed rather than used. It is a 1:1 Timber 2 port and its
  curve is unusable at this game's income rate: 5 logs at "1,0", 440 at "2,2", 7,600 at "4,0" and
  20,000 at "-1,6" - the axe stand tile. That is roughly 15 hours of chopping at the starting rate.
  It stays switched off until it is rebuilt.
- Authored spine, ordered so no plot ever charges a material the player cannot yet produce:
    "1,0"  = 10 Logs
    "-1,0" = 20 Logs
    "0,1"  = 35 Logs                (Sawmill - logs only, it is what unlocks planks)
    "0,-1" = 25 Logs + 10 Planks    (Merchant - first cost requiring the sawmill first)
  About 4 minutes of chopping at the 2-tree starting rate, and it forces the processing chain to be
  used before the merchant is reachable.
- ORDERING RULE recorded in config: never charge a material whose producer is not already unlocked.
  Nothing enforces this in code, so it holds by authoring discipline; break it and a plot becomes
  unbuyable with nothing on screen explaining why.
- NOTE for later: a flat cost table is read as ALL ITEMS by InventoryService.NormalizeCost, so mixing
  currency into a plot cost needs the explicit { Items = {...}, Currencies = { Cash = n } } form.
- Verified against fresh config source, since the Studio Edit session caches required modules and was
  still returning the pre-edit values.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.6.6  -  Alternating Purchase Sounds + Fix Duplicate Slot
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- MerchantConfig.SoldSoundName replaced with SoldSoundNames = { "Purchase1", "Purchase2" }, cycled
  one per sale so consecutive sales alternate rather than replaying the same clip. The list is
  ordered and wraps, so adding a third entry cycles through three.
- Fixed the duplicate plank stack in the sell menu. BuildSlot registered the new slot in the Slots
  table at the END of the function, after MenuController.Buttonize - which can yield. RefreshSlots is
  driven by BOTH the menu opening and the inventory-update signal, so a second refresh could slip in
  while the first was still inside Buttonize, see no slot registered for Planks, and build another
  one. It only showed up once the player actually had planks, because that is when the inventory
  update fires alongside the open.
- The slot is now registered immediately after it is parented, before anything that can yield.
- Added a self-healing sweep at the end of RefreshSlots: any child of Hold that is not the slot
  currently tracked for its item is destroyed. So a stray from any future cause cannot persist, and
  slots for materials that stop being sellable are cleaned up too.
- Removed the dead 'Any' flag left in RefreshSlots when the Total line went in v0.6.2.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.6.5  -  Sell Button Sparkles
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- A successful sale now bursts sparkles from the button that was pressed, via RIVET's
  MenuController.Sparkles rather than any new asset. SELL sparkles SELL, SELL ALL sparkles SELL ALL,
  so the feedback lands where the player's attention already is.
- Gated on the same condition as the sound: only a sale that actually returned value. Pressing SELL
  with nothing selected, or SELL ALL with an empty inventory, stays silent and still.
- New MerchantConfig.SellSparkleCount (20), emitted in waves of 10 by MenuController.Sparkles. Set to
  0 to disable.
- Verified neither the buttons nor Inner have ClipsDescendants set, so the sparkles rise out of the
  button instead of being cut off at its edge.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.6.4  -  Merchant Sell Sound
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- MerchantConfig.SoldSoundName "Pop" -> "Sell", using the sound Alex imported. It plays only on a
  sale that actually returned value, so pressing SELL with nothing selected stays silent.
- SCREEN BORDER GLOW: searched for one and there is no such asset in the place. Checked every
  ScreenGui and every full-screen ImageLabel under Assets, StarterGui and Shared, plus the RIVET UI
  effect library. Assets.RIVET.FX.UI holds only Shine (a sweep Frame), Sparkle and Notification, all
  element-scoped; UiEffects exposes only Sparkles and QuickShine, both taking a target GuiObject.
  Assets.RIVET.FX.Particles.Upgrade is an Attachment of 3D ParticleEmitters, i.e. a world effect, not
  a screen overlay. RollAndUpgrade.VFX has a GlowRing and Rays but those are 3D emitters inside the
  archived roll library. Nothing was substituted, per Alex's instruction to use one only if it exists.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.6.3  -  Merchant Shows Only Held, Sellable Materials
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Stripped the five design-time PREVIEW slots from RivetUI.Menus.MerchantMenu now the layout is
  signed off, and set the menu back to Visible = false so it is not floating in the Studio viewport.
  Flip Visible to true and re-add previews any time it needs designing again; the controller clears
  Hold at Start regardless, so nothing authored there can leak into a running game.
- Confirmed the runtime menu shows ONLY materials the player actually holds: the client builds a slot
  when the held amount is above zero and destroys it the moment a stack hits zero, so an empty
  inventory shows an empty grid rather than a wall of zeroes.
- Confirmed Planks is the only sellable material. Logs are deliberately NOT sellable, so raw wood has
  to be processed before it is worth anything. The preview slots were showing Logs/Stone/IronOre/
  Diamond purely as layout filler and never reflected what the game would sell.
- Documented in MerchantConfig that SellPrices is the sole gate on what is sellable: an item missing
  from it cannot be sold, never appears in the menu, and is dropped from any sell request whatever
  the client sends. Nothing is sellable by default; materials get added here deliberately.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.6.2  -  Fix Invisible Merchant Slots + Drop Total Line
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Fixed slots never appearing in the merchant menu. The UIGridLayout CellSize was
  {0.22, 0}, {0, 0} - ZERO height - so every slot rendered 0px tall and was invisible. Planks were
  being created correctly all along; nothing could be seen. Verified the data path first: GrantItem
  writes Inventory.Generic[Item] and InventoryClient.GetAmount reads the same key, so the plumbing
  was never at fault.
- Cause was mine from v0.6.0: the UIAspectRatioConstraint meant to square the cells was parented to
  the UIGridLayout, where it has no effect, leaving the authored cell height at zero. Removed it.
- Authored CellSize is now square for the current panel (0.22 x 0.564), so the Studio preview is
  correct, and new MerchantController.KeepCellsSquare drives the cell height in PIXELS from the
  container's measured width at runtime, re-applying on AbsoluteSize changes. Cells stay square at
  any panel size or screen aspect, and a zero height cannot come back.
- Removed the Inner.Total line above the grid. Each slot already carries its own stack value, so the
  running total was redundant and required selecting something to be useful. Removed UpdateTotal and
  every reference to it, plus the now-unused EmptyText / PromptText config strings.
- Alex restyled the menu; verified the full UI contract still resolves after those edits (Inner,
  ScrollingFrame, Hold, SlotTemplate with all five named children, Footer with both buttons, Close).
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.6.1  -  Cleanup Pass + Doc Catch-Up
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Alex moved Assets.GAME.Plot back from Workspace. Verified the restore: 88 coord tiles, 40
  ResourceNode_Tree + 8 ResourceNode_Palm tags intact, and all three stations resolving - merchant
  0,-1.Model.Visual/HITBOX, processing 0,1.VisualProcess/Hitbox, and the Sawmill with its base and
  blade. Tiles 0,0 / 0,1 / 0,-1 all present.
- Removed the duplicate EMPTY Server.GAME and Shared.GAME folders. They shadowed the populated ones
  for every dot-path lookup, which is why several modules had to be read and edited through a
  resolved reference instead of by path, and why the MCP could not open PlotService directly.
  Confirmed both paths resolve normally again. Only folders that were provably empty AND had exactly
  one populated sibling were touched; anything ambiguous would have been left for a human.
- Removed the stray workspace "Tree Cutting VFX" working copy, which would otherwise have shipped in
  the place file.
- GAME_OVERVIEW section 14 was badly stale: it still claimed only plot expansion was implemented and
  listed the GAME categories as World and Inventory. Rewritten to list every implemented system, the
  real CONFIG entries, and the current categories (World, Inventory, Resources, Processing, Merchant).
- Added the two missing system sections: 14f PROCESSING (built across sessions, never documented) and
  14g MERCHANT.
- STILL OPEN, deliberately not changed: PlotExpansionConfig.FreePlotUnlocks is true so plots cost
  nothing; the WalletBar still carries Strength and Punch rows from a previous game; Stone/IronOre/
  IronIngot/Mushroom/Diamond have no ItemCatalog icons. All three are design calls rather than bugs.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.6.0  -  Merchant (Sell)
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Closes the core loop's third step: Gather -> Process -> SELL. Planks sell for 3 Cash each.
- New Shared.CONFIG.World.MerchantConfig: station part names (Visual / HITBOX, same shape as the
  processing station), Currency (Cash), and SellPrices as the ONLY source of truth for what is
  sellable and for how much. The client never sends a price.
- New Server.GAME.Merchant.MerchantService, authoritative. Every sell re-checks that the player is
  standing on a merchant hitbox inside their OWN plot rather than trusting a menu-open flag, drops
  any requested item that is not priced in config, reads the held amount server-side, and spends
  before paying so a failed spend can never mint currency. Remote is a RemoteFunction so the client
  gets a result back.
- New Communication.GAME.Merchant.Sell (RemoteFunction), pre-created via MCP.
- New Client.GAME.Merchant.MerchantController: opens the menu while standing on the station and
  closes on walking off (polled, since Touched is unreliable for a character standing still and does
  not give a reliable leave event). Sends only WHICH items to sell.
- New RivetUI.Menus.MerchantMenu, cloned from GridMenuExample so it inherits RIVET's frame, header,
  close button, background gradient and corners. Its demo LocalScript was stripped.
- Build-an-Island style selling: each sellable material is ONE stack slot showing its catalog icon
  with the total count top-right and the stack's value underneath. Clicking toggles a check overlay
  (asset 128900221458166); selection is multi-select. SELL sells every selected stack in full,
  SELL ALL sells every sellable material, with the item list resolved server-side.
- Slots are built from the replicated inventory, so a material at zero shows no slot at all, and a
  stack that sells out drops its slot and its selection so SELL cannot target an empty stack.
- All buttons route through MenuController.Buttonize per RIVET convention. Menu open/close goes
  through MenuController.OpenUI / CloseUI.
- Buy section deliberately not built yet; the footer and grid leave room for it.
- BLOCKER, not caused by this change: ReplicatedStorage.Assets.GAME.Plot no longer exists - the whole
  88-tile model is currently sitting at Workspace.Plot. PlotService resolves tiles through the Assets
  path, so NO plot spawns for any player and none of this can be tested until the model is moved
  back. Left in place rather than moved, since it looks like in-progress editing.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.5.4  -  No Buy Pad Flash On New Tiles
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Fixed all four buy pads flashing at full opacity for a moment whenever a tile spawned.
  SetupBuyPrompts cloned the BuyPrompts template - which is authored fully visible, 4x4 pad with
  decal transparency 0 - parented it, and only THEN called HidePad, which is a 0.2s tween. So every
  new tile showed four solid pads that faded out before the correct ones faded back in.
- New SnapPadHidden sets the hidden values instantly (visual size, decal transparency, billboard
  GroupTransparency) and is applied BEFORE the prompts are parented, so a pad is never rendered in
  its authored visible state. RefreshPads then fades in only the pads that should be showing.
- HidePad is unchanged and still used by HideAllPads and RefreshPads, where the fade is wanted.
- Studio was restarted between turns and reconnected under a new session id; verified every change
  from v0.5.0 through v0.5.3 survived, and that the failed edit which triggered the reconnect had not
  partially applied.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.5.3  -  Unlock Banner Rework
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Fixed the fade. ShowUnlockBanner tweened only TextTransparency, so the black UIStrokes stayed fully
  opaque while the text vanished and left floating outlines. The banner content now lives in a
  CanvasGroup and the whole thing fades on one GroupTransparency, so text, gradients, strokes and
  icon fade together. Fade out lengthened 0.35 -> 0.45s.
- Added the material's icon to the left of the text, pulled from that item's own ItemCatalog Image,
  so no per-material banner config is needed. Materials with no Image hide the icon and the text
  re-centres on its own.
- Rebuilt the layout as a centred horizontal row (icon, then a vertical Title/Material column) under
  a UIListLayout, so the group stays centred at the top of the screen whatever the icon or text width.
- Text is now GothamSSm Heavy instead of regular, with a vertical UIGradient inside each label: warm
  gold on "NEW MATERIAL", white to pale blue on the material name.
- The MaterialUnlocked remote already sent the item name; the handler was discarding it. It now
  forwards it so the icon can be resolved.
- Added the missing Image to the Logs ItemCatalog entry, using the id already used by the LogsHold
  wallet row. It was the only starter material without one.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.5.2  -  Fix Axe Sometimes Not Equipping
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Root cause was a two-sided desync that could leave a player permanently empty-handed near a tree
  until they walked out of range and back.
- SERVER: EquipTool set EquippedTool[Player] = ToolName unconditionally, even when EquipModelToHand
  had just failed and destroyed the clone. EquipModelToHand bails when RightHand is missing, which
  happens while a character is still assembling - exactly the window you hit walking back from the
  sawmill onto a tile as it streams in. The server then believed the player was armed.
- EquipModelToHand now returns true/false and EquipTool records the tool only on success, so a failed
  equip leaves the server correctly showing no tool.
- CLIENT: ToolEquipController only fired EquipTool when the DESIRED tool changed. With the desired
  tool unchanged after a dropped request, it never asked again, so the failure was permanent for as
  long as the player stayed in range. Scan now also re-fires when the expected tool is not actually
  on the character, rate-limited to once a second so a genuinely missing tool asset cannot spam the
  remote. At most one extra remote call per second while unarmed.
- The two fixes are independent: either alone would have reduced the frequency, but only the client
  verify makes it self-healing against any future cause of a lost tool.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.5.1  -  Plank Pops From The Sawmill
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Processing now throws the same material pops as chopping: plank icons burst from the SAWBLADE, arc
  up, fly into the player and fade, each playing the Pop sound and advancing the same rising-pitch
  streak. Reused Client.GAME.Resources.MaterialPopEffect rather than writing a second copy - it was
  already material-agnostic, keyed by item name.
- Added Planks to ResourceNodeCatalog.MaterialPop.Images using the plank icon, matching the Image
  already on the ItemCatalog entry. Any future material pops by adding one line here.
- New MaterialPop.MaxIcons (8): a hard ceiling on icons, and therefore pops, per grant. The sawmill
  converts a whole stack in one tick, so without it a 400-plank batch would spawn 400 props and 400
  sounds. The "+N" label still reports the TRUE amount, so a 400 batch reads +400 while 8 icons fly.
- New ProcessingConfig.Sawmill.PopHeightOffset (1.5) positions the burst above the blade.
- ProcessingController now reads OutputName and Amount off the Processed remote, which the server was
  already sending but the handler was discarding.
- Cleaned up a duplicated CountPerHit line in the MaterialPop config, left over from an earlier edit.
  Harmless (the later assignment won) but misleading to read.
- NOTE: ProcessingController now requires across categories into Resources for MaterialPopEffect.
  Worth relocating that module to its own category if a third system picks it up.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.5.0  -  Ground-Only Buy Pads + Instant Sawmill
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Fixed buy prompt heights being thrown off by objects on the plot. Since v0.2.9 each pad raycast
  against the WHOLE tile and took the topmost hit, so on 0,1 a pad could land on the sawmill roof
  (10.7 studs above the floor), the station Hitbox (7.0), or a rock. New
  PlotExpansionController.BuildGroundParts filters the tile down to ground before the raycast.
- Ground is everything that is NOT inside a tagged resource node, NOT under a name in
  PlotExpansionConfig.BuyPromptIgnoreNames (VisualProcess / Hitbox / BuyPrompts), and NOT standing
  more than BuyPromptMaxGroundRise (3) studs above the tile's floor. Sloped and raised authored ground
  still works; roofs, blades, canopies and trigger volumes no longer capture the pad.
- The floor reference is the tile's largest part by volume, which is the land block on every authored
  tile, so it does not depend on PrimaryPart being set correctly. Verified on 0,1: 17 ground parts
  kept, 13 rejected including every sawmill piece and the station hitbox.
- The list is built once per tile and shared across its four pads rather than per pad.
- Setting CanQuery = false on a helper part still excludes it, so the old escape hatch is intact.
- Sawmill processing is now instant. ProcessingConfig.MaxPerTick 5 -> 0, where 0 (or nil) means
  UNLIMITED, and ProcessingService caps only when the value is above 0. One tick converts the
  player's entire stack, so walking on with 400 logs gives 400 planks immediately.
- Exactly one log prop rides the bed at a time (LogPassActive guard in ProcessingController). With
  unlimited conversion a stack is one tick anyway, but the guard also stops a burst of ticks stacking
  props on top of each other.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.4.9  -  Sawmill Animation
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Client-only sawmill visuals driven off the existing Processed remote, in
  Client.GAME.Processing.ProcessingController. Nothing here grants or claims; the server still owns
  every conversion.
- A Log prop from Assets.GAME.FX_Assets rides down Sawmill_Base on each conversion tick. The bed's
  LONGEST horizontal axis is used as the travel axis, so the pass stays correct however the sawmill
  is rotated on the island. Travel is 0.45s, matching TickSeconds, so passes flow continuously while
  the player stands on the station.
- SAWBLADE spins about its thin axis (local Z on this mesh, verified 0.08 vs 3.33) at
  BladeSpinSpeed rad/s, lingering BladeSpinLingerSeconds past the last tick so it winds down instead
  of stopping dead. Rotation is always measured from the blade's authored rest CFrame, so repeated
  spins cannot drift it off where the artist placed it.
- All three ParticleEmitters under SAWBLADE are enabled per tick and switched off after
  ParticleSeconds. They are found by class, so adding or removing emitters in the asset needs no code
  change.
- One shared Heartbeat loop drives the spin and particle timers rather than a task per tick:
  conversions arrive faster than the spin lingers, so per-tick loops would stack and fight over the
  same blade.
- The sawmill is resolved lazily inside the LOCAL player's own plot and cached, with the cache
  dropped whenever a piece leaves the world, so a plot respawn is picked up without a rejoin. A plot
  with no sawmill shows nothing.
- The authored Log carries a Highlight, which renders through geometry; the clone strips it
  (LogStripHighlight). Set false to keep the glow.
- New ProcessingConfig.Sawmill block holds every name, offset, speed and duration, including
  LogRotation and LogTravelReversed for tuning the prop's pose and direction without code edits.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.4.7  -  Shorter, Bigger Chop VFX
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Settings.HitVfxSeconds 0.5 -> 0.12, so the emitters fire a quick burst instead of a short stream.
  Cleanup follows automatically (0.12 + longest lifetime 0.4 + 0.25 = 0.77s, down from 1.15s).
- New Settings.HitVfxSizeScale (1.35), multiplying every keypoint of each emitter's authored Size
  curve at clone time. The curve shape and envelopes scale proportionally, so the authored look is
  preserved and only the magnitude changes. The source asset is left untouched.
- WATCH: at the authored rate of 20/s, a 0.12s window emits only ~2.4 particles per emitter (down
  from ~10). If the burst reads as too sparse, raise Rate on the emitters in the asset rather than
  lengthening the window, or switch the burst to ParticleEmitter:Emit(n) for an exact count that is
  independent of the time window.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.4.6  -  Tree Chop Hit VFX
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- New per-node HitVfx in ResourceNodeCatalog.Nodes, pointing at a template under
  ReplicatedStorage.Assets.GAME.<Settings.HitVfxFolderName>. Tree/Palm/Mushroom use
  "Tree Cutting VFX"; Stone nodes have none.
- On each accepted hit the client clones that template to the chop point and enables EVERY
  ParticleEmitter inside it for Settings.HitVfxSeconds (0.5), then disables them. Both emitters in the
  authored asset are picked up automatically - "Hit" on the Attachment and "Tree Particles" on the
  part itself - so adding or removing emitters in the asset needs no code change.
- Cleanup waits out the longest emitter lifetime (0.5 active + 0.4 + 0.25 = 1.15s) so trailing
  particles are never cut off mid-flight.
- The clone is forced inert on spawn: anchored, no collision, no query, no touch, no shadow, locked.
  The authored template part is unanchored, so without this the VFX would fall through the island.
- Positioned at Settings.HitVfxHeight (3 studs) above the node base and pulled back
  Settings.HitVfxTowardChopper (1.5 studs) along LastChopDir, so it lands on the face being chopped
  rather than buried in the middle of the trunk.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.4.5  -  Variable Log Yield + Per-Log Pops
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Trees and Palms now drop 1-3 Logs per chop. New optional MaterialPerHitMax on a node entry turns
  MaterialPerHit into an inclusive random range; a node without it grants exactly MaterialPerHit, so
  Mushroom/Rock/Iron/Diamond are unchanged.
- New ResourceNodeUtils.GetMaterialRange(NodeName) -> Min, Max. Stateless, so both sides can read the
  range, but the ROLL happens server-side only in ResourceNodeService.TryChop - a client roll would
  let two players disagree about what was granted.
- The server stamps the rolled amount on the node as "LastChopAmount", set before ResourceState so it
  is already there when clients react to the state change. Same pattern as LastChopDir; no new remote.
- MaterialPopEffect now spawns ONE icon per log granted instead of a fixed three, released one at a
  time (SpawnStaggerSeconds 0.1) so a 3-log hit reads as three separate logs rather than one burst.
- The pop sound moved from once-per-hit to once-per-icon, so a 2-log hit gives 2 pops and a 3-log hit
  gives 3, each advancing the rising-pitch streak. The streak still resets after 3s idle.
- New floating "+N" label above the node (MaterialPop.AmountLabel), rising and fading over 0.9s, so
  the roll is readable without counting icons.
- CountPerHit is now only a fallback for when LastChopAmount is unreadable.
- KNOWN LIMIT: LastChopAmount is a per-node attribute, so if two players chop the SAME tree the label
  and icon count reflect the most recent hit rather than per-player. Same tradeoff LastChopDir already
  makes. Fine for private islands; revisit if shared-node chopping is ever added.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.4.4  -  Rising-Pitch Collect Pop
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- MaterialPop.SoundName now points at the imported "Pop" sound (was the placeholder "MaterialPop",
  which never existed, so log pops had been silent since v0.4.0).
- The pop now plays once per COLLECTED material rather than once per icon - the icons are one
  material's worth of confetti - and is delayed by PopSeconds + FlySeconds (0.56s) so it lands as the
  icons reach the player instead of firing on the swing.
- New rising-pitch streak in MaterialPopEffect: each consecutive collect raises playback speed by
  SoundPitchStep (0.05), climbing while the player keeps chopping. The streak resets to base pitch
  after SoundStreakResetSeconds (3) without a collect, and is capped by SoundPitchMax (2), reached at
  collect #21 or about an octave up.
- The gap is measured against the previous COLLECT, so pausing mid-tree resets the climb the same way
  finishing a tree does.
- Debris cleanup scales with playback speed, since pitching a sound changes its real duration.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.4.3  -  Chop Sound Pitch Variation
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- New ResourceNodeCatalog.Settings.HitSoundPitchVariance (0.08): node HitSounds now play at a random
  playback speed within +/- that fraction, so a fast chop burst stops reading as one sample looping.
  Set to 0 to disable. Applied per hit against the template's own PlaybackSpeed, so a sound authored
  off-speed keeps its intended base pitch.
- Debris cleanup for the hit sound now scales with playback speed, since pitching a sound changes its
  real duration.
- Tidied ResourceNodeController: the catalog is required once at the top of the module instead of
  inside AnimateHit, which was re-requiring it on every hit.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.4.2  -  Tree Hit Sound
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- New per-node HitSound in ResourceNodeCatalog.Nodes, played by the client on each accepted hit and
  parented to the node so it is positional at the tree. Tree/Palm/Mushroom = "TreeChop"; Stone nodes
  have none until their mining interaction exists.
- Resolved recursively by name under SoundService.SFX, matching the lookup RIVET's own SFX use, so it
  works wherever the sound is filed. A missing or empty name is skipped silently.
- INVESTIGATED but could not reproduce: Alex reported the newly added Tree1/Tree3 models are not
  choppable. Simulated the full PlotService spawn path in Edit mode and ran every gate the systems
  use against them. They pass identically to the working Tree2/Tree4: tagged ResourceNode_Tree on the
  outer Model, Holder PrimaryPart at the base, IsLiveNodeInstance true, IsNestedNode false,
  interactive true, ExpectedResourceParts matching the authorable part count, destroyed-state
  templates present, and no stale ResourceState / ResourceHitLockUntil attributes carried in from a
  play session. Structure is byte-for-byte the same shape as the working trees; only the mesh assets
  differ. Play mode could not be started from the MCP to observe it live.
- Most likely explanation left standing: those tiles are simply not spawned. StartingPlots is only
  "0,0", so trees authored on -2,0 and -1,1 do not exist in the world until those plots are unlocked,
  and a session started before the trees were added will not have them either.
- RESOLVED: Alex confirmed the new trees chop correctly after rejoining. No code fix was needed - the
  authored setup was correct throughout and the running session was stale. If new nodes ever look
  dead again, rejoin first and check whether the axe auto-equips near them: ToolEquipController reads
  the same registry, so the axe appearing proves the node registered.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.4.1  -  Smaller Log Pop Icons
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- ResourceNodeCatalog.MaterialPop.IconSize 1.6 -> 0.8 studs, halving the popped material icons.
- Config-only change; no code touched. Spread, height, count and timings are unchanged.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.4.0  -  Log Pops + Materials In The Wallet Bar
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Audited RIVET for an existing drop/pickup system first. Shared.RIVET.World.Drops exists but does NOT
  fit and was NOT used: it grants through Wallet.IncrementCurrency against a hardcoded
  TypesToWalletCurrencies = { Cash = "Cash" }, and Logs is an inventory Material rather than a wallet
  currency. It is also disabled (MasterConfig.Systems.Drops = false), client-authoritative (the client
  fires the claim remote), built on the deprecated PhysicsService:SetPartCollisionGroup, and every
  dependency it needs is absent: ReplicatedStorage.Storage (Sphere + DropGain), workspace.Drops, and
  Communication.GAME.Drops. Adapting it would mean editing RIVET framework code, so it was left alone.
- New Client.GAME.Resources.MaterialPopEffect: on each hit, material icons burst out of the node, arc
  up, then home into the player and fade. PURELY COSMETIC - the server already grants the material on
  the hit, so the pops grant nothing, use no remote, and carry no authority. Icons track the player
  per frame during the fly phase so they follow a moving character.
- New ResourceNodeCatalog.MaterialPop config: per-material images (Logs =
  rbxassetid://102585639785901), count per hit, icon size, timings, spread, and a sound name.
- Wired the pop into ResourceNodeController.AnimateHit, keyed off Nodes[<n>].Material, so any material
  gains pops just by adding an image entry. Mushroom/Stone/IronOre/Diamond have no image yet and pop
  nothing.
- New Client.GAME.Inventory.MaterialBarController plus a LogsHold row in
  RivetUI.GameBars.WalletBar.ClampingFrame, cloned from CashHold so it inherits the row sizing, font
  and stroke. It reads the replicated inventory via RIVET's InventoryClient and writes the count.
  RIVET's TopBarController is untouched and still owns the Cash row and the bar's visibility; it only
  reads the Wallet key, which is why it cannot show an inventory material itself.
- Started MaterialBarController from Client.GAME.GameBootstrap. New Client.GAME.Inventory category,
  mirroring Server.GAME.Inventory.
- SOUND PENDING: SoundService has NO SFX folder at all, so there is no pop sound to use, and the
  Expand sound the plot system expects plus the RIVET UI sounds (Click/Hover/Slide_In/Slide_Out/
  Notification) are all missing too. MaterialPop.SoundName is set to "MaterialPop" and is skipped
  silently until a matching sound exists under SoundService.SFX.GAME.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.20  -  Hide Tool Grip Anchors
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- The grey cube visible in the character's hand was the tool Model's "Handle" part rendering. It is a
  1x1x1 grip anchor that exists only to give the model a stable weld/pivot point at the grip, and was
  never meant to be seen.
- Set Transparency = 1 and CastShadow = false on Assets.GAME.Tools.Axe.Handle and
  Assets.GAME.Tools.Pickaxe.Handle. Only the meshes render now. No code change: EquipModelToHand
  already leaves Transparency alone, so the asset value carries straight through.
- Documented the invisible-grip-anchor convention in ResourceNodeCatalog and GAME_OVERVIEW 14d so
  future tool assets are authored the same way.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.19  -  Chop Range Trim + Axe Size
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Categories.Wood.ChopRange 12 -> 10 per Alex. Still comfortably inside Settings.ToolEquipRange (13),
  so the no-swing dead zone that v0.3.18 removed does not come back. Server allowance is now
  ChopRange + DistanceTolerance = 13.
- New ResourceNodeCatalog.ToolScales: uniform per-tool size multiplier for Model tools, applied at
  equip time in ResourceNodeService.EquipModelToHand. Axe = 0.85 (the axe read slightly oversized on
  the character), Pickaxe = 1.
- Scaling runs BEFORE the grip placement and ScaleTo works about the model pivot (the Handle), so the
  grip point is unaffected and only the tool's size changes. Axe length 5.37 -> 4.56 studs.
- Size is tuned in config rather than by rescaling the source asset, so the authored mesh in
  Assets.GAME.Tools stays untouched and the animations keep lining up.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.18  -  Swing Driven By Input, Not By Landing A Hit
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Alex reported still having to click ON a tree to swing. Verified that nothing reads the click
  target: no ClickDetectors or ProximityPrompts on nodes, no competing input handler, and TryChop
  picks its node purely by distance. The real cause was two things stacking.
- First, the swing only played as part of a SUCCESSFUL chop, so holding outside ChopRange produced no
  animation at all and was indistinguishable from the input being ignored.
- Second, Categories.Wood.ChopRange was 6 while Settings.ToolEquipRange was 13, leaving a ~7 stud
  dead zone where the axe was equipped but swinging did nothing. The only reliable way to be inside 6
  studs was to stand close enough that the tree filled the cursor - which reads as aiming at it.
- New Client.GAME.Resources.ResourceNodeController.TrySwing: the swing is now driven by the INPUT.
  Holding swings the held tool on a fixed cadence (SWING_INTERVAL_SECONDS 0.45, matching the chop
  debounce) regardless of cursor position or whether anything is in range. Gated on a tool actually
  being held, so the character does not swing at empty air with nothing equipped.
- TryChop no longer plays the swing; it only resolves and sends hits. Press and hold both drive
  TrySwing and TryChop independently.
- New ToolAnimator.GetHeldTool() so the controller can ask which tool is in hand.
- Categories.Wood.ChopRange 6 -> 12, just inside ToolEquipRange (13), so the axe is always already in
  hand by the time chopping engages. Server allowance is ChopRange + DistanceTolerance = 15.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.17  -  Hold-To-Chop + First-Chop Warmup
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Chopping is now hold-to-swing instead of one swing per click. InputService.Clicked starts it,
  InputService.Released stops it, and a Heartbeat loop retries while held. Works for mouse, touch and
  gamepad R2. There is no aiming step: a press anywhere on screen counts, and being inside the node's
  ChopRange is the only requirement.
- Every attempt re-picks the CLOSEST interactive in-range node, so holding through a depleted tree
  rolls straight onto the next one without releasing. The existing per-node request debounce (0.45s
  client / 0.4s server) still sets the swing cadence and still guards duplicate state advances.
- Renamed OnClick to TryChop, since it is no longer an input handler, and split the input side into
  OnPressed / OnReleased.
- Fixed trees popping in badly on the first chop. GetStateModel cloned the destroyed-state mesh model
  lazily on the first hit, so a mesh-model clone landed on the same frame as the swing.
- New PreloadStateTemplates: ContentProvider preloads every authored destroyed-state template once at
  Start, so meshes and textures are resident before anyone swings.
- New PrewarmStateCache: after a node registers, its state clones are built one per frame in the
  background, so the first chop only reparents an already-built model. Nodes with no authored states
  (Stone) warm silently instead of emitting missing-template warnings.
- NOTE for balance: Settings.ToolEquipRange is 13 but Categories.Wood.ChopRange is 6, so the axe
  equips roughly 7 studs before chopping actually starts. Left as authored; raise ChopRange if that
  gap feels bad in playtest.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.16  -  Axe Animations Wired + Model Tool Grip Fix
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Wired the axe hold/swing animations authored on Workspace.Rig into ResourceNodeCatalog.ToolAnimations:
  Axe.Idle = rbxassetid://14976963454, Axe.Swing = rbxassetid://14976966717. These replace the older
  placeholder ids (135381165662958 / 99148044353296). Pickaxe slots remain empty.
- Fixed Model-style tools sitting in the hand at the wrong orientation. EquipModelToHand placed the
  model at RightHand.CFrame, but Roblox welds a real Tool's Handle to RightGripAttachment, which on
  R15 carries a 90 degree pitch relative to the hand part itself. Skipping it left every Model tool
  pitched a quarter turn off from where a Tool would sit.
- EquipModelToHand now places the Handle at RightHand.CFrame * RightGripAttachment.CFrame * Grip, the
  same frame a real Tool gets, and falls back to identity if the attachment is missing.
- New ResourceNodeCatalog.ToolGrips (per-tool CFrame correction, data-driven so pose tuning does not
  touch equip code). Axe and Pickaxe are both -90 degrees on X, because both meshes are authored with
  the shaft along the Handle's +Z while the Roblox grip frame expects +Y. Net result: the shaft points
  out of the fist along the hand's -Z, exactly where a Tool's handle extends.
- EquipModelToHand also resolves its root as PrimaryPart -> "Handle" -> first BasePart, instead of
  falling straight through to an arbitrary BasePart when PrimaryPart is unset.
- Verified by building three throwaway preview rigs in Edit mode (RightHand.CFrame vs grip attachment
  vs grip attachment + correction), comparing them in the viewport, then removing them.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.15  -  Swing Restart + Nested Duplicate Node Guard
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Fixed chop swings only playing on the first hit of a burst. ToolAnimator.PlaySwing pulls the swing
  track from AnimationTrackCache, which hands back the SAME AnimationTrack every call, then called
  :Play() on it - a no-op while that track is already playing. The client chop debounce (0.45s) is
  shorter than the swing animation, so every follow-up swing in a burst was silently dropped and the
  character sat in a held mid-swing pose. PlaySwing now rewinds the cached track with Stop(0) first.
- Fixed resource nodes rendering destroyed states at the wrong height. Authored trees carry the
  ResourceNode_* tag on BOTH the outer node Model and its inner mesh Model, so every tree registered
  twice: once on the outer Model (Holder PrimaryPart at the base, correct) and once on the inner Model
  (no PrimaryPart, so EnsurePrimaryPart fell back to an arbitrary mesh part partway up the trunk).
  The two runtimes then fought over the same authored parts' LocalTransparencyModifier, and the inner
  one aligned its destroyed-state clones against a mid-trunk reference frame.
- New Shared.GAME.Resources.ResourceNodeUtils.IsNestedNode(Instance): true when a tagged Model sits
  inside another tagged Model. IsLiveNodeInstance and CanBecomeLiveNode now reject nested nodes, so
  the OUTERMOST tagged Model owns the node on both server and client. This applies automatically to
  anything authored the same way later - no re-tagging pass needed.
- Affected assets confirmed: Assets.GAME.Plot."-1,0" Tree2 / Tree4 / Palm2 each carry a duplicate tag
  on their inner "Model" child. The guard makes them inert; the redundant tags can still be removed.
- Documented the outermost-Model tagging rule in ResourceNodeCatalog and GAME_OVERVIEW 14d.
- ResourceNodeUtils was edited through its resolved folder rather than by dot path, because a
  duplicate EMPTY Shared.GAME folder shadows the populated one for path lookups.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.14  -  Grid-Aligned Buy Pads + Rise Collision Fix
Date: 2026-07-25
Collaborator: Alex
Agent: Alex

Edits:
- Fixed buy prompts appearing on the wrong edges of corner/edge tiles. SetupBuyPrompts pivoted the
  BuyPrompts ring to the tile PrimaryPart's full CFrame, so the ring inherited whatever yaw that tile
  was authored at. Most tiles are authored at yaw 180, which happened to line up with the grid, but 13
  corner/edge tiles are authored at 0 or -90 (-2,0 / -2,2 / -3,1 / -3,3 / -3,4 / -3,5 / -4,3 / -4,4 /
  -4,5 / -4,6 / 3,0 / 4,1 / 5,5), rotating their pad ring 180 or 90 degrees off the grid so +X/-X/+Y/-Y
  pads sat on the wrong edges.
- The ring now takes POSITION from the tile PrimaryPart and ROTATION from the island Origin, keeping
  pads grid-aligned on every tile. Behaviour is identical for 180-authored tiles.
- Fixed intermittently falling through freshly bought plots. RunRiseTween saved each real tile part's
  CLIENT-OBSERVED CanCollide, forced it false for the rise, then restored the saved value, so a part
  observed mid-stream as CanCollide = false had false written back permanently and left a hole. Same
  failure class as Anchored in v0.3.8 and LocalTransparencyModifier in v0.3.10.
- The client no longer writes CanCollide on the real tile at all. The tile already sits at its
  server-final pivot for the whole rise, so its authored collision is correct the entire time.
- Removed the stand-in LandCollider clone. It only ever covered the PrimaryPart footprint and left
  gaps on tiles whose walkable surface extends past it (e.g. "0,-1", whose Land part is
  CanCollide = false with the collision carried by 60 other parts).
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.13  -  Server-Canonical Resource Hit State
Date: 2026-07-10
Collaborator: Logan
Agent: Codex

Edits:
- Hardened Server.GAME.Resources.ResourceNodeService so ResourceState on the tree Instance is the
  canonical hit state read before every accepted chop instead of trusting only local module runtime.
- Added shared per-node ResourceHitLockUntil attribute gating, so one tree cannot accept duplicate
  hits inside the visual settle window from input bursts, multiple players, or duplicate server
  runtime state.
- Added shared ResourceRegrowToken attribute gating, so old regrow tasks cannot later write stale
  ResourceState values back onto the tree after newer hits happen.
- Updated the ResourceNodeService header contract and GAME_OVERVIEW with the server-canonical
  resource state behavior.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.12  -  Resource Chop Duplicate-State Guard
Date: 2026-07-10
Collaborator: Logan
Agent: Codex

Edits:
- Tightened Client.GAME.Resources.ResourceNodeController destroyed-state alignment so cloned
  destroyed models use the live node PrimaryPart name first, then "Holder"; if neither exists, they
  fall back to the model pivot instead of a potentially bad saved destroyed-asset PrimaryPart. This
  prevents one bad asset PrimaryPart from spawning a state at the wrong offset.
- Increased the client RequestChop debounce and added one outstanding chop request guard per node,
  preventing click/tap bursts from sending multiple requests before the server state reply returns.
- Matched Shared.CONFIG.Content.ResourceNodeCatalog.HitDebounceSeconds to the visual settle window
  so the server cannot advance through multiple destroyed states faster than the chop visual.
- Updated GAME_OVERVIEW with the destroyed-state alignment and duplicate-state guard contract.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.11  -  Deterministic Resource State Rendering
Date: 2026-07-10
Collaborator: Logan
Agent: Codex

Edits:
- Reworked Client.GAME.Resources.ResourceNodeController state transitions so each authoritative
  ResourceState renders directly once instead of queued stepping through intermediate destroyed
  states. Stale transitions are invalidated with a TransitionId.
- Destroyed-state clones now select their PrimaryPart by the live node PrimaryPart name first, then
  "Holder", then fallback. This prevents state models from aligning to an arbitrary mesh part.
- Destroyed-state clones are aligned to the authored node PrimaryPart CFrame before being parented
  into "_ResourceVisual", preventing one-frame flashes at the wrong asset/template location.
- Added a small per-node client RequestChop debounce so duplicate input events cannot send two
  server chop requests from one click/tap burst.
- Updated GAME_OVERVIEW with the deterministic ResourceState rendering contract.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.10  -  Force Bought Tile Visible After Rise Clone
Date: 2026-07-10
Collaborator: Logan
Agent: Codex

Edits:
- Fixed Client.GAME.World.PlotExpansionController.RunRiseTween leaving the real bought tile hidden
  after the local rise clone finished.
- The reveal step no longer restores LocalTransparencyModifier from a captured client-side value,
  because that value can already be 1 while the tile is hidden for the animation.
- The reveal now force-clears LocalTransparencyModifier to 0 on all real tile BaseParts and keeps
  them Anchored = true before setting Tweening = false, so resource visuals cannot capture a hidden
  full-state baseline.
- Updated GAME_OVERVIEW with the forced-visible bought-tile reveal contract.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.9  -  Keep Full Trees Authored Instead Of Visual-Wrapped
Date: 2026-07-10
Collaborator: Logan
Agent: Codex

Edits:
- Reworked Client.GAME.Resources.ResourceNodeController so ResourceState 0 uses the real authored
  tree in the plot tile instead of reparenting it into "_ResourceVisual/_Full".
- "_ResourceVisual" is now only for local destroyed-state clones. The authored full tree is hidden
  with LocalTransparencyModifier while a destroyed state is shown, then revealed again on regrow.
- Added legacy recovery for live/client state where older code already moved a full tree into
  "_ResourceVisual/_Full": those children are moved back under the real node and their
  ResourceNodeVisual attributes are cleared before registration continues.
- Late-arriving authored BaseParts are now tracked as real state-0 parts and hidden/revealed with
  the rest of the authored tree; they are no longer moved into "_Full".
- If a destroyed-state asset is missing, the controller keeps the authored full tree visible instead
  of hiding it and showing nothing.
- Updated GAME_OVERVIEW with the new state-0 ownership contract.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.8  -  Prevent Client Tile Rise From Re-Unanchoring Parts
Date: 2026-07-10
Collaborator: Logan
Agent: Codex

Edits:
- Audited anchoring writes after Logan reported tile parts still spawning in wrong positions.
- Found Client.GAME.World.PlotExpansionController.RunRiseTween was saving each real tile part's
  client-observed Anchored value, forcing it anchored while hidden, then restoring that saved value
  when revealing the tile.
- Changed bought-tile reveal to force every real tile BasePart Anchored = true instead of restoring
  the saved value. This matches PlotService's server contract that spawned plot geometry is static
  world geometry, and prevents streamed/client-observed false values from locally unanchoring parts.
- Confirmed the other GAME-side Anchored = false write is for equipped resource tool clones, not
  plot tile geometry.
- Updated GAME_OVERVIEW with the anchored reveal contract.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.7  -  Resource Node Streaming Guard For Bought Tiles
Date: 2026-07-10
Collaborator: Logan
Agent: Codex

Edits:
- Hardened Server.GAME.World.PlotService to stamp every spawned resource node with
  ExpectedResourceParts before the tile enters workspace, so clients know how many BaseParts the
  full node should contain.
- Hardened Client.GAME.Resources.ResourceNodeController to wait for the expected full resource
  model before creating "_ResourceVisual/_Full", preventing a streamed Holder-only tree from being
  cached as the complete full state.
- Changed the existing _Full re-wrap path and added a late-child adoption guard so authored parts
  that arrive after registration are moved into _Full instead of being stranded outside the visual
  wrapper or deleted.
- Forced bought-tile rise clone BaseParts back to LocalTransparencyModifier = 0 so the clone cannot
  inherit the hidden local state from the real tile it is visually replacing.
- Updated GAME_OVERVIEW with the clone-only tile rise contract and resource-node streaming guard.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.6  -  Rigid Tile Rise For Nested Resource Models
Date: 2026-07-10
Collaborator: Logan
Agent: Codex

Edits:
- Reworked Client.GAME.World.PlotExpansionController.RunRiseTween so freshly bought tiles no longer
  sink every BasePart independently while the tile is still streaming in.
- Incoming tile parts are now temporarily frozen, collision-disabled, and hidden at their server
  final frame until ExpectedParts has replicated or the safety timeout expires.
- The client then moves the complete tile Model down once with PivotTo and rises the whole Model
  rigidly to the server-provided RisePivot, preserving nested model offsets such as a tree Holder
  PrimaryPart plus separate mesh children.
- Ultra-late parts that arrive during the rise still receive the current whole-model offset from
  their final server CFrame before being revealed.
- Updated GAME_OVERVIEW with the corrected bought-tile rise contract.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.5  -  Resource Node Visual Ownership Overhaul
Date: 2026-07-10
Collaborator: Logan
Agent: Codex

Edits:
- Rebuilt Client.GAME.Resources.ResourceNodeController's visual pipeline so each live node owns one
  local "_ResourceVisual" folder instead of loosely parenting cached state models in and out of the
  node. Runtime cleanup now disconnects signals and destroys the visual root.
- Destroyed-state models now align by their PrimaryPart CFrame against the authored node
  PrimaryPart CFrame, fixing state models spawning at the wrong location when their model pivot
  differs from the intended base/reference part.
- Visual clones and wrapped authored visuals are marked ResourceNodeVisual and stripped of any
  ResourceNode_* CollectionService tags, preventing client visuals or tagged destroyed-state assets
  from registering as a second tree.
- Added shared live-node filtering in Shared.GAME.Resources.ResourceNodeUtils and applied it on the
  server, ResourceNodeController, and ToolEquipController so only real workspace node Models are
  tracked; ReplicatedStorage templates are ignored while newly cloned nodes can briefly wait to
  enter workspace.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.4  -  Fix Resource Node Visual Offset On Wrap
Date: 2026-07-10
Collaborator: Logan
Agent: Claude (Fable 5)

Edits:
- Fixed nodes whose visual jumped "crazy high" off their primary part when the client took them over.
  ResourceNodeController.WrapAuthoredVisual chose an ARBITRARY part as the _Full model's PrimaryPart
  when the node's real PrimaryPart was nested, so _Full's pivot disagreed with BasePivot (captured
  from the Node), and ShowState's PivotTo offset the whole visual by that gap.
- WrapAuthoredVisual now preserves the node's authored PrimaryPart (even nested) as _Full's pivot,
  falling back to the first BasePart only if there is none.
- RegisterNode now captures BasePivot from the wrapped model (FullModel:GetPivot()) instead of the
  Node, so re-placing state 0 is a no-op and destroyed-state clones share that exact pivot.
- Asset note: destroyed-state models (First/Second/Third) should have their PrimaryPart at the same
  reference spot (e.g. the base) as the node's PrimaryPart so they align when placed at BasePivot.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.3  -  Fix Resource Nodes Fighting The Tile Rise Tween
Date: 2026-07-10
Collaborator: Logan
Agent: Claude (Fable 5)

Edits:
- Found the real cause of tile parts "scattering then staying put" on bought tiles: the resource
  node client controllers registered tree/rock nodes WHILE the tile was mid buy-rise, capturing a
  transient (sunk/moving) pivot and reparenting the node parts into a _Full model pinned to that
  stale pivot - fighting PlotExpansionController's rise tween over the same parts. Non-node tile
  parts were fine; only nodes displaced. (The v0.3.2 rise rewrite was correct but not the cause;
  its "Tweening" attribute is now used to coordinate the two systems.)
- New: ResourceNodeUtils.WaitForOwningTileSettled(Node) - yields until the node's owning plot tile
  finishes its rise, using the tile's server-set "JustBought" + client "Tweening" attributes (5s
  safety timeout; returns immediately for nodes not on a rising tile).
- Client.GAME.Resources.ResourceNodeController + ToolEquipController now defer node registration
  (pivot/position capture, visual wrap) until WaitForOwningTileSettled returns. During the rise the
  node parts ride along as ordinary anchored tile geometry, then the node system takes over at rest.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.2  -  Fix Rise Tween Stranding Streamed-In Tile Parts
Date: 2026-07-10
Collaborator: Logan
Agent: Claude (Fable 5)

Edits:
- Root-caused the "parts of tiles not at the right Y" bug: the client rise tween started on
  LandFolder.ChildAdded (fires when the tile MODEL replicates) and positioned parts relative to a
  half-replicated model, so parts that streamed in later could settle at the wrong Y. Server
  placement was already correct; only bought-tile rises were affected.
- Server (PlotService.AddPlot): on JustBought tiles, set attributes ExpectedParts (BasePart count)
  and RisePivot (authoritative final pivot) before parenting, so the client can wait for full
  replication and rise to a known pivot.
- Client (PlotExpansionController.RunRiseTween): rewritten to sink every part by a pure world-Y drop
  as it arrives, WAIT until BasePart count >= ExpectedParts (3s safety timeout), then rigidly rise
  the complete tile from the sunk pivot to RisePivot. Ensures PrimaryPart is set so PivotTo and
  EndPivot share one reference frame; keeps the final-footprint floor collider.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.1  -  Tool Animations (axe idle + swing)
Date: 2026-07-10
Collaborator: Logan
Agent: Claude (Fable 5)

Edits:
- New: Client.GAME.Resources.ToolAnimator - plays the local player's tool animations (looping Idle
  while holding a tool, one-shot Swing per hit) on the character's Animator, reusing RIVET
  AnimationTrackCache. Idle = Action priority, Swing = Action2 so the swing overrides the hold pose;
  re-applies the held idle on respawn (new Animator).
- Added ResourceNodeCatalog.ToolAnimations keyed by tool: Axe { Idle = rbxassetid://135381165662958,
  Swing = rbxassetid://99148044353296 }. Pickaxe Idle/Swing left as "" placeholders to fill later.
- Wired ToolEquipController to call ToolAnimator.SetHeldTool when the desired tool changes, and
  ResourceNodeController to call ToolAnimator.PlaySwing on chop click. Started ToolAnimator in
  Client.GAME.GameBootstrap.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.3.0  -  Resource Node System (mining/chopping + auto-equip tools)
Date: 2026-07-10
Collaborator: Logan
Agent: Claude (Fable 5)

Edits:
- New server-authoritative resource node system for gatherable nodes tagged "ResourceNode_<Name>"
  on plots. Server owns state/materials/regrow/tool-equip and never tweens; clients render feel by
  watching the authoritative "ResourceState" attribute.
- New: Shared.CONFIG.Content.ResourceNodeCatalog (per-node data: Category Wood/Stone -> Axe/Pickaxe,
  material-per-hit, interaction, animation placeholder; global Settings: tag prefix, ToolEquipRange
  13, RegrowDelay 30s, RegrowStep 1s, hit debounce, asset/tool folder names; DestroyStates order).
- New: Shared.GAME.Resources.ResourceNodeUtils (tag<->node resolution, category/tool lookup, chop
  range, max state, node pivot, destroyed-state asset resolution).
- New: Server.GAME.Resources.ResourceNodeService (tracks all catalog tags incl. nodes from newly
  bought plots; validates chop by distance+state+debounce; grants materials via InventoryService;
  advances ResourceState + sets LastChopDir; schedules 30s regrow that steps state back to 0;
  server-replicated tool equip auto-detecting Tool vs Model with a light in-range sanity check).
- New: Client.GAME.Resources.ResourceNodeController (per-node animation loop off the ResourceState
  attribute: hit = white Highlight pulse + spring model away from chopper + swap to next
  destroyed-state model; regrow = size pulse + swap down; caches the authored full model for
  restore; sends RequestChop on click/tap within a Wood node's ChopRange).
- New: Client.GAME.Resources.ToolEquipController (proximity scan ~0.15s; closest node within
  ToolEquipRange decides the tool; only fires EquipTool when the desired tool changes).
- Added ItemCatalog materials: Mushroom (Common), Diamond (Epic).
- Wired Server.GAME.GameBootstrap (ResourceNodeService) and Client.GAME.GameBootstrap
  (ResourceNodeController + ToolEquipController).
- Scope: only Wood nodes are interactive (click-to-chop) for now; Stone nodes only auto-equip the
  pickaxe (mining interaction TBD, per Logan). Animations are placeholder springs/pulses until real
  animation is added.
- REMOTES PENDING: Communication.GAME.Resources.RequestChop + EquipTool (RemoteEvents) still need
  to be created (Studio MCP was offline during this change; code WaitForChilds them, never creates
  them at runtime).
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.2.9  -  Per-Pad Surface Raycast For Uneven Ground
Date: 2026-07-10
Collaborator: Logan
Agent: Claude (Fable 5)

Edits:
- Fixed Client.GAME.World.PlotExpansionController.PlacePadOnSurface so each BuyPrompt pad raycasts
  down against the WHOLE plot's geometry and takes the topmost surface hit, instead of raycasting
  the flat RootPart first (which pinned every pad to the base height and let pads clip through
  raised/uneven ground). RootPart is now a fallback only for edge overhang.
- Documented that non-ground helper parts (hitboxes, billboard adornees, station visuals) should be
  CanQuery = false so pads never land on top of them.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.2.8  -  Static Plot Geometry Spawn Guard
Date: 2026-07-10
Collaborator: Logan
Agent: Codex

Edits:
- Hardened Server.GAME.World.PlotService so every cloned plot tile BasePart is anchored and has
  assembly velocity cleared before the tile is parented into workspace.
- Re-applied the static geometry guard after the rigid placement transform, preventing mixed
  anchored/unanchored authored tile assets from separating when physics starts.
- Updated GAME_OVERVIEW with the static plot geometry spawn contract.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.2.7  -  Rigid Plot Placement And Rise Animation
Date: 2026-07-10
Collaborator: Logan
Agent: Codex

Edits:
- Replaced per-BasePart plot placement in Server.GAME.World.PlotService with one rigid model
  PivotTo transform that applies the island slot's X/Z position and horizontal rotation while
  preserving every authored part offset and exact authored Y height.
- Reworked Client.GAME.World.PlotExpansionController's purchase rise animation to tween the
  complete model pivot without unanchoring parts or creating temporary WeldConstraints.
- Applied the same current rise transform to any late-replicating BaseParts, temporarily froze any
  originally-unanchored parts, and restored original anchoring/collision settings after the tween.
- Updated GAME_OVERVIEW with the corrected rigid placement and animation contract.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.2.6  -  Exact Authored Tile Part Heights
Date: 2026-07-08
Collaborator: Logan
Agent: Codex

Edits:
- Replaced model-pivot-based plot tile placement with per-BasePart placement in
  Server.GAME.World.PlotService.
- Each cloned tile part now copies its authored storage Y position exactly, while only X/Z and
  horizontal rotation are transformed into the player's workspace plot slot.
- Removed the unused template relative pivot helper and updated GAME_OVERVIEW with the corrected
  height contract.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.2.5  -  Preserve Tile Heights And Surface Prompts
Date: 2026-07-08
Collaborator: Logan
Agent: Codex

Edits:
- Updated Server.GAME.World.PlotService tile placement so plot slot parts move/rotate islands
  horizontally while each cloned authored tile keeps its original template pivot Y height.
- Updated Client.GAME.World.PlotExpansionController BuyPrompts setup to raycast downward per pad
  from above the pad and place each touch/visual pad on top of the current tile surface.
- Added PlotExpansionConfig.BuyPromptRaycastHeight and BuyPromptSurfaceOffset for tuning surface
  prompt placement.
- Updated GAME_OVERVIEW with the height-preservation and surface-raycast prompt contract.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.2.4  -  Starter Tile SpawnLocation
Date: 2026-07-08
Collaborator: Logan
Agent: Codex

Edits:
- Updated Server.GAME.World.PlotService so player initial spawns and respawns resolve the
  SpawnLocation descendant inside the player's cloned "0,0" plot tile.
- Assigned Player.RespawnLocation to that cloned SpawnLocation when available, while retaining the
  server-side double PivotTo correction after character load.
- Hardened saved plot normalization so StartingPlots, including "0,0", are always present even if
  an older save is missing them.
- Kept the old "0,0" PrimaryPart spawn height as a fallback only if the authored SpawnLocation is
  missing.
- Added PlotExpansionConfig.StarterSpawnName and updated GAME_OVERVIEW with the new spawn contract.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.2.3  -  Plot Slot Anchors And Player Spawn
Date: 2026-07-08
Collaborator: Logan
Agent: Codex

Edits:
- Updated Server.GAME.World.PlotService to use workspace.GAME.Plots as the authored island slot
  folder, reading numbered placement parts there instead of requiring workspace.GAME.IslandSpawns.
- Preserved slot part CFrames when spawning islands, so authored position and rotation both apply.
- Spawned players directly above the PrimaryPart of their cloned "0,0" plot tile instead of offset
  from the invisible island Origin.
- Updated client grid tracking and BuyPrompts placement to use the rotated island origin/tile
  CFrames, keeping pad behavior aligned with authored slot rotation.
- Updated PlotExpansionConfig and GAME_OVERVIEW with the new workspace placement contract.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.2.2  -  Authored Plot Asset Expansion Test
Date: 2026-07-08
Collaborator: Logan
Agent: Codex

Edits:
- Updated the plot expansion system to use ReplicatedStorage.Assets.GAME.Plot as the authored
  island model, with each unlockable tile cloned from a unique coordinate-named child model
  such as "0,0" or "1,0". Removed reliance on a generic Plot / UniquePlots asset structure.
- Updated client buy prompts to clone ReplicatedStorage.Assets.GAME.BuyPrompts directly, show
  prompts only for neighboring authored tile assets, and use comma coordinate names.
- Set PlotExpansionConfig.FreePlotUnlocks = true for testing, so touching a visible BuyPrompt
  unlocks the target tile without requiring inventory materials.
- Added session-level unlocked plot caching so Studio tests can expand even when RIVET profile
  data is unavailable because Studio API access is disabled.
- Updated GAME_OVERVIEW with the new asset contract and temporary free-unlock behavior.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.2.1  -  Disable RIVET Roll/Upgrade UI
Date: 2026-07-08
Collaborator: Logan
Agent: Codex

Edits:
- Set Shared.CONFIG.Core.MasterConfig.Systems.RollAndUpgradeUI = false because the RIVET
  roll/upgrade UI is not part of this game.
- Updated GAME_OVERVIEW to record that this UI is intentionally disabled for Timberlike.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.2.0  -  Backend Inventory + Timer System
Date: 2026-07-08
Collaborator: Logan
Agent: Codex

Edits:
- New GAME backend inventory layer under Server.GAME.Inventory: InventoryStateStore,
  TimedEffectService, InventoryService, and ProducerService.
- Added Shared.CONFIG.Inventory.GameInventoryConfig for currency keys, timed effects, gift reward
  tables, and generic passive producers.
- Extended Shared.CONFIG.Content.ItemCatalog with starter materials, potions, and gift boxes:
  Logs, Planks, Stone, IronOre, IronIngot, CashPotion, LuckPotion, MutationPotion, StarterGift,
  ResourceGift. Kept legacy Materials for prototype compatibility.
- Extended Shared.CONFIG.Data.PlayerDataTemplate with replicated/force-synced GameInventoryState
  { ActiveEffects, Producers } while continuing to use RIVET Inventory and Wallet keys.
- Wired Server.GAME.GameBootstrap to start timed effects, inventory remotes, and producers before
  PlotService.
- Routed plot expansion material purchases through InventoryService.PayCost and changed fallback
  plot costs from Materials to Logs.
- Hardened backend writes to return DataNotReady while RIVET player data is unavailable, and
  hardened plot shared-module resolution against duplicate empty Shared.GAME folders in Studio.
- Created/verified Studio remotes under Communication.GAME.Inventory: ForceEquip (RemoteEvent),
  UseItem/OpenGift/ClaimProducer (RemoteFunctions).
- Decisions locked by Logan: hybrid stack/meta inventory, Cash/Gems technical currency keys,
  potions apply timed effects, gifts support stacked + meta variants, producers are online-only
  with saved unclaimed output and no offline catch-up, backend/remotes only with no UI yet.
- RIVET framework code was not modified.
]=]

--[=[
VERSION 0.1.0  -  Plot Expansion System (ported from Timber 2)
Date: 2026-07-08
Collaborator: Logan
Agent: Claude (Fable 5)

Edits:
- Ported Timber 2's grid plot expansion system into GAME code (studied via MCP from the
  "Timber 2!" reference place; rewritten to RIVET conventions, not copy-pasted).
- New: Shared.CONFIG.World.PlotExpansionConfig (grid size 30, bounds +-5, starting plot 0_0,
  authored material costs + Timber 2 distance-curve fallback, asset/world names, tween feel).
- New: Shared.GAME.World.PlotExpansionUtils (coords parsing/bounds/neighbors, SmartRound and
  expansion cost curve ported 1:1 from Timber 2's Balancer, material cost text formatting).
- New: Server.GAME.World.PlotService (island slot claim from workspace.GAME.IslandSpawns,
  per-player plot folders under workspace.GAME.Plots, plot spawning from Assets.GAME.Plots
  templates with UniquePlots coord overrides, validated BuyPlot purchases: bounds + adjacency +
  InventoryManager material costs, PlotsUnlocked persistence via GameStore, PlotMods hook).
- New: Server.GAME.GameBootstrap / Client.GAME.GameBootstrap entrypoints (explicit .Start()).
- New: Client.GAME.World.PlotExpansionController (stood-on chunk tracking, buy pad fade-in
  toward locked in-bounds neighbors, material price billboards green/grey by affordability,
  instant buy on pad touch - no confirmation per Logan, JustBought rise tween).
- CONFIG edits: PlayerDataTemplate + PlotsUnlocked key (replicated + force-synced);
  ItemCatalog + placeholder "Materials" item; MasterConfig.Systems.Inventory = true.
- Remote created via MCP (approved): Communication.GAME.Plots.BuyPlot (RemoteEvent).
- Decisions locked by Logan: materials-based unlock costs (placeholder "Materials" item),
  authored per-coord cost table with formula fallback, no purchase confirmation UI, Timber 2
  grid numbers, unique plot templates in scope; debris plots / plot customization / rotation /
  vegetation auto-spawn NOT ported.
- Reuse notes: WorldButtonManager evaluated for buy pads but T2's exact pad behavior kept per
  request; ToastsService/InventoryClient/ValueFormatUtils/GameStore reused instead of T2's
  Notification/DataStore2/Format equivalents.
- Studio setup still required (see GAME_OVERVIEW section 14b): Assets.GAME.Plots templates,
  workspace.GAME.IslandSpawns anchors, SFX.GAME Expand sound.
]=]

--[=[
VERSION 0.0.1  -  Baseline Setup
Date: 2026-06-30
Collaborator: Logan Speidel
Agent: Claude (Opus 4.8)

Edits:
- Established the design baseline for "Timberlike" (working title) from the Timber 3 Design
  Philosophy doc. No game code written; documentation only.
- Rewrote Server.GAME_OVERVIEW (init) to capture the full vision, status-tagged per system
  (CONFIRMED / PROPOSED / TBD): design philosophy, core gameplay loop, world structure
  (private islands + shared Center Island), canonical terminology, economy, resource processing,
  axe progression, island plots, dynamic island events, world events, Center Island, future
  ideas, current implementation state, and open questions.
- Locked decisions: working title "Timberlike"; full-vision status-tagged overview; core loop is
  CONFIRMED, all other systems PROPOSED; private-islands + shared-Center world model; Mega Tree
  (per-biome boss) kept distinct from SUPER Mega Tree (world event).
- Left TBD (kept loose): final name, currency model, inventory model, per-system MVP scope, biome
  names/themes, GAME folder scaffolding.
- Added the per-game rules section to Server.AGENT_RULES_GAME (guardrails + conventions).
]=]