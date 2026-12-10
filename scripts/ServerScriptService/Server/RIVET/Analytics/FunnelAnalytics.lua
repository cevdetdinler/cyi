-- FunnelAnalytics.lua
-- Telemetry wrappers over AnalyticsService.
--
-- GATED BY MasterConfig.Systems.FunnelAnalytics. It used to ignore that flag entirely - no MasterConfig
-- require, no check - so every other system in that table honoured its switch and this one logged
-- whatever it was handed. That went unnoticed only because nothing was calling it; enabling
-- Systems.Purchases turned on PurchaseManager, whose receipt handler logs an economy event per
-- purchase, and the telemetry went out with the analytics flag still reading false.
--
-- The flag is read PER CALL, not captured at require time, so flipping it takes effect without a
-- server restart.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local module = {}

local AnalyticsService
pcall(function()
	AnalyticsService = game:GetService("AnalyticsService")
end)

local EconomySource, EconomySink
pcall(function()
	EconomySource = Enum.AnalyticsEconomyFlowType.Source
	EconomySink = Enum.AnalyticsEconomyFlowType.Sink
end)

local RivetFolder = (script:FindFirstAncestor("Server") or ServerScriptService):WaitForChild("RIVET")
local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local MasterConfig =
	require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("MasterConfig"))

local RoundsFinished = {}

-- The one gate every SENDING path goes through.
--
-- IT NOW COVERS Onboarding's FunnelLogs WRITE TOO (1.13.38), which is a change from the rule below and
-- the reason is worth keeping: that list is not bookkeeping a caller reads, it is the SEND DEDUPE, and
-- writing it while muted permanently suppressed the step it was recording. See Onboarding.
--
-- Still deliberately does NOT cover the RoundsFinished counters. Those really are game state a caller
-- reads back - GetRoundsFinished is a public API - so silencing telemetry must not change them.
local function CanLog()
	return MasterConfig.Systems.FunnelAnalytics == true and AnalyticsService ~= nil
end

-- ONE ONBOARDING STEP, AT MOST ONCE PER PLAYER FOR EVER.
--
-- FunnelLogs IS THE DEDUPE, NOT A LOG, and treating it as bookkeeping was a real bug (1.13.38).
--
-- The name used to be written to the profile BEFORE CanLog was consulted, on the reasoning that muting
-- telemetry should not change game state. But this particular state exists ONLY to answer "have we
-- already sent this one" - so recording it while muted answered YES to a question where the true
-- answer was no, and it answered it FOR EVER, because the list is saved.
--
-- The consequence is silent and permanent. Timberlike ran with Systems.FunnelAnalytics false from the
-- day the tutorial shipped until GAME v3.9.109. Every player who did the tutorial in that window had
-- all sixteen step names banked on their profile without one of them being sent - so the moment the
-- flag went true, those players were the only ones who could never appear in the funnel. A funnel that
-- under-reports exactly the people who have played longest, with nothing logged to say so.
--
-- So the gate comes first now. Nothing is remembered that was not sent.
--
-- THE WRITE STILL HAPPENS BEFORE THE SEND, deliberately: two calls for the same step arriving together
-- would otherwise both pass the find() and both send. Recording first costs a duplicate profile write
-- in the rare case the send itself throws, which is the cheaper of the two mistakes.
function module.Onboarding(Plr, Step, StepName)
	task.spawn(function()
		if not CanLog() then
			return
		end

		local Logs = GameStore.Get(Plr, "FunnelLogs")
		if type(Logs) ~= "table" then Logs = {} end
		if table.find(Logs, StepName) then return end
		table.insert(Logs, StepName)
		GameStore.Set(Plr, "FunnelLogs", Logs)

		pcall(function()
			AnalyticsService:LogOnboardingFunnelStepEvent(Plr, Step, StepName)
		end)
	end)
end

function module.Funnel(Plr, FunnelName, Step, StepName)
	task.spawn(function()
		if CanLog() then
			pcall(function()
				AnalyticsService:LogFunnelStepEvent(Plr, FunnelName, nil, Step, StepName)
			end)
		end
	end)
end

function module.Economy(Plr, FlowType, CurrencyName, Amount, EndingBalance, TransactionType, ItemSKU)
	task.spawn(function()
		if CanLog() then
			pcall(function()
				local EnumFlow = FlowType
				if type(FlowType) == "string" then
					if FlowType == "Source" then
						EnumFlow = EconomySource
					elseif FlowType == "Sink" then
						EnumFlow = EconomySink
					end
				end
				if not EnumFlow then return end
				AnalyticsService:LogEconomyEvent(
					Plr,
					EnumFlow,
					CurrencyName,
					Amount,
					EndingBalance,
					TransactionType,
					ItemSKU or ""
				)
			end)
		end
	end)
end

function module.Custom(Plr, EventName, Value, CustomData)
	task.spawn(function()
		if CanLog() then
			pcall(function()
				AnalyticsService:LogCustomEvent(Plr, EventName, Value or 1, CustomData or {})
			end)
		end
	end)
end

function module.GetRoundsFinished(Plr)
	return RoundsFinished[Plr] or 0
end

function module.IncrementRoundsFinished(Plr)
	RoundsFinished[Plr] = (RoundsFinished[Plr] or 0) + 1
	return RoundsFinished[Plr]
end

function module.ClearPlayer(Plr)
	RoundsFinished[Plr] = nil
end

return module
