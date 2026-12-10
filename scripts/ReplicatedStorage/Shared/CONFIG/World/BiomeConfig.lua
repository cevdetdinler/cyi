-- BiomeConfig.luau
-- The biomes, their order, and where each one's Mega Tree stands.
--
-- WHICH PLOTS ARE IN A BIOME IS NOT LISTED HERE. That lives on a "Biome" string attribute on each plot
-- template in Assets.GAME.Plot, set by hand in Studio - see Shared.GAME.World.BiomeUtils. Keeping a
-- second list here would mean every re-marked plot had to be edited twice.
--
-- Used by:
--   Shared.GAME.World.BiomeUtils

local BiomeConfig = {}

-- Progression order. A biome opens once the PREVIOUS one's Mega Tree has been beaten; the first is
-- open from the start. Names must match the plot attributes EXACTLY - they are compared as strings.
BiomeConfig.Order = {
	"Grasslands",
	"Mystical Forest",
	-- v3.9.243. Opens once the Mega Mushroom (the Forest's boss) has been beaten. Its plots are the ones
	-- whose Biome attribute reads exactly "Autumn Heights".
	"Autumn Heights",
	-- v3.9.517. Opens once the Autumn Heights Mega Tree (-1,20) has been beaten. Starts at row 21.
	"Savannah",
}

-- The boss plot of each biome, which is also the LAST plot of that biome the player can take: it
-- cannot be expanded into until every other plot in the biome is owned.
BiomeConfig.MegaTreePlots = {
	Grasslands = "3,7",
	-- The Mega Mushroom (v3.9.240). Model "MegaTree_Mystical Forest" on the tile - the original MegaMushroom
	-- meshes, arranged to the Mega Tree layout (stages at the root, MegaTree.Trunk = the stem, MEGA_TRUNK
	-- stump). Being listed here is ALSO what makes "3,13" the Forest's last plot.
	["Mystical Forest"] = "3,13",
	-- The Autumn Heights Mega Tree (v3.9.516). Model "MegaTree_Autumn Heights" on "-1,20", the same layout
	-- (birch trunk = MegaTree.Trunk, cracks + MEGA_TRUNK stump from the Grasslands tree). Also makes "-1,20"
	-- the last Autumn plot.
	["Autumn Heights"] = "-1,20",
}

-- Biomes whose Mega Tree does NOT play a first-kill cutscene at all - they get the normal destruction
-- and fireworks even on the first kill. Empty since v3.9.283, when the Mega Mushroom got its own scene.
BiomeConfig.MegaTreeNoCutscene = {
	-- v3.9.516 listed Autumn Heights here (nothing to reveal until the next biome was in). v3.9.552: the
	-- Savannah is in, and its Mega Tree now plays the Mega Mushroom's scene (MegaTreeCutscenes below).
}

-- Which first-kill cutscene a biome plays (v3.9.283). A biome not listed plays the Grasslands void
-- (MegaTreeCutscene). "Mushroom" is Client.GAME.Effects.MushroomCutscene: Spore Bloom -> Path to
-- Autumn, configured in MushroomCutsceneConfig.
BiomeConfig.MegaTreeCutscenes = {
	["Mystical Forest"] = "Mushroom",
	-- v3.9.552 [Marc: "can you get the mushroom mega tree cutsscene and also do it for the new mega tree"]: the
	-- same scene, revealing the Savannah - see MushroomCutsceneConfig.Biomes["Autumn Heights"].
	["Autumn Heights"] = "Mushroom",
}

-- Per-biome regrow time in seconds. A biome not listed uses MegaTreeConfig.RespawnSeconds (30 minutes).
-- The Mega Mushroom (v3.9.242) takes an hour: it drops the stronger seed.
BiomeConfig.MegaTreeRespawnSeconds = {
	["Mystical Forest"] = 60 * 60,
}

-- Shown on a buy pad in place of the cost while it is gated.
BiomeConfig.LockedMessages = {
	BiomeIncomplete = "Expand the rest of this biome first",
	-- %s is the biome whose Mega Tree is still standing.
	MegaTreeUnbeaten = "Defeat the %s Mega Tree first",
}

-- Profile key holding the set of biomes whose Mega Tree has been beaten: { ["Grasslands"] = true }.
--
-- A SET rather than a count, because beating the tree again must not change anything - it regrows so
-- it can be farmed for its reward, and the biome it opened stays open for good.
BiomeConfig.DefeatedStoreKey = "MegaTreesDefeated"

-- The banner shown when a biome opens, mirroring the plot unlock one.
--
-- Icons are per biome. A biome with no icon here still banners, just without one.
BiomeConfig.UnlockBannerGuiName = "BiomeUnlockBanner"
BiomeConfig.UnlockBannerTitle = "BIOME UNLOCKED"
BiomeConfig.UnlockBannerSeconds = 3.2 -- a beat longer than a plot: it is a rarer moment
BiomeConfig.UnlockPopScale = 0.55
BiomeConfig.UnlockSparkleCount = 40 -- emitted in waves of ten, so this is four bursts
BiomeConfig.UnlockSoundName = "PlotUnlock"
-- The template ships at 0.4, which is quieter than the Expand splash still ringing when this starts -
-- so the moment landed almost silently. Set on the CLONE, never on the template, which other systems
-- share.
BiomeConfig.UnlockSoundVolume = 1

BiomeConfig.UnlockIcons = {
	["Mystical Forest"] = "rbxassetid://109668926409034",
}

-- The seed each biome's Mega Tree drops when it falls.
--
-- One per biome, so a new biome brings a NEW reward rather than more of the same. Keyed here rather
-- than on the power, so a biome with no seed simply drops nothing.
BiomeConfig.MegaTreeSeeds = {
	Grasslands = "GrasslandsMegaSeed",
	["Mystical Forest"] = "MegaMushroomSeed", -- the Mega Mushroom (v3.9.241)
	["Autumn Heights"] = "AutumnHeightsSeed", -- the Autumn Mega Tree (v3.9.567): pets 1.5x for 60s
}

-- Biomes whose seed is ALSO shown on the loot banner (RewardsController.ShowLoot), on every kill
-- (v3.9.289). The value is the banner's heading. A biome listed here gets NO "added to inventory!" toast
-- (MegaTreeService skips it, v3.9.291) - the banner replaces it. A biome not listed keeps the seed pop
-- and the toast.
BiomeConfig.MegaTreeSeedLootBanner = {
	["Mystical Forest"] = "Mega Mushroom Defeated!",
	["Autumn Heights"] = "Autumn Mega Tree Defeated!", -- v3.9.567
}
-- Seconds after the kill's rewards are scheduled (after a cutscene: after it ends) and how long it holds.
BiomeConfig.MegaTreeSeedLootDelay = 0.8
BiomeConfig.MegaTreeSeedLootSeconds = 5

-- How many drop per kill. Every kill pays, including regrown ones - that is what makes the 30 minute
-- respawn worth waiting for.
BiomeConfig.MegaTreeSeedCount = 1

-- The toast shown when a seed drops. %s is the seed's DisplayName from the item catalog, so a new
-- biome's seed names itself rather than needing another string here.
BiomeConfig.SeedToastMessage = "%s added to inventory!"
BiomeConfig.SeedToastSeconds = 4
BiomeConfig.SeedToastColor = Color3.fromRGB(124, 214, 66)
-- Sparkles on the toast, the same treatment an achievement reward gets.
BiomeConfig.SeedToastEffect = "Sparkles"

return BiomeConfig
