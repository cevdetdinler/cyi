-- MasterConfig.luau
-- Central per-game switches for GAME and RIVET integration.
--
-- This file is intentionally game-neutral. Enable systems and fill game-specific
-- values here when starting a new game.

local MasterConfig = {}

-- Chooses which public profile library RIVET will boot with for this game.
MasterConfig.ProfileDataLibrary = "ProfileStore"

-- Player profile store names. Changing these starts EVERY profile from scratch, because a profile is
-- looked up by store name - the old data is not deleted, it is simply no longer read. That makes this
-- the switch to bump whenever saved data needs a clean slate, and the number is there so it can be
-- bumped again without inventing a new name each time.
--
-- Was TIMBERLIKE_05. Bumped because RIVET never calls Profile:Reconcile, so a key added to the template after a
-- profile was saved stays nil forever - AxeLevel was, which is why the axe gate never opened.
-- A fresh store rebuilds from the current template. NOTE: any key added from here needs another
-- bump, or the Reconcile fix in ProfileBackend.StartSession.
--
-- NOW _08, BUMPED FROM _07 AT MARC'S REQUEST (v3.9.123): "can you wipe all of our funnel event data and
-- our player save's we got like 25ish players in this datastore so should not be an issue and I give
-- you permission".
--
-- WHY A BUMP RATHER THAN A DELETE. Nothing is destroyed - _07 still holds all 25 profiles, they are
-- simply no longer read. So this is REVERSIBLE: put _07 back and every player's data returns exactly as
-- it was. Iterating the DataStore and removing keys would have achieved the same thing today and
-- nothing at all if it turned out to be a mistake.
--
-- WHAT IT IS ACTUALLY FOR. Every player becomes NEW: 100 starting cash, the tutorial runs, and
-- FunnelLogs is empty - which is the part that matters, because that list is the funnel's send dedupe.
-- Without the wipe, everyone who has already played would be permanently unable to re-enter the
-- renumbered funnel, since the step NAMES they banked never send twice.
--
-- THREE THINGS RESET THAT ARE WORTH KNOWING, all flagged to Marc before this was made:
--   Starterpacks   the buy-once-ever flag, so the starter pack can be bought again
--   CodesUsed      every code becomes redeemable again
--   RobuxSpent     back to 0, so spend analytics and any board built on it restart
-- Gamepasses are NOT affected: those are Roblox-owned and re-checked with UserOwnsGamePassAsync on
-- join, so ownership survives any store name.
--
-- THE FUNNEL EVENTS THEMSELVES COULD NOT BE WIPED, and nothing here pretends otherwise. AnalyticsService
-- is write-only - there is no delete API and no dashboard control - so the 61 events already sent are
-- permanent. The only lever is the dashboard's date range, which is why the funnel should be read from
-- the first publish AFTER this change rather than from today.
-- HOW LONG A NEW SERVER WAITS FOR A PROFILE THAT IS STILL SESSION-LOCKED (v3.9.168).
--
-- THIS IS THE RESTART DELAY. On a server restart Roblox teleports players to the new server while the
-- OLD one is still inside its BindToClose saving and releasing sessions. The new server tries to load
-- a profile that is still locked and backs off - and ProfileStore's defaults make that back-off long:
--
--   FIRST_LOAD_REPEAT  5s   the first retry
--   LOAD_REPEAT_PERIOD 10s  every retry after it
--                    = 15s  before the player is in, plus teleport overhead ~= 16s
--
-- Marc measured about sixteen seconds. The tell that it is THIS and not the saving is that the number
-- barely moves with player count: a 2-player server stalls as long as a 20-player one, because it is a
-- fixed retry schedule rather than work.
--
-- THE TWO INTERACT, and this is the part worth understanding before touching either [Marc: "but first
-- load repeat having 5 is good right?"]. He is right that 5 is sensible ON ITS OWN.
--
-- FIRST_LOAD_REPEAT is only ever used ONCE - ProfileStore line 1589 picks it when request_force_load is
-- true, which is the first attempt only, and line 1598 clears the flag. Its job is to give the OLD
-- server time to finish releasing, so it wants to be slightly LONGER than a typical release, not as
-- short as possible. Dropping it to 1 on its own would be actively worse: the retry fires before the
-- release lands, fails, and then pays the full LOAD_REPEAT_PERIOD - 1 + 10 = 11s, worse than simply
-- having waited 5.
--
-- SO THE FAULT WAS NEVER THE 5. It was the 10 behind it: miss the first window and the next answer is
-- fifteen seconds away. These values keep a real first wait and make a MISS cheap rather than punishing.
--
--   2 -> 5 -> 8 -> 11 ...   instead of   5 -> 15 -> 25 ...
--
-- WHAT A RETRY COSTS, checked rather than assumed. Each one is a DataStore load attempt plus a
-- MessagingService publish asking the old server to end its session (ProfileStore line 1585). The
-- messaging quota is 600 + 240 per player per minute, so it is nowhere near binding - I had thought it
-- was, and it is not. DataStore request budget is the only real cost, and the TYPICAL case is two or
-- three attempts, not twenty.
--
-- SESSION_STEAL (40s) IS DELIBERATELY UNTOUCHED - it is the actual protection against a session that is
-- genuinely stuck. Note the steal threshold is computed as SESSION_STEAL / LOAD_REPEAT_PERIOD (line
-- 1577), so lowering the period raises the step COUNT and leaves the wall-clock time at ~40s. Changing
-- these cannot make a profile get stolen sooner.
--
-- Applied through ProfileStore.SetConstant from Server.GAME.GameBootstrap, which is a public API on
-- the library - so this needs no RIVET edit. Nothing called SetConstant before this; every other
-- constant stays at its default. Back to 5 and 10 to restore stock behaviour.
MasterConfig.ProfileTiming = {
	FirstLoadRepeat = 2,
	LoadRepeatPeriod = 3,
}

MasterConfig.DataStoreKey = "TIMBERLIKE_08"
MasterConfig.StudioDataStoreKey = "TIMBERLIKE_08_STUDIO"

-- Optional reserved-server / private-server id hook used by some games.
MasterConfig.RSVPId = ""

-- Roblox group id for group reward checks.
MasterConfig.GroupId = 0

MasterConfig.Systems = {
	PlayerData = true,
	SyncedTime = true,
	-- ON since GAME v3.9.109, for the tutorial onboarding funnel. It was false, which meant every
	-- FunnelAnalytics call in the game was assembled, deduped, written to the profile - and then
	-- dropped at the last line before AnalyticsService. The per-step tutorial reporting has existed
	-- since v3.8.x and had never sent a single event.
	--
	-- THIS TURNS ON MORE THAN THE FUNNEL, deliberately: PurchaseManager's economy events (Robux spent
	-- per product, Cash granted from an IAP) and DailyChallengeManager's reward events go out too.
	-- Those are what make the Creator Dashboard's economy charts work and they cost nothing, but it IS
	-- more telemetry than the flag's name suggests.
	--
	-- The flag is read PER CALL, so turning it back off takes effect with no restart.
	FunnelAnalytics = true,
	Badges = false,
	Inventory = true, -- required by plot expansion: material costs live in Inventory.Generic
	-- ON since GAME v3.9.17, which is when this game got a settings menu. With it off the SERVER half
	-- of PlayerSettings never loads, so nothing listens on Communication.GAME.Settings.Update and no
	-- setting a player changes is ever saved - the client half still answers GetSetting from whatever
	-- the profile happens to hold. Needs Communication.GAME.Settings to exist: PlayerSettings resolves
	-- it with WaitForChild at module scope, so a missing folder is an infinite yield, not an error.
	PlayerSettings = true,
	Boosts = false,
	Achievements = false,
	DailyChallenges = false,
	-- ON since v3.8.15, for the merchant's Robux buy. This flag is what installs
	-- MarketplaceService.ProcessReceipt (via PurchaseManager) - with it off, a dev-product purchase is
	-- charged by Roblox and never granted, because nothing is listening for the receipt.
	-- Needs Communication.GAME.Purchases to exist: PurchaseManager resolves it at MODULE scope, so a
	-- missing folder is an infinite yield rather than an error.
	Purchases = true,
	LimitedProducts = false,
	GlobalRollStats = false,
	-- OFF since v3.9.56. RIVET's gacha roll system, and nothing in this game has ever used it: no GAME
	-- file requires RollManager or RollController, nothing fires Communication.RIVET.Rolling.RequestRoll,
	-- there is no UI (RollAndUpgradeUI is false), and RollCurrency starts at 250 with nothing to spend it
	-- on. It was starting two managers and standing behind 2,635 sample slime assets replicated to every
	-- client, for a feature no player can reach.
	--
	-- RollData and Wallet.RollCurrency STAY in PlayerDataTemplate deliberately - removing a save key is a
	-- schema change, and they cost nothing sitting there.
	Rolling = false,
	-- OFF since v3.9.56, and NOT to be confused with this game's own upgrades. GAME.Progression
	-- .UpgradesService + CONFIG.Progression.UpgradesConfig + the UpgradesMenu are a separate system that
	-- is very much live. THIS flag gates RIVET's UpgradeManager / UpgradeController and its
	-- UpgradeTreeConfig node tree, which nothing here calls - checked by searching for requires of those
	-- modules and for Communication.RIVET.Upgrades.RequestUnlock, and every hit was RIVET talking to
	-- itself.
	--
	-- The TOOL upgrade path (ToolUpgradeService / ToolUpgradeController) is GAME's own and is untouched.
	-- It only looked related because "ToolUpgradeController" contains "UpgradeController".
	Upgrades = false,
	RollAndUpgradeUI = false,
	Leaderboards = false,
	ToolInventorySync = false,
	Drops = false,
	TaggedTextureAnimator = false,
	HotbarPlus = false,
	RuntimeConfig = false,
	Doors = false,
	SoftShutdown = false,
	-- Styles and arcs the on-screen buttons Roblox generates for CreateTouchButton binds.
	-- Off leaves Roblox's default stacked column. Tuning: CONFIG.Core.TouchButtonConfig.
	TouchButtons = true,
	-- Scales the UI up and insets it from the screen edge on console, so menus are readable at
	-- TV viewing distance. Tuning: CONFIG.Core.PlatformUiConfig.
	PlatformUiScale = true,
}

MasterConfig.TaggedTextureAnimator = {
	TagName = "AnimatedTexture",
	SpeedAttributeName = "AnimatedTextureSpeed",
	DefaultSpeed = 4,
	OffsetStart = 0,
	OffsetEnd = 4,
}

MasterConfig.HotbarPlus = {
	GuiName = "HotbarPlus",
	MaxSlots = 9,
	LockedHotbarSlots = 1,
	BackpackIcon = "rbxassetid://107554459942116",
	DeleteToolItemName = "",
	SelectedTabScale = 1.08,
	ToggleBackpackKeyCode = Enum.KeyCode.Backquote,
	ToggleBackpackKeyCodes = {
		Enum.KeyCode.Backquote,
	},
	HotbarKeyCodes = {
		Enum.KeyCode.One,
		Enum.KeyCode.Two,
		Enum.KeyCode.Three,
		Enum.KeyCode.Four,
		Enum.KeyCode.Five,
		Enum.KeyCode.Six,
		Enum.KeyCode.Seven,
		Enum.KeyCode.Eight,
		Enum.KeyCode.Nine,
	},
}

MasterConfig.GameplayFeatures = {
	GroupReward = false,
	Starterpacks = false,
	Equipment = false,
	CrateShop = false,
	CosmeticShop = false,
	FunnelSteps = false,
	AdminCommands = false,
}

MasterConfig.GameplayRewards = {
	GroupReward = {
		ItemName = "",
		Count = 0,
		ToastMessage = "",
	},
}

MasterConfig.Admin = {
	UserIds = {},
}

MasterConfig.PurchaseAnalytics = {
	Enabled = false,
	ServerUrl = "",
	IngestToken = "",
}

MasterConfig.Clock = {
	UseHttpClock = false,
	HttpClockUrl = "",
	TimezoneOffsetHours = 0,
}

-- THE FAVOURITE PROMPT WAS HERE AND WAS REMOVED [Marc, v3.9.166: "yeah remove the favorites thing
-- prompting"]. Built in v3.9.164, gone the same day, unshipped.
--
-- KEPT AS A NOTE BECAUSE THE API IS GENUINELY HARD TO FIND, and the next person to want this should
-- not have to rediscover it: it is AvatarEditorService:PromptSetFavorite(game.PlaceId,
-- Enum.AvatarItemType.Asset, true), NOT anything on MarketplaceService, SocialService or GuiService,
-- none of which have a favourite prompt at all. A place is an ASSET, so the id is game.PlaceId - NOT
-- game.GameId, which is the universe and is what the like count below is keyed on.
--
-- The trigger was TutorialService.OnFinished, which covers completing, skipping and the server's
-- safety timeout alike. v3.9.164 in the changelog has the whole shape if it is ever wanted back.

-- LIKE GOAL REWARDS (v3.9.161). Every Increment likes, everyone CURRENTLY IN THE SERVER gets Reward.
--
-- A GAME CANNOT READ ITS OWN LIKE COUNT. There is no engine API - GetProductInfo carries no vote
-- fields, nothing in the docs exposes votes, and HttpService is blocked from roblox.com. The count has
-- to come through a PROXY that mirrors the Roblox API, which is what Timber 2 does too (they poll a
-- hardcoded bare IP; ours is a public, DNS-backed service, which is the only real difference).
--
-- THE SINGULAR ROUTE, NOT THE PLURAL ONE, and this is not a style choice. /v1/games/{id}/votes returns
-- an unwrapped { id, upVotes, downVotes }. The /v1/games/votes?universeIds= form returns { data = { … } }
-- AND is Cloudflare-blocked on roproxy - tested both: singular answered 200, plural returned a
-- challenge page. The devforum thread Marc found hit exactly the same wall.
--
-- TWO URLS, TRIED IN ORDER. These are free community proxies and either can refuse a caller; roproxy
-- blocked one of the machines this was tested from while rotunnel answered. A second entry costs
-- nothing and turns an outage into a slower poll instead of a dead feature.
MasterConfig.LikeRewards = {
	Enabled = true,

	-- %s is the universe id, taken from game.GameId at runtime - NOT the place id, and not hardcoded, so
	-- this stays correct if the place is ever moved or copied.
	Urls = {
		"https://games.roproxy.com/v1/games/%s/votes",
		"https://games.rotunnel.com/v1/games/%s/votes",
	},

	-- Timber 2 polls every 5 minutes. A like goal is not urgent and these are somebody else's servers.
	PollSeconds = 300,

	-- Marc: "every 100 likes everybody gets a reward".
	Increment = 100,

	-- THE MOST MILESTONES ONE POLL WILL PAY, and it is ONE [Marc, v3.9.163: "each like goal should only
	-- give 1 item"].
	--
	-- EACH GOAL ALREADY GRANTS EXACTLY ONE ITEM - every RewardPool entry is x1 and one is drawn per
	-- milestone. This is the other half of that promise: with a higher value, two goals crossed between
	-- polls would hand a player two items in the same tick, which is not what "one per goal" looks like
	-- from the receiving end.
	--
	-- THE COST, stated so it is not a surprise: if two goals really are crossed inside one poll, the
	-- older is skipped and only the newest is paid. That needs 200 likes in five minutes, so it is a
	-- viral-day problem rather than a normal one - and the newest is the one worth announcing anyway.
	-- Raise this if missing a goal ever matters more than the pacing.
	--
	-- It also bounds the two cases that are not legitimate at all: a proxy outage handing back a count
	-- tens of milestones ahead, and a garbled response driving the loop millions of times until the
	-- server stops answering.
	MaxPerPoll = 1,

	-- HOW FAR AHEAD A READING CAN BE BEFORE IT IS DISBELIEVED, in milestones. Beyond this the count is
	-- treated as a bad response rather than news: the server re-seeds to it and pays NOTHING, because
	-- handing out a burst of potions on the strength of one suspect number is worse than missing some.
	--
	-- A reading that goes DOWN is always adopted silently, and that is what makes a bad one survivable -
	-- otherwise a single inflated response would sit above every future real count and the server would
	-- never pay another milestone.
	ResyncThreshold = 20,

	-- ONE OF THESE, ROLLED PER MILESTONE [Marc: "like a level 1 strength potion LOL like very cheap
	-- stuff" / "please give like other very cheap potions other than strength"].
	--
	-- ALL RARE, which is this game's cheap tier - checked against ItemCatalog rather than guessed. The
	-- tier-1 potions last a minute, the utility ones thirty seconds, so none of them is worth more than
	-- a nice moment. Nothing Epic or Legendary belongs here: a free Legendary every hundred likes would
	-- undercut the Mystery Shop and the reward track, which sell exactly these at tiers 2 and 3.
	--
	-- THE ROLL IS SEEDED BY THE MILESTONE, so every server gives the SAME potion for the same goal.
	-- Without that, two players who both hit "100 likes" in different servers get different items and
	-- the announcement in chat is a different sentence in each - which reads as a bug, not a surprise.
	RewardPool = {
		{ Type = "Item", Name = "StrengthPotion1", Amount = 1 },
		{ Type = "Item", Name = "ResourcePotion1", Amount = 1 },
		-- CashPotion removed (v3.9.387): it did nothing. This reshuffles which item each milestone rolls.
		{ Type = "Item", Name = "Fertilizer", Amount = 1 },
		{ Type = "Item", Name = "WateringCan", Amount = 1 },
		{ Type = "Item", Name = "Megaphone", Amount = 1 },
	},

	-- %s is the item's DisplayName, so the line names what everybody just got.
	Message = "Like goal reached! Everyone got a %s - thanks for liking the game!",
	MessageColour = "rgb(203, 119, 255)",

	-- ALSO ANNOUNCED LIKE A CHEST (v3.9.254, Marc: "does it announce it like in the reward gift frame we have
	-- like how it announces for chest collection, like be a toast as well"): the loot banner with the item,
	-- and a toast. Both only to players the item actually reached - a full inventory gets the chat line and
	-- nothing claiming they were paid.
	LootTitle = "Like Goal Reached!",
	LootHoldSeconds = 5,
	-- %d = the milestone, %s = the item's DisplayName.
	ToastMessage = "%d likes reached! You got a %s",
	ToastSeconds = 5,
	ToastColour = Color3.fromRGB(203, 119, 255),
}

-- ROTATING CHAT TIPS (v3.9.160), ported from Timber 2's ChatStuff - see
-- C:\Users\madin\timber2-likes-chat-port\ for the original.
--
-- ENTIRELY CLIENT-SIDE, which is the part worth keeping from their version: every client runs its own
-- timer and prints to its own chat. No remote, no server thread, nothing replicated. These are static
-- adverts, so there is nothing for the server to be authoritative about.
--
-- THE STARTING LINE IS RANDOM PER CLIENT, also theirs, and it matters more than it looks: with a fixed
-- start, every player in a server sees the same line at the same moment and a server-hopper sees line
-- one over and over. Random start, sequential after, wrapping at the end.
--
-- RICH TEXT. DisplaySystemMessage renders markup, so the colours are <font> tags. That also means a
-- line containing a literal < would be swallowed as a tag - keep the text plain, or escape it.
MasterConfig.ChatTips = {
	Enabled = true,

	-- Timber 2 uses nine minutes. Long enough not to nag, short enough that a twenty-minute session
	-- sees two of them.
	IntervalSeconds = 9 * 60,

	-- Waited out BEFORE the first line as well, so a player who has just loaded in is not greeted by an
	-- advert while the tutorial is still talking to them.
	Prefix = "[Tip!]",
	PrefixColour = "rgb(255, 167, 15)",
	TextColour = "rgb(255, 255, 255)",

	-- Marc's three, verbatim [v3.9.160].
	--
	-- THE LIKES LINE IS A PROMISE THE GAME CANNOT YET KEEP: nothing grants a reward at 100 likes,
	-- because a game cannot read its own like count without an external endpoint - Timber 2 polls one at
	-- a hardcoded IP. Either wire that up or the line should come out before release.
	Lines = {
		"Join the group for rewards!",
		"Every 100 LIKES everyone gets a REWARD!",
		"Help friends out on their island for rewards!",
		"Don't forget to like and favorite the game!",
		"Join the community server for codes & sneak peeks"
	},
}

return MasterConfig
