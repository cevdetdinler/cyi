-- PlayerDataTemplate.lua
-- Shared player profile template and replication hints for a fresh RIVET game.
--
-- Add game-specific saved keys here as new systems are built.

local PlayerDataTemplate = {}

PlayerDataTemplate.Template = {
	AchievementData = {},

	-- Lucky Pack ladder progress. The PACK itself is generated from the day number and never stored;
	-- this is only how far along the player is and which day that belongs to.
	LuckyPack = {},

	-- Starter pack: banked playtime and whether it has been bought. Bought is permanent.
	Starterpack = {},

	-- Friendship meter progress, day-stamped. Reset by the day rollover, not by age.
	Friendship = {},

	-- Timed and daily gift progress. Must be listed here even though only RewardsService reads it:
	-- ResetDataService wipes every key in THIS table, so a key it does not know about survives a reset.
	Rewards = {},
	ActiveBoosts = {},
	DailyChallenges = {
		Day = 0,
		RefreshAt = 0,
		Entries = {},
	},
	Equipped = {},
	ForcedGamepasses = {},
	FunnelLogs = {},
	GameInventoryState = {
		ActiveEffects = {},
		Producers = {},
	},
	Inventory = {
		Generic = {},
		Metas = {},
	},
	-- The merchant's BUY shelves for THIS player. Remaining is what is LEFT of each item this cycle.
	-- Neither of the other two halves lives here: the AMOUNT each refills to is global in
	-- MerchantConfig.BuyStock, and WHICH items are carried is global and derived from the clock
	-- (MerchantConfig.GetStockedItems) rather than stored at all.
	--
	-- Cycle is the rotation this shelf was built for. It is what makes the refill lazy: read the state,
	-- and if the stamp is not the current cycle, rebuild. A profile saved before Cycle existed has none,
	-- so it rebuilds on first read and migrates itself.
	--
	-- RestockAt is an ABSOLUTE os.time() - the end of the current global rotation - so the client's
	-- countdown needs no duration synced to it and survives a rejoin.
	MerchantStock = {
		Remaining = {},
		Cycle = 0,
		RestockAt = 0,
	},
	-- Which item the player last pressed BUY WITH ROBUX on, keyed by tier: { ["2"] = "Drill" }.
	--
	-- A dev-product receipt carries only a product id, and the merchant's five products are rarity
	-- TIERS shared between items - so the receipt alone cannot say what to hand over. This is written
	-- when the button is pressed, before the Roblox prompt opens, and consumed when the receipt lands.
	--
	-- IN THE PROFILE, not in memory, because ProcessReceipt retries: a player who buys and immediately
	-- leaves has their receipt reprocessed later, and the intent has to still be there when it is.
	--
	-- One slot per tier, last write wins. Roblox shows one purchase prompt at a time, so the newest
	-- press is always the one the open prompt belongs to.
	--
	-- DELIBERATELY NOT REPLICATED. The client writes it through a remote and the server re-derives the
	-- tier from the item before honouring it; there is nothing here the client needs to read back.
	MerchantBuyIntent = {},
	-- Item names the player has obtained at least once. Drives first-time unlock feedback and which
	-- material rows the HUD reveals. Kept separate from Inventory because an amount can fall back to
	-- zero, and a material should stay unlocked once discovered.
	MaterialsUnlocked = {},
	-- THE REAL WALLET AND INVENTORY, PARKED WHILE /creative IS ON (v3.9.64).
	--
	-- Empty means creative mode is not on. Non-empty means it IS, and this is what the player owned
	-- before it was switched on: { Wallet = {...}, Inventory = {...}, MaterialsUnlocked = {...} }.
	--
	-- IN THE PROFILE RATHER THAN IN MEMORY, and that is the entire safety mechanism. Creative mode
	-- writes 99,000,000 cash and 9,999 of everything into the live profile so the numbers actually
	-- SHOW, and a profile autosaves every 300 seconds - so a server that dies mid-session would
	-- otherwise have banked those numbers permanently. Because the backup is saved alongside them,
	-- CreativeModeService rolls the player back on their NEXT JOIN and clears it. A crash cannot
	-- strand anyone in creative mode.
	--
	-- DELIBERATELY NOT REPLICATED. The client draws the live Wallet and Inventory; it has no use for
	-- the parked copy, and shipping it would double the size of the largest keys in the profile.
	CreativeBackup = {},
	-- Materials already deposited into each plot the player has NOT yet bought, keyed by coord:
	--   { ["1,0"] = { Logs = 50 } }
	-- Expansion is a fill rather than a single payment, so a player can put in what they have and come
	-- back. Cleared for a coord once that plot is bought.
	-- Boats the player has bought, keyed by name: { Boat = {}, PirateShip = {} }. A TABLE per boat
	-- rather than `true`, so per-boat state (a paint colour, an odometer) can land later without a
	-- migration. Replicated, because the catalogue prices and labels every card from it client-side.
	--
	-- READ DEFENSIVELY EVERYWHERE. RIVET never calls Profile:Reconcile, so for every profile saved
	-- before this key existed it reads nil forever - which is the whole reason AxeLevel's gate silently
	-- never opened. `or {}` at each read is what stops that repeating here.
	BoatsOwned = {},
	-- Tool tier. Gates which nodes can be chopped: bamboo needs level 2.
	AxeLevel = 1,
	PickaxeLevel = 1,
	PlotDeposits = {},
	-- Outstanding processing batches, { [Coords] = OutputsRemaining }.
	--
	-- SAVED BECAUSE THE INPUT IS ALREADY SPENT. Pressing PROCESS takes the logs immediately and owes the
	-- player planks over time; before v3.8.54 that debt lived only in ProcessingService's memory, so a
	-- restart - or simply leaving mid-batch - destroyed it and the materials with it. Server-side only:
	-- the client already learns queue state from the ProcessState remote.
	ProcessingQueues = {},
	PlotsUnlocked = {},
	Rebirth = 0,
	RobuxSpent = 0,
	RollData = {
		TotalRolls = 0,
		DiscoveredItems = {},
		LastResults = {},
		ActiveSpecialRolls = {},
		SpecialRollProgression = {},
		Upgrades = {},
	},
	-- Codes this player has already redeemed. DELIBERATELY NOT REPLICATED: the client never needs to
	-- read it, and shipping it would hand every player the full list of live codes.
	CodesUsed = {},
	-- Who this player has let work on their island, as { [tostring(UserId)] = true }. v3.9.23.
	--
	-- STRING KEYS, and that is not cosmetic. A DataStore does not refuse a number-keyed dictionary -
	-- measured, it accepts one and hands the keys back as STRINGS - so a list written by number would
	-- read back as a list of strings, every lookup would miss, and the owner would lose every grant on
	-- their next session with nothing logged. IslandPermissionService converts in both directions.
	--
	-- Existing saves have no such key at all until the first grant is made: RIVET never calls
	-- Profile:Reconcile (see ARCHIVE_3 v2.3.9), so a key added to this template stays nil for a profile
	-- that already exists. Harmless here - the service reads nil as "nobody" and the first write
	-- creates the key - but it is the reason this needs no datastore bump.
	--
	-- NOT REPLICATED. The permissions menu draws from that service's own push rather than from the
	-- profile, and nobody else's client has any business holding an access list.
	IslandPermissions = {},
	-- Who this player has let DECORATE their island (v3.9.486) [Marc: "make a new permission for
	-- decorations"]. A second list beside IslandPermissions, same shape, same string keys, same reasons:
	-- letting a friend chop for you is not letting them rearrange your island, and the reverse.
	IslandDecorPermissions = {},
	-- WHICH machine the INSTANT prompt was opened from, as a coords string. v3.9.25.
	--
	-- A dev-product receipt carries only a product id, so the target has to be latched before the
	-- prompt and read back when it clears - exactly what MerchantBuyIntent does for the merchant tiers.
	-- On the profile rather than in memory so a receipt still lands on the right machine if the server
	-- restarts while the prompt is open. Cleared as soon as it is spent. Not replicated.
	InstantProcessIntent = "",
	-- Highest update-log entry this player has opened. Compared against #UpdateLogConfig.Entries to
	-- decide whether the unread badge shows, so it is replicated - the badge is drawn client-side.
	LastUpdatePlayed = 0,
	-- WHAT THE SETTINGS MENU WRITES.
	--
	-- The authoritative list of what may be written is PlayerSettings.ValidSettings, not this table:
	-- a key here with no validator there is a default that can never be changed. Keys are kept here
	-- even after a setting is retired, because removing one changes what a returning player loads.
	--
	-- HudSFX, PlayerSFX, FOV, Sensitivity and ToggleSprint arrived with RIVET from another game and
	-- have no row in this game's menu and no validator any more. Left in place rather than deleted:
	-- they are harmless defaults, and removing a key is a save-schema change.
	Settings = {
		-- FULL by default. A new player hears the game as it was mixed; the slider is there for anyone
		-- who wants it quieter rather than something they have to find to turn up.
		--
		-- NOTE the validator in RIVET.Player.PlayerSettings still falls back to 0.5 when a stored value is
		-- missing or unparseable. That path only fires on junk data, so the two disagreeing does not
		-- matter in practice - but if the fallback ever becomes the thing players actually get, it wants
		-- changing to match.
		Music = 1,
		SFX = 1,
		Particles = true,
		CameraShake = true,
		UnderwaterDetail = true,
		ReduceOrbs = false,
		-- 1 Small, 2 Medium, 3 Large. MEDIUM BY DEFAULT (Marc), so the setting is a lever in both
		-- directions rather than a penalty the player has to opt out of.
		NPCSimulationRadius = 2,
		-- POTATO MODE. Off by default: the game should look like the game until the player says it
		-- should not. Its validator is registered from Server.GAME.GameBootstrap rather than written
		-- into RIVET's whitelist - see the note there.
		PotatoMode = false,
		-- True once auto lite mode has switched PotatoMode on for this player (v3.9.258). Never again after.
		PotatoAuto = false,
		HudSFX = 0.5,
		PlayerSFX = 0.5,
		FOV = 0,
		Sensitivity = 0,
		ToggleSprint = false,
	},
	Starterpacks = {},
	TotalPlaytime = 0,

	-- HOW FAR THROUGH THE ONBOARDING TUTORIAL THIS PLAYER IS (v3.9.75).
	--
	-- 0 = not started, >= TutorialConfig.StepCount() = finished.
	--
	-- A NUMBER RATHER THAN A BOOLEAN, and at fifteen steps that matters: a boolean would restart a
	-- player who left after the worker hut at "chop a tree". Only Server.GAME.Progression.
	-- TutorialService writes it, and only ever upward.
	--
	-- REPLICATED AND FORCE-SYNCED. The client decides whether to run the tutorial on the first frame
	-- it can act on, so a value fetched lazily arrives after the decision has already been made.
	--
	-- Existing profiles read nil, which is falsy - so WITHOUT a second signal every current player
	-- would be shown the tutorial on their next join. TutorialService uses TotalPlaytime > 0 for that,
	-- because it is the only key that separates "has played" from "is new".
	TutorialStep = 0,

	-- HAS THIS PLAYER EVER BEEN ADMITTED INTO THE TUTORIAL? (v3.9.88)
	--
	-- Saved, and NOT replicated - only the server's join gate reads it. It exists because TutorialStep
	-- alone cannot tell two very different players apart, and both read 0:
	--
	--   someone who played before the tutorial existed  -> must NOT be shown it
	--   someone who started it and left during step one -> must be shown the rest of it
	--
	-- The gate used TotalPlaytime > 0 to answer that, which is right for the first case and WRONG for
	-- the second the moment a player has been in the game for more than a second. Once this is true,
	-- the playtime test is never applied to them again.
	TutorialStarted = false,

	-- LEADERBOARD COUNTERS (v3.9.40). Both exist because GameStore.Get reads TOP-LEVEL keys only, and
	-- LeaderboardConfig can therefore only name a top-level number. Neither is replicated: the boards
	-- are painted by the server onto a SurfaceGui in the world, so no client ever reads these.
	--
	-- MONOTONIC BY CONSTRUCTION. Both only ever increase, which is the whole point of ranking them -
	-- a board built on a value that can fall would demote a player for spending, and demote everyone
	-- at once when a price changed.
	--
	-- Existing profiles start both at zero rather than being backfilled. There is nothing to backfill
	-- FROM: cash has never been totalled anywhere, and the achievement counters cannot separate a
	-- felled tree from a mined rock retroactively. The boards therefore rank from v3.9.40 forward.
	--
	-- Every cash arrival, counted by watching the Wallet rather than by hooking the grant calls -
	-- InventoryService.GrantCurrency is NOT the only path (PurchaseManager and DailyChallengeManager
	-- write Wallet.IncrementCurrency directly), so hooking grants would silently miss two of them.
	-- See Server.GAME.Progression.LeaderboardService.
	TotalCashEarned = 0,
	-- Trees felled + rocks mined, incremented alongside those two achievements in
	-- Server.GAME.Progression.Achievements.
	MaterialsDestroyed = 0,

	-- WHEN THIS PLAYER WAS LAST HERE, as an os.time() stamp. Written on leave and periodically while
	-- playing, so a crash or a server shutdown does not look like an eternity away.
	--
	-- Zero means never: OfflineEarningsConfig treats that as a first join and pays nothing, which is
	-- why no separate "has played before" flag exists.
	LastSeenAt = 0,

	-- When the Group Chest daily was last claimed, as an os.time() stamp. Zero means never.
	GroupDailyClaimedAt = 0,

	-- FUNNEL KEYS (v3.9.170). Each is watched by a rung in TutorialConfig.FunnelMilestones, which binds
	-- to the key rather than needing a call site - so these exist to be WRITTEN somewhere honest, and
	-- the funnel picks them up wherever that happens to be.
	--
	--   OfflineEarningsClaimedAt  os.time() of the last offline payout actually granted. Zero means it
	--                             has never happened, which is the first rung that shows someone left
	--                             and came back rather than simply progressing in one sitting.
	--
	--   DistinctDaysPlayed        how many separate CALENDAR days they have played. Not sessions: two
	--                             visits in one evening is still one, which is what makes "Day 2" mean
	--                             day two rather than visit two.
	--
	--   PurchaseCount             how many Robux products they have ever bought, any product.
	OfflineEarningsClaimedAt = 0,
	DistinctDaysPlayed = 0,
	-- The day number the last visit fell on, so DistinctDaysPlayed counts days rather than joins.
	LastPlayedDay = 0,
	PurchaseCount = 0,

	-- Boost packs this player has bought, by variant id. Each is a one-time offer, so anything in
	-- here is never shown to them again. Written by BoostPackService.
	BoostPacksBought = {},

	-- The boost pack offer run: how many have ever been shown, the last one, seconds PLAYED on the run,
	-- and the Played value the next is due at (-1 once the run is over). Game time, not the clock. Six offers EVER, not per session. Written by
	-- BoostPackService; a different Version starts a fresh run.
	BoostPackRun = { Version = 0, Shown = 0, Last = "", Played = 0, NextAt = 0 },

	-- The player pressed the potion pack banner's collapse arrow (v3.9.459 LIVE HOTFIX): every pack after
	-- that, this session and every later one, arrives collapsed to its tab. Written by BoostPackService.
	BoostPackCollapsed = false,
	-- The collapse arrow has been offered once (v3.9.473): only a player's FIRST potion pack waits a minute
	-- for it; every pack after that has it from the start. Written by BoostPackService.
	BoostPackArrowSeen = false,

	-- Enchantments (v3.9.224): Owned { [Id] = true }, Equipped { Id, ... } in slot order, Slots = how many
	-- are unlocked. Written by EnchantmentService, which mirrors it onto player attributes for the client
	-- - so it is NOT replicated. Old profiles have no key; the service treats nil as this default.
	EnchantmentData = { Owned = {}, Equipped = {}, Slots = 1 },

	-- Enchantments shop purchases THIS restock (v3.9.260): { Cycle = n, Bought = { [Id] = n } }. A record
	-- from an older cycle is read as empty, so nothing has to clear it. Not replicated - EnchantmentService
	-- mirrors it onto a player attribute.
	EnchantShopBought = { Cycle = 0, Bought = {} },

	-- Pets hatched from eggs (v3.9.317): { [PetId] = Count }. What pets do comes later.
	Pets = {},

	-- Egg pity (v3.9.570): { [EggId] = hatches since that egg's last Legendary } - see EggConfig.Pity.
	EggPity = {},

	-- The egg a Robux purchase is for (v3.9.381): every egg shares one product, so EggService saves the egg
	-- tapped just before the prompt here ("" when none is pending).
	PendingRobuxEgg = "",

	-- THE FIRST EGG IS FREE (v3.9.425): "" never offered, "Pending" free egg waiting, "Hatched" hatched and
	-- the pet guide not finished, "Done". Only set when the Animal Farm plot is BOUGHT, so a player who
	-- owned it before this keeps "" and is never offered one. FirstEggFunnel: the progression funnel steps
	-- already sent (the send dedupe - see EggService.LogFirstEggStep).
	FirstEgg = "",
	FirstEggFunnel = {},
	-- v3.9.506: the streamlined guide's funnel (FirstEggV2) - the same dedupe. v3.9.510: true once the guide's
	-- instant first dig has been used (EggService) - once per guide, not per analytics log.
	FirstEggFunnelV2 = {},
	FirstEggQuickDig = false,

	-- Decorations (v3.9.461), written by DecorationService: Owned = { [Id] = unplaced count }, Placed =
	-- { { U = uid, I = Id, X, Y, Z = position in the island Origin's frame, R = rotation step } }, NextUid.
	Decorations = { Owned = {}, Placed = {}, NextUid = 1 },

	-- Every pet as its own entry (v3.9.342): List = { { U = uid, Id = PetId, P = "Follow"|"Farm"|nil } },
	-- NextUid, FollowSlots unlocked, Migrated (Pets counts converted once). Written by PetService.
	-- PettingReadyAt (v3.9.349): os.time() when petting is next allowed.
	PetData = { List = {}, NextUid = 0, FollowSlots = 1, Migrated = false, PettingReadyAt = 0, FarmSlots = 3 },

	-- The Animal Farm (v3.9.369): Progress { [uid] = seconds into the current dig }, LastTick (os.time of
	-- the last dig update), Storage { Cash, Gems, Items = { [Name] = n }, Enchants = { Id, ... } } waiting
	-- for Collect All. Written by FarmService.
	FarmData = { Progress = {}, LastTick = 0, Storage = { Cash = 0, Gems = 0, Items = {}, Enchants = {} } },

	-- The Follow Chest on plot 3,0, claimed once and then gone for good.
	--   FollowChestClaimed   true once the reward has been taken
	--   FollowChestName      who they were told to follow, so the prompt cannot change its mind
	--   FollowChestStartedAt os.time() of the first press; the wait is measured from here so it
	--                        survives leaving and rejoining
	FollowChestClaimed = false,
	FollowChestName = "",
	FollowChestStartedAt = 0,
	-- A NEW PLAYER STARTS WITH THE PRICE OF THEIR FIRST UPGRADE (Marc, v3.9.118).
	--
	-- 100 is Walk Speed level 1 in UpgradesConfig. The tutorial's last step tells the player to buy an
	-- upgrade, and it used to be possible to arrive there unable to afford one.
	--
	-- THIS REPLACED A GRANT ON THE STEP ITSELF, and Marc's reason for preferring it is the right one:
	-- "it will also prevent the exploitation issue". Paying out when a tutorial step is reached makes
	-- progress worth something, and the server takes the client's word for that progress - so it had to
	-- be defended with monotonic-step and Advance-only guards. Starting cash needs none of that. It is
	-- handed over by the profile template before anybody can claim anything, so there is nothing to
	-- farm and TutorialService goes back to paying nothing at all.
	--
	-- EXISTING PROFILES ARE UNAFFECTED. RIVET never calls Profile:Reconcile, so a saved Wallet keeps its
	-- own Cash; only a profile created from this template gets the 100. That is exactly the intent -
	-- "start a NEW player with 100 cash" - so it needs no datastore bump.
	--
	-- IF THIS NUMBER MOVES, check TutorialConfig's SellPlanks step. It completes on cash GAINED during
	-- the step rather than on cash held, precisely so a starting balance cannot satisfy it - see the
	-- note there.
	Wallet = {
		Cash = 100,
		Gems = 0,
		RollCurrency = 250,
	},
	-- Workers is the roster - one { Type, Target, Level } record per hired worker, in order - and Count
	-- is kept written as #Workers so older readers still work. Level here is DERIVED, the highest level
	-- any one worker has reached. HutGranted remembers that buying the hut tile already handed out its
	-- free worker, so rejoining cannot mint another.
	--
	-- The rigs are rebuilt from Workers on join and nothing accrues while offline. There is nothing
	-- stored: since v1.8.0 a worker's yield goes straight into Inventory on the swing that earned it.
	-- WorkerUtils.NormalizeWorkerData migrates the older shapes (a bare Count, or a crew-wide Level), and
	-- WorkerService pays out any leftover Stored from a pre-v1.8.0 profile once before dropping the key.
	WorkerData = {
		Workers = {},
		Count = 0,
		Level = 1,
		HutGranted = false,
	},

	-- Central upgrades menu levels: { [UpgradeId] = level }. Absent means level 0, so an upgrade added
	-- later needs no migration.
	Upgrades = {},

	-- When each biome's Mega Tree comes back, as a wall-clock stamp: { ["Grasslands"] = 1699999999 }.
	-- Persisted so the respawn keeps counting down while the player is away.
	MegaTreeRespawnAt = {},

	-- The Fairy Hut's stock: { Seeds = 12, Stew = 2, SeedItem = "WheatSeed", Actions = 9 }.
	-- Actions is what is left on the current bowl.
	FairyHut = {},

	-- Which biomes' Mega Trees have been beaten: { ["Grasslands"] = true }. Only ever added to - a
	-- regrown tree beaten again changes nothing, and a biome never closes once opened.
	MegaTreesDefeated = {},

	-- Which boss reveal cutscenes this player has been SHOWN: { ["Mystical Forest"] = true } (v3.9.319).
	-- Separate from MegaTreesDefeated on purpose: a player whose first Mega Mushroom kill happened while
	-- the cutscene was broken (v3.9.318) is beaten but has never seen it, and gets it once on their next
	-- kill. Server-only - MegaTreeService reads and writes it; the client never needs it.
	BossCutscenesSeen = {},

	-- The lighthouse day/night choice, "Day" or "Night". PER PLAYER, and applied on the CLIENT - the
	-- server never writes Lighting, because Lighting replicates and one player's night would be
	-- everyone's night.
	--
	-- A bare string rather than a table: there is one choice here and a table would only invite a
	-- second one to be smuggled in without a thought about what it costs to replicate.
	--
	-- "Day" is the default because that is what the place is AUTHORED as, so a profile that has never
	-- pressed the button and one that pressed Day mean the same thing.
	LighthouseMode = "Day",
}

PlayerDataTemplate.ReplicatedKeys = {
	"AchievementData",
	"ActiveBoosts",
	"DailyChallenges",
	"Equipped",
	"ForcedGamepasses",
	"GameInventoryState",
	"Inventory",
	"MerchantStock",
	-- The client needs this to draw biome gates on buy pads and to know when to banner an unlock.
	-- Without it the server knew the tree was dead and the client did not: every plot in the next
	-- biome stayed locked and no banner ever fired.
	"MegaTreesDefeated",
	-- The menu reads levels straight from the replicated copy, so it can price and draw every row
	-- without a round trip.
	"Upgrades",
	-- The client renders the stump countdown from this, so it needs the timestamp rather than a tick
	-- streamed every second.
	"MegaTreeRespawnAt",
	-- The fairy menu draws its gauges straight from this rather than polling the server.
	"FairyHut",
	"MaterialsUnlocked",
	-- The boat catalogue draws owned/unowned straight from the replicated copy, and flips a card from
	-- Buy to Spawn the instant a purchase lands, with no round trip.
	"BoatsOwned",
	"AxeLevel",
	"PickaxeLevel",
	"PlotDeposits",
	"PlotsUnlocked",
	"RollData",
	"Settings",
	"Starterpacks",
	"TotalPlaytime",
	"TutorialStep",
	"Wallet",
	"WorkerData",
	-- The CLIENT is what applies the sky, so it is the client that needs to know which one was saved.
	-- Without this the server would know the player chose Night and have no way to say so.
	"LighthouseMode",
	-- The unread badge on the settings button is drawn client-side from this against the number of
	-- entries in UpdateLogConfig. CodesUsed is deliberately NOT here - see the note on it above.
	"LastUpdatePlayed",
}

PlayerDataTemplate.ForceSyncKeys = {
	"AchievementData",
	"ActiveBoosts",
	"DailyChallenges",
	"Equipped",
	"ForcedGamepasses",
	"GameInventoryState",
	"Inventory",
	"MerchantStock",
	"MaterialsUnlocked",
	"BoatsOwned",
	"AxeLevel",
	"PickaxeLevel",
	"PlotDeposits",
	"PlotsUnlocked",
	"RollData",
	"Settings",
	"Starterpacks",
	"TotalPlaytime",
	-- PUSHED ON JOIN SINCE v3.9.120, and it is the fix for a stall rather than a nicety.
	--
	-- Upgrades was REPLICATED but not FORCE-SYNCED, and RivetStore.Sync only runs for the keys in this
	-- table - so it was never sent on join and only appeared on its first WRITE. Until the player bought
	-- something it simply was not on the client.
	--
	-- That matters because PlayerDataClient.Get RETRIES TEN TIMES AT TWO SECONDS before returning nil.
	-- Any read of this key before the first purchase costs eighteen seconds - which is why
	-- UpgradesController caches it and warms it up on a spawned thread rather than reading it when it
	-- draws, and why the tutorial could not safely ask "have they bought an upgrade yet" at all.
	--
	-- IT WAS THE ONLY KEY A TUTORIAL PREDICATE WANTS THAT WAS NOT IN THIS LIST. Inventory, Wallet,
	-- PlotsUnlocked, WorkerData and AxeLevel are all here, which is exactly why every other step's Done
	-- reads cleanly. This brings the odd one out into line.
	--
	-- Safe for old saves: Sync skips a key that reads nil, so a profile from before Upgrades existed
	-- behaves exactly as it does today.
	"Upgrades",
	-- Pushed, not fetched: the tutorial decides whether to start on the first frame the client can
	-- act, and a round trip would let a new player stand in the world with no guidance until it
	-- answered.
	"TutorialStep",
	"Wallet",
	"WorkerData",
	-- Pushed on join rather than fetched: the sky has to be right on the first frame the player sees
	-- the world, not a round trip after it.
	"LighthouseMode",
	-- Pushed for the same reason: the badge is decided the moment the HUD draws, and a round trip
	-- would show an unbadged settings button for a second and then pop the dot on.
	"LastUpdatePlayed",
}

return PlayerDataTemplate
