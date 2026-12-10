-- ResourceNodeCatalog.luau
-- Data-only catalog for world resource nodes (things the player mines/chops on their island).
--
-- WORLD CONTRACT
--   Each node in a plot is a Model tagged "<TagPrefix><NodeName>" via CollectionService,
--   e.g. "ResourceNode_Tree", "ResourceNode_Palm", "ResourceNode_Rock". The suffix after the
--   prefix must match a key in ResourceNodeCatalog.Nodes below. Tag the node Model (not a part),
--   and give it a PrimaryPart so its pivot resolves for visuals/spring. Tag ONLY the outermost
--   Model of a node: a tagged Model nested inside another tagged Model is ignored by both the
--   server and the client, because the outer one owns the node's base PrimaryPart.
--
-- CATEGORIES
--   Every node belongs to one overarching Category, which decides the TOOL used:
--     Wood  -> Axe      (Tree, Palm, Mushroom, ...)
--     Stone -> Pickaxe  (Rock, Iron, Diamond, ...)
--   The correct tool auto-equips when the player is within Settings.ToolEquipRange of a node.
--
-- STATES / MINING
--   A node has hit states 0..MaxState, where 0 = full and MaxState = #DestroyStates.
--   DestroyStates names the destroyed-state models in
--   Assets.GAME.ResourceNodeAssets.<Category.AssetSubfolder>.<NodeName>.DestroyedStates
--   (e.g. Assets.GAME.ResourceNodeAssets.Wood.Tree.DestroyedStates.First/Second/Third).
--   State 0's visual is the authored model placed in the plot (cached + restored on regrow;
--   no "Full" asset needed). Give every destroyed-state model a PrimaryPart at the same reference
--   point as the authored node PrimaryPart; the client aligns states by PrimaryPart CFrame.
--
-- CURRENT SCOPE (v0.3.0)
--   Only Wood nodes are interactive (click/tap within Category.ChopRange to chop). Stone nodes
--   exist here so the Pickaxe auto-equips near them, but their mining interaction is TBD.
--   Set Interaction = "Chop" on interactive nodes; nodes without an Interaction only equip a tool.
--
-- This is a config module: values are editable per game. See Server.GAME.Resources.ResourceNodeService
-- (authoritative state/materials/regrow) and Client.GAME.Resources.* (visuals + auto-equip).

local ResourceNodeCatalog = {}

-- Global tunables shared by every node.
ResourceNodeCatalog.Settings = {
	TagPrefix = "ResourceNode_",
	ToolEquipRange = 13, -- studs: tool auto-equips within this range of a node needing it
	-- 12, DOWN FROM 30 (v3.8.88). THIS IS THE NUMBER THAT MADE THE OPENING FEEL SLOW, and no plot
	-- discount could have fixed it.
	--
	-- A fresh player owns "0,0" and its THREE trees. A tree is three hits at HitDebounceSeconds, so
	-- felling all three takes about six seconds - and then there was nothing on the island left to
	-- swing at for another twenty-seven. The first minute of the game was 80% standing still, which is
	-- the opposite of what it has to be.
	--
	-- The cut lands almost entirely on NEW players, which is why it is safe. What it removes is the
	-- gap between clearing your nodes and the first one coming back, and that gap only exists when you
	-- have few nodes: at three trees the wait was 27 of every 33 seconds, so this is roughly 3x. By the
	-- bamboo tier a player owns a dozen nodes and takes ~24s to walk the round anyway, so the wait was
	-- already close to zero and this moves them ~1.3x. It compresses the start without re-timing the
	-- tiers the rest of the economy is priced against.
	--
	-- The Fertilizer boost overrides this per-node from PowerConfig (1.5s) and is unaffected.
	RegrowDelaySeconds = 12, -- studs-free delay after the LAST hit before a node starts regrowing

	-- THE DELAY GROWS WITH THE ISLAND.
	--
	-- 12 seconds is tuned for a player with three trees, where the wait is most of the minute. An
	-- expanded island has dozens of nodes and a walking round that takes longer than the regrow, so
	-- the same 12 seconds means a node is ALWAYS ready by the time you get back to it - the wait stops
	-- existing and the late game has no pacing left in it.
	--
	-- Stepped rather than a per-plot slope: a player can see which band they are in, and each step is a
	-- number that can be moved on its own without re-deriving a curve.
	--
	-- Read as "at least this many plots -> this delay", highest match wins. RegrowDelaySeconds above is
	-- the value below the first band, so a new island is untouched.
	RegrowDelayTiers = {
		{ Plots = 10, DelaySeconds = 16 },
		{ Plots = 20, DelaySeconds = 25 },
	},
	-- THE CARETAKER. How long a node may sit unworkable before the server assumes its regrow was lost
	-- and restarts it, and how often it looks [players, v3.9.172].
	--
	-- WHY THIS EXISTS AT ALL: a node is skipped by workers while it is regrowing or felled, and the ONLY
	-- thing that starts a regrow is a chop - which the regrowing flag itself refuses. So a regrow thread
	-- abandoned part-way leaves a node nothing can ever chop and nothing can ever clear. It is dead for
	-- the life of the server. Enough of them and a worker has nowhere to walk, which is what was
	-- reported: both workers frozen, a rejoin changing nothing, switching resource fixing it.
	--
	-- 120s IS FAR ABOVE ANY LEGITIMATE CYCLE. The worst honest case is the 25s tier delay plus the
	-- stepping, well under half of this, so a node that is genuinely growing back is never touched. The
	-- cost of being too eager is restarting a regrow that did not need it; the cost of being too slow is
	-- a worker standing still, so the margin is deliberately large rather than tight.
	RegrowRescueSeconds = 120,
	RegrowRescueSweepSeconds = 30,

	RegrowStepSeconds = 1, -- time spent on each state while regrowing back to full
	HitDebounceSeconds = 0.4, -- per-node lock (shared by every chopper) and the worker per-chopper gap
	-- A PLAYER'S HITS ARE RATE-LIMITED BY AN ALLOWANCE, NOT A HARD GAP (v3.9.259) [Marc: "sometimes it
	-- registers and sometimes it doesn't on high ping"]. The client swings every 0.45s and the server
	-- used to refuse anything under 0.40s since the last hit - 0.05s of slack, so one late packet
	-- followed by an on-time one was silently dropped. Now each player holds up to PlayerHitBurst hits
	-- that refill one per PlayerHitIntervalSeconds: jittered packets both count, and the sustained
	-- rate still cannot pass one hit per interval, so nothing got cheaper to spam.
	PlayerHitIntervalSeconds = 0.4,
	PlayerHitBurst = 2,
	-- Aligns the tree's reaction with the moment the axe visually CONTACTS it.
	--
	-- The swing plays instantly on input, but the reaction (tilt, sound, chips, state swap, pops) waits
	-- for the server round trip - so it lands at whatever the player's ping happens to be, typically
	-- well BEFORE the axe reaches the tree, and drifts from player to player. Holding the reaction until
	-- this many seconds after the swing started makes the impact land at the same point in the
	-- animation for everyone, regardless of ping.
	--
	-- Should roughly match the contact frame of the swing animation. Only ever DELAYS toward that
	-- point - if the round trip already took longer, the reaction plays immediately and nothing is
	-- added. SET TO 0 TO DISABLE and restore the previous behaviour exactly.
	-- v3.9.259: also when the CLIENT PREDICTS the hit - the local player's own swing reacts at this
	-- point without waiting for the server at all. See ResourceNodeController.PredictHit.
	ImpactAlignSeconds = 0.18,
	-- How long a predicted hit waits for the server to agree before the tree snaps back to the real
	-- state. Only reached when a hit was genuinely refused (out of range, regrowing, not your island).
	PredictConfirmSeconds = 1.5,
	DistanceTolerance = 3, -- studs added to ChopRange on the server to absorb latency/model size
	-- v3.9.264: a player RUNNING AT a node is also measured from where they are headed - see
	-- ResourceNodeService.GetReachPosition. Window = their ping + padding, capped; speed capped at their
	-- server-set WalkSpeed times the slack. Only ever used when it is nearer the node.
	-- 0.2, not 0.1: measured at 150ms the server saw a sprinting player ~0.2s behind, and 0.1 left the
	-- "headed to" distance at 13.4-13.8 against a 13 stud reach. The replication delay is on top of ping.
	ReachLagPaddingSeconds = 0.2,
	MaxReachLagSeconds = 0.5,
	ReachSpeedSlack = 1.1,
	ToolsFolderName = "Tools", -- ReplicatedStorage.Assets.GAME.<ToolsFolderName>
	AssetsFolderName = "ResourceNodeAssets", -- ReplicatedStorage.Assets.GAME.<AssetsFolderName>
	DestroyedStatesFolderName = "DestroyedStates",
	-- Hit VFX: ReplicatedStorage.Assets.GAME.<HitVfxFolderName>.<node's HitVfx>. The template is cloned
	-- to the chop point, EVERY ParticleEmitter inside it is enabled for HitVfxSeconds, then disabled and
	-- cleaned up once the last particle has expired. A missing template is skipped silently.
	HitVfxFolderName = "Particles",
	-- Checked when the name is not in HitVfxFolderName. The older effects sit in Particles and the
	-- newer ones in FX_Assets, so a hit effect can live in either without having to be moved.
	HitVfxFallbackFolderName = "FX_Assets",
	HitVfxSeconds = 0.12, -- how long the emitters stay enabled; short burst, not a stream
	HitVfxSizeScale = 1.35, -- multiplies each emitter's authored Size, leaving the asset untouched
	HitVfxHeight = 3, -- studs above the node base
	HitVfxTowardChopper = 1.5, -- studs pulled back toward the player, so it sits on the chopped face
	-- Destruction cue, fired once when a node reaches its FINAL state (trunk/stump left). The VFX is
	-- resolved from Assets.GAME.<DestroyVfxFolderName>.<node's DestroyVfx>, and its sound plays at the
	-- same moment. Both are per-node, so a node without them simply falls silently.
	DestroyVfxFolderName = "FX_Assets",
	DestroyVfxSeconds = 0.25, -- how long the emitters stay enabled; the burst, not the linger
	DestroyVfxHeight = 0, -- studs above the node base to sit the emitter volume's CENTRE
	DestroyVfxUseVolumeCentre = true, -- offset by half the emitter part's height so its volume sits ON the base
	-- Skips this many seconds into the destruction sound, so a slow attack or a moment of near-silence
	-- at the head of the clip does not sit between the swing and the sound you actually hear. Applied
	-- after Play(), which is the only ordering Roblox honours reliably. 0 plays from the start.
	DestroySoundStartSeconds = 0.03,
	-- Random pitch spread applied to node HitSounds, as a +/- fraction of normal playback speed.
	-- Keeps repeated chops from sounding like the same sample looping. 0 disables the variation.
	HitSoundPitchVariance = 0.08,
	-- Audible range for node sounds. The imported clips sit on Roblox's default 10000 stud rolloff, so
	-- a chop carried right across the map and a plot full of workers could be heard from anywhere.
	-- Applied to the CLONE at play time, so the source assets are left as authored.
	HitSoundMinDistance = 10,
	HitSoundMaxDistance = 70,
	-- Same for the tree COMING DOWN, which had no rolloff at all and so was heard on every island at
	-- full volume - MEASURED in a two player test. Carries further than a single chop because a tree
	-- falling is worth hearing from across your own plot, and not one stud further.
	DestroySoundMinDistance = 12,
	DestroySoundMaxDistance = 90,
	-- Gap between "tool level required" messages. Chopping is held down, so without a throttle
	-- a blocked node would stack one toast per swing.
	BlockedToastSeconds = 2,
	-- How often the client re-tries registering nodes it has not built yet.
	--
	-- CollectionService announces a node when it is TAGGED, which under StreamingEnabled is not when its
	-- PARTS arrive - so a single attempt misses every node that streams in later and abandons it for the
	-- rest of the session. The sweep is what makes another player's island render its trees breaking.
	-- Cheap: nodes already built, mid-build or still partless all return on a table lookup.
	RegisterSweepSeconds = 2,
}

-- Overarching categories -> tool + asset subfolder + interaction range.
ResourceNodeCatalog.Categories = {
	Wood = {
		Tool = "Axe",
		AssetSubfolder = "Wood",
		ChopRange = 10, -- studs: hold click anywhere to chop the closest Wood node within this range.
		                -- Keep this at or just under Settings.ToolEquipRange (13) so the axe is always
		                -- already in hand by the time chopping engages. A gap between the two is a dead
		                -- zone where the tool is equipped but swinging does nothing.
	},
	Stone = {
		Tool = "Pickaxe",
		AssetSubfolder = "Stone",
		ChopRange = 10 -- studs; under Settings.ToolEquipRange (13) so the pickaxe is in hand before mining engages,
		                -- matching Wood. At 6 there was a ~7 stud gap where the tool was equipped but
		                -- swinging did nothing, which reads as broken input (see v0.3.18), -- reserved; Stone mining interaction is TBD
	},
	Mushroom = {
		Tool = "Axe",
		AssetSubfolder = "Mushroom",
		ChopRange = 10, -- matching Wood and Stone, under Settings.ToolEquipRange (13)
		-- A CATEGORY OF ITS OWN rather than more Wood, for two reasons.
		--
		-- The assets are authored at ResourceNodeAssets.Mushroom.<NodeName>, and AssetSubfolder is how
		-- that path resolves - filing them under Wood would mean moving all three folders.
		--
		-- More importantly FruitDrop.Categories is Wood only, so mushrooms do not quietly start dropping
		-- apples, bananas and coconuts the way every other Axe node does.
	},
}

-- Character animations played while HOLDING a tool (Idle) and on each hit (Swing). Keyed by tool
-- name (see Categories.<Category>.Tool). Leave "" for slots not filled yet. Played by
-- Client.GAME.Resources.ToolAnimator on the LOCAL character (replicates to others).
ResourceNodeCatalog.ToolAnimations = {
	Axe = {
		Idle = "rbxassetid://14976963454", -- axe holding/idle pose (authored on Workspace.Rig)
		Swing = "rbxassetid://14976966717", -- axe swing, per chop (authored on Workspace.Rig)
	},
	Pickaxe = {
		Idle = "rbxassetid://15060060870",
		-- Two swings played in turn, so consecutive hits mirror each other instead of replaying one
		-- motion. Order matters: the pickaxe arcs RIGHT first, then LEFT.
		Swings = {
			"rbxassetid://15060065997", -- right
			"rbxassetid://15060064814", -- left
		},
	},
}

-- Grip offsets for tools authored as a MODEL rather than a Tool (Assets.GAME.Tools.<ToolName>).
-- The model's Handle is placed at:
--     RightHand.CFrame * RightGripAttachment.CFrame * Grip
-- which is the same frame Roblox welds a real Tool's Handle to, so a Model tool sits exactly where
-- a Tool would. Grip is the per-tool correction layered on top.
--
-- Both current meshes are authored with the shaft running along the Handle's +Z, while the Roblox
-- grip frame expects a tool to extend along the Handle's +Y - hence the -90 degree X rotation. To
-- adjust how a tool sits in the hand, change its entry here rather than editing equip code:
--   CFrame.Angles(X, 0, 0) pitches the tool, (0, Y, 0) yaws it, (0, 0, Z) rolls the head around the
--   shaft, and a leading CFrame.new(x, y, z) slides it in the hand. CFrame.new() = no correction.
ResourceNodeCatalog.ToolGrips = {
	Axe = CFrame.Angles(-math.pi / 2, 0, 0),
	Pickaxe = CFrame.Angles(-math.pi / 2, 0, 0),
}

-- Uniform size multiplier for Model tools, applied at equip time. Scaling happens about the model
-- pivot (the Handle), so the grip point does not move and only the tool's size changes. 1 = authored
-- size. Tune here rather than rescaling the source asset, so the authored mesh stays untouched.
--
-- A tool Model's "Handle" is an INVISIBLE grip anchor (Transparency = 1, CastShadow off). It exists
-- only to give the model a stable weld/pivot point at the grip; only the mesh should ever render.
ResourceNodeCatalog.ToolScales = {
	Axe = 0.85,
	Pickaxe = 0.85,
}

-- Cosmetic material pop shown when a node is hit: one icon per unit of material granted, released one
-- at a time, each playing its own pop as it lands. This is PURELY VISUAL. The server already grants
-- the material on the hit itself (ResourceNodeService -> InventoryService) and stamps the rolled
-- amount on the node as "LastChopAmount", which is all the client reads. The pops never grant
-- anything, are never trusted, and cannot desync the economy. Images are keyed by the material name
-- from Nodes[<n>].Material; a material with no image here simply pops nothing.
ResourceNodeCatalog.MaterialPop = {
	Enabled = true,
	Images = {
		Logs = "rbxassetid://74848446966924",
		Planks = "rbxassetid://121022004480131",
		Stone = "rbxassetid://140197229314771",
		Coal = "rbxassetid://78252994141047",
		Brick = "rbxassetid://115807340329783",
		IronOre = "rbxassetid://126554714655852",
		IronBar = "rbxassetid://138581018911043",
		Bamboo = "rbxassetid://104207822167274",
		-- Without an entry here a material is granted silently: no icons fly out of the node, and the
		-- "+3" label loses its icon too. Every new material needs a line.
		Mushroom = "rbxassetid://127254775801400",
		Sandstone = "rbxassetid://95602723032395",
		Cactus = "rbxassetid://125128784255012",
		BirchLogs = "rbxassetid://132222903038816",
		BirchPlanks = "rbxassetid://122876163425321",
		CopperOre = "rbxassetid://95321805890269",
		Acorn = "rbxassetid://74039343790517",
		AcaciaLogs = "rbxassetid://74126363500705", -- v3.9.520: its own icon
		GoldOre = "rbxassetid://99231482840407", -- v3.9.521: its own icon
		AcaciaPlanks = "rbxassetid://98230370023863", -- v3.9.528
	},
	-- Whether a hired WORKER's hit pops too. Until v1.8.0 a worker's yield went into hut storage, so
	-- popping icons into the player would have claimed materials they had not been given - the suppression
	-- was a correctness rule, not a taste one. Now that a worker pays the player directly the icons would
	-- be honest, but five level-5 workers swing about eight times a second and each hit can throw three,
	-- which buries the screen. Left off, with the material HUD bar reporting that income instead. One word
	-- to change if it should be seen rather than read.
	ShowForWorkers = false,
	CountPerHit = 3, -- fallback icon count when the granted amount is unknown
	-- Hard ceiling on icons (and therefore pops) for a single grant. The sawmill converts an entire
	-- stack in one tick, so without this a 400-plank batch would spawn 400 props and 400 sounds. The
	-- "+N" label still reports the TRUE amount, so the player sees +400 while only MaxIcons fly.
	MaxIcons = 8,
	-- What MaxIcons becomes with the Reduce Orbs setting turned ON (GAME v3.9.17). Timber 2's version
	-- of this setting capped a chop at ONE physical orb instead of five; two is the same idea with a
	-- little more feedback left, since the "+N" label still reports the true amount either way.
	--
	-- Not zero: a hit that pops nothing at all reads as a hit that did not register.
	ReducedMaxIcons = 2,
	SpawnStaggerSeconds = 0.1, -- gap between each icon leaving the node, so they fly one at a time
	IconSize = 1, -- studs; the default for every flying icon. 1.6 read as too big and 0.8 as too
	              -- small, so this sits between them.
	-- Per-material overrides, for icons whose artwork reads smaller than the rest at the same size.
	IconSizes = {
		Stone = 1.35,
	},
	PopSeconds = 0.22, -- burst-out phase
	FlySeconds = 0.34, -- home-into-player phase
	PopHeight = 4, -- studs above the node the burst arcs to
	PopSpread = 3, -- studs of horizontal scatter
	SpawnHeight = 3, -- studs above the node base the icons spawn from
	-- Resolved recursively under SoundService.SFX by name, like every other RIVET sound lookup.
	-- Silently skipped when absent. GAME sounds belong in SoundService.SFX.GAME, never SFX.RIVET.
	-- Played once per collected material, timed to land when the icons reach the player.
	SoundName = "Pop",
	-- Each consecutive collect pitches the pop up by SoundPitchStep, climbing while the player keeps
	-- chopping and snapping back to base pitch after SoundStreakResetSeconds without a collect.
	SoundPitchStep = 0.05,
	SoundPitchMax = 2, -- ceiling on playback speed so a long streak cannot go inaudible
	SoundStreakResetSeconds = 3,
	-- Floating "+N" shown alongside the icons, so the roll is readable at a glance. The LOOK lives in
	-- the authored asset below (size, font, colour, gradient, stroke); only the motion is configured
	-- here, so restyling needs no code change.
	AmountLabel = {
		Enabled = true,
		AssetFolder = "FX_Assets",
		AssetName = "AmountLabel",
		LabelFormat = "+%d",
		RiseStuds = 3.5,
		Seconds = 0.9,
	},
}

-- Lucky double-yield. Rolled SERVER-side on each accepted hit and stamped on the node, so a modified
-- client cannot grant itself bonuses. When it lands the hit's material is multiplied and a label pops
-- alongside the usual +N. Chance is 1 in BonusOneIn; set 0 to disable.
ResourceNodeCatalog.MaterialBonus = {
	Enabled = true,
	BonusOneIn = 25,
	Multiplier = 2,
	-- Cloned from ReplicatedStorage.Assets.GAME.<AssetFolder>.<AssetName>, which carries the authored
	-- look. Its BillboardGui's TextLabel is written with the multiplier, so restyling the asset needs
	-- no code change.
	AssetFolder = "FX_Assets",
	AssetName = "BonusLabel",
	LabelFormat = "%dX",
	-- Offset above the material pop so the two labels do not sit on top of each other.
	HeightOffset = 2.2,
	RiseStuds = 4,
	Seconds = 1.1,
	SoundName = "Upgrade_1", -- resolved recursively under SoundService.SFX; skipped if absent
}

-- GEM DROP (v3.9.222). Rolled on EVERY hit of the player's own swing - not per felled node - so a
-- three-hit tree is three rolls. Workers, the drill, powers and galaxy chain hits do not roll.
-- Server rolls and grants Wallet.Gems to the SWINGER, then tells only that player to play the pickup:
-- the gems pop onto the ground, sit for RestSeconds, then fly into the player and play SoundName.
-- Purely feedback - the gems are already in the wallet before the icons move.
ResourceNodeCatalog.GemDrop = {
	Enabled = true,
	-- v3.9.380: the share of the player's own swings that drop gems (0.15 = 15%). Used instead of OneIn
	-- when set; OneIn stays as the fallback.
	Chance = 0.15,
	OneIn = 7,
	-- Each EXTRA tree a Galaxy swing's chain fells rolls once at this (v3.9.314). The tree you hit still
	-- rolls the normal OneIn; this is a small bonus so the chain is not a gem dead zone.
	ChainOneIn = 300,
	Min = 2, -- gems per drop, inclusive
	Max = 5,

	-- Visuals
	Image = "rbxassetid://111201659987970", -- same icon as the wallet bar
	IconStuds = 1.6, -- size of each gem icon in the world
	SpawnHeight = 3, -- studs above the node base the gems leave from
	PopSeconds = 0.35, -- arc out onto the ground
	PopHeight = 4, -- studs the arc peaks above the spawn point
	PopSpread = 3.5, -- studs of horizontal scatter
	GroundOffset = 0.8, -- studs above the ground they rest at (icon centre)
	RestSeconds = 0.5, -- time on the ground before flying in
	FlySeconds = 0.35, -- ground to player
	FlyStagger = 0.05, -- each gem leaves this much after the one before
	SoundName = "Gems", -- SoundService.SFX, played once when the first gem reaches the player
}

-- Rare fruit drop, rolled when a tree is FELLED (reaches its final state), not on every hit.
-- The server rolls, grants and stamps the result on the node; the client only renders the pickup, so
-- the fruit is already in the inventory before it visually reaches the player. That means the pickup
-- animation can never be missed or exploited - walking away still leaves you with the fruit.
--
-- Weights are relative, not percentages: Chance decides IF a fruit drops, Weights decide WHICH.
ResourceNodeCatalog.FruitDrop = {
	Enabled = true,
	-- Fruit comes out of TREES. Without this the roll fires on any node reaching its final state, so
	-- rocks were dropping apples. Keyed by node category, so a new wood type is covered automatically
	-- and a new stone type is excluded automatically.
	Categories = {
		Wood = true,
	},
	-- 12% per tree felled, up from 5%. At 5% the crafted fruit goods were not reachable by playing:
	-- a BananaCrate needs 5 Bananas, bananas are 60% of drops, so one crate was about 165 FELLED TREES.
	-- Pancakes (3 Banana) and Pumpkin Pie (2 Apple) sat behind the same wall. 12% puts a crate at roughly
	-- 70 trees, which is a session's chopping rather than a week's.
	Chance = 0.12,
	-- BANANAS are the common one, so the Banana Crate Crafter is reachable early.
	--
	-- Apple and banana swapped rather than reweighted from scratch: apple stays the cheap filler at 9,
	-- banana the workhorse. Coconut is untouched as the rare one.
	--
	-- Note this RAISES fruit income overall, because the common fruit went from 9 to 20 - the average
	-- fruit is now worth about 20 rather than 16. Deliberate, but it is why the crate wants watching.
	Weights = {
		Banana = 60, -- most common
		Apple = 30,
		Coconut = 10, -- rarest
	},

	-- Visuals
	AssetFolder = "Fruit", -- ReplicatedStorage.Assets.GAME.<AssetFolder>.<FruitName>
	OrbFolder = "FX_Assets",
	OrbName = "MagicOrb", -- parented into the fruit and centred on it
	PopSeconds = 0.5, -- arc out of the tree
	PopHeight = 7, -- studs the arc peaks above the spawn point
	PopSpread = 4, -- studs of horizontal scatter
	SpawnHeight = 3, -- studs above the node base the fruit leaves from
	RestHeight = 2, -- studs above the ground it settles at
	HoverSeconds = 1.1, -- how long it sits bobbing before homing in
	HoverBob = 0.4, -- studs of bob while hovering
	SpinDegreesPerSecond = 90,
	MagnetSeconds = 0.45, -- flight into the player
	SoundName = "Upgrade_2", -- played on pickup; resolved recursively under SoundService.SFX
}

-- Ordered destroyed-state model names (state 1..N). Full = state 0.
ResourceNodeCatalog.DestroyStates = { "First", "Second", "Third" }

-- Per-node definitions. MaterialPerHit is the material granted on EVERY hit. Add MaterialPerHitMax to
-- make it a random range (inclusive); the SERVER rolls it and stamps the result on the node as
-- "LastChopAmount" so clients render the same number they were actually given. A node with no
-- MaterialPerHitMax grants exactly MaterialPerHit, so existing entries keep their old behaviour.
-- HitSound is played by the client on each accepted hit, positioned on the node itself. It is
-- resolved recursively by name under SoundService.SFX (the same lookup RIVET uses), so the sound
-- works wherever it is filed; a missing or empty name is skipped silently. Game sounds belong in
-- SoundService.SFX.GAME, which is wiped between games, rather than SFX.RIVET.
ResourceNodeCatalog.Nodes = {
	-- WOOD (Axe)
	Tree = {
		Category = "Wood",
		Interaction = "Chop",
		Material = "Logs",
		MaterialPerHit = 1,
		MaterialPerHitMax = 3,
		HitSound = "TreeChop",
		HitVfx = "Tree Cutting VFX",
		DestroySound = "Tree_Fall",
		DestroyVfx = "TreeBreakVFX",
		Animation = "Chop", -- placeholder; real animation added later
	},
	Palm = {
		Category = "Wood",
		Interaction = "Chop",
		Material = "Logs",
		MaterialPerHit = 1,
		MaterialPerHitMax = 3,
		HitSound = "TreeChop",
		HitVfx = "Tree Cutting VFX",
		DestroySound = "Tree_Fall",
		DestroyVfx = "TreeBreakVFX",
		Animation = "Chop",
	},
	-- AUTUMN HEIGHTS (v3.9.243). The biome's first wood, behind the AXE 5 gate. Keyed "Birch Tree" to
	-- match its asset folder (ResourceNodeAssets.Wood["Birch Tree"]), which is how the destroyed states
	-- are found; its variants carry the tag ResourceNode_Birch Tree. Yields its own material, Birch
	-- Logs, the way Bamboo and Cactus do, so it can feed an Autumn machine of its own.
	["Birch Tree"] = {
		Category = "Wood",
		-- ACORNS: a bonus from birch, on the same BonusDrop path as Coal off rocks (boosted by Lucky Loot,
		-- flown in on its catalog icon). v3.9.264 raised it 10% -> 15%. v3.9.267: PER CHOP rather than per
		-- felled tree (PerHit), and 1-3 a drop - about 6x the old rate per tree.
		BonusDrop = { Item = "Acorn", Chance = 0.15, Amount = 1, AmountMax = 3, PerHit = true },
		RequiredTool = "Axe",
		-- Axe 5. ToolUpgradeConfig.Stations.Axe.MaxLevel was raised to 5 in the same change - never give a
		-- node a level the station cannot sell (see the note there).
		RequiredToolLevel = 5,
		Interaction = "Chop",
		Material = "BirchLogs",
		MaterialPerHit = 1,
		MaterialPerHitMax = 3,
		HitSound = "TreeChop",
		HitVfx = "Tree Cutting VFX",
		DestroySound = "Tree_Fall",
		DestroyVfx = "TreeBreakVFX",
		Animation = "Chop",
	},
	-- SAVANNAH (v3.9.518). The fourth biome's wood, behind AXE 6 (ToolUpgradeConfig Axe MaxLevel raised to 6
	-- in the same change). Keyed to its asset folder ResourceNodeAssets.Wood["Acacia Tree"]; variants carry
	-- the tag ResourceNode_Acacia Tree. Yields its own material, Acacia Logs.
	["Acacia Tree"] = {
		Category = "Wood",
		RequiredTool = "Axe",
		RequiredToolLevel = 6,
		Interaction = "Chop",
		Material = "AcaciaLogs",
		MaterialPerHit = 1,
		MaterialPerHitMax = 3,
		HitSound = "TreeChop",
		HitVfx = "Tree Cutting VFX",
		DestroySound = "Tree_Fall",
		DestroyVfx = "TreeBreakVFX",
		Animation = "Chop",
	},
	Bamboo = {
		Category = "Wood",
		RequiredTool = "Axe",
		-- Needs a level 2 axe. Checked server-side in TryChop, so a lower tier simply cannot
		-- fell it.
		RequiredToolLevel = 2,
		Interaction = "Chop",
		Material = "Bamboo",
		MaterialPerHit = 2,
		MaterialPerHitMax = 3,
		HitSound = "TreeChop",
		HitVfx = "Tree Cutting VFX",
		DestroySound = "Tree_Fall",
		DestroyVfx = "TreeBreakVFX",
	},
	-- THREE VARIANTS OF ONE MATERIAL.
	--
	-- Separate node entries because each has its own models and destroyed states, but all three yield
	-- the same Mushroom - the same way Tree and Palm are different nodes that both give Logs.
	--
	-- Achievements key off Interaction rather than node name, so all three count toward TreesFelled
	-- without needing to be listed anywhere.
	--
	-- ALL THREE CARRY THE LEVEL 2 AXE GATE, and all three have to. The gate is per NODE, and these are
	-- three separate node entries that happen to yield the same material - gating only the first would
	-- leave Mushroom2 and Mushroom3 freely choppable and the restriction would mean nothing.
	Mushroom = {
		Category = "Mushroom",
		-- Needs a level 2 axe. Checked server-side in TryChop, so a lower tier simply cannot harvest
		-- it. RequiredTool names WHICH tool, since the pickaxe gate uses the same RequiredToolLevel
		-- field and a bare number would read against the wrong one.
		RequiredTool = "Axe",
		RequiredToolLevel = 3,
		Interaction = "Chop",
		Material = "Mushroom",
		MaterialPerHit = 1,
		-- Its own sound rather than TreeChop: an axe thudding into wood is wrong for a mushroom, and
		-- this is the one cue that tells the player they are harvesting something different.
		HitSound = "MushroomHarvest",
		HitVfx = "Tree Cutting VFX",
		Animation = "Chop",
	},

	Mushroom2 = {
		Category = "Mushroom",
		-- Gated exactly as Mushroom is. See the note above: these are separate nodes, so the gate does
		-- not carry across on its own.
		RequiredTool = "Axe",
		RequiredToolLevel = 3,
		Interaction = "Chop",
		Material = "Mushroom",
		MaterialPerHit = 1,
		HitSound = "MushroomHarvest",
		HitVfx = "Tree Cutting VFX",
		Animation = "Chop",
	},

	Mushroom3 = {
		Category = "Mushroom",
		RequiredTool = "Axe",
		RequiredToolLevel = 3,
		Interaction = "Chop",
		Material = "Mushroom",
		MaterialPerHit = 1,
		HitSound = "MushroomHarvest",
		HitVfx = "Tree Cutting VFX",
		Animation = "Chop",
	},

	-- STONE (Pickaxe) - tool equips near these, mining interaction TBD
	Rock = {
		Interaction = "Mine",
		-- Rarer secondary yield, rolled when the rock is fully mined. Unlike fruit this has no
		-- model: the icon simply flies out, so a new bonus material needs only a catalog image.
		--
		-- 25%, UP FROM 10% (v3.8.47). COAL IS THE STONE TIER'S ONLY INCOME - the Mine turns it straight
		-- into Cash - and at 10% it was starving the one machine meant to provide it: ~30 rocks a minute
		-- is 3 coal, which was 75 Cash/min out of the Mine, less than chopping. Coal also fuels the
		-- Smelter at one per bar, so the same shortage throttled the iron tier behind it. Two sinks and
		-- no supply.
		BonusDrop = { Item = "Coal", Chance = 0.25, Amount = 1 },
		HitSound = "Pickaxe",
		HitVfx = "StoneMineVFX",
		Category = "Stone",
		Material = "Stone",
		MaterialPerHit = 1,
		Animation = "Mine",
	},
	Sandstone = {
		Category = "Stone",
		Interaction = "Mine",
		Material = "Sandstone",
		MaterialPerHit = 1,
		HitSound = "Pickaxe",
		HitVfx = "StoneMineVFX",
		Animation = "Mine",
		-- Locked behind the third pickaxe tier, the way Iron is behind the second. The pickaxe still
		-- EQUIPS near it - CanPlayerBreak only refuses the swing - so an under-levelled player walks up,
		-- raises the pickaxe and gets nothing, which is the existing behaviour for Iron.
		RequiredTool = "Pickaxe",
		RequiredToolLevel = 3,
	},

	-- TWO VARIANTS OF ONE MATERIAL, the same arrangement as the mushrooms: separate node entries
	-- because each has its own models and destroyed states, both yielding Cactus.
	--
	-- Category Wood, so the Axe - and note that puts them in FruitDrop.Categories, so a felled cactus
	-- can drop apples and coconuts like any other Axe node. Move them to their own category if that
	-- reads wrong.
	Cactus = {
		Category = "Wood",
		Interaction = "Chop",
		Material = "Cactus",
		MaterialPerHit = 1,
		-- LEVEL 4 AXE. Cactus was the only Forest material with no tool gate at all - chopable with the
		-- axe you start with, while Bamboo needs 2 and the Mushrooms need 3 - so anyone who reached the
		-- far shore could farm it with nothing invested.
		--
		-- The station's MaxLevel was raised to 4 in the same change. A RequiredToolLevel the station
		-- cannot sell makes a node ungatherable by anybody, which is exactly the bug the Mushrooms had.
		RequiredToolLevel = 4,
		-- Its own sound rather than TreeChop: an axe into wood is wrong for a cactus, and with the same
		-- Axe and Chop animation as a tree the sound is the only cue that this is something else.
		HitSound = "ChopCactus",
		HitVfx = "Tree Cutting VFX",
		Animation = "Chop",
		DestroySound = "Tree_Fall",
	},

	Cactus2 = {
		Category = "Wood",
		Interaction = "Chop",
		Material = "Cactus",
		MaterialPerHit = 1,
		-- Level 4, same as Cactus. Both variants share a Material, so gating only one would let a player
		-- farm the material from the other and make the gate meaningless.
		RequiredToolLevel = 4,
		-- Its own sound rather than TreeChop: an axe into wood is wrong for a cactus, and with the same
		-- Axe and Chop animation as a tree the sound is the only cue that this is something else.
		HitSound = "ChopCactus",
		HitVfx = "Tree Cutting VFX",
		Animation = "Chop",
		DestroySound = "Tree_Fall",
	},

	Iron = {
		Category = "Stone",
		-- Coal off iron too, on the same terms as Rock. Iron is the deeper of the two stone nodes and
		-- the furnace burns a coal per bar, so a player mining ore was otherwise driven back to plain
		-- rock purely to fuel it. Matched to Rock deliberately - now 25%, see the note there: coal is
		-- coal, and making the gated node the better coal source would turn Rock into a dead tile.
		BonusDrop = { Item = "Coal", Chance = 0.25, Amount = 1 },
		-- Needs a level 2 pickaxe. RequiredTool names WHICH tool, since the axe gate uses the
		-- same RequiredToolLevel field and a bare number would read against the wrong one.
		RequiredTool = "Pickaxe",
		RequiredToolLevel = 2,
		-- Without an Interaction the node is not chopable at all; IsInteractive returns false.
		Interaction = "Mine",
		HitSound = "Pickaxe",
		HitVfx = "StoneMineVFX",
		Material = "IronOre",
		MaterialPerHit = 1,
		Animation = "Mine",
	},
	-- AUTUMN HEIGHTS' ORE (v3.9.250), behind PICKAXE 4. Iron's twin in feel - same sound, dust and
	-- animation - so it reads as "the next ore". Its variants carry the tag ResourceNode_Copper (the
	-- authored copy still had Iron's tag, which would have made every copper rock mine as Iron).
	Copper = {
		Category = "Stone",
		-- Coal on the same 25% as Rock and Iron, so a later copper smelter burning coal does not send
		-- the player back to the Grasslands for fuel.
		BonusDrop = { Item = "Coal", Chance = 0.25, Amount = 1 },
		RequiredTool = "Pickaxe",
		-- Pickaxe 4. ToolUpgradeConfig.Stations.Pickaxe.MaxLevel was raised to 4 in the same change.
		RequiredToolLevel = 4,
		Interaction = "Mine",
		HitSound = "Pickaxe",
		HitVfx = "StoneMineVFX",
		Material = "CopperOre",
		MaterialPerHit = 1,
		MaterialPerHitMax = 2,
		Animation = "Mine",
	},
	-- THE SAVANNAH'S ORE (v3.9.519), behind PICKAXE 5 (MaxLevel raised to 5 in the same change). Copper's
	-- twin in feel. Variants tagged ResourceNode_Gold (the authored copy carried Iron's tag).
	Gold = {
		Category = "Stone",
		BonusDrop = { Item = "Coal", Chance = 0.25, Amount = 1 },
		RequiredTool = "Pickaxe",
		RequiredToolLevel = 5,
		Interaction = "Mine",
		HitSound = "Pickaxe",
		HitVfx = "StoneMineVFX",
		Material = "GoldOre",
		MaterialPerHit = 1,
		MaterialPerHitMax = 2,
		Animation = "Mine",
	},
	-- Diamond removed (v3.9.389): nothing was ever tagged ResourceNode_Diamond, and the item is gone.
}

return ResourceNodeCatalog
