-- InventoryStateStore.luau
-- Normalizes and writes the game-specific inventory runtime state saved under GameInventoryState.
--
-- API:
--   InventoryStateStore.Get(Player, Timeout?) -> table
--   InventoryStateStore.TryGet(Player, Timeout?) -> table? / "DataNotReady"
--   InventoryStateStore.Set(Player, State)
--   InventoryStateStore.Ensure(Player) -> table
--   InventoryStateStore.Normalize(State) -> table

local ServerScriptService = game:GetService("ServerScriptService")

local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerRoot:WaitForChild("RIVET")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))

local InventoryStateStore = {}

local function DeepCopy(Value)
	if type(Value) ~= "table" then
		return Value
	end

	local Copy = {}
	for Key, NestedValue in pairs(Value) do
		Copy[Key] = DeepCopy(NestedValue)
	end

	return Copy
end

local function NormalizeEffectState(EffectState)
	local Normalized = type(EffectState) == "table" and DeepCopy(EffectState) or {}
	Normalized.Remaining = math.max(0, tonumber(Normalized.Remaining or EffectState) or 0)
	Normalized.UpdatedAt = tonumber(Normalized.UpdatedAt) or os.time()
	return Normalized
end

local function NormalizeProducerState(ProducerState)
	local Normalized = type(ProducerState) == "table" and DeepCopy(ProducerState) or {}
	Normalized.Progress = math.max(0, tonumber(Normalized.Progress) or 0)
	Normalized.StoredCycles = math.max(0, math.floor(tonumber(Normalized.StoredCycles) or 0))
	Normalized.TotalCycles = math.max(0, math.floor(tonumber(Normalized.TotalCycles) or 0))
	return Normalized
end

function InventoryStateStore.Normalize(State)
	local Normalized = {
		ActiveEffects = {},
		Producers = {},
	}

	if type(State) ~= "table" then
		return Normalized
	end

	if type(State.ActiveEffects) == "table" then
		for EffectId, EffectState in pairs(State.ActiveEffects) do
			if type(EffectId) == "string" then
				local NormalizedEffect = NormalizeEffectState(EffectState)
				if NormalizedEffect.Remaining > 0 then
					Normalized.ActiveEffects[EffectId] = NormalizedEffect
				end
			end
		end
	end

	if type(State.Producers) == "table" then
		for ProducerId, ProducerState in pairs(State.Producers) do
			if type(ProducerId) == "string" then
				Normalized.Producers[ProducerId] = NormalizeProducerState(ProducerState)
			end
		end
	end

	return Normalized
end

function InventoryStateStore.Get(Player, Timeout)
	return InventoryStateStore.Normalize(GameStore.Get(Player, "GameInventoryState", Timeout))
end

function InventoryStateStore.TryGet(Player, Timeout)
	local State = GameStore.Get(Player, "GameInventoryState", Timeout)
	if type(State) ~= "table" then
		return nil, "DataNotReady"
	end

	return InventoryStateStore.Normalize(State)
end

function InventoryStateStore.Set(Player, State)
	GameStore.Set(Player, "GameInventoryState", InventoryStateStore.Normalize(State))
end

function InventoryStateStore.Ensure(Player)
	local State = InventoryStateStore.TryGet(Player, 0)
	if not State then
		return nil
	end

	InventoryStateStore.Set(Player, State)
	return State
end

return InventoryStateStore
