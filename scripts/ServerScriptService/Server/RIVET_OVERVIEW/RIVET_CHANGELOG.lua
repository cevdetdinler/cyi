-- RIVET_OVERVIEW.RIVET_CHANGELOG   (Server.RIVET_OVERVIEW.RIVET_CHANGELOG)
-- Running changelog for the RIVET framework. Newest entry on top.
--
-- HOW TO USE
--   Every time RIVET framework code or AGENT_RULES_RVT is edited (RIVET EDIT MODE), add an
--   entry here and bump the version in Server.RIVET_OVERVIEW. Version format X.Y.Z:
--     X = RIVET (always 1)   Y = major rewrite number   Z = small tweak of this rewrite
--   Bump Z for small tweaks/fixes; bump Y (reset Z to 0) for a major rewrite.
--   Required entry fields: version, date, collaborator, agent, edits.
--   If the collaborator name is unknown, ask before finalizing the changelog entry.

--[=[ ============================================================================================

VERSION 1.13.47
Date: 2026-10-15
Collaborator: Marc
Agent: Opus 5
Approved: yes - Marc said "yes" to the proposed fix after the live error-report review (GAME v3.9.476).

REPORT: live error report (Errors and warnings by count, exports 11-15): "[PurchaseManager]
PlayerOwnsPass(<Player>, DoubleResources) gave up on PassesLoaded after 30s - answering false" x127, plus
PirateShip and others - 145 in all.

CAUSE: HandlePlayerAdded asked UserOwnsGamePassAsync for each of the 7 passes ONE AFTER ANOTHER, then each
subscription, and only set PassesLoaded after the last. Until then PlayerOwnsPass makes every caller wait -
including GAME's Double Resources check on every chop payout, for players who own no passes - so slow web
calls added up end to end. Separately, the backfill loop for players already in the server at boot was in
the file TWICE: anyone present at start (always the player in Studio) had ownership loaded by two threads
at once, the second resetting OwnedByPlayer and PassesLoaded under the first, BindToUpdate connected twice.

CHANGE (Server.RIVET.Commerce.PurchaseManager):
- HandlePlayerAdded: every pass and subscription is asked in its own thread; PassesLoaded is set once all
  have answered (or the player has left). Force-owned passes are marked without a web call, as before. A
  late answer for a player who already left is dropped instead of MarkOwned recreating their entry.
- The duplicated backfill loop removed (one loop).
- RIVET_OVERVIEW: version bumped, PurchaseManager notes say ownership is asked in parallel.

TESTED in Studio play: PassesLoaded set, no errors; the same 7 ownership calls took 0.04-0.05s one after
another and 0.01s together (Studio answers them from cache - the live difference is a single slow web call
no longer multiplying).

]=]

--[=[ ============================================================================================

VERSION 1.13.46
Date: 2026-10-01
Collaborator: Marc
Agent: Opus 5.5
Approved: yes - the cause and the smallest patch were explained first (GAME v3.9.269 summary); Marc:
"ok".

REPORT: Marc - "we need to fix banner clipping fully" (banners overlapping, covered by menus). Part of
it was RIVET's: toasts were drawn UNDER the game's menus, so a refusal toast raised from inside a menu
("Not Enough Logs", "can't afford") could be hidden by that very menu. Seen in play: the toast lines
inside the Settings panel area were dimmed behind it.

CAUSE: the Toasts folder lived in RivetUI, and RivetUI and the game's GameUI are both DisplayOrder 0 -
GameUI rendered above it. Flipping the two ScreenGuis was measured and rejected: RivetUI.GameBars
BottomBar and StarterPackBanner frames overlap 3-5 game menus and would then cover them.

CHANGE:
- NEW StarterGui.RivetToasts (ScreenGui, authored in Edit): DisplayOrder 1, and RivetUI's own
  ResetOnSpawn / IgnoreGuiInset / ZIndexBehavior / ScreenInsets / SafeAreaCompatibility /
  ClipToDeviceSafeArea / Enabled copied over, so placement is identical. RivetUI.Toasts (NotificationHolder,
  LargeToastHolder, Hint) moved into it unchanged.
- Shared.RIVET.UX.ToastsService.GetNotificationHolder: looks in RivetToasts first, then RivetUI
  (TOAST_SCREEN_NAMES), so a place that has not moved the folder still works.
- Nothing else in RIVET referenced the Toasts folder (swept).

GAME SIDE (v3.9.270): LayoutConfig.StrokeRoots gains "RivetToasts" (toasts keep their phone stroke/text
corrections) and the ToastHint path; RewardsController's loot-banner lift reads RivetToasts first.

VERIFIED in play: toasts spawn into RivetToasts and draw over an open InventoryMenu (screenshot); after a
respawn the rebuilt RivetToasts receives toasts (5 seen); loot banner still lifts over them (118px over 4
toasts, 0 settled overlaps). No errors.

]=]

--[=[ ============================================================================================

VERSION 1.13.45
Date: 2026-09-28
Collaborator: Marc
Agent: Opus 5.5
Approved: yes - cause and the smallest patch were explained first; Marc: "yes apply the RIVET gamepad
cursor fix".

REPORT: live error export - "Cannot set GamepadService.EnableGamepadCursor on Players.<Player>.PlayerGui.
GameUI.<Menu> because it is outside the viewport", ~209 rows across MerchantMenu, WorkersMenu,
AxeUpgradeMenu and PickaxeUpgradeMenu.

CAUSE: MenuController.OpenUI enabled the gamepad cursor inside its 0.05 s delay, BEFORE the final
TweenPosition - while the frame still sat 0.05 above its resting place. For the tall menus that is partly
off-screen, the engine refuses, and the console player gets that menu with no cursor.

CHANGE (Client.RIVET.UX.MenuController, OpenUI only): the final tween runs first; the cursor is enabled
0.06 s later - after the 0.05 s tween has landed - and only if MenuController.CurrentUI is still that
frame and it is Visible (a menu closed or swapped in the meantime is left alone). pcall'd. Nothing else
in OpenUI moved; PC and mobile are untouched (Platform == "Console" gate unchanged).

NOT TESTABLE IN STUDIO without a controller - the gate is InputService.Platform == "Console". Verify on
a pad: open the merchant and the upgrade menus; the cursor should appear on each.

GAME-side changelog: v3.9.251.
]=]

--[=[ ============================================================================================

VERSION 1.13.44
Date: 2026-09-24
Collaborator: Marc
Agent: Opus 5.5
Approved: yes - the double load was explained with the call chain and the patch proposed; Marc: "yes".

REPORT: client Scripts CPU spiked (~7ms) right at a server restart, concurrent players went 30 -> 10,
and "some players crashing cuz of it".

CAUSE: SoftShutdownManager moves everyone to a reserved server of the SAME place, with TeleportData
IsTemporaryServer, then SoftShutdownClient sends them back 5s later. Only the restart screen knew
about the flag. On that temporary server the full game ran: RivetBootstrap loaded every profile (taking
the session lock the real server then waits out), the game built islands, and every client system
started. So one restart = two full loads per player within about a minute - the heaviest moment a weak
device sees, and a plausible crash.

EDITS:
- Server.RIVET.RivetBootstrap: returns before requiring anything when game.VIPServerId ~= "" and
  game.VIPServerOwnerId == 0 - the same test SoftShutdownManager.Start already uses. Nothing else in
  the place reserves servers (searched).
- Client.RIVET.Bootstrap.GameplayBootstrap: returns when
  TeleportService:GetLocalPlayerTeleportData().IsTemporaryServer == true (pcall'd).
- RIVET_OVERVIEW: 1.13.44 plus a WAITING ROOM note under SoftShutdownManager.
- SoftShutdownClient, SoftShutdownManager, SoftShutdownGuiFactory: unchanged. The client script is
  separate and still shows the screen and teleports back.
Game-side counterparts: GAME_CHANGELOG 3.9.208.

TESTED: normal Studio play still boots fully (plot built, GameUI/RivetUI, RivetClientBootstrapStarted,
PlotLoaded, no errors). The temporary-server branch CANNOT run in Studio (no reserved server, no
teleport data) - watch the next live restart.

=============================================================================================== ]=]

--[=[ ============================================================================================

VERSION 1.13.43
Date: 2026-09-24
Collaborator: Marc
Agent: Opus 5.5
Approved: yes - the race was explained with the call chain and the smallest patch proposed; Marc:
"yes apply the fix".

REPORT: Marc opened the live game and every leaderboard listed players twice; a few minutes later it
was back to one each.

CAUSE: LeaderboardManager.PaintLeaderboardHolder clears the holder's rows, then appends one row per
entry with a Players:GetNameFromUserIdAsync YIELD before each, and only sets PaintedHolders[Holder]
at the end. A second paint of the same holder starting inside that window - PaintNew still sees it
unpainted (an island carrying a board arriving mid-paint), or the pass reaches it - cleared it again,
and then both loops kept appending. The result was a doubled list until the next full pass (UpdateRate
300s) cleared and repainted once. Nothing wrong in the OrderedDataStore; purely the paint.

EDIT (Server.RIVET.Progression.LeaderboardManager):
- New weak-keyed PaintTokens (Holder -> token). PaintLeaderboardHolder takes a fresh token right
  after the template check, before its clear.
- After each name lookup, and before cloning the row, it returns if PaintTokens[Holder] is no longer
  its token. The newer paint's clear has already removed the older one's rows, so one set remains.
- RIVET_OVERVIEW: version 1.13.43; LeaderboardManager section gained a ONE PAINT PER HOLDER note.

Not touched: the store writes, GetSortedAsync, PaintNew's guards, the pass loop.

TESTED: see GAME_CHANGELOG 3.9.204.

=============================================================================================== ]=]

--[=[ ============================================================================================

VERSION 1.13.42
Date: 2026-09-22
Collaborator: Marc
Agent: Opus 5
Approved: yes - the finding was explained with the call chain and Marc chose "Both fixes".

EDIT: PurchaseManager.PlayerOwnsPass - the wait on PassesLoaded is now BOUNDED.

    -- before
    if not Player:GetAttribute("PassesLoaded") then
        repeat task.wait() until Player:GetAttribute("PassesLoaded")
    end

    -- after
    local Deadline = os.clock() + PASSES_LOADED_TIMEOUT      -- 30
    while not Player:GetAttribute("PassesLoaded") and Player.Parent and os.clock() < Deadline do
        task.wait()
    end
    -- + a warn when the deadline is reached

WHY. Players reported workers bought from the hut standing still and doing nothing. Marc: "the issue
with the workers happened again ... this time after 6 mins it fixed itself", and then the detail that
made it findable - "it happened when they were initially bought from the worker hut".

THE CHAIN. WorkerService.SpawnWorker parents the rig at line 1052, calls ApplyLevel at 1088, and
connects the worker's locomotion Heartbeat at 1093. ApplyLevel asks OwnsSuperWorkers, which lands
here. With PassesLoaded not yet set this spun forever, so everything downstream of line 1088 never
ran: no locomotion, no overhead badge, no appearance. The rig was parented and visible and completely
inert. When the flag finally flipped the rest of the spawn completed in one go - which is exactly the
six-minute self-repair - and a rejoin avoided it entirely because passes load before the player can
reach the hut.

THE TELL WAS VISIBLE IN THE SCREENSHOT. The Miner rig ships an authored name tag reading
"OnlyTwentyCharacter's  Miner" with Enabled = true, and the ONLY thing that ever disables it is
EnsureBadge - downstream of this same yield. So the wrong name tag and the frozen worker were never
two bugs. The workers also wore the base rig's helmet rather than an outfit set, because
ApplyAppearance is at line 1111, further downstream still.

THIS FILE ALREADY KNEW. The GetOwnedRemote handler further down bounds its own wait and says why:
"this is bounded rather than an open repeat. Waiting forever on a player who will never have the
attribute leaves the invoke hanging." That reasoning was never applied to PlayerOwnsPass itself -
the function eight GAME services actually call: MagicEventService, ResourceNodeService,
ProcessingService, MerchantService, WorkerService, GiftService and BoatService twice. Any of them
could hang the same way; workers merely made it visible.

BEHAVIOUR CHANGE, deliberately. A timeout answers "not owned" where the old code answered nothing
at all. A pass holder can therefore be briefly under-served if the load is pathologically slow,
which is the safe way round - the alternative is a caller stopped for the rest of the session.
Player.Parent is checked as well, so someone leaving mid-wait frees the thread at once.

VERIFIED in play: PlayerOwnsPass returned after exactly 30.0s with PassesLoaded forced false, where
the old code never returns, and logged the new warn. With the attribute true it answers immediately.
Workers spawn, badge reads "Lvl. 5", no stray name tag, and they move.

Paired with GAME v3.9.179, which stops WorkerService asking this mid-spawn at all.

]=]

--[=[ ============================================================================================

VERSION 1.13.41
Date: 2026-09-17
Collaborator: Marc
Agent: Opus 5
Approved: yes - the finding was explained and Marc answered "all six".

EDIT: MenuController and HotbarPlus - three module-level tables keyed by Instance are now weak-keyed.

    MenuController.OriginalMenuSizes      setmetatable({}, { __mode = "k" })
    MenuController.OriginalMenuPositions  setmetatable({}, { __mode = "k" })
    HotbarPlus.WiredBackpacks             setmetatable({}, { __mode = "k" })

WHY. Marc: "my ram usage seems to go up", then the detail that made it findable - "it's mostly untracked
memory". He also guessed the area before I did: "is it related to menu buttonize not clearing some
stuff". It is, though not in the way either of us first thought.

NOT THE CONNECTIONS. Buttonize has no already-bound guard and stacks about fourteen connections if
called twice on one button - but all 83 call sites bind freshly-created instances, so those connections
die with the button they were made on. That was checked before looking further.

IT IS THE BOOKKEEPING. OriginalMenuPositions and OriginalMenuSizes remember a menu's authored geometry
so the open and close tweens can return to it, keyed by the MenuFrame. Those frames live in RivetUI,
which is ResetOnSpawn = true, so all 285 descendants of RivetUI.Menus are destroyed and re-cloned on
EVERY RESPAWN. Held in a strong table, each death pinned another set of dead frames - and their entire
subtree - for the life of the session. WiredBackpacks is the same fault on the Backpack, which Roblox
also recreates per respawn.

AND THAT IS PRECISELY WHY IT READ AS UNTRACKED. A destroyed Instance still referenced from Lua leaves
the engine's Instances bucket, because it is no longer in the DataModel - but its memory cannot be
freed, because Lua still holds it. It stops being counted and does not go away, so it is invisible in
every tag except the catch-all.

NO BEHAVIOUR CHANGE. A weak key is collected only when the instance is unreachable EVERYWHERE, and a
live parented frame is always reachable through the DataModel - so every lookup that matters still
resolves. The values are a UDim2 and a boolean and never reference their key, so there is no ephemeron
keeping the pair alive either. That was checked, not assumed.

THE GENERAL RULE now in RIVET_OVERVIEW section 9: anything REMEMBERED about a RivetUI instance belongs
in a weak-keyed table. The older "rebind on respawn" rule covers connections and says nothing about
tables, which is the gap this fell through. Keep a table strong only when its value needs explicit
teardown - then clean it up by hand instead.

VERIFIED: both files compile; no strong declaration of any of the three remains; a live weak-keyed entry
is still readable. NOT VERIFIED, and it should not be claimed: that a dead entry is actually collected.
Roblox restricts collectgarbage, so a GC cycle cannot be forced from here - that half rests on defined
__mode semantics rather than on a measurement.

]=]

--[=[ ============================================================================================

VERSION 1.13.40
Date: 2026-09-17
Collaborator: Marc
Agent: Opus 5
Approved: yes - the change was described and explicitly approved before the file was touched.

EDIT: Server.RIVET.Progression.LeaderboardManager - optional per-game account exclusion.

WHY. Marc: "can you make it that me and alex do not show up in the leaderboard". Developers hold /dev,
which makes everything cost 5 and plots free, so their totals are not comparable with a player's and a
board topped by the people who made the game tells a visitor nothing.

WHAT CHANGED:

    local function IsExcluded(UserId)
        local List = LeaderboardConfig.ExcludedUserIds
        return type(List) == "table" and table.find(List, UserId) ~= nil
    end

and one `if IsExcluded(Player.UserId) then continue end` at the top of the per-player loop in
UpdateWorldLeaderboard, beside the two skips already there (Raw ~= nil, Value > 0).

OPTIONAL, AND READ AS A PLAIN ARRAY. A game whose LeaderboardConfig has no ExcludedUserIds ranks
everybody - the behaviour every other game on RIVET already has. Read directly rather than through a
config helper so a config without one is simply a config without one rather than an error, which keeps
this framework-safe: RIVET must not require a key its games have never heard of.

THE WRITE SIDE ONLY, AND THAT IS THE IMPORTANT HALF OF THIS ENTRY. Rows an excluded account ALREADY
holds are untouched, because nothing rewrites a key it has stopped writing - so on its own this would
FREEZE an old rank on the board for ever, which is the exact opposite of excluding someone. Removing
them belongs to the game layer, which owns the decision and already had the tool: Timberlike calls
LeaderboardService.ClearPlayer from a join handler. Anyone adding an exclusion list to another game
needs both halves or they will ship the frozen-rank version of this.

VERIFIED: compiles; IsExcluded is defined at line 55 against its use at 215; and the behaviour was run
against Timberlike's real config - 441560575 and 123808660 excluded, 4062263585 and an ordinary UserId
not - checked BOTH through the config's own IsExcluded helper and through the raw table.find path this
file uses, so the two cannot disagree about who is excluded.

]=]

--[=[ ============================================================================================

VERSION 1.13.39
Date: 2026-09-17
Collaborator: Marc
Agent: Opus 5
Approved: yes - explained and approved before the edit was made.

EDIT: Server.RIVET.Progression.LeaderboardManager - a PaintNew that arrives during a pass is now
deferred instead of dropped.

WHY. Marc, of the live game: "my leaderboard doesn't load" ... "it was blank but after the refresh it
works fine, but there was a bug initially". Blank, then correct on the next cycle, is a cold-start
fault, and this is the mechanism:

    function LeaderboardManager.PaintNew()
        if not IsStarted or IsPassRunning then
            return
        end

PaintNew is the whole reason a board arriving between refreshes does not sit blank (1.13.32). Sharing
that early return with the not-started case meant a call landing DURING a pass was thrown away - no
RefreshRequested, no flag, nothing to come back to. The board then waited out UpdateRate, which this
game has at 300 seconds.

AND THE OVERLAP IS GUARANTEED ON EVERY SERVER START, which is why it presented as "initially". Start()
runs its first pass immediately and holds IsPassRunning across every board and every DataStore round
trip, and that is precisely the window in which islands stream in carrying their boards. So it was not
a race that sometimes bit - on a fresh server nearly every board hit it.

THE GUARD ITSELF WAS RIGHT AND IS KEPT. Its purpose is that PaintNew must not repaint a holder the loop
is painting at that moment. The defect was only that hitting it lost the request.

WHAT CHANGED:

    - New local RepaintAfterPass.
    - PaintNew splits the two conditions: not started still returns, and IsPassRunning sets
      RepaintAfterPass before returning.
    - The pass loop, immediately after IsPassRunning = false, honours the flag once via
      pcall(LeaderboardManager.PaintNew). Cleared BEFORE the call, so a board that appears during the
      sweep sets it again rather than being swallowed by it.

NO EXTRA DATASTORE TRAFFIC. The sweep paints from LastPages, which the pass filled moments earlier -
that is the same property PaintNew was built on in 1.13.32.

DELIBERATELY NOT INCLUDED, and raised with Marc separately: GetSortedAsync at the top of
UpdateWorldLeaderboard is the one DataStore call in this file with no pcall of its own, and its caller
pcalls the whole pass - so a throttle or timeout in production becomes a silently blank board with
nothing in the log. Real, but NOT what Marc reported: that failure would not heal itself on the next
cycle, and his did. Left for its own version rather than bundled into a fix for a different fault.

VERIFIED: compiles; the old combined guard is gone (a search for "if not IsStarted or IsPassRunning"
returns nothing); RepaintAfterPass is set in exactly one place and cleared in exactly one, before use.
Not playtested - the reproduction is a fresh server with islands loading, which Studio does not
meaningfully recreate.

]=]

--[=[ ============================================================================================

VERSION 1.13.38
Date: 2026-09-16
Collaborator: Marc
Agent: Opus 5

Head was 1.13.37 (mine). Scanned the whole file - no collision.

ONE GUARD: Server.RIVET.Analytics.FunnelAnalytics.Onboarding. Approved by Marc before the edit, while
building the tutorial onboarding funnel (GAME v3.9.109) and finding this underneath it.

    if not CanLog() then
        return
    end

moved to the TOP of the function, above the FunnelLogs read.

WHY THIS REVERSES A DELIBERATE DECISION

1.13.21 gated the four SENDING paths and deliberately left the local bookkeeping alone, on the
reasoning that muting telemetry must not change game state a caller can read back. That is right for
RoundsFinished, which GetRoundsFinished exposes as public API. It was wrong for FunnelLogs, and the
distinction is what this entry is for:

    FunnelLogs IS THE SEND DEDUPE. Onboarding refuses any step name already in that list. And the list
    is SAVED to the profile.

So writing it while muted recorded "already sent" about a step that had never been sent - and recorded
it permanently. The moment the flag went true, those steps were suppressed for those players for ever.

MEASURED IN TIMBERLIKE, which is how it surfaced: Systems.FunnelAnalytics has been FALSE since the
tutorial shipped in GAME v3.8.x until v3.9.109 turned it on. Every player who did the tutorial in that
window has all sixteen step names banked on their profile with not one of them sent. Without this fix
they would have been the only players who could never appear in the funnel - a funnel that
under-reports precisely the people who have played longest, with nothing in the console to say so.

NOTHING READS FunnelLogs, WHICH IS WHY THIS IS SAFE. Searched the whole place: the only references are
the write itself, the PlayerDataTemplate declaration, and documentation. The "state a caller reads
back" rationale does not apply to it - no caller reads it.

THE WRITE STILL PRECEDES THE SEND, unchanged and deliberately: two calls for the same step arriving
together would otherwise both pass the find() and both send. Recording first costs a stale profile
entry in the rare case the send itself throws, which is the cheaper of the two mistakes.

NOT VERIFIABLE IN STUDIO, and that is Roblox's rule rather than a limitation here: "Events can only be
sent from the server and in published games. Events can't be sent from the client or Studio." So this
change cannot be exercised by a playtest at all - what was checked is that the module loads, that
CanLog is now the first statement, and that no caller reads FunnelLogs. Section 6 of RIVET_OVERVIEW
updated with both the reversal and the Studio note.

============================================================================================ ]=]

--[=[ ============================================================================================

VERSION 1.13.37
Date: 2026-09-16
Collaborator: Marc
Agent: Opus 5

Head was 1.13.36 (mine). Scanned the whole file - no collision.

TWO LINES: Client.RIVET.Commerce.PurchaseController.LoadProductInfo. Approved by Marc before the edit,
after he pushed back on a GAME-side price fix with the right question:

    "what if other people have roblox plus and if they have regional pricing their pricing change
     so don't use fixed digits"

    MarketplaceService:GetProductInfo      ->  MarketplaceService:GetProductInfoAsync

Same arguments, same return shape, both already inside pcall. Behaviour today is identical; this is a
deprecation move, not a fix.

WHY IT IS WORTH AN ENTRY AT ALL

GetProductInfo is DEPRECATED, and Roblox's regional-pricing guide names GetProductInfoAsync as the call
for displaying region-correct prices. Pricing is the one place where quietly drifting behind the
platform costs either money or a player's trust, and a deprecated API is exactly the kind of thing that
stops picking up new pricing behaviour without announcing it.

MEASURED BEFORE CHANGING ANYTHING, across seven gamepasses and five developer products on a live client:
both calls returned identical values for all twelve. So nothing was broken and nothing is fixed - the
point is to be on the supported path when it next matters.

WHAT THE MEASUREMENT ALSO TURNED UP, which is the more useful finding: the returned dictionary carries
TWO prices, and only one of them is the player's.

    UserBasePriceInRobux    the list price, one number for everybody
    PriceInRobux            what THIS player actually pays

On a Premium test account, Cash_Huge read UserBasePriceInRobux 1999 and PriceInRobux 1600 - Roblox Plus
taking its 20%. This module already returned PriceInRobux and therefore was already correct; it simply
was not written down anywhere, so section 7 now says it plainly along with the rule that follows from
it: never type a price into a UI label, because no digit is right for everyone.

THE SERVER'S COPY IN PurchaseManager IS LEFT ON GetProductInfo, deliberately rather than by oversight.
Its ProductCosts table feeds the RobuxSpent counter, and there is no viewing player on a server - it can
only ever see the list price, so switching the call would change nothing except to imply it had.

(Worth a look some time, unrelated to this edit: HandleReceipt increments RobuxSpent from that cached
LIST price, while ReceiptInfo.CurrencySpent holds what was actually paid. A Plus member spending 1600 is
logged as 1999. Flagged, not touched - it is a behaviour change and needs its own decision.)

NO BEHAVIOUR CHANGED. Section 7 of RIVET_OVERVIEW updated.

============================================================================================ ]=]

--[=[ ============================================================================================

VERSION 1.13.36
Date: 2026-09-09
Collaborator: Marc
Agent: Opus 5

Head was 1.13.35 (mine). Scanned the whole file - no collision.

ONE FUNCTION: Server.RIVET.Data.RivetStore.Increment. Approved by Marc before it was made, after he
reported "when I rejoined my global playtime was resetted?".

DATA LOSS. AN ACCUMULATED TOTAL COULD BE REPLACED BY A SINGLE TICK OF ITSELF.

    local CurrentValue = RivetStore.Get(Player, Key) or 0
    RivetStore.Set(Player, Key, CurrentValue + Delta)

Get returns nil for TWO different reasons - the key holds nothing, or THE PROFILE COULD NOT BE READ
(WaitForProfile gives up after DefaultProfileWaitTimeout, 10s). The `or 0` collapsed both into "they
have nothing", so a read that failed on a slow profile load wrote Delta as the new total.

MEASURED, not inferred. Marc's leaderboard entries, read straight from the ordered stores:

  Timberlike_Playtime_v1              2      <- had been 1840
  Timberlike_TotalCash_v1        176357      still climbing
  Timberlike_MaterialsDestroyed_v1 2990      still climbing

WHY ONLY PLAYTIME, WHEN ALL THREE USE THIS FUNCTION. The other two increment on a GAMEPLAY EVENT - a
wallet write, a swing - and neither can occur before the profile exists. Playtime increments on a
CLOCK, so it is the only counter that fires during the join and leave windows where a profile can be
absent. A rejoin is precisely when those windows are widest, which is why Marc saw it on one.

RobuxSpent runs through the same call in PurchaseManager and was exposed to the identical loss. It
had simply never been unlucky.

THE FIX: resolve the PROFILE first, then read the key off it. That separates the two meanings of nil
properly - no profile means skip the write entirely, while a key that genuinely holds nothing still
starts from zero as before. It also drops a redundant profile lookup, since Set resolves it again.

VERIFIED in Timberlike: TotalPlaytime now climbs in exact 10s steps across a rejoin (28-38-48-58-68)
rather than restarting, and after a one-off restoration of the lost 1840 seconds it continued
1978-1988-1998. GAME v3.9.52 covers the game-side half, which reads before it writes and does not
advance its timestamp on a failed read - so the seconds bank into the next good flush instead of
being lost.

]=]

--[=[ ============================================================================================

VERSION 1.13.35
Date: 2026-09-09
Collaborator: Marc
Agent: Opus 5

Head was 1.13.34 (mine). Scanned the whole file - no collision.

ONE FILE: Server.RIVET.Progression.LeaderboardManager. Asked for directly by Marc: "can you remove
the dancing avatars logic and itself from the leaderboard". Edit mode only, no playtest, at his
request - Alex is testing with a plot in the workspace.

THE FIRST-PLACE AVATAR IS GONE. 535 lines -> 289. Removed:

  the workspace.LeaderboardAvatars folder, created at module scope
  AvatarStates, AvatarBuildTokens, AvatarEmotes (the four dance/wave animation ids)
  GetWorldPosition, StopAvatarAnimations, BuildAvatarTracks
  ClearFirstPlaceAvatar, PositionFirstPlaceAvatar, StartAvatarEmotes, ShowFirstPlaceAvatar
  PruneAvatars, and both of its call sites
  the FirstPlaceUserId local and the show/clear branch at the end of PaintLeaderboardHolder

WHAT DELIBERATELY STAYS: the BillboardGui above each board still gets the winner's name, headshot
and rank. It is a separate mechanism that this module only writes text and an image into, and Marc
asked twice for it to be kept.

The folder was created at MODULE SCOPE, so it only ever existed at runtime - there was nothing to
delete in the saved place, and no stray rigs anywhere in the workspace. Checked before touching it,
because Alex's test plot is in there.

MUCH OF WHAT WENT WAS WRITTEN TODAY. 1.13.31 gave the avatar an AvatarSpot so it stopped standing
through its own billboard; 1.13.34 added pruning and a build token after Marc found two avatars on
one board. All of that only existed to keep a feature honest that is now deleted, which is the
cheapest possible outcome for it.

Screen.LookAt and Screen.AvatarSpot are now read by nothing. They are inert rather than harmful and
were left in place on the authored boards.

VERIFIED WITHOUT RUNNING, as instructed: the module re-reads with balanced blocks, the billboard
branch is intact, PaintNew and the refresh loop no longer reference pruning, and a search for
Avatar / Emote / Humanoid / PruneAvatars / FirstPlaceUserId / LeaderboardAvatars returns ZERO hits.

]=]

--[=[ ============================================================================================

VERSION 1.13.34
Date: 2026-09-07
Collaborator: Marc
Agent: Opus 5

Head was 1.13.33 (mine, this session). Scanned the whole file - no collision.

ONE FILE: Server.RIVET.Progression.LeaderboardManager. Approved by Marc before it was made, after he
reported two first-place avatars on one board.

MARC WAS RIGHT AND A SINGLE SNAPSHOT SAID OTHERWISE. Counting avatars at one moment gave three boards
and three avatars, which looked like a clean bill of health. The duplicate only appears after a board
is rebuilt, which no snapshot catches. Reproducing it took destroying a board and cloning it back:

  baseline                      3 boards, 3 avatars
  destroy one board             3 avatars   <- its avatar did NOT go with it
  clone the board back          4 avatars
  avatars on that board's spot  2

TWO CAUSES, BOTH FIXED.

1. NOTHING TIED AN AVATAR'S LIFE TO ITS BOARD. AvatarStates is keyed by the Screen instance and the
   module was never told when a Screen left the world, so a destroyed board's dancer stayed parented
   in LeaderboardAvatars forever while the rebuilt board made a new one beside it. Any plot rebuild
   did it - a rejoin, a plot grant, a stream back in.

   PruneAvatars() now runs at the top of every pass and every PaintNew: it clears any state whose
   Screen is no longer a descendant of workspace, and destroys any model in the folder that no live
   state owns. Descendant-of-workspace rather than Parent ~= nil, because a destroyed board's
   children keep their parents and only the former actually answers the question.

   THIS GOT WORSE THE DAY IT WAS FOUND. Timberlike had just shipped an anti-idle teleport that
   rejoins idle players every eighteen minutes, turning a rare oddity into steady accumulation.

2. THE BUILD WAS NOT RE-ENTRANT. ShowFirstPlaceAvatar yields twice - once for the humanoid
   description, once to build the model - and only writes AvatarStates afterwards, so two paints
   landing on the same board could each pass the "already have one" check and each parent a model.
   1.13.32's PaintNew made that overlap possible where it had not been before.

   A per-Screen token is claimed before the first yield; on completion a build that is no longer the
   newest, or whose board has left the world meanwhile, destroys its own model instead of committing
   it. The folder sweep in PruneAvatars is deliberate redundancy for the same case - a leak here is
   visible to every player standing on the island.

VERIFIED in Timberlike: the same destroy-and-rebuild now leaves 3 avatars for 3 boards with ONE on
the rebuilt board's spot, and two further rebuilds still read 3 and 3 - it no longer accumulates,
which was the actual complaint. Note the orphan is cleared on the next paint rather than the instant
the board dies, so a fraction of a second of overlap is expected and self-corrects.

]=]

--[=[ ============================================================================================

VERSION 1.13.33
Date: 2026-09-07
Collaborator: Marc
Agent: Opus 5

Head was 1.13.32 (mine, this session). Scanned the whole file - no collision.

ONE FILE, ONE LOOP: Server.RIVET.Progression.LeaderboardManager, UpdateWorldLeaderboard's write loop.
Approved by Marc before it was made, after he asked whether the leaderboard data was being collected
correctly. Both of these are pre-existing and neither had ever run until Timberlike turned the system
on in GAME v3.9.40.

WAS:
    local Value = math.round(GameStore.Get(Player, Definition.DataKey) or 0)
    pcall(function() Store:SetAsync(Player.UserId, Value) end)

TWO BUGS IN ONE LINE.

1. NIL MEANT "HAS NOTHING". GameStore.Get returns nil when the profile has not loaded inside its wait
   - RivetStore.WaitForProfile gives up after DefaultProfileWaitTimeout, which is 10 seconds - and
   the "or 0" turned that into a real value and WROTE it. A returning player whose profile was slow
   had their lifetime total overwritten with zero. Recoverable while they stayed online, because the
   next pass writes the true figure; PERMANENT if they left inside the cycle, since nothing else ever
   writes their key. A ten second miss is not hypothetical - DataStore requests queue, and Studio logs
   exactly that at startup.

   Now the read is kept separate and a nil skips the write entirely. Leaving the stored value alone is
   stale at worst; overwriting it was destructive.

2. EVERY PLAYER WAS WRITTEN, ZEROS INCLUDED. Anyone who had never earned anything was ranked at
   nothing, so a young board is mostly people tied on zero. Descending sort keeps them at the bottom,
   so it self-hides once a game has Count real players, but it is wrong before then and it spends
   DataStore budget saying nothing. Now a value must be above zero to be written; a player joins the
   ranking when they earn something.

   NOTE the inherited version of this: the game this system came from guarded with "if Data then",
   which looks like the same check and is not - 0 is truthy in Lua, so it only ever caught nil.

Also tonumber() before math.round, so a DataKey stored as a numeric string cannot throw inside the
pass and cost every board behind it its refresh.

VERIFIED in Timberlike: all three boards still populate and still read the right figures for a player
with real values. The nil path cannot be forced on demand without stalling a DataStore, so it is
argued from the code and the timeout constant rather than measured.

]=]

--[=[ ============================================================================================

VERSION 1.13.32
Date: 2026-09-07
Collaborator: Marc
Agent: Opus 5

Head was 1.13.31 (mine, this session). Scanned the whole file - no collision.

ONE FILE: Server.RIVET.Progression.LeaderboardManager. Approved by Marc before it was made.

WHY. The refresh loop only looked for boards at the top of a cycle, so a board that entered the world
at second 10 of a 300 second cycle stood blank for the remaining 290. With boards authored into
buyable land that is not an edge case - it is every board a joining player brings with their island,
and the first pass of a fresh server runs before any island exists, so on a normal join every board
was guaranteed blank for most of five minutes. Marc asked for them to fill on arrival.

WHAT CHANGED

- LastPages caches the page each definition last fetched. PaintedHolders records which holders have
  had rows put on them, WEAK-KEYED so a board leaving the world with its plot is not pinned forever;
  a re-cloned board is a new instance and correctly counts as unpainted.

- NEW PUBLIC: LeaderboardManager.PaintNew(). Re-runs discovery and paints any holder not yet painted
  FROM THE CACHED PAGE - no SetAsync, no GetSortedAsync, nothing. Rows can be up to UpdateRate stale,
  which for a ranking is nothing next to standing empty. Idempotent and cheap to call.

- The only case the cache cannot serve is the first player on a fresh server, where nothing has been
  fetched yet. There PaintNew sets RefreshRequested instead, and the loop's UpdateRate sleep is now
  an interruptible poll rather than one task.wait, so the pass it was going to do anyway happens now
  rather than in four and a half minutes. It is brought forward, not added.

- IsPassRunning guards a full pass so PaintNew cannot repaint a holder the loop is painting.

Polled at one second rather than signalled, to keep this a plain module that creates no instances of
its own. Against a five minute cycle nobody can see the difference.

VERIFIED in Timberlike: a board cloned into the world mid-session was painted 1.11s later - the
caller's one second coalescing window plus a frame - with correct rows and no DataStore call. Before
this change the same board waited for the next cycle; the run that measured it took 268s. On a fresh
server all three boards were already populated by the time a watcher could attach, where the same
measurement before the change read 268s.

]=]

--[=[ ============================================================================================

VERSION 1.13.31
Date: 2026-09-07
Collaborator: Marc
Agent: Opus 5

Head was 1.13.30, scanned the whole file - 27 VERSION lines, no collision.

ONE FILE: Server.RIVET.Progression.LeaderboardManager. Approved by Marc before it was made - he was
shown the problem and picked "Patch LeaderboardManager" over duplicating it GAME-side or moving the
boards out of the plots.

WHY. LeaderboardManager assumed a board exists ONCE in the world: GetLeaderboardHolders looked up
workspace.Leaderboards.<DefinitionName> and returned a single holder per definition. Timberlike
authors its boards into plot tiles, so a copy clones in with every island that owns that tile - up to
six copies of the same board showing the same global ranking. The old lookup found none of them
(there is no workspace.Leaderboards folder at all) and would have found exactly one had there been.

WHAT CHANGED

- GetLeaderboardHolders discovers by CollectionService tag instead of by name, and reads which
  definition a board shows from an attribute. Both names come from LeaderboardConfig (Tag,
  NameAttribute), so this is inert for a game that sets neither. Models under ReplicatedStorage are
  skipped - the authored templates carry the tag too, and painting one would bake rows into every
  clone made afterwards. Returns { [Name] = { Definition, Holders = { {Model,Screen,Holder}, ... } } }
  rather than a single holder.

- Keying off an ATTRIBUTE rather than the Model's name also removes a trap: a board's name was
  simultaneously its OrderedDataStore's name, so renaming a model silently started an empty board.
  The sword game this system came from had eaten exactly that, which is why its stores carry a
  "Leaderboard2" prefix.

- UpdateWorldLeaderboard split in two. The DataStore work - a SetAsync per online player plus one
  GetSortedAsync - stays in UpdateWorldLeaderboard and runs ONCE PER DEFINITION however many copies
  of that board are standing in the world. The new PaintLeaderboardHolder paints one copy from the
  page already fetched, and is called per copy inside a pcall so one board with a mangled screen
  cannot cost the others their refresh.

- The row template's name comes from LeaderboardConfig.TemplateName, defaulting to "Template" - the
  previous hardcoded value, so no behaviour change for an existing caller.

- PositionFirstPlaceAvatar prefers Screen.AvatarSpot over Screen.Attachment. Attachment is where the
  BillboardGui hangs, so the first-place avatar was standing a five stud character through the middle
  of a five stud billboard. Boards without an AvatarSpot are unchanged.

NOT CHANGED, deliberately: the 50 GetNameFromUserIdAsync calls per board per cycle are still
uncached. With one definition's page shared across every copy that is now 50 calls per definition
rather than per board, which is the version of the problem worth leaving until a board count makes
it matter.

VERIFIED in Timberlike (v3.9.40): three boards cloned onto one island, all three painted at the same
refresh, rank 1 tinted 255,148,16, three first-place avatars spawned into workspace.LeaderboardAvatars
with an emote track playing on each. The three authored copies under ReplicatedStorage were correctly
left untouched.

]=]

--[=[ ============================================================================================

VERSION 1.13.30
Date: 2026-09-04
Collaborator: Marc
Agent: Opus 5

Head was 1.13.29, scanned the whole file - no collision.

ONE FILE, ONE EXPRESSION: Shared.RIVET.Data.PlayerDataProxy, ApplyPatch. Approved by Marc before it
was made.

== A REPLICATED `false` ARRIVED AS A TABLE ==

The patch format wraps a scalar as { Value }. The unwrap read:

    Target[Key] = DeepCopy(type(Value) == "table" and Value[1] ~= nil and Value[2] ~= true
        and Value[1] or Value)

Lua's and/or is not a conditional expression - it yields the last truthy operand, or the right-hand
side. With a wrapped `false` every test passed, `and Value[1]` produced false, and `false or Value`
handed back THE WRAPPER TABLE. The client stored { [1] = false } where a boolean belonged.

ONLY `false` WAS AFFECTED, which is why it survived this long: { 0.5 } and { true } unwrap correctly
and nil has its own "_" sentinel. And a table is TRUTHY, so every downstream `Value ~= false` check
silently passed - the value was not just wrong, it was wrong in the direction that looks like nothing
happening.

Rewritten as a statement with an explicit if, so a false payload cannot be mistaken for no payload.

== HOW IT SURFACED ==

Marc: "i don't think the particles setting works". It did not, and neither did any other boolean
setting turned OFF. Measured on the client after writing Particles = false:

    Particles = table: 0x... { 1 = false }

Writing `true` was always fine; only `false` broke. The settings MENU looked correct the whole time,
because it draws toggles with `== true` and a table is not == true - which is exactly why the
verification in GAME v3.9.17 passed while the feature did not work.

The blast radius is every replicated boolean set to false inside a patched table, not just settings.

After the fix, measured: Particles, CameraShake, UnderwaterDetail and ReduceOrbs all arrive as
booleans, and turning particles off takes the world from 114 enabled emitters to 0.

]=]

--[=[ ============================================================================================

VERSION 1.13.29
Date: 2026-09-04
Collaborator: Marc
Agent: Opus 5

Head was 1.13.28, scanned the whole file - no collision.

ONE FILE CHANGED: Shared.RIVET.Player.PlayerSettings. Approved by Marc before it was made, as part of
porting Timber 2's settings menu into Timberlike (GAME v3.9.17).

== WHAT CHANGED ==

ValidSettings replaced wholesale. It held Music, HudSFX, PlayerSFX, Particles, CameraShake,
SpecialGunEffects, ScopeMagnify, FOV, Sensitivity, ToggleSprint and CaseOpenConfirm - a shooter's
settings list, carried into a logging game and never touched. Five of those eleven had no meaning
here at all.

It now holds six: Music, SFX, Particles, CameraShake, UnderwaterDetail, ReduceOrbs. Every one has a
consumer in Timberlike and a row in the settings menu.

No other change. GetSetting, BindToUpdate, the signal helper and both halves of the module are
untouched, and the design - the validator table IS the whitelist - is the good part and was kept.

== TWO FRAMEWORK PROBLEMS FOUND AND NOT FIXED ==

Both documented in RIVET_OVERVIEW section 5 rather than patched, because neither fix was approved.

1. MasterConfig.Systems.PlayerSettings IS ONLY HONOURED ON THE CLIENT.
   Client.RIVET.Bootstrap.GameplayBootstrap gates on the flag and requires the module.
   Server.RIVET.RivetBootstrap.StartServerRuntime gates on PlayerData, Rolling, Upgrades and
   Purchases - and has no PlayerSettings branch at all.

   So turning the flag on loads the client half and not the server half. Nothing listens on
   Communication.GAME.Settings.Update, every setting a player changes is discarded in silence, and
   GetSetting keeps answering from the unchanged profile. Measured in play on 2026-09-04.

   THE FIX IS ONE BRANCH in StartServerRuntime next to the four already there. Not made - it needs
   approval. Timberlike works around it in its own Server.GAME.GameBootstrap, still reading the same
   flag so the flag keeps meaning something.

2. THE REGISTRY IS GAME-SPECIFIC BUT LIVES IN THE FRAMEWORK.
   That is why a shooter's settings were sitting in a logging game, and replacing them means the next
   game inherits TIMBERLIKE's instead. Fix when convenient: read the registry from CONFIG with the
   built-in list as a fallback. Deliberately not done here, to keep an approved diff small.

== ALSO CORRECTED IN RIVET_OVERVIEW (doc only) ==

Section 12 said "No SoundGroups are wired yet; PlayerSettings.Music/HudSFX/PlayerSFX are validated
0-1 but not yet bound to SoundGroup volumes". Half wrong since v3.8.96 and fully wrong now. Rewritten
to say RIVET wires none itself, that a game wanting volume settings creates its own, what Timberlike
has, and the two things worth knowing: group volume multiplies with per-sound volume rather than
fighting it, and a tag-and-cache sweep is the wrong way to solve this.

]=]

--[=[ ============================================================================================

VERSION 1.13.28
Date: 2026-09-03
Collaborator: Marc
Agent: Opus 5

Head was 1.13.27, scanned whole file - no collision.

Marc: "Buttons in Workers UI (Hire Boxes) clipping outside of the UI slightly when they enlarge on
mouse over. Farm plots, and cooking station as well." Measured before anything was changed, and the
RIVET edit was approved before it was made.

== IT WAS NOT THOSE THREE MENUS ==

Every buttonized element in the PlayerGui was swept, comparing its resting rect against its grown
rect. 99 of 214 were being cut off by a clipping ancestor - Achievements, Rewards, Merchant, Boats,
Upgrades, Exclusive Shop, Garden, Kitchen, Workers, and RIVET's own GameBars. The three Marc named are
simply the ones with the tightest gaps.

Measured on the worker hire card he reported, hovered for real rather than predicted:

  rest    137px at (394.5, 449.0)
  hovered 150.7px at (387.6, 442.2)   - half the gain leaves each edge
  clip    1.9px past the bottom, 1.7px past the left of the ScrollingFrame

The rounded corner came out square. "Slightly" was exact.

== THE FAULT ==

MenuButtonize grows the hovered element by 1.1, and every grid and list in a menu packs its cards
flush to the container. There is no headroom anywhere, so the pop has nowhere to go, and the nearest
ancestor with ClipsDescendants - which a ScrollingFrame must have, that is what makes it scroll -
takes the overhang off.

Nothing was wrong with the Workers menu. It just had the smallest gap.

== THE FIX: FIT THE GROW TO THE ROOM, NOT THE ROOM TO THE GROW ==

The alternative was re-authoring the padding of ~15 menus, which would have shifted every card at
rest, risked grids reflowing to fewer cards per row, and still could not have covered GameBars. So
the growth is fitted instead, in the one place all of them go through.

FitHoverScale walks to the nearest CLIPPING ancestor and caps the scale at

  1 + Room / (Share * Extent)

per side, taking the minimum. Share is the fraction of the growth that leaves that edge: 0.5 each way
for a UIScale, which grows about the centre, and the AnchorPoint split for a Size tween, which grows
away from the anchor. Getting that distinction wrong would fit the wrong edge, so the caller states
which it is rather than the helper guessing.

Room is floored at zero, so a card scrolled half out of view asks for 1.0 rather than a scale below it
- which would SHRINK the card on hover, a worse bug than the one being fixed.

ONLY A CLIPPING ANCESTOR COUNTS. Growing past a parent that does not clip is the pop rising over its
neighbours, which is the effect doing its job. Only an ancestor that would actually cut pixels is
allowed to constrain it. That distinction is why 201 elements overflow SOMETHING but only 99 were
bugs.

== VERIFIED ==

Live hovers, not predictions:

  edge card (bottom row)    1.0731, cut 0.00 bottom and 0.00 left, still grows 9.9px
  card with room            1.1000, unchanged
  formula against shipped   predicted 1.0733, measured 1.0731

Full sweep of all 214 buttonized elements: clipped before 99, clipped after 0. The 99 clamped are
exactly the 99 that were being cut, so no button that had room lost any of its pop.

THE TRADE-OFF, STATED PLAINLY: an edge card now pops slightly less than a middle one (1.073 against
1.100). Marc was shown this before approving. It is far less visible than a sliced corner, but it is a
real inconsistency and it is deliberate.

File: StarterPlayer.StarterPlayerScripts.Client.RIVET.UX.MenuButtonize

]=]

--[=[ ============================================================================================

VERSION 1.13.27
Date: 2026-09-02
Collaborator: Marc
Agent: Opus 5

Head was 1.13.26, scanned whole file - no collision.

A tester reported that buy buttons in the merchant cannot be spam clicked: "if you click on the edge
of the button you cannot spam click it as the button shrinks slightly on click, causing you to miss
every other click". Reproduced and measured before anything was changed; Marc approved the RIVET edit.

THE FAULT: MenuButtonize scales the object that is ALSO taking the input. Every caller in the game
passes either the detect itself or one of its ancestors, so the press squash drags the button's own
hit area out from under the cursor. Which input that loses depends only on WHEN the squash happens,
so retiming cannot fix it - it only moves the failure:

  squash on Click (as it was)   the shrink outlives its own click by 300ms - tween down, task.wait,
                                tween back - so the NEXT press lands on a button that is not there.
                                Measured: 8 presses 3px inside the right edge of a 115px button ->
                                4 clicks. The same 8 at the centre -> 8.
  squash on Down/Up instead     the press lands but the RELEASE does not, because the button shrinks
                                away between the two. Measured the same way -> 8 presses, 4 releases.

Edits:

- MenuButtonize.Buttonize: the press squash moved to MouseButton1Down / MouseButton1Up, released on
  MouseLeave and InputEnded as well for the reasons WirePressedImage already gives twenty lines above
  it - dragging off is a deliberate cancel and Up never fires there, and a touch release raises
  neither reliably. Click now only plays the sound, which is right: the sound confirms a COMPLETED
  click, which a press dragged off and cancelled never becomes. This also removes a task.wait(0.1)
  that was yielding inside an event handler. Squash timing 0.1 -> 0.08.

- MenuButtonize.HitAreaHolder, NEW and the actual fix. A detect that is a full-bleed child (Size 1,1)
  of the scaled object is grown by the inverse of the squash factor for exactly as long as the press
  lasts, which cancels the shrink and leaves the visual squash completely untouched.
    EXPRESSED AS A RATIO, NEVER IN PIXELS. Pinning an absolute size would need the menu to have been
    laid out already, and cards and cells are routinely built while their panel is still hidden,
    where AbsoluteSize is zero - that would produce a button with NO hit area at all.
    IT PIVOTS ON THE CONTAINER'S AnchorPoint, not the detect's. A merchant Buy button is anchored
    bottom-left, so the squash walks its TOP edge down; growing the detect from its own top-left
    fixed the right edge and left that strip uncovered. Measured at that stage: 8/8 along the right
    edge but 3/6 along the top. Borrowing the container's anchor lands the held rect on the resting
    one on both axes.
    Returns nil for a detect that IS the scaled object (nothing to compensate against) or that only
    covers part of it (the anchor swap would MOVE it, which is worse than the bug). Those keep the
    old behaviour, and are why the squash factor stays gentle at 0.9.

VERIFIED IN PLAY on a merchant Buy button, 8 human-paced presses (press, hold 90ms, release) each:

  3px inside the right edge      8/8 clicks, 0 MouseLeave   (was 4/8 with 4 leaves)
  top-right corner, 2px down     8/8 clicks, 0 MouseLeave   (was 3/6)
  centre                         8/8 clicks                 (unchanged)
  visual frame still squashes to 103.4px from a resting 114.9 - the feel is not touched

Note for whoever tests UI next: instantaneous synthetic clicks hit 10/10 even on the broken build,
because Roblox keeps a latched hover target while the mouse is perfectly still. This only reproduces
with a press that has DURATION - i.e. only with real hands, or mouseButtonDown/wait/mouseButtonUp.

No other RIVET behaviour changed.

]=]

--[=[ ============================================================================================

VERSION 1.13.26
Date: 2026-08-27
Collaborator: Marc
Agent: Opus 5

Head was 1.13.25, scanned whole file - no collision.

Marc drew the left stick and added ButtonL2 himself. Data only.

Edits:

- Thumbstick1 added to BOTH console tables, and it is the ONE ASSET SHARED between them
  (103478482412940). A left stick looks the same on an Xbox pad and a PlayStation pad, so unlike
  every other entry in these tables there is nothing to diverge - Marc's call when he drew it.

- ButtonL2 was added by Marc directly, so both triggers now have art on both pads.

- Tables are 13 / 13 / 13. Nothing this game binds falls back to text any more.

THIS NEEDED NO GAME CODE, which is the point of the design and worth recording. The boat control
card's Steer row was reading "L" as a text fallback; adding this line turned it into a glyph on the
next playtest with nothing else touched. The card's rows mirror their image's own Visible, so a key
that gains art upgrades itself.

A TYPO IN THIS FILE WOULD HAVE THROWN AT LOAD, and Marc caught it before I did: the Playstation
ButtonA entry briefly read Enum.KeyCode.Buttona. Enum lookup is case-sensitive and errors rather
than returning nil, so that is not a silent miss - it takes the whole module down and with it every
glyph in the game. Worth knowing when hand-editing these tables.

VERIFIED by rendering the boat card with all four keys: RT, LT, left stick and A all draw, none fall
back to text, and the labels stay aligned.

]=]

--[=[ ============================================================================================

VERSION 1.13.25
Date: 2026-08-27
Collaborator: Marc
Agent: Opus 5

Head was 1.13.24, scanned whole file - no collision.

Marc drew and uploaded the glyph set. Data only; no code changed in RIVET.

Edits:

- EVERY ASSET ID IN KeybindIconMapping IS NEW - all 35, not just the five that were missing. The 30
  that were already there have been re-uploaded too, and that is the more important half: the old
  ids were TIMBER 2's uploads, carried across with the port. An image owned by another experience's
  uploader is not guaranteed to load in this one, so the whole set now belongs to this game.

- The five placeholders are live: Keyboard Escape, and ButtonR2 + ButtonA on both console tables.
  No commented placeholders remain.

- Counts unchanged in shape: 13 Keyboard (12 + Escape), 11 Xbox and 11 Playstation (9 + R2 + A).

VERIFIED BY RENDERING ALL 35 ON SCREEN AND LOOKING AT THEM, not by checking the ids are non-nil.
Every one draws. The set is internally consistent: Xbox uses its own naming on the art (LB/RB/RT,
not L1/R1/R2), PlayStation shows Cross/Circle/Square/Triangle for KeyCodes ButtonA/B/X/Y - which is
the mapping Roblox actually reports and is the thing most likely to be "corrected" by mistake later -
and each DPad image highlights its own direction.

]=]

--[=[ ============================================================================================

VERSION 1.13.24
Date: 2026-08-27
Collaborator: Marc
Agent: Opus 5

Head was 1.13.23, scanned whole file - no collision.

Marc: "can you edit it that I can only put the needed glyphs". Fair - the placeholder list I added
one version ago was 21 entries derived from what a controller HAS, not from what this game BINDS.
Data and documentation only; no behaviour changed and no live glyph was touched.

Edits:

- PLACEHOLDERS CUT FROM 21 TO 5, and the five were derived rather than chosen: every Enum.KeyCode
  referenced anywhere in Client.GAME, Client.RIVET, StarterGui and Shared was collected and the ones
  that already have a glyph subtracted. What survives:
      Keyboard    Escape                    PlacementController cancels a placement with it, so the
                                            Cancel glyph is invisible on PC today
      Xbox        ButtonR2, ButtonA         R2 is bound NOW (MegaTreeController swings the boss,
      Playstation ButtonR2, ButtonA         PlacementController places); A is for the console menu
                                            confirm still owed. Different art per table - RT vs R2,
                                            A vs Cross - for the same two KeyCodes.

- DROPPED: ButtonL2, ButtonL3, ButtonR3, both Thumbsticks, ButtonStart and ButtonSelect on each
  console table, plus W/A/S/D, LeftShift, Tab and Five..Nine on Keyboard. Nothing binds any of them.

- THE HOTBAR KEYS LOOKED NEEDED AND ARE NOT, which is the one thing the scan caught that reading the
  code would not have. HotbarPlus binds Backquote and Five..Nine and they show up as missing art -
  but MasterConfig.Systems.HotbarPlus is FALSE, so there is no hotbar to prompt for. Noted in the
  file so the next person does not draw nine key caps for a system that is switched off.

- Header now states the rule rather than just the list: draw to order, do not add speculative
  entries. Timber 2 drew 29 glyphs and used 29, which is exactly why its set has no ButtonA.

VERIFIED by requiring the module: 12 Keyboard, 9 Xbox, 9 Playstation live entries, all unchanged,
and 5 commented placeholders remaining.

]=]

--[=[ ============================================================================================

VERSION 1.13.23
Date: 2026-08-27
Collaborator: Marc
Agent: Opus 5

Head was 1.13.22, scanned whole file - no collision.

Marc asked where new console icons go, then asked for placeholders so he can paste ids straight in.
Data and documentation only - no behaviour changed, and every glyph that worked before still works.

Edits:

- KeybindIconMapping gains COMMENTED PLACEHOLDER LINES for every glyph the game has no art for:
  ButtonA, ButtonL2/R2, ButtonL3/R3, both thumbsticks and Start/Select on each console table, and
  Five through Nine, WASD, LeftShift, Tab and Escape on Keyboard. Uncomment and fill in an id.
  ButtonR2 is called out specifically because it already has a live consequence: PlacementController
  prints "Press RT to place" as plain TEXT rather than showing a glyph, purely because no trigger
  art exists.

- HEADER NOW DOCUMENTS THE TWO THINGS THAT TRIP PEOPLE UP HERE.
  First, that adding a line is the entire job - the table is read at bind time, so every prompt
  already bound to that key picks it up with no code change and no rebinding.
  Second, that a PlayStation pad reports ButtonA for CROSS and ButtonX for SQUARE, which is why the
  Playstation table's ButtonX entry is the square glyph. It reads as a bug and is correct; the note
  is there so nobody "fixes" it.
  Also that an unmatched KeyCode HIDES the ImageLabel rather than erroring, so a typo is
  indistinguishable from "this key has no glyph on this platform" unless you know to look.

- Playstation ButtonY normalised from "http://www.roblox.com/asset/?id=15357669147" to
  "rbxassetid://15357669147". Same asset, same rendering; it was the only entry in the file not
  written that way, which made it look like a different KIND of value rather than the same one.

VERIFIED by requiring the module: 12 Keyboard, 9 Xbox, 9 Playstation live entries, none left in the
legacy URL form, and ButtonA still nil on both consoles as expected until art exists.

]=]

--[=[ ============================================================================================

VERSION 1.13.22
Date: 2026-08-26
Collaborator: Marc
Agent: Opus 5

Head was 1.13.21, scanned whole file - no collision.

Console and mobile support, brought up to what Timber 2 actually ships. Marc asked me to read
Timber 2 (placeId 14976921576) and port its console support; the audit found RIVET ALREADY HAD most
of it - InputService and KeybindIconManager are prior ports of that game's Input and Keybinder, and
KeybindIconManager is the better of the two. Three things were genuinely missing, plus one bug that
came across with the original port.

Edits:

- INPUTSERVICE: THE THUMBSTICK BLOCKS ARE GONE, and this was a real bug, not a tidy-up.
  Two handlers wrote a Thumbstick1 InputObject's Position into InputService.Position. That Position
  is a -1..1 DEFLECTION, not a screen coordinate, so any stick movement pinned the cursor to roughly
  (0,0) and every raycast through GetMouseData/GetHit/Clicked aimed at the TOP-LEFT PIXEL of the
  screen.
  IT WAS MASKED, WHICH IS WHY IT SURVIVED THE PORT. LocalMouse.Move overwrites Position on the very
  next frame whenever the gamepad virtual cursor is on, and the cursor is on for every menu. The
  broken value only survived where the cursor is OFF - which is exactly where world interaction
  happens, so the ButtonR2 world-click was aiming at the corner of the screen the whole time.
  Position on console now comes only from the virtual cursor, falling back to the fixed aim point
  Start() already set when the cursor is disabled. The header documents why the stick is not a
  cursor source, so it does not get "restored" by the next person to read it.

- NEW Client.RIVET.Input.TouchButtonManager, the one piece Timber 2 had that RIVET did not.
  Roblox creates an ImageButton under PlayerGui.ContextActionGui.ContextButtonFrame for every
  BindAction that passes CreateTouchButton = true, and stacks them in a plain column that reads as a
  debug menu. This hides the generated art, puts the configured art on the ActionIcon child, and
  fans the buttons out in an arc around the jump button.
  THE POINT IS THE CALL SITE, NOT THE COSMETICS: with this in place, one BindAction carrying a
  keyboard key and a gamepad key serves all three platforms, and there is no second mobile UI to
  keep in sync. That is how Timber 2 gets mobile support so cheaply.
  Improvements over the original: press/release handlers are connected ONCE per button rather than
  re-connected on every relayout; positions are measured against the frame instead of raw screen
  pixels, so a top-bar inset does not shift the whole arc; layout is deferred one frame and
  coalesced, because Roblox sizes the jump button after the GUI appears and measuring immediately
  read zero and stacked every button on one point; and there is a viewport-relative fallback anchor
  for when the jump button is absent, which the original would have divided onto the origin.
  Gated by MasterConfig.Systems.TouchButtons. Tuning in CONFIG.Core.TouchButtonConfig.

- NEW Client.RIVET.UX.PlatformUiScaler - ten-foot UI, which NEITHER game had.
  The UI is authored in viewport scale so it already fits any resolution, but scale cannot express
  TV viewing distance or TV overscan. On console it multiplies each top-level frame's UIScale by
  ConsoleScale and clamps edge-anchored frames into a safe band away from the picture edge.
  EVERY ADJUSTMENT IS COMPUTED FROM A SNAPSHOT taken at Start, never from the frame's current
  values, so plugging a controller in and out mid-session does not compound the scale. Verified: two
  consecutive console applies leave the scale at exactly 1.15x, and reverting restores 32/32 frames
  to their authored scale and position.
  It reuses an authored UIScale where one exists rather than adding a second, because Roblox applies
  only one UIScale per GuiObject and a second would silently win or lose by order.
  FRAMES AUTHORED AT SCALE (0,0) ARE SKIPPED. That is the signature of an element positioned in raw
  pixels at runtime, and the first version moved the two cursor-following hints a twenty-fifth of
  the screen away from whatever they were pointing at - worse than the overscan it was saving them
  from. Only genuinely pinned frames move now; on this game's UI that is PowerTimers alone.
  Gated by MasterConfig.Systems.PlatformUiScale. Tuning in CONFIG.Core.PlatformUiConfig.

- GameplayBootstrap starts both, each behind its flag. PlatformUiScaler starts AFTER MenuController,
  which is what registers each menu's home position.

- MasterConfig.Systems gains TouchButtons and PlatformUiScale, both on.

No behaviour changes on PC beyond the InputService fix, which PC never reached.

]=]

--[=[ ============================================================================================

VERSION 1.13.21
Date: 2026-08-19
Collaborator: Marc
Agent: Opus 5

Edits:
- FunnelAnalytics IGNORED ITS OWN MASTERCONFIG FLAG. No MasterConfig require, no check - every other
  system in Systems is gated by its switch and this one logged whatever it was handed, with
  Systems.FunnelAnalytics reading false the whole time.
  IT WENT UNNOTICED BECAUSE NOTHING CALLED IT. Enabling Systems.Purchases in 1.13.20 started
  PurchaseManager, whose HandleReceipt logs an economy event per receipt - so telemetry began going
  out while the analytics flag still said off. Marc spotted it and confirmed the data is not wanted.

- All four SENDING paths - Onboarding, Funnel, Economy, Custom - now go through one CanLog() guard:
  Systems.FunnelAnalytics == true and AnalyticsService present.
  THE FLAG IS READ PER CALL, not captured at require time, so flipping it takes effect without a
  server restart.

- THE LOCAL BOOKKEEPING IS DELIBERATELY NOT GATED: Onboarding's FunnelLogs profile write and the
  RoundsFinished counters. Those are state a caller can read back, so silencing telemetry must not
  quietly change game behaviour - a mute button, not a kill switch. Verified RoundsFinished still
  counts with the flag off.

- Not gated because it never needed to be: PurchaseReporter's external HTTP reporting already checks
  MasterConfig.PurchaseAnalytics.Enabled, which is false, so nothing was leaving the game.

- LIMIT OF THE TESTING: the module loads with the new require, Economy returns cleanly with the flag
  off, and the bookkeeping is intact. The "zero events sent" claim rests on the code path, not a
  measurement - AnalyticsService members are locked, so LogEconomyEvent cannot be wrapped to count
  calls from a probe.

VERSION 1.13.20
Date: 2026-08-19
Collaborator: Marc
Agent: Opus 5

Edits:
- COMMERCE WAS NEVER SWITCHED ON IN THIS GAME, so no dev product could ever be granted. Found while
  wiring the merchant's Robux buy (GAME v3.8.15): Marc asked why a Robux purchase was not decreasing
  the stock, and the answer was upstream of the merchant entirely.
  MarketplaceService.ProcessReceipt was NEVER ASSIGNED. PurchaseManager.Start is what assigns it, and
  nothing in the place required PurchaseManager - RivetBootstrap started PlayerData, Rolling and
  Upgrades and nothing else, and MasterConfig.Systems.Purchases was false.
  WHAT THAT COSTS A LIVE GAME: Roblox charges the player and then holds the receipt PENDING, retrying
  for ever, because nothing answers it. No money is lost permanently - pending receipts are delivered
  once a handler exists - but nothing is ever granted until then.

- AND IT COULD NOT SIMPLY BE REQUIRED. PurchaseManager resolves Communication.GAME.Purchases at
  MODULE scope (line 27), and that folder did not exist. Requiring it would have been an infinite
  WaitForChild yield, not an error - and at the top of RivetBootstrap it would have hung the whole
  server bootstrap before PlayerData ever started. That is why the require is inside the flag rather
  than beside the other managers at the top of the file.

- Created Communication.GAME.Purchases with the three remotes PurchaseManager resolves, typed by how
  they are used: OwnedUpdate (RemoteEvent, :FireClient), GetOwned (RemoteFunction, .OnServerInvoke),
  ThankPurchase (RemoteEvent, :FireClient). ConfirmGift deliberately omitted - PurchaseController
  only uses it when present and gifting is not in play here.
  Made via MCP in Edit mode, not at runtime, per the standing rule.

- MasterConfig.Systems.Purchases false -> true, and RivetBootstrap now requires and starts
  PurchaseManager behind that flag, in the same shape as the Rolling and Upgrades blocks. A game that
  has not set commerce up never touches the module at all, so the yield above stays impossible.

- Verified by invoking GetOwned from the client: an unbound RemoteFunction errors, a bound one
  answers. It answers, so Start ran and ProcessReceipt is installed. The merchant's tier grant still
  works unchanged with the manager live.

- SEPARATE AND UNFIXED - STUDIO CANNOT TEST THIS. MarketplaceService:PromptProductPurchase does
  nothing at all in Studio: called in the live client VM with a valid product id it returns without
  error and shows no prompt. Dev-product buying can only be exercised in a published place. Drive
  ProductRewardHandler.Apply directly to test the grant half.

VERSION 1.13.19
Date: 2026-08-16
Collaborator: Marc
Agent: Opus 5

Edits:
- The E prompt billboard was far too big on screen. Reported by Marc.

- ASSET CHANGE ONLY, no code: StarterGui.RivetUI.Billboards.Prompt.Size 140x180 -> 65x83. The
  authored aspect (0.778) is preserved exactly; only the magnitude changed. With the template's
  UIScale of 0.8 that is an effective 112x144 px before and 52x66 px after - 18.0% of an 800-tall
  screen down to 8.3%. A 0.46x reduction.
  Landed in two passes on Marc's eye: 140x180 -> 86x110 (11.0%), then a further 25% to 65x83.
  The percentages are the useful number here, not the pixels - this billboard is sized in offset,
  so its share of the screen is the same at every distance.

- WHY THE SIZE AND NOT THE UISCALE, since the UIScale looks like the obvious knob: it is NOT a sizing
  control, it belongs to CustomPromptController's press animation, which squashes to 0.82x and back.
  That animation captures its RESTING value from whatever the template ships with, so lowering the
  UIScale would have worked - and would have left the next reader with a size split across two
  properties, one of which is animated. Size is the authored dimension; UIScale stays the animation's.

- WORTH KNOWING WHEN THIS COMES UP AGAIN. This billboard is sized in OFFSET (pixels), not studs,
  which means it holds the same pixel size AT ANY DISTANCE - it does not shrink as you walk away.
  That is the real reason it read as oversized rather than merely large, and it is also why
  LayoutController corrects its strokes rather than BillboardStrokeController (see LayoutConfig.
  Billboards - the Size.Y.Scale > 0 test is exactly this distinction).
  Converting it to a STUDS size so it shrinks with distance, like every other billboard in the game,
  is the deeper fix. NOT DONE: it changes behaviour, and it would move its strokes over to
  BillboardStrokeController. Raise it as its own change if the fixed size is still wrong.

- VERIFIED through the real path rather than by reading properties: spawned an actual
  Style.Custom ProximityPrompt carrying the RivetCustomPrompt attribute, confirmed
  CustomPromptController cloned the template and the shown billboard carried the template's size,
  at 11.1% of the 790px test viewport. Test part destroyed afterwards. The second pass to 65x83 only
  changed that number, so it was confirmed on the template rather than by re-running the same test.

VERSION 1.13.18
Date: 2026-08-16
Collaborator: Marc
Agent: Opus 5

Edits:
- AchievementManager survived an IN-PLACE PROFILE WIPE and undid it. Reported by Marc as "reset data
  should also clear the achievements", and approved as a RIVET edit before touching anything.

- THE BUG. The manager caches a player's progress in Cache[Player] for as long as they are in the
  server and only drops it on PlayerRemoving. A wipe that happens while the player STAYS (the GAME's
  /reset-data) cleared the saved AchievementData key underneath it, and the 2s batched save then
  wrote the whole stale cache straight back. MEASURED on Timberlike: before a reset TreesFelled 507,
  RocksMined 1330, Playtime 46; a minute after the reset TreesFelled 508, RocksMined 1330,
  Playtime 48 - every achievement restored and re-saved.

- ADDED AchievementManager.UnloadPlayer(Player). Clears Cache and UpdatedPlayers - the same clearing
  the PlayerRemoving handler already does - and then SendState so the player's menu clears too,
  since the client holds the last state it was sent. Advance and SendState both re-read the profile
  when the cache is empty, so nothing else was needed. Purely additive; no existing path changed.

- ADDED A SELF-HEAL in PushUpdate so a wipe path that forgets to call UnloadPlayer cannot corrupt
  anything either. It refuses to write a cache when the stored value has gone empty underneath it.

- THE SELF-HEAL'S SIGNAL IS THE SUBTLE PART, and the obvious version of it is WRONG. "Stored is
  empty" cannot mean "wiped": a wipe restores the template value, which for AchievementData is {},
  and that is exactly what a player who has never earned anything reads as. I shipped that version
  first and it broke earning entirely - every fresh player's first save saw empty-stored against a
  non-empty cache, discarded it, and no achievement could ever be recorded again. Caught in testing:
  a reset player sat at zero pushes forever.
  The correct signal is "stored is empty AND this module has already written a non-empty save this
  session" (SavedThisSession), which can only mean the profile changed underneath us. Checking for
  nil never fires, and comparing table identity cannot work since RivetStore.Get deep-copies.
  SavedThisSession is cleared in UnloadPlayer and PlayerRemoving - leaving it set after a wipe would
  make the detector fire on the player's legitimately-empty next save and discard progress forever.

- The stored read passes Timeout 0 so it cannot yield: it runs on the 2s save loop for every updated
  player, and WaitForProfile with no timeout waits on an unloaded profile.

- VERIFIED end to end in Timberlike: Playtime reached 2 and saved; /reset-data cleared it and pushed
  empty state to the client; the next playtime tick came back as 1, counting from scratch rather
  than 3. Separately confirmed fresh progress still saves normally, which is what the first attempt
  broke.

- GAME-side wiring is Timberlike's own (GAME v3.7.6) and is not part of RIVET.

VERSION 1.13.17
Date: 2026-06-28
Collaborator: Logan Speidel
Agent: Claude Opus 4.8

Edits:
- Added SFX placement/deletion rules to AGENT_RULES_RVT and RIVET_OVERVIEW section 12b: RIVET sounds
  live under SFX.RIVET and must never be deleted (referenced by name, reused between games); any sound
  RIVET plays must live under SFX.RIVET; game code may use RIVET SFX, but GAME-MODE-added sounds go in
  SFX.GAME, never SFX.RIVET.
- FULL-PASS FIX (real bug): Wallet, PlayerSettings, and Boosts resolved the server RIVET folder via
  ServerScriptService:WaitForChild("RIVET"), which infinite-yields under the wrapped sync layout
  (ServerScriptService.Server.RIVET) - the same class of bug fixed for server modules in 1.13.8 but
  missed for these three shared modules. Wallet's path is LIVE (used by RollManager/UpgradeManager
  currency ops); the other two were dormant (flags off). All three now resolve wrapper-aware:
  ServerScriptService.RIVET or ServerScriptService.Server.RIVET.
- Full-pass audit (no other code changes): server/client bootstraps, all require chains across
  Client/Server/Shared RIVET, live-system remotes (Data/Rolling/Upgrades/Toasts), and roll/UI asset
  contracts all verified present; Studio console clean; no phantom requires remain.

VERSION 1.13.16
Date: 2026-06-28
Collaborator: Logan Speidel
Agent: Claude Opus 4.8

Edits:
- Sorted the 37 SFX._Unsorted leftover sounds into themed SFX.RIVET subfolders (via MCP, Studio data
  only) to form a reusable framework SFX library: UI (+Error, ClickTarget, NotifWithItems, IntroDing,
  HappySelection), CommonSFX (Pop, Popping, Bubble, Tick, Whistle, Sound), Economy (CoinCollect,
  BetterCoins, CollectCelestial, GiftAmbience), Progression (LevelUp, StatUpgrade, UpgradeGrill,
  Unlock2, UnlockLand, CompleteAchievement, SuperRebirth, BuildSign, BuyHammer), Character (Jump,
  JumpPad, Deploy), Impact (Hitmarker, Lightning), Alerts (Alarm, Siren, Fireworks), Other (Fart,
  Scream, CratePop, Plant, Harvest). Removed the now-empty SFX._Unsorted folder.
- No code changes: recursive SFX lookups (1.13.15) already resolve these by name anywhere under SFX.
- Updated RIVET_OVERVIEW section 12b SFX layout to list the new subfolders and drop _Unsorted.

VERSION 1.13.15
Date: 2026-06-28
Collaborator: Logan Speidel
Agent: Claude Opus 4.8

Edits:
- Reorganized SoundService.SFX (via MCP, Studio data only): moved the 5 framework-used sounds
  (Click, Hover, Slide_In, Slide_Out, Notification) into SFX.RIVET.UI, and moved the 37 unwired
  prior-game leftover sounds into a new SFX._Unsorted holding folder. SFX.RIVET.{Other,CommonSFX}
  left as empty buckets. This keeps framework SFX isolated so a per-game SFX.GAME folder stays clean.
- Rewired SFX lookups to be RECURSIVE by name so nested sounds resolve: UiSfx.GetSfx,
  MenuButtonize.GetSfx, and ToastsService.TryPlayNotificationSound now use FindFirstChild(Name, true).
  Previously flat lookups would have failed once sounds were nested.
- Documented the SoundService SFX/Playlists layout and the not-yet-wired SoundGroup/PlayerSettings
  volume situation in RIVET_OVERVIEW section 12b.
- Audited all sound playback paths: the only by-name SFX consumers are UiSfx, MenuButtonize,
  MenuController (via PlaySfx), WorldButtonManager, and ToastsService. Drops uses an optional
  SFX.DropPickups folder (disabled, game-asset dependent) and was left untouched.

VERSION 1.13.14
Date: 2026-06-29
Collaborator: Logan Speidel
Agent: Codex

Edits:
- Added MenuController.DrawAttention(Target, Options?) for UI button attention prompts.
- DrawAttention resolves a descendant ImageLabel named "Icon" as the animated target, falling back
  to the outer button frame when no Icon exists.
- The attention prompt clones Assets.RIVET.FX.UI.Notification into the button frame, plays a
  configurable attention sound every 5 seconds (default rbxassetid://83758656175417), and runs a
  1-second size pulse plus rotation vibration until stopped.
- Attention stops and restores defaults on GuiButton activation, explicit StopAttention, passed
  keybinds, or NotifyButtonActivated for custom/keybind activation paths.
- Updated RIVET_OVERVIEW with the new MenuController API and asset contract.

VERSION 1.13.13
Date: 2026-06-28
Collaborator: Logan Speidel
Agent: Claude Opus 4.8

Edits:
- Stubbed ProductRewardHandler to a clean per-game adapter: Apply is now a no-op with a commented
  gem/economy example. Removed all dead demo branches (10Speed/Strength_* level grants to phantom
  SpeedLevel/StrengthLevel keys, gun/hammer skin grants, DragonsBreath/Frostbite limited skins,
  GalaxyBundle, Gem_* bundles) and their now-unused requires (ItemCatalog, BalancingConfig,
  InventoryManager, GlobalRollStats, LimitedProductManager, FunnelAnalytics, Wallet, GameStore,
  ToastsService). All branches were dead in this empty game (empty ItemCatalog.Items / empty
  LimitedProductConfig.Limits / missing profile keys).
- Updated RIVET_OVERVIEW ProductRewardHandler description and the related GOTCHA to reflect the
  empty-adapter shape.

VERSION 1.13.12
Date: 2026-06-28
Collaborator: Logan Speidel
Agent: Claude Opus 4.8

Edits:
- Removed Backrooms stragglers from ProductRewardHandler: dropped the BackroomsConfig require and
  the sticky-note pack branch (it wrote a phantom "StickiesLeft" key). BackroomsConfig never
  existed in this project, so the require was a latent infinite WaitForChild yield that would have
  hung ProductRewardHandler (and PurchaseManager) the moment Purchases was enabled.
- Updated RIVET_OVERVIEW ProductRewardHandler description to drop the Backrooms reference.
- Sanity pass (no further code changes): server + client bootstraps, the live PlayerDataService/
  RollManager/UpgradeManager require chains, and the old-library regression audit all check out.
  Remaining ProductRewardHandler demo branches (10Speed/Strength level grants, gun/hammer skins,
  limited skins, gem bundles) are dead in this empty game and flagged for a per-game rewrite.

VERSION 1.13.11
Date: 2026-06-28
Collaborator: Logan Speidel
Agent: Claude Opus 4.8

Edits:
- Relocated GAME_OVERVIEW path references after it was moved from Server.GAME.GAME_OVERVIEW to
  Server.GAME_OVERVIEW. Updated AGENT_RULES_RVT, AGENT_RULES_GAME, Agents.md, and the
  GAME_CHANGELOG header to point at Server.GAME_OVERVIEW(.GAME_CHANGELOG).
- No behavior changed; documentation/rules path correction only.

VERSION 1.13.10
Date: 2026-06-29
Collaborator: Logan Speidel
Agent: Codex

Edits:
- MenuButtonize.Buttonize now accepts an optional options table while preserving existing calls.
- Added configurable icon hover rotation: exact target number, disabled rotation, directional
  amount via Direction, or random targets via Min/Max tables and NumberRange.
- MenuController.Buttonize forwards the optional options table to MenuButtonize.
- Updated RIVET_OVERVIEW to document the new Buttonize API.

VERSION 1.13.9
Date: 2026-06-24
Collaborator: Logan Speidel
Agent: Codex

Edits:
- Renamed Server.RIVET_OVERVIEW.CHANGELOG to Server.RIVET_OVERVIEW.RIVET_CHANGELOG.
- Updated RIVET changelog rules to require collaborator and agent fields, matching GAME_CHANGELOG.
- Made edits to AGENT_RULES_RVT count as RIVET versioned changes that require an overview version
  bump and a RIVET_CHANGELOG entry.
- Backfilled previous RIVET changelog entries with collaborator Logan Speidel and agent Unknown.
- Documentation/rules-only change; no runtime framework behavior changed.

VERSION 1.13.8
Date: 2026-06-22
Collaborator: Logan Speidel
Agent: Unknown

Edits:
- PurchaseManager, ProductRewardHandler, AchievementManager, LeaderboardManager,
  DailyChallengeManager, and FunnelAnalytics resolved RivetFolder via
  ServerScriptService:WaitForChild("RIVET"), which infinite-yields when the file sync wraps the
  tree (ServerScriptService.Server.RIVET), so PurchaseManager and these systems were skipped.
- All six now use (script:FindFirstAncestor("Server") or ServerScriptService):WaitForChild("RIVET"),
  the same wrapper-aware idiom RollManager / UpgradeManager / Inventory modules already used.
- No API/behavior change when RIVET sits directly under ServerScriptService. Unblocks Backrooms
  purchases under the current sync wrapper (approved by user). GAME GameBootstrap now resolves
  RIVET relative to the GAME folder before starting PurchaseManager.

VERSION 1.13.7
Date: 2026-06-22
Collaborator: Logan Speidel
Agent: Unknown

Edits:
- MenuButtonize.Buttonize now looks under the visual button container for a descendant GuiObject
  named "Icon". If present, hover tweens the icon to Rotation -20 with Back easing and mouse
  leave restores the icon's original rotation.
- Existing scale/click/hover sound behavior is unchanged. ButtonColor behavior is unchanged.

VERSION 1.13.6
Date: 2026-06-22
Collaborator: Logan Speidel
Agent: Unknown

Edits:
- ProductRewardHandler.Apply now grants Backrooms sticky-note packs at the top of the function:
  it reads CONFIG.Balance.BackroomsConfig.Products[ProductName] and, if found, GameStore.Increment
  "StickiesLeft" + a confirmation toast. Added a require for BackroomsConfig.
- This is the per-game purchase adapter doing per-game work (approved by the user during the
  Backrooms port). Leftover demo reward branches (gun/hammer skins, "10Speed", gems) are unchanged.
- No other RIVET behavior changed; PurchaseManager/MarketInfo flow is untouched.

VERSION 1.13.5
Date: 2026-06-18
Collaborator: Logan Speidel
Agent: Unknown

Edits:
- Updated Server.RIVET_OVERVIEW documentation only; no framework behavior changed.
- Clarified that documentation-only corrections bump Z and must be logged.
- Added the PublicLibraries archival contract and the old-dependency audit command.
- Corrected startup expectations: current server bootstrap actively wires PlayerData, Rolling,
  and Upgrades only; other server managers need explicit bootstrap wiring before their flags run.
- Documented SoftShutdownClient, ToastsTestClient, KeybindIconMapping, and the Studio-only
  Communication.RIVET / Assets.RIVET.RollAndUpgrade instance contract.

VERSION 1.13.4
Date: 2026-06-18
Collaborator: Logan Speidel
Agent: Unknown

Edits:
- Created Server.RIVET_OVERVIEW: full framework reference / mock API covering the data layer,
  Roll+Upgrade v1, progression, commerce, inventory, UX/world/systems, shared primitives, the
  CONFIG surface, saved data shape, and pre-created remotes.
- Started this changelog, replacing the placeholder stub.
- No framework behavior changed; this entry records the current state of RIVET as of 1.13.4.

(Earlier history predates this changelog. 1.13.x = 13th major rewrite of RIVET; the Roll+Upgrade
 v1 integration under Shared/Server/Client.RIVET.Progression landed during the 1.13 line.)

============================================================================================ ]=]
