-- RIVET_OVERVIEW   (Server.RIVET_OVERVIEW)
-- RIVET Framework Reference + Mock API  |  RIVET v1.13.47
--
-- PURPOSE OF THIS FILE
--   Single source of truth for the RIVET framework. Two audiences:
--     1. Developers building a GAME on top of RIVET -> use it as a mock API / cheat sheet.
--     2. Agents -> read this first to understand RIVET before touching anything.
--   It is a comment-only doc Script. It does not run. Companion changelog lives at
--   Server.RIVET_OVERVIEW.RIVET_CHANGELOG.
--
-- VERSIONING (READ BEFORE EDITING RIVET)
--   Format X.Y.Z -> 1 = RIVET, Y = major rewrite number, Z = small tweak of this rewrite.
--   ANY edit to RIVET framework code or AGENT_RULES_RVT MUST: bump the version (Z for small
--   tweaks, Y for a major rewrite), update the affected section here, and add a RIVET_CHANGELOG
--   entry with version, date, collaborator, agent, and edits made. If the collaborator name is
--   unknown, ask before finalizing the entry.
--   Documentation-only corrections also bump Z and add a RIVET_CHANGELOG entry that states no
--   behavior changed.
--   This is RIVET EDIT MODE work. Do not change framework code without updating this file.

--[=[ ============================================================================================

  RIVET = reusable Roblox framework meant to be dropped into any game and reused between games.

  ------------------------------------------------------------------------------------------------
  1. PROJECT LAYOUT (file tree mirrors the Roblox tree)
  ------------------------------------------------------------------------------------------------
    Server  -> ServerScriptService.RIVET            (server framework)
    Client  -> StarterPlayerScripts.RIVET           (client framework)
    Shared  -> ReplicatedStorage.Shared.RIVET       (shared framework)
    CONFIG  -> ReplicatedStorage.Shared.CONFIG       (per-game tunables; survives between games)
    GAME    -> Server/Client/Shared .GAME            (game-specific; wiped between games)

    NOTE: the layout above is the canonical (un-wrapped) form. Server RIVET modules resolve their
    own folder relatively via (script:FindFirstAncestor("Server") or ServerScriptService):
    WaitForChild("RIVET"), so a file sync that wraps the tree (e.g. ServerScriptService.Server.RIVET)
    still works without editing RIVET.

    RIVET folders are NOT touched between games. GAME folders are emptied per game. Anything that
    must always exist but is tweaked per game lives in CONFIG (and the most important switches in
    CONFIG.Core.MasterConfig).

    PublicLibraries policy:
      Client/Shared/Server.RIVET.PublicLibraries.RollAndUpgrade.DELETE ME contains the archived
      imported RollAndUpgrade library only. Active RIVET code must not require PublicLibraries.
      If an audit finds active code using PublicLibraries, ReplicatedStorage.Source,
      ReplicatedStorage.Packages, Networker, or the copied DataService, treat it as a regression.

  ------------------------------------------------------------------------------------------------
  2. CONVENTIONS  (full rules in Server.AGENT_RULES_RVT)
  ------------------------------------------------------------------------------------------------
    - TypeCase everywhere: Variables, Functions, Module tables, Service locals are PascalCase.
      No camelCase, no snake_case. (Vendored libs like Maid/Vide keep their own style.)
    - Suffixes imply role: Service (global singleton w/ state) | Controller (client orchestrator) |
      Manager (owns/tracks a collection) | Utils (stateless helpers) | Handler (one event/flow) |
      Factory (builds objects) | no suffix (feature logic). If a module outgrows its suffix, rename.
    - Server authoritative. Never trust client input; validate every remote arg + ownership.
    - NEVER create RemoteEvent/RemoteFunction/BindableEvent at runtime. Pre-create remotes (via MCP)
      under ReplicatedStorage.Communication. RIVET remotes -> Communication.RIVET.<Feature>.
      In-code signals use Shared.RIVET.Core.Maid + Client.RIVET.Core.Signal instead of Bindables.
    - Never tween on the server; stream to client. Use ipairs/pairs explicitly in loops.
    - UI buttons must route through MenuController.ButtonColor + MenuController.Buttonize.

  ------------------------------------------------------------------------------------------------
  3. STARTUP MODEL  (explicit, never folder-scanned)
  ------------------------------------------------------------------------------------------------
    Server entry:  Server.RIVET.RivetBootstrap (Script)
      -> currently requires + Starts PlayerDataService (with PlayerDataTemplate), then RollManager
         and UpgradeManager when their MasterConfig.Systems flags are true.
      -> other server modules in this overview are available framework modules, but they are not
         live until explicitly required/gated in RivetBootstrap or started by another Script.
    Client entry:  Client.RIVET.Bootstrap.GameplayBootstrap (LocalScript)
      -> Starts TextChat/Input always, then UX (TopBar/Tutorial/Menu/Playlist), then each system
         behind a MasterConfig.Systems flag.
      -> Client.RIVET.Systems.SoftShutdownClient is a separate self-gated legacy LocalScript, not a
         GameplayBootstrap module.
    To add a system: write the module with a .Start(), add a MasterConfig.Systems flag, require +
    gate it in the relevant bootstrap. No flag + no bootstrap wire = dead code.

    MasterConfig.Systems flags (ReplicatedStorage.Shared.CONFIG.Core.MasterConfig):
      PlayerData, SyncedTime, FunnelAnalytics, Badges, Inventory, PlayerSettings, Boosts,
      Achievements, DailyChallenges, Purchases, LimitedProducts, GlobalRollStats, Rolling,
      Upgrades, RollAndUpgradeUI, Leaderboards, ToolInventorySync, Drops, TaggedTextureAnimator,
      HotbarPlus, RuntimeConfig, Doors, SoftShutdown.
    Other MasterConfig keys: ProfileDataLibrary, DataStoreKey, StudioDataStoreKey, RSVPId, GroupId,
      TaggedTextureAnimator{}, HotbarPlus{}, GameplayFeatures{}, GameplayRewards{}, Admin{},
      PurchaseAnalytics{}, Clock{}.

  ------------------------------------------------------------------------------------------------
  4. DATA LAYER  (profile load -> store -> replicate -> client read)
  ------------------------------------------------------------------------------------------------
    Backends:  Server.RIVET.Data.ProfileStore / ProfileService  (vendored save libs; ProfileStore
               is the default). ProfileBackend normalizes both behind one interface.
    Flow:      PlayerDataService loads a profile -> ProfileRegistry maps Player->Profile ->
               RivetStore is the read/write layer -> replicates chosen keys to the client via
               Communication.RIVET.Data.Update -> PlayerDataProxy caches them on the client.

    PlayerDataService (Server.RIVET.Data.PlayerDataService) -- profile lifecycle
      .Start({ ProfileTemplate, ReplicatedKeys, ForceSyncKeys, ProfileDataLibrary?, DataStoreName?,
               StudioDataStoreName?, GetRemote?, UpdateRemote?, ProfileKeyPrefix?,
               OnProfileLoaded?, OnBeforeProfileRelease?, OnProfileReleased?, OnProfileLoadFailed?,
               KickOnLoadFailure?, KickOnExternalRelease?, ... })
      .IsStarted() -> bool        .GetSchema() -> Schema?        .GetProfileStore() -> Store?
      .GetBackendName() -> string?  .GetProfile(Player) -> Profile?  .IsLoaded(Player) -> bool
      .LoadPlayer(Player)         .ReleasePlayer(Player, Reason?)
      NOTE: never creates remotes. Add Communication.RIVET.Data.Get/Update first for client access.

    RivetStore (Server.RIVET.Data.RivetStore) -- primary loaded-data read/write
      .Configure({ ProfileRegistry, Schema, UpdateRemote? })
      .Get(Player, Key, Timeout?) -> Value     .Set(Player, Key, Value)    .Increment(Player,Key,N)
      .BindToUpdate(Player, Key) -> Signal{:Connect}   .MarkReplicated(Player,Key)
      .Sync(Player, Key)   .SyncForceKeys(Player)   .ClearPlayer(Player)   .IsConfigured() -> bool
      (Get/Set deep-copy tables so callers never mutate profile state by reference.)

    GameStore (Server.RIVET.Data.GameStore) -- thin decoupling wrapper over RivetStore
      .Get(Player,Key,Timeout?)  .Set(Player,Key,Value)  .Increment(Player,Key,Amount)
      .BindToUpdate(Player,Key)  .Sync(Player,Key)
      Prefer GameStore from higher-level server modules.

    ProfileRegistry (Server.RIVET.Data.ProfileRegistry) -- Player<->Profile map
      .Get/.Set/.Remove/.Has(Player)  .Count()  .GetAll()  .Clear()
    ProfileBackend (Server.RIVET.Data.ProfileBackend) -- backend abstraction
      .ResolveBackendName(Value?)  .CreateStore(Name,DataStoreName,Template)
      .StartSession(Name,Store,Key,Config?)  .BindSessionEnd(Name,Profile,Cb)  .EndSession(Name,Profile)

    ProfileSchema (Shared.RIVET.Data.ProfileSchema) -- normalizes data shape
      .New({ Template, ReplicatedKeys, ForceSyncKeys }) -> Schema
      Schema.Template/.ReplicatedKeys/.ForceSyncKeys  Schema:CloneTemplate()  :IsReplicated(Key)
      :ShouldForceSync(Key)   (ForceSyncKeys are auto-added to replicated set.)

    PlayerDataProxy (Shared.RIVET.Data.PlayerDataProxy) -- CLIENT replicated-data cache
      .Get(Key)   .GetMany({Keys})   .BindToUpdate(Key):Connect(fn(NewValue))
    PlayerDataClient (Client.RIVET.Data.PlayerDataClient) -- client wrapper around the proxy
      .Start()  .Init()  .Get(Key)  .GetMany({Keys})  .BindToUpdate(Key):Connect(fn)  .GetStore()

    Wallet (Shared.RIVET.Data.Wallet) -- currency helper over the "Wallet" profile key
      SERVER: .Get(Player,Timeout?) .Set(Player,Wallet) .GetCurrency(Player,Name,Timeout?)
              .SetCurrency(Player,Name,Amount) .IncrementCurrency(Player,Name,Amount)
              .BindToUpdate(Player) .Sync(Player) .MigrateLegacyProfile(Profile)
      CLIENT: .Get() .GetCurrency(Name) .BindToUpdate()
      Default currencies: Cash, Gems (+ RollCurrency added by the roll system). Any string key works.

    PlayerDataTemplate (CONFIG.Data.PlayerDataTemplate) -- the saved profile shape + replication
      .Template / .ReplicatedKeys / .ForceSyncKeys.  See section 11 for the live template shape.

  ------------------------------------------------------------------------------------------------
  5. ROLL + UPGRADE  (the v1 gacha + skill-tree integration)
  ------------------------------------------------------------------------------------------------
    Shared logic (Shared.RIVET.Progression.Rolling):
      RollResolver  .RollResults(RollTable, Zone?) -> array   .GetForcedRollResults(RollNumber) ->
                    array?   .GetResultsCurrencyValue(Results) -> number
      RollStats     .Resolve({ UpgradesOwned, SpecialLuckBonus?, ZoneLuckBonus?, Modifiers?,
                    LuckOverrideEnabled?, LuckOverrideValue? }) -> RollTable(stats)
      SpecialRolls  .GetKinds()  .ResolveProgression(Saved,Owned)  .ResolveRoll(Saved,Owned) ->
                    ActiveKinds,NextProgression,LuckBonus   .SetPaused(Saved,Kind,Paused,Owned)
      RollItemCatalogReader  .GetItem(Id) .GetSortedItems() .GetRollableItems(Zone?) .GetOdds(Id)
                    .GetDenominator(Id) .GetRarityTier(IdOrOdds) .GetImage(Id) .GetDisplayName(Id)
      RarityHelpers  .GetTier(IdOrOdds)  .Apply(GuiObject, IdOrOdds)
      AssetResolver  .GetRoot() .GetVfx(Name) .GetRollItemModel(ItemId) .GetSurfaceAppearance(ItemId)
                    (resolves ReplicatedStorage.Assets.RIVET.RollAndUpgrade.*)
      RollUiState   Vide sources: .RollResults .RollTable .Rolling .StatusText .LastReward ;
                    .Actions.SetRollResponse/SetRolling/SetStatus

    Shared logic (Shared.RIVET.Progression.Upgrades):
      UpgradeTree   .GetTrees() .GetAllUpgrades() .GetUpgrade(Id) .OwnsUpgrade(Id,Owned)
                    .GetUpgradeLevel(Prefix,Owned) .GetUpgradeValue(ValueName,Level)
      UpgradeValidator  .CanUnlock(UpgradeId, OwnedUpgrades, WalletData) -> bool, reason?, Upgrade?
                    (maps legacy currency names: coins->Cash, rollCurrency->RollCurrency)

    Server (authoritative):
      RollManager (Server.RIVET.Progression.RollManager)
        .Start()  .Roll(Player) -> table  .SetSpecialRollPaused(Player,Kind,Paused) -> table
        Remotes: Communication.RIVET.Rolling.RequestRoll / .SetSpecialRollPaused (RemoteFunctions)
      UpgradeManager (Server.RIVET.Progression.UpgradeManager)
        .Start()  .Unlock(Player, UpgradeId) -> table
        Remote:  Communication.RIVET.Upgrades.RequestUnlock (RemoteFunction)

    Client:
      RollController (Client.RIVET.Progression.RollController)
        .Start({ MountUI }) .Roll() -> bool .SetAutoRollEnabled(b) .SetSpecialRollPaused(Kind,Paused)
      UpgradeController (Client.RIVET.Progression.UpgradeController)
        .Start({ MountUI }) .UnlockUpgrade(Id) -> bool .OwnsUpgrade(Id) -> bool .GetUpgradeLevel(Prefix)
      NOTE: both controllers ship a minimal Instance.new UI placeholder (not the original Vide
      screens). RollAndUpgradeUI flag controls whether MountUI runs. Vendored Vide is available for
      richer UI but is not yet used by the active controllers.

    Tuning/content (CONFIG): Progression.RollingConfig, Progression.UpgradeTreeConfig,
      Content.RollItemCatalog, Content.RollAssetConfig. (See section 10.)

  ------------------------------------------------------------------------------------------------
  6. PROGRESSION (meta) + ANALYTICS
  ------------------------------------------------------------------------------------------------
    Boosts (Shared.RIVET.Progression.Boosts) timed boosts over ItemCatalog content
      SERVER: .GrantBoost(Player,Name,Amount?) .UseBoost(Player,Name,Forced?) .HasBoost(Player,Name)
      CLIENT: .HasBoost(Name) .GetBoostsOwned()   .Durations table
    AchievementManager (Server) .Advance(Player,Name,Increment,SpecificStage?) + stage rewards;
      reads CONFIG.Progression.AchievementCatalog, claim via Communication.GAME.Achievements.Collect.
    DailyChallengeManager (Server) day-refreshed saved challenges + rewards; uses SyncedTime;
      CONFIG.Progression.DailyChallengeCatalog; claim via Communication.GAME.DailyChallenges.Claim.
    BadgeManager (Server) .Give(Player, BadgeId)  (cached, idempotent award).
    GlobalRollStats (Server) .RecordRoll(...) batched into a global datastore; replicates to clients
      via Communication.GAME.RollStats; client cache = RollStatsCache (.Get/.GetAll).
    LeaderboardManager (Server) ordered world leaderboards; CONFIG.Progression.LeaderboardConfig.
      NO FIRST-PLACE AVATAR since 1.13.35 - it was removed at Marc's request, along with the
      workspace.LeaderboardAvatars folder it used and the pruning that existed to keep that folder
      honest. The winner is still shown by each board's own BillboardGui.
      .Start()  .PaintNew()   NOT started by RivetBootstrap: the game starts it, because whether a
      game has boards at all is a game decision.
      .PaintNew() fills boards that appeared since the last refresh, from the page already fetched -
      no DataStore traffic (1.13.32). Call it when a board enters the world; without it a board
      arriving mid-cycle stands blank until the next refresh, which on a join is nearly always. If
      no page has been fetched yet it instead wakes the sleeping loop, whose UpdateRate sleep is
      interruptible for that purpose. Safe to call repeatedly: a holder is painted once then skipped.
      A CALL THAT ARRIVES DURING A PASS IS DEFERRED, NOT DROPPED (1.13.39). It used to share an early
      return with the not-started case, so a board appearing mid-pass was forgotten and stood blank for
      a full UpdateRate. That was not an edge case: Start() runs its first pass immediately and holds
      IsPassRunning across every board and DataStore round trip, which is exactly when islands stream
      in carrying their boards - so on a fresh server nearly every board hit it. It now sets a flag the
      pass honours on the way out, painting from the pages it has just fetched, for no extra traffic.
      EXCLUDED ACCOUNTS (1.13.40). LeaderboardConfig.ExcludedUserIds, an OPTIONAL array of UserIds the
      game does not want ranked - developers, usually, since a dev price mode makes their totals
      incomparable. A config without the key ranks everybody, which is the default for any other game
      on RIVET. This is the WRITE side only: rows an excluded account already holds are not touched,
      because nothing rewrites a key it has stopped writing - the game layer removes those (Timberlike
      does it from LeaderboardService.ClearPlayer on join). Skipping the write on its own would freeze
      an old rank on the board permanently, which is the opposite of what excluding someone means.
      ONE PAINT PER HOLDER AT A TIME (1.13.43). PaintLeaderboardHolder yields per row
      (GetNameFromUserIdAsync), so two paints of one holder could interleave and list every player
      twice until the next pass. Each paint now takes a token (PaintTokens[Holder]) and stops before
      its next row once a newer paint has taken it - the newer paint's clear already removed its rows.
      DISCOVERY IS BY TAG (1.13.31). A board is any model tagged LeaderboardConfig.Tag carrying
      LeaderboardConfig.NameAttribute = <definition name>; models under ReplicatedStorage are skipped
      so authored templates never get rows baked in. MANY COPIES OF ONE BOARD ARE SUPPORTED and are
      the normal case when boards are authored into buyable land: the DataStore round trip happens
      ONCE per definition and every copy is painted from that one page.
      A player is written only when their DataKey reads back non-nil AND above zero (1.13.33): nil
      means the profile has not loaded, not that they have nothing, and writing zero for either case
      clobbered real totals and filled boards with ties at nothing.
      Per board model: Screen.SurfaceGui.Scroll.Hold.<TemplateName> is the hidden row template
      (Location/Username/Value labels); Screen.Attachment.BillboardGui shows the #1 name + headshot.
      Screen.LookAt and Screen.AvatarSpot are no longer read by anything (1.13.35) - they existed
      only to place the avatar, and are inert wherever they are still authored.
    FunnelAnalytics (Server) .Onboarding(Plr,Step,Name) .Funnel(Plr,FunnelName,Step,Name)
      .Economy(Plr,FlowType,Currency,Amount,EndBalance,TxnType,ItemSKU) -> wraps AnalyticsService.
      GATED BY MasterConfig.Systems.FunnelAnalytics (since 1.13.21 - before that it ignored the flag
      and logged regardless). All four sending paths check it, read PER CALL so flipping it needs no
      restart.
      ONBOARDING'S FunnelLogs WRITE IS NOW BEHIND THAT GATE TOO (1.13.38), reversing the earlier rule.
      That list is the SEND DEDUPE, not bookkeeping: Onboarding refuses any step name already in it, and
      the list is SAVED. Writing it while muted therefore recorded "already sent" for a step that never
      was, permanently - so every player who passed through the tutorial while the flag was false could
      never enter the funnel once it was turned on. Silent, and worst for the players who had been there
      longest.
      ONLY the RoundsFinished counters stay ungated; those genuinely are read back (GetRoundsFinished is
      public API), so muting telemetry must not change them.
      EVENTS DO NOT SEND FROM STUDIO OR FROM AN UNPUBLISHED PLACE - Roblox's rule, not RIVET's: "Events
      can only be sent from the server and in published games." Nothing here is verifiable by a Studio
      playtest; the Creator Dashboard's Funnels page is the only readout.

  ------------------------------------------------------------------------------------------------
  7. COMMERCE
  ------------------------------------------------------------------------------------------------
    PurchaseManager (Server) gamepass/subscription ownership, dev-product receipts, premium spend;
      reads CONFIG.Commerce.MarketInfo + StarterpackConfig; uses Communication.GAME.Purchases.
      PlayerOwnsPass(Player, PassName) -> bool. WAITS for the player's PassesLoaded attribute, and
      that wait is BOUNDED at 30s (v1.13.42) - it used to be an open `repeat task.wait()`. Callers
      therefore get a false rather than a hang, and a warn is logged when the deadline is reached.
      OWNERSHIP IS ASKED IN PARALLEL (1.13.47): every pass and subscription check runs at once and
      PassesLoaded is set when the last returns, so the wait is the slowest single web call rather than
      the sum of them all.
      IT STILL YIELDS. Do not call it anywhere a yield cannot be afforded: eight GAME services call
      it, and WorkerService called it mid-spawn, which parked bought workers before their locomotion
      was ever connected. Ask only once PassesLoaded is true, or treat an unloaded answer as false
      and re-ask on GetAttributeChangedSignal("PassesLoaded").
      GATED BY MasterConfig.Systems.Purchases, started from RivetBootstrap. IF THAT FLAG IS FALSE
      NOTHING GRANTS: .Start is what assigns MarketplaceService.ProcessReceipt, and with it unassigned
      Roblox charges the player and holds the receipt pending for ever (recoverable - pending receipts
      are delivered once a handler exists). Was false in Timberlike until GAME v3.8.15.
      IT IS REQUIRED LAZILY, INSIDE THE FLAG, AND MUST STAY THAT WAY: it resolves
      Communication.GAME.Purchases at MODULE scope, so a missing folder is an infinite WaitForChild
      yield rather than an error - required at the top of RivetBootstrap that hangs the whole server
      bootstrap before PlayerData starts. The folder needs OwnedUpdate (RemoteEvent), GetOwned
      (RemoteFunction) and ThankPurchase (RemoteEvent); ConfirmGift is optional.
      STUDIO CANNOT TEST BUYING. PromptProductPurchase does nothing in Studio - no prompt, no error.
      Test the grant half by calling ProductRewardHandler.Apply directly.
    ProductRewardHandler (Server) .Apply(ProductName, Player) -- grants product rewards. Per-game
      adapter, shipped EMPTY: Apply is a no-op stub with a commented gem/economy example. Add reward
      branches per game.
    LimitedProductManager (Server) .Start() global stock caps; CONFIG.Commerce.LimitedProductConfig;
      Communication.GAME.LimitedProducts.
    PurchaseReporter (Server) optional external purchase webhook (MasterConfig.PurchaseAnalytics).
    PurchaseController (Client) .Start() .OwnsPass(Name) .PromptPass/.PromptProduct/.PromptSubscription
      .FormatProductCost(Name) .GetProductDescription(Name) .GetSubscriptionPrice(Name)
      .IsRenewingSubscription(Name) .Updated/.OnUpdate/.Thanked signals; ids from MarketInfo.
      PRICES ARE PER PLAYER, AND THAT IS WHY THIS HALF IS ON THE CLIENT (1.13.37). The dictionary
      Roblox returns carries two different numbers: UserBasePriceInRobux is the list price, one number
      for everybody, and PriceInRobux is what THE PERSON LOOKING AT IT is charged. A Roblox Plus
      subscriber pays 10% less, rising to 20% after two months, and regional pricing moves it again.
      FormatProductCost returns PriceInRobux, so a label fed from it is right for whoever reads it.
      NEVER TYPE A PRICE INTO A UI LABEL. There is no digit that is correct for everyone, and a
      hardcoded one is wrong for whole countries and for every subscriber - they are charged correctly
      and shown something else. A card opting out of the fetch keeps its authored string, which is the
      same bug wearing a different hat (see GAME v3.9.103).
      IT CALLS GetProductInfoAsync, NOT THE DEPRECATED GetProductInfo (1.13.37). Roblox's regional
      pricing guide names the Async one for displaying region-correct prices. Measured across seven
      passes and five products, both returned identical values - this is about not sitting on a
      deprecated path when pricing behaviour next moves.
      THE SERVER'S COPY IN PurchaseManager STILL USES GetProductInfo, DELIBERATELY. There is no viewing
      player on the server, so it can only ever see the list price - which is the right number for the
      RobuxSpent counter it feeds, and changing the call would not make it player-aware.

  ------------------------------------------------------------------------------------------------
  8. INVENTORY
  ------------------------------------------------------------------------------------------------
    InventoryManager (Server) owns the saved Inventory{Generic,Metas} table.
      .GetAmount(Plr,Item,Params?) .HasItem(Plr,Item,Count,Params?) .GiveItem(Plr,Item,Count)
      .NewMeta(ItemName) + meta-item helpers. Reads CONFIG.Content.ItemCatalog.
    ToolInventorySync (Server) mirrors saved inventory into Backpack/Character Tools (generates a
      placeholder Tool when no Storage.Tools template exists). Tokens: G:<Item> / M:<MetaId>.
    InventoryClient (Client) .Start() .GetInventory() .HasItem(Name,Count?) .HasMetaOfType(Name)
      .GetAmount(Name) .ReadMeta(Hash) .BindToUpdate(Name) .BindToInventoryUpdate()

  ------------------------------------------------------------------------------------------------
  9. UX / CLIENT / WORLD / SYSTEMS
  ------------------------------------------------------------------------------------------------
    ANYTHING REMEMBERED ABOUT A RivetUI INSTANCE BELONGS IN A WEAK-KEYED TABLE (1.13.41).
      RivetUI is ResetOnSpawn = true, so every frame and button in it is destroyed and re-cloned on
      each respawn. The existing rule about REBINDING covers connections, which die with the instance.
      It does not cover TABLES: a plain table keyed by a frame keeps that frame alive after it is
      destroyed, one set per death, for the whole session.
      THIS IS WHAT "UNTRACKED MEMORY" IN THE F9 CONSOLE ACTUALLY IS. A destroyed Instance still held
      from Lua leaves the engine's Instances bucket - it is not in the DataModel - and cannot be freed.
      It stops being counted without going away, which is why it is invisible in every other tag.
      setmetatable({}, { __mode = "k" }) costs nothing: a weak key is collected only once the instance
      is unreachable EVERYWHERE, and a live parented one is always reachable through the DataModel, so
      every lookup still resolves. Keep a table strong only when its VALUE needs explicit teardown -
      a connection, say - and then clean it up by hand instead.
      Fixed here in MenuController (OriginalMenuPositions/Sizes, which pinned whole menu subtrees) and
      HotbarPlus (WiredBackpacks). Four game-side guards had the same shape - see GAME v3.9.144.

    MenuController (Client.RIVET.UX) main menu orchestrator. Expects a UI root named RivetUI/Main.
      .Start .OpenUI .CloseUI .ToggleUI .ButtonColor .Buttonize .ShakeOnHover .Shine .Sparkles
      .ShinyStars .Confetti .WarpFOV .BezierTween .BindToInventoryHint .TryHintSync
      .DrawAttention(Target,Options?) .StopAttention(Target) .NotifyButtonActivated(Target)
      DrawAttention clones Assets.RIVET.FX.UI.Notification into the target button frame, then every
      5 seconds plays a notification sound and runs a 1-second pulse + rotation vibration on the
      descendant ImageLabel named "Icon"; if no Icon exists, it animates the outer button frame.
      It stops and restores the target when the resolved GuiButton activates. For keybinds or
      custom activation flows, pass Options.Keybinds/KeyCodes or call NotifyButtonActivated(Target).
      Options.Sound/SoundId overrides the default sound rbxassetid://83758656175417.
    MenuButtonize (Client.RIVET.UX) .Buttonize(Detect,Object,Scale?,Options?)
      .Buttonize(Detect,Object,Options?) .ButtonColor(Button,State)
      .PlaySfx(Name) .PlayHoverSound()  (button feedback primitives used by MenuController).
      Buttonize scales the visual target and, when the target container has a descendant GuiObject
      named "Icon", tweens that icon on hover and restores its original rotation on hover end using
      Back easing. Existing calls default to hover target Rotation -20. Options.IconRotation can be
      false to disable, a number for an exact hover target, {Amount,Direction} for positive/negative/
      random directional rotation, or {Min,Max}/NumberRange for a random hover target each hover.
      THE HOVER GROW IS FITTED TO THE ROOM AVAILABLE (v1.13.28). Menus pack their cards flush to the
      container, so a 1.1 pop had nowhere to go: the card grew past the ScrollingFrame it sits in and
      the frame - which must clip, that is what makes it scroll - sliced the overhang off, squaring
      the rounded corner. Measured on a worker hire card: 137px grown to 150.7 about its centre, 1.9px
      below and 1.7px left of the clip. 99 of 214 buttonized elements across the game were affected,
      RIVET's own GameBars included.
      So the grow is capped to what fits inside the NEAREST CLIPPING ANCESTOR: Scale <= 1 + Room /
      (Share * Extent) per side, where Share is the fraction of the growth leaving that edge - 0.5 for
      a UIScale (grows about the centre) and the AnchorPoint split for a Size tween (grows away from
      the anchor). Result is clamped to [1, requested]. A card with room still pops the full amount; an
      edge card pops as far as it can and stops flush (measured 1.073 instead of 1.100) rather than
      being cut. Recomputed per hover, not cached: menus are commonly built while hidden where
      AbsoluteSize is zero, and cards move as their list is rebuilt or scrolled.
      ONLY A CLIPPING ANCESTOR COUNTS. Growing past a parent that does NOT clip is the pop rising over
      its neighbours, which is the effect working; only an ancestor that would cut pixels has a say.
      THE PRESS SQUASH RUNS ON DOWN/UP AND DOES NOT MOVE THE HIT AREA (v1.13.27). The object being
      scaled is also the one taking the input - every caller passes the detect itself or one of its
      ancestors - so shrinking it on press used to drag the button's own hit area off the cursor and
      lose an input near the edges. Squashing on Click lost the NEXT press (the shrink outlived its
      own click by 300ms); squashing during the hold instead lost the RELEASE. Both measured at 4 of
      8 on a 115px button pressed 3px inside its edge, against 8 of 8 at its centre.
      So a detect that is a FULL-BLEED CHILD (Size 1,1) of the scaled object is grown by the inverse
      factor for the duration of the press, pivoted on the CONTAINER'S AnchorPoint so the held rect
      lands on the resting one on both axes - pivoting on the detect's own anchor fixes the horizontal
      edge but not the vertical one. The visual squash is unchanged; only the hit area is held.
      A detect that IS the scaled object, or that only covers part of it, is left alone: there is
      nothing to compensate against, and moving a partial detect would be worse than the bug. Keep
      the squash factor gentle for those.
      Anything authoring a new button should keep the ActualButton convention - a Size {1,0},{1,0}
      GuiButton child of the frame being scaled - or it opts out of this without saying so.
    TopBarController (Client) .Start() -- wallet/top-bar widgets bound to the Wallet key.
    HotbarPlus (Client) token-based Tool hotbar/backpack. .Start(Config?) .Refresh() .TryActivate(i)
      .SetBackpackOpen(b) .ToggleBackpack()  (config in MasterConfig.HotbarPlus).
    TutorialController (Client) .Start .Run .Complete  (forwards completion when a GAME remote exists).
    CustomPromptController (Client) .Start(Config?) .Refresh() -- styled ProximityPrompt billboards.
    KeybindIconManager (Client) .Start() .BindImageToKeybind(Img,{Keys},ShowTouchClick?)
      .UnbindImage(Img) .GetConsolePromptImage() .ImageUnbound signal; data in KeybindIconMapping.
    KeybindIconMapping (Shared.RIVET.UX) data-only Keyboard/Xbox/Playstation keycode->image map.
      ADDING A LINE HERE IS THE WHOLE JOB - it is read at bind time, so every prompt already bound to
      that key picks the glyph up with no code change. Key off the KeyCode and put the right ART in
      each table: a PlayStation pad reports ButtonA for Cross and ButtonX for Square. An unmatched
      key HIDES the image rather than erroring, so a typo looks like "no glyph on this platform".
      COMPLETE as of v1.13.26: 13 Keyboard, 13 Xbox, 13 Playstation, all owned by this game rather
      than inherited from Timber 2. Nothing the place binds falls back to text. Draw to order - do
      not add speculative entries for keys nothing prompts.
      Thumbstick1 is the ONE asset shared between the two console tables: a left stick looks the same
      on both pads, so there is nothing to diverge.
    InputService (Client.RIVET.Input) .Start() .Position .SafePosition .Platform .Clicked .Released
      .PlatformChanged .GetMouseData(...) .GetHit(...) .ControllerMoved(Pos)
      Position comes from the mouse, from touch, or on console from the gamepad VIRTUAL CURSOR.
      Thumbstick deflection is NOT a screen coordinate and is never written into it.
    TouchButtonManager (Client.RIVET.Input) .Start() .Refresh()
      Styles and arcs the buttons Roblox auto-creates for BindAction(..., CreateTouchButton = true)
      around the jump button, so ONE bind call serves keyboard, gamepad and touch with no separate
      mobile UI. Labels come from ContextActionService:SetTitle. Gated by Systems.TouchButtons;
      tuning in CONFIG.Core.TouchButtonConfig.
    PlatformUiScaler (Client.RIVET.UX) .Start() .Apply() .IsConsole()
      Console only: scales top-level frames of the configured ScreenGuis and pulls edge-anchored
      ones out of the TV overscan band. Reversible, snapshot-based, never compounds across platform
      flips. Frames authored at scale (0,0) are runtime-positioned and are left alone. Gated by
      Systems.PlatformUiScale; tuning in CONFIG.Core.PlatformUiConfig.
    PlaylistController (Client.RIVET.Audio) .Start() .SetPlaylistEnabled(Name,b?) .SetForced(Name?)
      .CurrentPlaylist  (reads SoundService.Playlists; regions tagged "PlaylistRegion").
    TaggedTextureAnimator (Client.RIVET.Visual) .Start({TagName,SpeedAttributeName,DefaultSpeed,...})
    TextChatController (Client.RIVET.Systems) .Start() -- small chat tweaks.
    ToastsService (Shared.RIVET.UX) .Start() .SpawnToast(Msg,Dur?,Color?,Player?,Effect?,Extra?)
      .SpawnNotification(...) .RemoteEffect(Name,...)  (Communication.RIVET.Toasts.SpawnNotification)
      UI: StarterGui.RivetToasts.Toasts.NotificationHolder (1.13.46) - its own ScreenGui, DisplayOrder 1, so
      toasts draw above a game's DisplayOrder-0 menus. Falls back to RivetUI.Toasts if the folder was not
      moved. The Toasts folder (NotificationHolder, LargeToastHolder, Hint) lives there now.
    ToastsTestClient (Client.RIVET.UX) local/dev toast exercise panel. It is a test harness, not
      production UI; remove/disable before shipping if synced as a live LocalScript.
    UiEffects (Shared.RIVET.UX) .Has(Name) .Run(Name,...) .Sparkles(Gui) .QuickShine(Gui,Z?)
      (assets at Assets.RIVET.FX.UI)
    WorldButtonManager (Shared.RIVET.UX) client floor-button system (tags DynamicFloorButton*).
      .Start(cfg?) .RegisterRoot/.UnregisterRoot .WatchButtonActivated(model,cb,opts) + many setters.
    RarityStyle (Shared.RIVET.UX) .ApplyRarityStyle(Gui, RarityNameOrData) via ItemCatalog gradients.
    SoftShutdownGuiFactory (Shared.RIVET.UX) returns a soft-shutdown ScreenGui (used by manager).
    Drops (Shared.RIVET.World) SERVER .GetBestAmount(Value) .Emit(Type,Amount,Value,Pos,Player);
      requiring on client wires pickup visuals. Needs Communication.GAME.Drops + Storage assets.
    RadiusQuery (Shared.RIVET.World) .CreateArea(CFrame,Opts) .GetInfluence(Area,Pos) .Contains(...)
      .GetPositionInfluence(...) .IsPositionInArea(...)   Modes: Radius, ForwardCone.
    SafeCollector (Shared.RIVET.World) safe CollectionService gather helpers.
    DoorHandler (Server.RIVET.World) door/openable open-close via Communication.GAME.Doors.
    SoftShutdownManager (Server.RIVET.Systems) .Start() reserved-server soft shutdown on BindToClose.
      THE WAITING ROOM STARTS NOTHING (1.13.44): RivetBootstrap returns at once on a reserved server with
      no owner (VIPServerId ~= "" and VIPServerOwnerId == 0 - the manager's own test), and
      GameplayBootstrap returns when GetLocalPlayerTeleportData().IsTemporaryServer is true. No profile
      is loaded there and no client system starts; SoftShutdownClient alone runs and sends players back.
      A game layer should add the same two checks to its own bootstraps. If anything else ever reserves
      servers, the server check must distinguish the two.
    SoftShutdownClient (Client.RIVET.Systems) self-gated legacy LocalScript; when SoftShutdown is
      enabled, listens to Communication.GAME.SoftShutdown.Start and handles teleport round-trips.
    SyncedTime (Server.RIVET.Systems) shared clock: .GetTime .GetDay .GetCalenderDayTimeRemaining ...
    RuntimeConfig (Shared.RIVET.Systems) ConfigService snapshot wrapper. .Get/.GetJSON/.OnChanged/
      .GetForPlayer(server)/.BatchGet(client). Needs Communication.GAME.RuntimeConfig.
    PlayerSettings (Shared.RIVET.Player) SERVER .GetSetting(Player,Name) ; CLIENT .GetSetting(Name)
      .BindToUpdate(Name). ValidSettings IS the whitelist: an unknown name is dropped, and a known one
      can only store what its validator returns. Needs Communication.GAME.Settings.Update to exist -
      the module resolves it with WaitForChild at MODULE scope, so a missing folder is an infinite
      yield rather than an error.
      !! THE LIST IS GAME-SPECIFIC BUT LIVES HERE. It held a shooter's settings until Timberlike
      replaced it wholesale in GAME v3.9.17 (now Music, SFX, Particles, CameraShake, UnderwaterDetail,
      ReduceOrbs). The next game will inherit TIMBERLIKE's the same way. Fix when convenient: read the
      registry from CONFIG and keep the built-in list as a fallback.
      !! Systems.PlayerSettings IS ONLY HONOURED ON THE CLIENT. GameplayBootstrap gates on it;
      RivetBootstrap.StartServerRuntime does NOT, so the SERVER half never loads from the flag alone
      and every write is silently discarded. Timberlike works around it by requiring the module from
      its own Server.GAME.GameBootstrap. The real fix is one branch in StartServerRuntime.
    AnimationTrackCache (Shared.RIVET.Animation) .Get(Animator,Anim) .Play(Animator,Anim,Priority?)
      .Stop(Animator,Anim)
    SkinConditionVisual (Shared.RIVET.Visual) .Apply(Model,Condition) .Remove(Model) (needs
      Storage.SkinDirtTexture).

  ------------------------------------------------------------------------------------------------
  9b. SHARED CORE PRIMITIVES + VENDOR
  ------------------------------------------------------------------------------------------------
    Maid (Shared.RIVET.Core.Maid) Quenty-style cleanup: Maid.new(); Maid[key]=task|conn|maid|obj;
      Maid:DoCleaning()/:Destroy(). (camelCase API by design.)
    Signal (Client.RIVET.Core.Signal) Signal.New(); :Connect(fn)->{Connected,:Disconnect}; :Fire(...)
      ; :Destroy(). Used to avoid runtime Bindables in client code.
    Timer (Shared.RIVET.Timing.Timer) Timer.New(Rate); :Connect(cb)->conn; :Wait()->dt; :Start/
      :Stop/:Destroy. One shared heartbeat; Rate clamped to >=1/60.
    ValueFormatUtils (Shared.RIVET.Formatting) large stateless formatter: FormatCompact/Standard/
      Scientific(+Range/+ToParts), FormatNumberWithCommas, AddCommas, FormatCurrency, FormatPercent,
      FormatMultiplier, ReadableDoubleTime, FormatDurationLong, ToDMHS, Named-format registry, etc.
    Vendor.Vide (Shared.RIVET.Vendor.Vide) reactive UI runtime (source/effect/create/mount/spring/
      show/switch/...). The only vendored UI lib (Charm/Ripple/Networker/Sift NOT vendored).

  ------------------------------------------------------------------------------------------------
  10. CONFIG REFERENCE (ReplicatedStorage.Shared.CONFIG)
  ------------------------------------------------------------------------------------------------
    Core.MasterConfig        master switches (section 3).
    Data.PlayerDataTemplate  saved profile Template + Replicated/ForceSync keys (section 11).
    Balance.BalancingConfig  per-game numbers/curves (mostly empty shell + usage docs).
    Progression.RollingConfig   DefaultStats{BaseLuck,MaxColumns,BaseRollTime,LuckRollChance,
                                BonusRollChance,...}, Currency{Name="RollCurrency",rewards},
                                SpecialRollKinds{Golden/Diamond/Void}, SpecialRollPriority,
                                ForcedRollResults (scripted early rolls).
    Progression.UpgradeTreeConfig  OriginDependency, Sides, Coords, LevelValues{Luck,RollSpeed,
                                CloverRolls,...}, and the upgrade node tree.
    Progression.AchievementCatalog / DailyChallengeCatalog / LeaderboardConfig  (game-filled; empty
                                Definitions by default; Leaderboard Count=50, UpdateRate=300s,
                                plus Tag / NameAttribute / TemplateName for world discovery).
                                A Definition is { DataKey, OrderedDataStoreKey, Formatter? }, and
                                DataKey must be a TOP-LEVEL profile key - GameStore.Get does not
                                reach into nested tables.
    Content.RollItemCatalog  DefaultItemId, RarityTiers (Basic..Paradox w/ gradients), and the roll
                             item entries (sample slimes: cat/dog/goopy/fin/...).
    Content.RollAssetConfig  AssetRoot {Assets,RIVET,RollAndUpgrade}, Folders{VFX,RollItems=Slimes,
                             SurfaceAppearances}, Icons{}, Sounds{}.
    Content.ItemCatalog      RarityGradients + Items{} (inventory/boost/reward item shapes; game-filled).
    Commerce.MarketInfo      { Products={}, Passes={}, Subscriptions={} } -- fill with asset ids.
    Commerce.StarterpackConfig / LimitedProductConfig  premium pack defs + global stock caps.

  ------------------------------------------------------------------------------------------------
  11. SAVED DATA SHAPE (CONFIG.Data.PlayerDataTemplate.Template)  -- all keys replicated+force-synced
  ------------------------------------------------------------------------------------------------
    AchievementData{}  ActiveBoosts{}  DailyChallenges{Day,RefreshAt,Entries{}}  Equipped{}
    ForcedGamepasses{}  FunnelLogs{}  Inventory{Generic{},Metas{}}  Rebirth=0  RobuxSpent=0
    RollData{ TotalRolls, DiscoveredItems{}, LastResults{}, ActiveSpecialRolls{},
              SpecialRollProgression{}, Upgrades{} }
    Settings{ Music=.5, HudSFX=.5, PlayerSFX=.5, Particles=true, CameraShake=true, FOV=0,
              Sensitivity=0, ToggleSprint=false }
    Starterpacks{}  TotalPlaytime=0  Wallet{ Cash=0, Gems=0, RollCurrency=250 }

  ------------------------------------------------------------------------------------------------
  12. NETWORKING / REMOTES (pre-created; never make remotes at runtime)
  ------------------------------------------------------------------------------------------------
    Communication.RIVET.Data.Get (RemoteFunction)   .Data.Update (RemoteEvent)
    Communication.RIVET.Toasts.SpawnNotification (RemoteEvent)
    Communication.RIVET.Rolling.RequestRoll (RemoteFunction)  .Rolling.SetSpecialRollPaused (RF)
    Communication.RIVET.Upgrades.RequestUnlock (RemoteFunction)
    Communication.GAME.* = game side (wiped per game). Several optional RIVET systems EXPECT their
    GAME remotes to exist before enabling (Purchases, Achievements, DailyChallenges, RollStats,
    Doors, Drops, LimitedProducts, RuntimeConfig, SoftShutdown). Create those remotes first.

  ------------------------------------------------------------------------------------------------
  12b. STUDIO INSTANCE / ASSET CONTRACTS
  ------------------------------------------------------------------------------------------------
    Source files do not fully represent the Studio tree. Keep these instances present when the
    matching systems are enabled:
      Communication.RIVET.Data.Get/Update, Communication.RIVET.Toasts.SpawnNotification,
      Communication.RIVET.Rolling.RequestRoll, Communication.RIVET.Rolling.SetSpecialRollPaused,
      Communication.RIVET.Upgrades.RequestUnlock.
      Assets.RIVET.FX.UI.Notification (ImageLabel used by MenuController.DrawAttention).
      Assets.RIVET.RollAndUpgrade.VFX, Assets.RIVET.RollAndUpgrade.Slimes,
      Assets.RIVET.RollAndUpgrade.SurfaceAppearances.

    RollAssetConfig points AssetResolver at Assets.RIVET.RollAndUpgrade by default. Change CONFIG
    if a game wants different roll-item folders; do not point active code back at PublicLibraries.

    SOUND (SoundService) LAYOUT:
      SoundService.SFX.RIVET.* -> reusable framework SFX library (game-neutral, kept between games),
        organized into themed subfolders: UI, CommonSFX, Economy, Progression, Character, Impact,
        Alerts, Other. The actively-wired UI sounds live in SFX.RIVET.UI (Click, Hover, Slide_In,
        Slide_Out, Notification); the rest of the library is available for game/framework use by name.
      SoundService.SFX.GAME.* -> per-game SFX (create per game; wiped between games).
      RULES: never delete sounds under SFX.RIVET (the system references them by name and they persist
      between games); any sound RIVET plays MUST live under SFX.RIVET; game code MAY use RIVET SFX, but
      sounds added during GAME MODE belong in SFX.GAME, never SFX.RIVET.
      Framework SFX lookups (UiSfx, MenuButtonize, ToastsService) call SFX:FindFirstChild(Name, true)
      -- RECURSIVE by name -- so a sound resolves wherever it lives under SFX. Keep sound Names unique
      across SFX subfolders to avoid ambiguous matches.
      SoundService.Playlists.* -> music regions read by PlaylistController (separate from SFX).
      SoundGroups: RIVET wires none itself, and a game that wants volume settings must create its own.
      Timberlike has two (GAME v3.8.96 and v3.9.17): MusicSoundGroup over the playlist tracks, and
      SfxSoundGroup over SoundService.SFX + Ambience, with PlayerSettings.Music/SFX written straight
      to SoundGroup.Volume.
      GROUP VOLUME IS SEPARATE FROM SOUND VOLUME and the engine multiplies the two, so a mixer group
      does not fight per-sound writes - ducking, blackouts and tweens all keep working underneath it.
      DO NOT SOLVE THIS BY TAGGING AND CACHING every Sound at startup; a SoundGroup covers sounds that
      do not exist yet, and a clone inherits its group for free.

  ------------------------------------------------------------------------------------------------
  13. COMMON RECIPES
  ------------------------------------------------------------------------------------------------
    Read/grant currency (server):
      local Wallet = require(Shared.RIVET.Data.Wallet)
      Wallet.IncrementCurrency(Player, "Cash", 100)
    Read replicated data (client):
      local PDC = require(Client.RIVET.Data.PlayerDataClient); PDC.Start()
      local W = PDC.Get("Wallet")
    Trigger a roll (client): require RollController -> RollController.Roll()
    Add a new framework system: module w/ .Start() -> add MasterConfig.Systems flag -> require+gate
      it in RivetBootstrap (server) or GameplayBootstrap (client) -> bump version + log in
      RIVET_CHANGELOG.
    Audit old-library dependencies:
      rg "PublicLibraries|ReplicatedStorage\.Source|ReplicatedStorage\.Packages|Networker|\bDataService\b" Client Server Shared
      Expected: active matches only inside DELETE ME or documentation; PlayerDataService is OK.

  ------------------------------------------------------------------------------------------------
  14. GOTCHAS
  ------------------------------------------------------------------------------------------------
    - MasterConfig.Systems flags are switches, not execution by themselves. Current server bootstrap
      only starts PlayerDataService, RollManager, and UpgradeManager; wire other server managers
      before relying on their flags.
    - ProductRewardHandler ships as an empty per-game adapter (no-op Apply). Parts of InventoryManager
      still carry old game-specific logic; treat both as adapters to fill/rewrite per game, not pure framework.
    - RollAndUpgrade asset paths resolve through AssetResolver/RollAssetConfig, NOT the old
      ReplicatedStorage.Assets.Slimes path. PublicLibraries.RollAndUpgrade.DELETE ME is archival only.
    - RollController/UpgradeController UI is placeholder Instance.new UI, not the original Vide screens.
    - Wallet client reads require replicated data to have arrived (PlayerDataClient running).

============================================================================================ ]=]
