-- PlotExpansionUtils.luau
-- Stateless helpers for the plot expansion system, shared by server and client.
-- Coordinate space: chunks named "X,Y" (e.g. "0,0", "-1,2"); grid bounds come from
-- Shared.CONFIG.World.PlotExpansionConfig.
--
-- API:
--   PlotExpansionUtils.ParseCoords(Coords)       -> X, Y (numbers) or nil if malformed
--   PlotExpansionUtils.ToCoords(X, Y)            -> "X,Y" string
--   PlotExpansionUtils.IsWithinBounds(X, Y)      -> boolean
--   PlotExpansionUtils.GetNeighborCoords(Coords) -> { "X,Y", ... } (4 orthogonal neighbors)
--   PlotExpansionUtils.GetPlotCost(Coords, Player?) -> { [MaterialName] = Amount } (authored or fallback)
--   PlotExpansionUtils.FormatCostText(Cost)      -> display string, e.g. "FREE" or "10 Logs"
--   PlotExpansionUtils.SmartRound(Number)        -> number (Timber 2 tiered rounding)
--   PlotExpansionUtils.IsCurrency(Name)          -> boolean; a cost key paid from the WALLET
--   PlotExpansionUtils.SplitCost(Cost)           -> { Items = {...}, Currencies = {...} }
--
-- CASH IN A PLOT COST (v3.8.47)
--   A plot cost is a FLAT map and always has been - the buy pad builds one row per key and the deposit
--   ledger banks per key - so cash is carried as a RESERVED KEY inside that same flat map rather than
--   by moving every plot onto InventoryService's { Items, Currencies } shape. One row, one icon, one
--   ledger entry, and the pad's whole fill mechanic works on cash unchanged.
--
--   A key is a currency if PlotExpansionConfig.CurrencyIcons names it, which also guarantees the row
--   has artwork - ItemCatalog has no entry for Cash, so without that lookup the row draws blank.
--   SplitCost is the adapter for the one place that does need the other shape: InventoryService's
--   CanAffordCost / PayCost on the final purchase.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlotExpansionConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlotExpansionConfig"))
local DevModeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("DevModeConfig"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))

local PlotExpansionUtils = {}

function PlotExpansionUtils.ParseCoords(Coords)
	if typeof(Coords) ~= "string" then
		return nil
	end

	local Separator = Coords:find(",") and "," or "_"
	local Split = string.split(Coords, Separator)
	if #Split ~= 2 then
		return nil
	end

	local X = tonumber(Split[1])
	local Y = tonumber(Split[2])
	if not X or not Y then
		return nil
	end

	if X % 1 ~= 0 or Y % 1 ~= 0 then
		return nil
	end

	return X, Y
end

function PlotExpansionUtils.ToCoords(X, Y)
	return tostring(X) .. "," .. tostring(Y)
end

function PlotExpansionUtils.IsWithinBounds(X, Y)
	return math.abs(X) <= PlotExpansionConfig.MaxPlotX and math.abs(Y) <= PlotExpansionConfig.MaxPlotY
end

function PlotExpansionUtils.GetNeighborCoords(Coords)
	local X, Y = PlotExpansionUtils.ParseCoords(Coords)
	if not X then
		return {}
	end

	return {
		PlotExpansionUtils.ToCoords(X + 1, Y),
		PlotExpansionUtils.ToCoords(X - 1, Y),
		PlotExpansionUtils.ToCoords(X, Y + 1),
		PlotExpansionUtils.ToCoords(X, Y - 1),
	}
end

-- Tiered rounding ported 1:1 from Timber 2's Balancer.
function PlotExpansionUtils.SmartRound(Number)
	if Number < 200 then
		return math.round(Number / 5) * 5
	elseif Number < 500 then
		return math.round(Number / 10) * 10
	elseif Number < 1000 then
		return math.round(Number / 25) * 25
	elseif Number < 10000 then
		return math.round(Number / 50) * 50
	elseif Number < 500000 then
		return math.round(Number / 5000) * 5000
	else
		return math.round(Number / 50000) * 50000
	end
end

-- Distance curve ported 1:1 from Timber 2's Balancer:GetExpansionCost, with the cash base
-- swapped for a config material amount. Amounts clamp to >= 1 so no plot is ever free.
local function GetFallbackAmount(X, Y)
	local Magnitude = Vector2.new(X, Y).Magnitude * 1.5

	if Magnitude < 2 then
		Magnitude *= 0.3
	elseif Magnitude < 4 then
		Magnitude *= 0.5
	elseif Magnitude < 5 then
		Magnitude *= 2.2
	elseif Magnitude == 5 then
		Magnitude *= 5.5
	else
		Magnitude *= 6.5
	end

	local Amount = PlotExpansionUtils.SmartRound(PlotExpansionConfig.DefaultCostBase * (1 + Magnitude * Magnitude))
	return math.max(1, Amount)
end

-- PLAYER IS OPTIONAL AND ONLY /dev READS IT (v3.8.55).
--
-- Passing it makes the answer per-player, which a plot cost never was before: dev mode quotes FREE
-- for the caller while everyone else on the server pays. Callers that pass nothing get the authored
-- cost, which is the right default for anything asking "what does this tile cost" in the abstract.
--
-- Free is expressed as an EMPTY COST rather than a zero one, because that is the shape
-- FreePlotUnlocks already produces and every consumer downstream - the pad's rows, the deposit
-- ledger, FormatCostText's "FREE", the purchase itself - was written against it.
function PlotExpansionUtils.GetPlotCost(Coords, Player)
	if PlotExpansionConfig.FreePlotUnlocks == true or DevModeConfig.IsPlotFree(Player) then
		return {}
	end

	local Authored = PlotExpansionConfig.PlotCosts[Coords]
	if Authored then
		local Cost = {}
		for MaterialName, Amount in pairs(Authored) do
			Cost[MaterialName] = Amount
		end
		return Cost
	end

	local X, Y = PlotExpansionUtils.ParseCoords(Coords)
	if not X then
		return {}
	end

	-- Coords with no authored cost are free while the rest of the island's economy is undesigned.
	-- The distance formula below is a Timber 2 port whose curve is far too steep for this game's income
	-- rate, so it stays switched off until it is rebuilt rather than quietly pricing outer plots at
	-- thousands of logs.
	if PlotExpansionConfig.FreeUnauthoredPlots == true then
		return {}
	end

	return {
		[PlotExpansionConfig.DefaultCostMaterial] = GetFallbackAmount(X, Y),
	}
end

-- Whether a cost key is paid out of the WALLET rather than out of the inventory.
--
-- Driven off the icon table on purpose: a currency with no icon would render a blank row, so making
-- the icon the definition means a currency can never be added to a cost without art for it.
function PlotExpansionUtils.IsCurrency(Name)
	if typeof(Name) ~= "string" then
		return false
	end

	local Icons = PlotExpansionConfig.CurrencyIcons
	return type(Icons) == "table" and Icons[Name] ~= nil
end

-- The flat cost split into the shape InventoryService.CanAffordCost / PayCost expect.
--
-- Only the final purchase needs this. The deposit path deliberately does NOT use it: PayCost is
-- all-or-nothing, and a fill has to be able to take whatever the player has of one line while they are
-- still short on another.
function PlotExpansionUtils.SplitCost(Cost)
	local Split = { Items = {}, Currencies = {} }

	for Name, Amount in pairs(Cost or {}) do
		if PlotExpansionUtils.IsCurrency(Name) then
			Split.Currencies[Name] = Amount
		else
			Split.Items[Name] = Amount
		end
	end

	return Split
end

function PlotExpansionUtils.FormatCostText(Cost)
	if PlotExpansionConfig.FreePlotUnlocks == true or next(Cost) == nil then
		return "FREE"
	end

	local MaterialNames = {}
	for MaterialName in pairs(Cost) do
		table.insert(MaterialNames, MaterialName)
	end
	table.sort(MaterialNames)

	local Lines = {}
	for _, MaterialName in ipairs(MaterialNames) do
		table.insert(Lines, ValueFormatUtils.AddCommas(Cost[MaterialName]) .. " " .. MaterialName)
	end

	return table.concat(Lines, "\n")
end

return PlotExpansionUtils
