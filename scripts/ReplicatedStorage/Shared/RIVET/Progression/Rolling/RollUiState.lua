-- RollUiState.luau
-- Small Vide-backed client state store for RIVET roll UI.
--
-- API:
--   RollUiState.RollResults, RollUiState.RollTable, RollUiState.Rolling, RollUiState.StatusText sources
--   RollUiState.Actions.SetRollResponse(Response)
--   RollUiState.Actions.SetRolling(IsRolling)
--   RollUiState.Actions.SetStatus(Text)

local Vide = require(script.Parent.Parent.Parent:WaitForChild("Vendor"):WaitForChild("Vide"))

local RollUiState = {}

RollUiState.RollResults = Vide.source({})
RollUiState.RollTable = Vide.source(nil)
RollUiState.Rolling = Vide.source(false)
RollUiState.StatusText = Vide.source("")
RollUiState.LastReward = Vide.source(0)

RollUiState.Actions = {}

function RollUiState.Actions.SetRollResponse(Response)
	local Results = type(Response) == "table" and Response.Results or {}
	local RollTable = type(Response) == "table" and Response.RollTable or nil
	local Awarded = type(Response) == "table" and tonumber(Response.AwardedRollCurrency) or 0

	Vide.batch(function()
		RollUiState.RollResults(Results)
		RollUiState.RollTable(RollTable)
		RollUiState.LastReward(Awarded or 0)
	end)
end

function RollUiState.Actions.SetRolling(IsRolling)
	RollUiState.Rolling(IsRolling == true)
end

function RollUiState.Actions.SetStatus(Text)
	RollUiState.StatusText(type(Text) == "string" and Text or "")
end

return RollUiState
