-- TimedEffectService.luau
-- Server-authoritative online-only timed effect runtime.
--
-- API:
--   TimedEffectService.Start()
--   TimedEffectService.Apply(Player, EffectId, Duration?) -> boolean, resultOrError
--   TimedEffectService.Has(Player, EffectId) -> boolean
--   TimedEffectService.GetMultiplier(Player, StatName) -> number

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")

local GameInventoryConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Inventory"):WaitForChild("GameInventoryConfig"))
local InventoryStateStore = require(script.Parent:WaitForChild("InventoryStateStore"))

local TimedEffectService = {}

local IsStarted = false
local TickThread = nil

-- GardenService, resolved lazily to avoid a load-time cycle.
local CachedGardenService = nil

local function GetGardenService()
	if CachedGardenService == nil then
		local GameFolder = script:FindFirstAncestor("GAME")
		local Module = GameFolder and GameFolder:FindFirstChild("Garden")
		Module = Module and Module:FindFirstChild("GardenService")
		CachedGardenService = Module and require(Module) or false
	end
	return CachedGardenService or nil
end

local function GetEffectDefinition(EffectId)
	if type(EffectId) ~= "string" or EffectId == "" then
		return nil
	end

	return GameInventoryConfig.Effects[EffectId]
end

local function StepPlayer(Player, Delta)
	local State = InventoryStateStore.TryGet(Player, 0)
	if not State then
		return
	end

	local Changed = false

	for EffectId, EffectState in pairs(State.ActiveEffects) do
		local Remaining = math.max(0, (tonumber(EffectState.Remaining) or 0) - Delta)
		if Remaining <= 0 then
			State.ActiveEffects[EffectId] = nil
		else
			EffectState.Remaining = Remaining
			EffectState.UpdatedAt = os.time()
		end
		Changed = true
	end

	if Changed then
		InventoryStateStore.Set(Player, State)
	end
end

local function StartTickLoop()
	if TickThread then
		return
	end

	TickThread = task.spawn(function()
		while IsStarted do
			local Delta = task.wait(1)
			for _, Player in ipairs(Players:GetPlayers()) do
				StepPlayer(Player, Delta)
			end
		end
	end)
end

function TimedEffectService.Apply(Player, EffectId, Duration)
	local EffectDefinition = GetEffectDefinition(EffectId)
	if not EffectDefinition then
		return false, "InvalidEffect"
	end

	local DurationToAdd = tonumber(Duration) or tonumber(EffectDefinition.Duration) or 0
	DurationToAdd = math.floor(DurationToAdd)
	if DurationToAdd <= 0 then
		return false, "InvalidDuration"
	end

	local MaxDuration = tonumber(GameInventoryConfig.MaxActiveEffectDuration) or (24 * 60 * 60)
	local State, StateError = InventoryStateStore.TryGet(Player, 10)
	if not State then
		return false, StateError
	end

	local CurrentEffect = State.ActiveEffects[EffectId] or {}
	local NewRemaining = math.min((tonumber(CurrentEffect.Remaining) or 0) + DurationToAdd, MaxDuration)

	CurrentEffect.Remaining = NewRemaining
	CurrentEffect.UpdatedAt = os.time()
	State.ActiveEffects[EffectId] = CurrentEffect
	InventoryStateStore.Set(Player, State)

	-- GARDEN GROWTH has to be handed to GardenService, not just left in the modifier table.
	--
	-- Crop growth is wall-clock and runs while offline, so it is credited as a WINDOW over the stretch
	-- it covers rather than read at a moment - GetMultiplier cannot express that. PowerService does
	-- exactly this for the Watering Can; an Effect that boosts growth has to do the same or the
	-- modifier is read by nobody.
	local GrowthMultiplier = tonumber((EffectDefinition.Modifiers or {}).GardenGrowthMultiplier)
	if GrowthMultiplier and GrowthMultiplier > 1 then
		local Garden = GetGardenService()
		if Garden and Garden.AddGrowthBoost then
			Garden.AddGrowthBoost(Player, DurationToAdd, GrowthMultiplier)
		else
			warn("TimedEffectService: GardenService.AddGrowthBoost unavailable, growth boost not applied")
		end
	end

	return true, {
		Type = "Effect",
		Name = EffectId,
		Duration = DurationToAdd,
		Remaining = NewRemaining,
	}
end

function TimedEffectService.Has(Player, EffectId)
	local State = InventoryStateStore.Get(Player, 0)
	local EffectState = State.ActiveEffects[EffectId]
	return type(EffectState) == "table" and (tonumber(EffectState.Remaining) or 0) > 0
end

function TimedEffectService.GetMultiplier(Player, StatName)
	if type(StatName) ~= "string" or StatName == "" then
		return 1
	end

	local State = InventoryStateStore.Get(Player, 0)
	local Multiplier = 1

	for EffectId, EffectState in pairs(State.ActiveEffects) do
		if (tonumber(EffectState.Remaining) or 0) > 0 then
			local EffectDefinition = GetEffectDefinition(EffectId)
			local Modifiers = EffectDefinition and EffectDefinition.Modifiers
			local Modifier = type(Modifiers) == "table" and Modifiers[StatName] or nil

			if type(Modifier) == "number" then
				Multiplier *= Modifier
			elseif type(Modifier) == "table" and type(Modifier.Multiplier) == "number" then
				Multiplier *= Modifier.Multiplier
			end
		end
	end

	return Multiplier
end

function TimedEffectService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	Players.PlayerAdded:Connect(function(Player)
		InventoryStateStore.Ensure(Player)
	end)

	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(InventoryStateStore.Ensure, Player)
	end

	StartTickLoop()
end

return TimedEffectService
