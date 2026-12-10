-- ProducerService.luau
-- Generic online-only passive producer runtime for future plots/workers/stations.
--
-- API:
--   ProducerService.Start()
--   ProducerService.EnsureProducer(Player, ProducerId) -> boolean, resultOrError
--   ProducerService.GetProducerState(Player, ProducerId) -> stateCopy?
--   ProducerService.Claim(Player, ProducerId) -> boolean, resultOrError
--
-- A producer's Rewards may declare MinAmount/MaxAmount instead of a fixed Amount. The range is
-- rolled per cycle on the server - see ResolveRewardAmount.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")

local GameInventoryConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Inventory"):WaitForChild("GameInventoryConfig"))
local InventoryService = require(script.Parent:WaitForChild("InventoryService"))
local InventoryStateStore = require(script.Parent:WaitForChild("InventoryStateStore"))

local ProducerService = {}

local IsStarted = false
local TickThread = nil

-- One generator for the whole service. Random.new() seeds from the clock, so making a fresh one per
-- roll would hand consecutive claims in the same second the same number.
local Rng = Random.new()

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

local function BuildResponse(Ok, ResultOrError)
	if Ok then
		return {
			Ok = true,
			Rewards = ResultOrError,
		}
	end

	return {
		Ok = false,
		Error = tostring(ResultOrError or "Failed"),
	}
end

local function GetProducerDefinition(ProducerId)
	if type(ProducerId) ~= "string" or ProducerId == "" then
		return nil
	end

	return GameInventoryConfig.Producers[ProducerId]
end

local function GetMode(ProducerDefinition)
	if ProducerDefinition.Mode == "Auto" then
		return "Auto"
	end

	return "Manual"
end

-- Resolves a reward's amount, rolling it when the definition gives a RANGE.
--
-- A reward may declare either a fixed Amount or MinAmount/MaxAmount. The range is rolled HERE, on
-- the server, per cycle - so ten banked cycles pay ten independent rolls rather than one number ten
-- times, and a client has no say in any of it.
--
-- The rolled value replaces Amount and the range keys are stripped, so what leaves this function is
-- an ordinary fixed reward and nothing downstream needs to know ranges exist.
local function ResolveRewardAmount(Reward)
	local Min = tonumber(Reward.MinAmount)
	local Max = tonumber(Reward.MaxAmount)
	if not Min and not Max then
		return Reward
	end

	-- Either bound alone is treated as both, so a half-written entry pays a sane fixed amount
	-- instead of rolling against a nil.
	Min = math.floor(Min or Max)
	Max = math.floor(Max or Min)
	if Max < Min then
		Min, Max = Max, Min
	end

	Reward.Amount = Rng:NextInteger(Min, Max)
	Reward.MinAmount = nil
	Reward.MaxAmount = nil
	return Reward
end

local function BuildCycleRewards(ProducerDefinition, Cycles)
	local Rewards = {}
	local CycleCount = math.max(0, math.floor(tonumber(Cycles) or 0))

	for _ = 1, CycleCount do
		for _, Reward in ipairs(ProducerDefinition.Rewards or {}) do
			-- Copied FIRST, then rolled: writing Amount onto the definition's own table would burn
			-- the range into the config for the rest of the session.
			table.insert(Rewards, ResolveRewardAmount(DeepCopy(Reward)))
		end
	end

	return Rewards
end

local function EnsureDefaultProducers(Player)
	InventoryStateStore.Ensure(Player)

	for _, ProducerId in ipairs(GameInventoryConfig.DefaultUnlockedProducers or {}) do
		ProducerService.EnsureProducer(Player, ProducerId)
	end
end

local function TickManualProducer(ProducerState, ProducerDefinition, CompletedCycles)
	local Capacity = math.max(0, math.floor(tonumber(ProducerDefinition.Capacity) or 0))
	if Capacity <= 0 then
		Capacity = math.huge
	end

	local Room = Capacity - ProducerState.StoredCycles
	if Room <= 0 then
		ProducerState.Progress = 0
		return false
	end

	local AddedCycles = math.min(CompletedCycles, Room)
	if AddedCycles <= 0 then
		return false
	end

	ProducerState.StoredCycles += AddedCycles
	ProducerState.TotalCycles += AddedCycles

	if AddedCycles < CompletedCycles then
		ProducerState.Progress = 0
	end

	return true
end

local function TickAutoProducer(Player, ProducerState, ProducerDefinition, CompletedCycles)
	local Rewards = BuildCycleRewards(ProducerDefinition, CompletedCycles)
	if #Rewards <= 0 then
		ProducerState.TotalCycles += CompletedCycles
		return true
	end

	local Granted, Result = InventoryService.GrantRewards(Player, Rewards, "Producer")
	if not Granted then
		ProducerState.Progress = 0
		return false, Result
	end

	ProducerState.TotalCycles += CompletedCycles
	return true
end

-- How fast a producer runs for this player (1 = normal). Enchantments whose Effect names a Producer and a
-- ProducerSpeedMultiplier speed that producer up while equipped - Busy Bee -> BeeHiveProducer x2. Resolved
-- lazily so this module never depends on the shop services loading first.
function ProducerService.GetSpeedMultiplier(Player, ProducerId)
	local Speed = 1
	pcall(function()
		local Server = game:GetService("ServerScriptService"):FindFirstChild("Server")
		local Module = Server and Server.GAME:FindFirstChild("Shop") and Server.GAME.Shop:FindFirstChild("EnchantmentService")
		if not Module then
			return
		end
		local Effect = require(Module).GetEffect(Player, "BusyBee")
		if Effect and Effect.Producer == ProducerId then
			Speed = math.max(1, tonumber(Effect.ProducerSpeedMultiplier) or 1)
		end
	end)
	return Speed
end

local function StepPlayer(Player, Delta)
	local State = InventoryStateStore.TryGet(Player, 0)
	if not State then
		return
	end

	local Changed = false

	for ProducerId, ProducerState in pairs(State.Producers) do
		local ProducerDefinition = GetProducerDefinition(ProducerId)
		if not ProducerDefinition then
			continue
		end

		local Interval = math.max(1, tonumber(ProducerDefinition.Interval) or 1)

		-- A FULL manual producer stops accumulating entirely.
		--
		-- It used to keep counting while there was no room: Progress climbed to a whole cycle,
		-- TickManualProducer found the store full and reset it to zero, and it started over. Whatever
		-- had accumulated at the moment of a claim then carried straight across, so leaving a full
		-- producer alone for one interval made the NEXT claim arrive instantly - exactly the banking
		-- Capacity exists to prevent. MEASURED on the Bee Hive: a claim taken shortly after the bar
		-- filled started the next bar at 32 percent.
		--
		-- Freezing instead means a claim always starts a fresh, whole cycle. Progress is ~0 when a
		-- cycle banks (TickManualProducer has just subtracted it), so nothing is lost by holding it.
		if GetMode(ProducerDefinition) == "Manual" then
			local Capacity = math.max(0, math.floor(tonumber(ProducerDefinition.Capacity) or 0))
			if Capacity > 0 and ProducerState.StoredCycles >= Capacity then
				continue
			end
		end

		-- SPEED (v3.9.300): a producer can run faster for one player - Busy Bee doubles the Bee Hive.
		ProducerState.Progress += Delta * ProducerService.GetSpeedMultiplier(Player, ProducerId)

		local CompletedCycles = math.floor(ProducerState.Progress / Interval)
		if CompletedCycles <= 0 then
			Changed = true
			continue
		end

		ProducerState.Progress -= CompletedCycles * Interval

		if GetMode(ProducerDefinition) == "Auto" then
			TickAutoProducer(Player, ProducerState, ProducerDefinition, CompletedCycles)
			Changed = true
		else
			Changed = TickManualProducer(ProducerState, ProducerDefinition, CompletedCycles) or Changed
		end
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

function ProducerService.EnsureProducer(Player, ProducerId)
	if not GetProducerDefinition(ProducerId) then
		return false, "InvalidProducer"
	end

	local State, StateError = InventoryStateStore.TryGet(Player, 10)
	if not State then
		return false, StateError
	end

	if not State.Producers[ProducerId] then
		State.Producers[ProducerId] = {
			Progress = 0,
			StoredCycles = 0,
			TotalCycles = 0,
		}
		InventoryStateStore.Set(Player, State)
	end

	return true, DeepCopy(State.Producers[ProducerId])
end

-- A READ of a producer's progress, for anything that draws it.
--
-- Separate from EnsureProducer, which creates state and takes a ten second wait on the profile.
-- This is called on a push loop and must never block or write: it returns nil rather than waiting
-- if the profile is not loaded yet, and the caller simply draws nothing that tick.
--
-- Copied out, so a caller cannot advance someone's bar by editing what it was handed.
function ProducerService.GetProducerState(Player, ProducerId)
	if not GetProducerDefinition(ProducerId) then
		return nil
	end

	local State = InventoryStateStore.TryGet(Player, 0)
	local ProducerState = State and State.Producers[ProducerId]
	if not ProducerState then
		return nil
	end

	return DeepCopy(ProducerState)
end

function ProducerService.Claim(Player, ProducerId)
	local ProducerDefinition = GetProducerDefinition(ProducerId)
	if not ProducerDefinition then
		return false, "InvalidProducer"
	end
	if GetMode(ProducerDefinition) ~= "Manual" then
		return false, "ProducerNotManual"
	end

	local State, StateError = InventoryStateStore.TryGet(Player, 10)
	if not State then
		return false, StateError
	end

	local ProducerState = State.Producers[ProducerId]
	if not ProducerState then
		return false, "ProducerNotUnlocked"
	end

	local StoredCycles = math.max(0, math.floor(tonumber(ProducerState.StoredCycles) or 0))
	if StoredCycles <= 0 then
		return false, "NothingToClaim"
	end

	local Rewards = BuildCycleRewards(ProducerDefinition, StoredCycles)
	local Granted, Result = InventoryService.GrantRewards(Player, Rewards, "ProducerClaim")
	if not Granted then
		return false, Result
	end

	ProducerState.StoredCycles = 0
	State.Producers[ProducerId] = ProducerState
	InventoryStateStore.Set(Player, State)

	return true, {
		ProducerId = ProducerId,
		Cycles = StoredCycles,
		Rewards = Result,
	}
end

function ProducerService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	Players.PlayerAdded:Connect(EnsureDefaultProducers)
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(EnsureDefaultProducers, Player)
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local GameCommunication = Communication:WaitForChild("GAME")
	local InventoryFolder = GameCommunication:WaitForChild("Inventory")
	local ClaimProducerRemote = InventoryFolder:WaitForChild("ClaimProducer", 10)

	if ClaimProducerRemote and ClaimProducerRemote:IsA("RemoteFunction") then
		ClaimProducerRemote.OnServerInvoke = function(Player, ProducerId)
			return BuildResponse(ProducerService.Claim(Player, ProducerId))
		end
	end

	StartTickLoop()
end

return ProducerService
