-- BerryBushConfig
-- Berry bushes (v3.9.261): the game's first resource gathered by just RUNNING INTO it - no tool, no
-- swing. Touch a ripe bush and a burst of berries flies out of it into you; the bush's berries vanish and
-- grow back after RegrowSeconds.
--
-- HOW A BUSH IS RECOGNISED: any Model tagged "BerryBush" (CollectionService) that is in the world. Its
-- berries are the child named BerriesPartName, which is hidden while it regrows. Copy the tagged
-- workspace BerryBush onto plots and it works.
--
-- WHO MAY PICK: on a plot, its owner plus anyone the owner has allowed (the same rule as chopping);
-- outside any plot, anyone. The berries go to whoever picked them, since they fly into that player.
--
-- Read by: Server.GAME.Resources.BerryBushService, Client.GAME.Resources.BerryBushController

local BerryBushConfig = {}

BerryBushConfig.Tag = "BerryBush"
BerryBushConfig.BerriesPartName = "BERRIES"

BerryBushConfig.Item = "Berry" -- what is granted (ItemCatalog)
BerryBushConfig.MinAmount = 1
BerryBushConfig.MaxAmount = 7
BerryBushConfig.RegrowSeconds = 25 -- v3.9.378 (was 60)

-- How far past the bush's own outline a character counts as running into it, in studs.
BerryBushConfig.PickPadding = 1.5

-- The flying berries: a different, smaller icon than the item's inventory icon.
BerryBushConfig.FlyImage = "rbxassetid://109054194917468"
BerryBushConfig.FlyIconStuds = 1.1
BerryBushConfig.BurstSeconds = 0.3 -- out of the bush
BerryBushConfig.BurstHeight = 3
BerryBushConfig.BurstSpread = 3
BerryBushConfig.FlySeconds = 0.35 -- into the player
BerryBushConfig.FlyStagger = 0.03
BerryBushConfig.SoundName = "Pop" -- SoundService.SFX, on pick

-- JUICE (v3.9.265) -------------------------------------------------------------------------------------
-- A burst of leaves from the bush on every pick: FX_Assets.<BurstVfx>, the same spray a falling tree uses.
BerryBushConfig.BurstVfx = "TreeBreakVFX"
BerryBushConfig.BurstEmit = 12 -- particles per emitter in that burst
-- ONE POP PER BERRY as each reaches you, climbing in pitch, so a big pick sounds bigger.
BerryBushConfig.PopPitchStart = 0.95
BerryBushConfig.PopPitchStep = 0.06
BerryBushConfig.PopPitchMax = 1.8
-- A DOUBLE PICK: this chance per pick to give twice the berries, with a "2X!" pop above the bush.
BerryBushConfig.DoubleChance = 0.1
BerryBushConfig.DoubleText = "2X!"
BerryBushConfig.DoubleSoundName = "MysteryPopUp" -- SoundService.SFX, the extra cue on a double

-- Player attribute stamped on the bush: unix time the berries are back (0 / nil = ripe now).
BerryBushConfig.ReadyAttribute = "BerryReadyAt"

return BerryBushConfig
