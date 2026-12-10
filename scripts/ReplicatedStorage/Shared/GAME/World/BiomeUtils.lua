-- BiomeUtils.luau
-- Which biome a plot belongs to, and the rules that gate expanding into one.
--
-- THE ATTRIBUTE IS THE SOURCE OF TRUTH. Every plot template in Assets.GAME.Plot carries a "Biome"
-- string attribute, set by hand in Studio. There is deliberately no second list of plots here to keep
-- in sync - marking a plot is a one-property change and nothing else needs editing.
--
-- Assets lives in ReplicatedStorage, so the client reads the same attribute the server does and the
-- two cannot disagree about which biome a pad belongs to.
--
-- Used by:
--   Server.GAME.World.PlotService              enforces the gates
--   Client.GAME.World.PlotExpansionController  draws the locked message on a pad
--
-- API:
--   BiomeUtils.GetBiome(Coords) -> string?
--   BiomeUtils.GetPlotsInBiome(Biome) -> { "X,Y", ... }
--   BiomeUtils.GetMegaTreePlot(Biome) -> string?
--   BiomeUtils.IsMegaTreePlot(Coords) -> boolean
--   BiomeUtils.GetPreviousBiome(Biome) -> string?
--   BiomeUtils.CanUnlock(Coords, UnlockedPlots, DefeatedMegaTrees) -> boolean, Reason?

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BiomeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BiomeConfig"))

local BiomeUtils = {}

-- Cached: this walks 88 models and the attributes never change at runtime. Rebuilt only if the folder
-- itself changes, which is a Studio edit rather than anything a live game does.
local PlotsByBiome = nil
local BiomeByPlot = nil

local function GetPlotRoot()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	return GameAssets and GameAssets:FindFirstChild("Plot")
end

local function BuildIndex()
	if PlotsByBiome then
		return
	end

	PlotsByBiome = {}
	BiomeByPlot = {}

	local Root = GetPlotRoot()
	if not Root then
		return
	end

	for _, Child in ipairs(Root:GetChildren()) do
		-- Coordinate-named children only. That folder also holds loose scenery meshes, which are not
		-- plots and must not be counted toward a biome's completion.
		if Child.Name:match("^%-?%d+,%-?%d+$") then
			local Biome = Child:GetAttribute("Biome")
			if type(Biome) == "string" and Biome ~= "" then
				BiomeByPlot[Child.Name] = Biome
				PlotsByBiome[Biome] = PlotsByBiome[Biome] or {}
				table.insert(PlotsByBiome[Biome], Child.Name)
			end
		end
	end

	for _, List in pairs(PlotsByBiome) do
		table.sort(List)
	end
end

function BiomeUtils.Refresh()
	PlotsByBiome = nil
	BiomeByPlot = nil
end

function BiomeUtils.GetBiome(Coords)
	BuildIndex()
	return BiomeByPlot[Coords]
end

function BiomeUtils.GetPlotsInBiome(Biome)
	BuildIndex()
	return PlotsByBiome[Biome] or {}
end

function BiomeUtils.GetMegaTreePlot(Biome)
	return (BiomeConfig.MegaTreePlots or {})[Biome]
end

function BiomeUtils.IsMegaTreePlot(Coords)
	local Biome = BiomeUtils.GetBiome(Coords)
	return Biome ~= nil and BiomeUtils.GetMegaTreePlot(Biome) == Coords
end

-- The biome that must be cleared before this one opens. nil for the first.
function BiomeUtils.GetPreviousBiome(Biome)
	local Order = BiomeConfig.Order or {}
	for Index, Name in ipairs(Order) do
		if Name == Biome then
			return Order[Index - 1]
		end
	end

	return nil
end

-- Whether a plot may be expanded into at all, ignoring cost and adjacency - those are the caller's
-- own checks. Returns a Reason the client can show on the pad.
--
-- BOTH gates live here, in shared code, so the server's refusal and the client's message are the same
-- decision. Two copies would eventually disagree and a pad would offer something the server refuses.
function BiomeUtils.CanUnlock(Coords, UnlockedPlots, DefeatedMegaTrees)
	local Biome = BiomeUtils.GetBiome(Coords)
	if not Biome then
		-- An unmarked plot is not gated. Better to let an unlabelled plot through than to wall off a
		-- chunk of the island because someone forgot an attribute.
		return true
	end

	UnlockedPlots = type(UnlockedPlots) == "table" and UnlockedPlots or {}
	DefeatedMegaTrees = type(DefeatedMegaTrees) == "table" and DefeatedMegaTrees or {}

	-- GATE 1: a biome's Mega Tree plot is last. Everything else in that biome must be owned first.
	if BiomeUtils.IsMegaTreePlot(Coords) then
		for _, Other in ipairs(BiomeUtils.GetPlotsInBiome(Biome)) do
			if Other ~= Coords and not table.find(UnlockedPlots, Other) then
				return false, BiomeConfig.LockedMessages.BiomeIncomplete
			end
		end

		return true
	end

	-- GATE 2: a later biome stays shut until the PREVIOUS biome's Mega Tree has been beaten.
	--
	-- Read from a persisted set, and never re-locked. The tree regrows so it can be beaten again for
	-- its reward, but the biome it opened stays open.
	local Previous = BiomeUtils.GetPreviousBiome(Biome)
	if Previous and not DefeatedMegaTrees[Previous] then
		return false, string.format(BiomeConfig.LockedMessages.MegaTreeUnbeaten, Previous)
	end

	return true
end

return BiomeUtils
