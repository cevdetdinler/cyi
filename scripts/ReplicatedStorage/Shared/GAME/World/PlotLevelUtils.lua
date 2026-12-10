-- PlotLevelUtils.luau
-- Which TERRACE a plot sits on, and whether two plots are joined closely enough to expand between.
--
-- THE ISLAND IS THREE FLAT LEVELS JOINED BY RAMPS. A buy pad may only point at a tile on the same
-- level as the tile the pad sits on; the one exception is a ramp tile's own pad, which is the
-- sanctioned way up. Without this rule a player stood on low ground beside a cliff was offered the
-- plot on TOP of the cliff, so the terraces stopped reading as terraces and the ramps were bypassed.
--
-- LEVEL IS DERIVED FROM THE GEOMETRY. Measured across all 126 authored tiles, the top face of each
-- land slab lands on exactly one of three values twelve studs apart, with NOTHING in between. There
-- is no judgement call to make, so there is nothing to author and nothing to fall out of step: move
-- a tile up a terrace in Studio and its level moves with it.
--
-- RAMPS ARE AUTHORED, because they are NOT derivable. A ramp reads as a Union+Part pair spanning a
-- tile's own surface up to the next level's, but height ALONE finds nothing - nearly every tile on
-- the island has a tree, a rock or a building rising 8+ studs above its own ground, so a rise test
-- returns most of the map. Twelve tiles carry a ramp and each names its destination in a RampTo
-- attribute, the same one-property-per-tile shape BiomeUtils uses for Biome.
--
-- Assets lives in ReplicatedStorage, so the client and the server read the same geometry and the two
-- cannot disagree about which pad to offer and which purchase to refuse.
--
-- Used by:
--   Server.GAME.World.PlotService              refuses a purchase across a height change
--   Client.GAME.World.PlotExpansionController  hides the pad rather than drawing one
--
-- API:
--   PlotLevelUtils.GetLevel(Coords) -> number?
--   PlotLevelUtils.GetRampTarget(Coords) -> string?
--   PlotLevelUtils.AreConnected(A, B) -> boolean
--   PlotLevelUtils.HasConnectedOwner(Coords, UnlockedPlots) -> boolean
--   PlotLevelUtils.Refresh()

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlotExpansionConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlotExpansionConfig"))

local PlotLevelUtils = {}

-- Cached: this walks 126 models and the geometry never changes at runtime. Same reasoning, and the
-- same Refresh escape hatch, as BiomeUtils.
local LevelByPlot = nil
local RampByPlot = nil

local function GetPlotRoot()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	return GameAssets and GameAssets:FindFirstChild("Plot")
end

-- The tile's land slab: the tall block the visible ground sits on, and the only part whose height
-- means anything.
--
-- LARGEST BY VOLUME, DELIBERATELY - do NOT copy PlotExpansionController.ResolveLandSlab here, which
-- prefers a part actually named "Land". Tile "4,12" has that name on a small 14x11x14 mesh sitting a
-- whole terrace above its real 30x101x30 slab, so the named lookup puts it on level 1 when it is on
-- level 0 - and a tile placed on the wrong terrace is walled off from its own neighbours. Volume has
-- no such ambiguity: on every one of the 126 tiles the slab is far and away the biggest part.
local function ResolveSlab(Model)
	local Best, BestVolume = nil, -1

	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			local Volume = Descendant.Size.X * Descendant.Size.Y * Descendant.Size.Z
			if Volume > BestVolume then
				BestVolume, Best = Volume, Descendant
			end
		end
	end

	return Best
end

local function BuildIndex()
	if LevelByPlot then
		return
	end

	LevelByPlot = {}
	RampByPlot = {}

	local Root = GetPlotRoot()
	if not Root then
		-- Left EMPTY rather than nil, so a caller during a cold start gets "unknown level" - which
		-- AreConnected treats as connected - instead of this rebuilding on every single lookup.
		return
	end

	local Tops = {}
	local BaseTop = nil

	for _, Child in ipairs(Root:GetChildren()) do
		-- Coordinate-named children only. That folder also holds loose scenery meshes, which are not
		-- plots and have no terrace.
		if Child.Name:match("^%-?%d+,%-?%d+$") then
			local Slab = ResolveSlab(Child)
			if Slab then
				local Top = Slab.Position.Y + (Slab.Size.Y / 2)
				Tops[Child.Name] = Top
				if not BaseTop or Top < BaseTop then
					BaseTop = Top
				end
			end

			local Ramp = Child:GetAttribute(PlotExpansionConfig.RampAttributeName or "RampTo")
			if type(Ramp) == "string" and Ramp ~= "" then
				RampByPlot[Child.Name] = Ramp
			end
		end
	end

	if not BaseTop then
		return
	end

	-- MEASURED FROM THE LOWEST TILE rather than a number written down here. The whole island can be
	-- moved in Studio without every tile silently changing terrace, which a hardcoded -15.58 could
	-- not survive.
	local Height = math.max(1, tonumber(PlotExpansionConfig.LevelHeightStuds) or 12)
	local Tolerance = math.max(0, tonumber(PlotExpansionConfig.LevelSnapTolerance) or 4)

	for Coords, Top in pairs(Tops) do
		local Level = math.floor(((Top - BaseTop) / Height) + 0.5)

		-- A slab that does not land ON a terrace is left UNKNOWN rather than rounded onto the nearest
		-- one. Guessing would quietly wall a tile off from its neighbours; unknown means "do not gate
		-- this", which is the recoverable direction.
		if math.abs((BaseTop + Level * Height) - Top) <= Tolerance then
			LevelByPlot[Coords] = Level
		end
	end
end

function PlotLevelUtils.Refresh()
	LevelByPlot = nil
	RampByPlot = nil
end

function PlotLevelUtils.GetLevel(Coords)
	BuildIndex()
	return LevelByPlot[Coords]
end

function PlotLevelUtils.GetRampTarget(Coords)
	BuildIndex()
	return RampByPlot[Coords]
end

-- Whether expansion may cross between these two plots. Adjacency, cost and the biome gates are the
-- caller's own checks - this answers only "is the ground continuous enough".
--
-- SYMMETRIC. A ramp is a connection, not a one-way door: the RampTo attribute is authored on the LOW
-- tile because that is where the ramp geometry lives, but a player who reached the top first has to
-- be able to buy back down it.
function PlotLevelUtils.AreConnected(A, B)
	BuildIndex()

	if A == B then
		return true
	end

	if RampByPlot[A] == B or RampByPlot[B] == A then
		return true
	end

	local LevelA, LevelB = LevelByPlot[A], LevelByPlot[B]

	-- An unresolved level is not gated, matching the call BiomeUtils makes for a plot with no Biome
	-- attribute: better to let one odd tile through than to wall off a chunk of the island because a
	-- slab was authored somewhere unexpected.
	if LevelA == nil or LevelB == nil then
		return true
	end

	return LevelA == LevelB
end

-- Whether any plot the player already owns is joined to this one. The server's form of the rule: the
-- client hides pads edge by edge, but a purchase only has to be reachable from SOMEWHERE.
function PlotLevelUtils.HasConnectedOwner(Coords, UnlockedPlots)
	if type(UnlockedPlots) ~= "table" then
		return false
	end

	for _, Owned in ipairs(UnlockedPlots) do
		if PlotLevelUtils.AreConnected(Owned, Coords) then
			return true
		end
	end

	return false
end

return PlotLevelUtils
