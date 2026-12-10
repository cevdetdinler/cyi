-- TutorialService.luau
-- Owns how far through the tutorial a player is, and who is shown it at all.
--
-- THE CLIENT WALKS THE STEPS, THE SERVER KEEPS THE PLACE. TutorialController decides when a step is
-- done - it is the half that can see the menus - and reports it here. This file is the only thing
-- that writes TutorialStep.
--
-- NO REWARD, WHICH IS WHY THIS CAN BE SIMPLE. There is nothing to be gained by lying about progress:
-- an exploiter who fires Advance fifteen times skips their own onboarding and receives nothing. The
-- moment a reward is attached to completion, this has to verify each step itself rather than trust
-- the client - see INTEGRATION notes in the tutorial plan.
--
-- THIS WAS BRIEFLY UNTRUE, IN v3.9.117, AND IT IS WORTH KNOWING WHY IT IS TRUE AGAIN. That version paid
-- the price of a Walk Speed level as the BuyUpgrade step began, so the player could afford the thing the
-- tutorial was telling them to buy. It needed monotonic-step and Advance-only guards to stop the payout
-- being farmed, and it turned the sentence above into a budget rather than a zero.
--
-- v3.9.118 moved the money to PlayerDataTemplate instead - a new player simply STARTS with 100 - at
-- Marc's suggestion, on the grounds that it "will also prevent the exploitation issue". It does: cash
-- handed over by the profile template before anyone can claim anything cannot be claimed twice, and this
-- file is back to being worth nothing to lie to.
--
-- API:
--   TutorialService.Start()
--   TutorialService.GetStep(Player) -> number
--   TutorialService.SetStep(Player, Index, Reason)
--   TutorialService.Finish(Player, Reason)
--   TutorialService.IsInTutorial(Player) -> boolean      -- cheap, never yields
--   TutorialService.OnFinished(Callback)                 -- fired when a player leaves onboarding
--   TutorialService.ResetPlayer(Player)                  -- after /reset-data: run it again

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerRoot:WaitForChild("RIVET")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
-- Awards the tutorial badge. Its own cache and UserHasBadgeAsync check make repeat calls free.
local BadgeManager = require(RivetFolder:WaitForChild("Progression"):WaitForChild("BadgeManager"))
local TutorialConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("TutorialConfig"))

-- Analytics is resolved lazily and never allowed to be fatal: onboarding must not fail to start
-- because a reporting module moved.
local CachedFunnel = nil

local function GetFunnel()
	if CachedFunnel == nil then
		local Analytics = RivetFolder:FindFirstChild("Analytics")
		local Module = Analytics and Analytics:FindFirstChild("FunnelAnalytics")
		CachedFunnel = Module and require(Module) or false
	end
	return CachedFunnel or nil
end

-- STARTER LOGS FOR THE SAWMILL STEP (v3.9.398) [funnel: MakePlanks lost 2.91%, the biggest tutorial drop].
--
-- ChopTree asks for EXACTLY the Sawmill's price (10 Logs), so the Sawmill takes nearly every log the
-- player holds and MakePlanks opens with 0-2 of them - and PROCESS with no logs does nothing at all
-- (ProcessingService returns on Held <= 0), with nothing saying to go chop more. Whoever finishes
-- BuySawmill is topped UP to TutorialConfig.SawmillLogTopUp, never down and never twice: SetStep is
-- monotonic, so this runs once per profile at most. Resolved lazily, like every cross-service call.
local function TopUpLogsForSawmill(Player)
	local Target = math.floor(tonumber(TutorialConfig.SawmillLogTopUp) or 0)
	if Target <= 0 then
		return
	end
	pcall(function()
		local Module = script:FindFirstAncestor("GAME").Inventory:FindFirstChild("InventoryService")
		local Inventory = Module and require(Module)
		if not Inventory then
			return
		end
		local Held = tonumber(Inventory.GetAmount(Player, "Logs")) or 0
		if Held < Target then
			Inventory.GrantItem(Player, "Logs", Target - Held, { Source = "Tutorial" })
		end
	end)
end

local TutorialService = {}

local IsStarted = false
local BeginRemote = nil

-- ONE PLACE THAT TALKS TO THE FUNNEL [v3.9.109].
--
-- Never fatal and never blocking: onboarding must not fail because a reporting module moved or because
-- AnalyticsService is having a bad day. FunnelAnalytics already spawns and pcalls internally; this is
-- the belt to that pair of braces.
--
-- THE DEDUPE LIVES IN FunnelAnalytics, keyed on the NAME, and it writes to the profile - so calling
-- this twice for the same player and step is free and correct, which is what lets the join step be
-- fired from two different branches below without counting anyone twice.
local function ReportFunnelStep(Player, Number, Name)
	local Funnel = GetFunnel()
	if not (Funnel and Funnel.Onboarding) then
		return
	end

	pcall(Funnel.Onboarding, Player, Number, Name)
end

-- THE TUTORIAL BADGE. Never fatal: a badge service hiccup must not interrupt onboarding, and
-- BadgeManager already spawns and pcalls - this only guards against the id being unset.
local function AwardTutorialBadge(Player)
	local BadgeId = tonumber(TutorialConfig.CompletionBadgeId)
	if not BadgeId or BadgeId <= 0 then
		return
	end
	pcall(BadgeManager.Give, Player, BadgeId)
end

-- STEP 2, AND EVERYTHING PAST THE TUTORIAL [v3.9.121].
--
-- Both live here rather than in the services that own the underlying events, and that is deliberate:
-- this file already owns every other rung of the funnel, so the whole ladder is readable in one place
-- and a new milestone is a config entry rather than an edit somewhere else.

-- Whether a milestone's condition is met, reported at most once per player thanks to FunnelAnalytics'
-- own name-keyed dedupe - so calling this repeatedly costs nothing.
--
-- GATED ON THE TUTORIAL (v3.9.577): see TutorialConfig.MilestonesAfterStepId.
local function MilestoneGateIndex()
	local AfterId = TutorialConfig.MilestonesAfterStepId
	return type(AfterId) == "string" and TutorialConfig.IndexOf(AfterId) or nil
end

local function EvaluateMilestone(Player, Entry, Value)
	if type(Entry) ~= "table" or type(Entry.Reached) ~= "function" then
		return
	end

	local Gate = MilestoneGateIndex()
	if Gate and TutorialService.GetStep(Player) < Gate then
		return
	end

	local Ok, Reached = pcall(Entry.Reached, Value)
	if Ok and Reached == true then
		ReportFunnelStep(Player, Entry.Step, Entry.Name)
	end
end

-- Every milestone once, read fresh. For the moment the gate opens: BindToUpdate only fires on a WRITE, so one
-- reached during the tutorial would otherwise wait for its key to change again.
local function EvaluateAllMilestones(Player)
	for _, Entry in ipairs(TutorialConfig.FunnelMilestones or {}) do
		if type(Entry.Key) == "string" then
			EvaluateMilestone(Player, Entry, GameStore.Get(Player, Entry.Key, 10))
		end
	end
end

-- WATCHED, NOT CALLED. RivetStore.Set fires a per-key signal on every write, so binding to the key a
-- milestone lives in catches it wherever in the game it was written - no cross-service call sites, and
-- a milestone added to the config later needs no code at all.
--
-- EVALUATED ONCE ON JOIN AS WELL, because BindToUpdate only fires on a WRITE: a player who already has
-- an Axe 2 from a previous session would otherwise never register unless they happened to upgrade
-- again. The dedupe makes the double check free.
local function WatchMilestones(Player)
	local List = TutorialConfig.FunnelMilestones
	if type(List) ~= "table" then
		return
	end

	for _, Entry in ipairs(List) do
		if type(Entry.Key) == "string" then
			EvaluateMilestone(Player, Entry, GameStore.Get(Player, Entry.Key, 10))

			-- The signal is owned by RivetStore and destroyed in ClearPlayer, so this connection dies
			-- with the player rather than needing to be tracked here.
			local Ok, Signal = pcall(GameStore.BindToUpdate, Player, Entry.Key)
			if Ok and Signal then
				Signal:Connect(function(Value)
					EvaluateMilestone(Player, Entry, Value)
				end)
			end
		end
	end
end

local function ReportFunnelEvent(Player, Name, Value)
	local Funnel = GetFunnel()
	if not (Funnel and Funnel.Custom) then
		return
	end

	pcall(Funnel.Custom, Player, Name, Value)
end

-- Player -> true while they are still being walked through onboarding (Marc: no events during it).
--
-- CACHED IN MEMORY RATHER THAN READ FROM THE STORE, and that is the whole reason this table exists.
-- IsInTutorial is called from MeteorEventService's drop loop - every player, every few seconds,
-- forever - and GetStep goes through GameStore with a ten second timeout. A call that can yield has
-- no business in a loop at that rate. Written by the three places that can change the answer, read
-- everywhere else.
local InTutorial = {}

-- WHEN each player's flag was raised, for the safety timeout in IsInTutorial.
local InTutorialSince = {}

-- STEP 4: THE FIRST LOG [v3.9.220]. Below InTutorial on purpose - it reads it.
--
-- Watched on Inventory like the milestones, but NOT one of them: milestones fire for anyone, and this
-- rung sits between Joined and ChopTree, so a veteran holding logs would land on it without ever being
-- on the ladder. Gated on the in-tutorial flag instead, read at the moment of the write - which also
-- means it is only checked on a write, never on join, since nobody already holding logs is new.
local function WatchFirstLog(Player)
	local Item = TutorialConfig.FunnelFirstLogItem or "Logs"

	local Ok, Signal = pcall(GameStore.BindToUpdate, Player, "Inventory")
	if not (Ok and Signal) then
		return
	end

	local Connection
	Connection = Signal:Connect(function(Value)
		if not InTutorial[Player] then
			return
		end
		local Generic = type(Value) == "table" and Value.Generic
		if type(Generic) == "table" and (tonumber(Generic[Item]) or 0) >= 1 then
			-- Done with for this session: the dedupe would make repeats free, but there is no reason to
			-- keep inspecting every inventory write for the rest of it.
			Connection:Disconnect()
			ReportFunnelStep(Player, TutorialConfig.FunnelFirstLogStepNumber or 4,
				TutorialConfig.FunnelFirstLogStepName or "First log")
		end
	end)
end

-- Run when a player stops being in the tutorial. The event services use it to let somebody who
-- finishes or skips PART WAY THROUGH AN OPEN WINDOW join that window immediately, rather than
-- standing on a finished tutorial waiting up to an hour for the next one.
local FinishedCallbacks = {}

-- FORWARD DECLARED. IsInTutorial's safety timeout calls this, and it is defined below - a plain
-- `local function` there would be out of scope at that call site and resolve to a nil global, so the
-- timeout would error the first time it ever fired rather than the first time it was tested.
local MarkLeftTutorial

-- A SAFETY TIMEOUT, because this flag gates a player's whole event experience [v3.9.99].
--
-- The client is what ENDS a tutorial - it walks the steps and fires Skip or Advance. So any state
-- where the server thinks a player is mid-tutorial and the client is not running one leaves the flag
-- raised forever: no meteor showers, no magic tree, no event UI, for the rest of the session and
-- every session after it.
--
-- That is not hypothetical. v3.9.98 made the client REFUSE to run when TutorialStep has not
-- replicated - the right call on its own - but the server reads the store directly and may well have
-- decided the player IS mid-tutorial. The two can disagree, and the player pays.
--
-- So the flag expires. The client's own give-up (TutorialConfig.MaxRunSeconds) normally fires first
-- and ends things properly through Skip; this only catches the cases where the client never started,
-- or died, or disagreed.
function TutorialService.IsInTutorial(Player)
	if InTutorial[Player] ~= true then
		return false
	end

	local Limit = tonumber(TutorialConfig.SuppressionMaxSeconds)
	local Since = InTutorialSince[Player]
	if Limit and Limit > 0 and Since and (os.clock() - Since) > Limit then
		warn(("[TutorialService] %s has been flagged in-tutorial for over %d seconds with nothing "
			.. "finishing it - releasing their events"):format(Player.Name, math.floor(Limit)))
		MarkLeftTutorial(Player)
		return false
	end

	return true
end

function TutorialService.OnFinished(Callback)
	if type(Callback) == "function" then
		FinishedCallbacks[#FinishedCallbacks + 1] = Callback
	end
end

-- pcall'd individually: one event service erroring must not stop the others being told.
function MarkLeftTutorial(Player)
	if not InTutorial[Player] then
		return
	end
	InTutorial[Player] = nil
	InTutorialSince[Player] = nil
	for _, Callback in ipairs(FinishedCallbacks) do
		task.spawn(function()
			local Ok, Err = pcall(Callback, Player)
			if not Ok then
				warn("[TutorialService] OnFinished callback errored: " .. tostring(Err))
			end
		end)
	end
end

-- A READ THAT CAN SAY "I DO NOT KNOW" [v3.9.99].
--
-- GameStore.Get returns nil when the profile has not loaded inside its timeout, and every caller here
-- used to collapse that to 0 with `or 0`. Nil and zero mean OPPOSITE things: zero is a brand new
-- player who should be shown the tutorial, nil is a profile that has not answered yet and might belong
-- to anybody. The client had exactly this bug (v3.9.98) and it hid the event HUD from finished
-- players; this is its server-side twin, and it is worse, because GateOnJoin WRITES to the profile on
-- the strength of it.
local function ReadNumber(Player, Key)
	local Value = GameStore.Get(Player, Key, 10)
	if Value == nil then
		return nil
	end
	return tonumber(Value)
end

-- Kept returning a NUMBER for its existing callers - SetStep compares against it and wants an integer.
-- The nil-aware read above is for decisions, this is for arithmetic.
function TutorialService.GetStep(Player)
	return ReadNumber(Player, TutorialConfig.DataKey) or 0
end

-- The one place TutorialStep is written.
--
-- MONOTONIC. Only ever moves forward, so a late packet from a step the player already passed cannot
-- drag them backwards into repeating it.
function TutorialService.SetStep(Player, Index, Reason)
	local Wanted = math.floor(tonumber(Index) or 0)
	local Total = TutorialConfig.StepCount()
	Wanted = math.clamp(Wanted, 0, Total)

	local Current = TutorialService.GetStep(Player)
	if Wanted <= Current then
		return false
	end

	GameStore.Set(Player, TutorialConfig.DataKey, Wanted)

	-- The milestone gate has just opened (v3.9.577).
	local Gate = MilestoneGateIndex()
	if Gate and Current < Gate and Wanted >= Gate then
		task.spawn(EvaluateAllMilestones, Player)
	end

	if Wanted >= Total then
		MarkLeftTutorial(Player)

		-- THE BADGE, on finishing the tutorial by playing through it.
		--
		-- Not for "ExistingPlayer" - that is a veteran marked finished because their profile predates
		-- the tutorial, and they are covered by the join check below instead. Skipping DOES earn it,
		-- because a player who skipped before this update is indistinguishable from one who finished
		-- (both are just a saved step at the end) and so gets it retroactively; treating skips
		-- differently from now on would reward the same act differently depending on the date.
		if Reason ~= "ExistingPlayer" then
			AwardTutorialBadge(Player)
		end
	end


	-- Reported per step, so the drop-off is visible in Roblox's own onboarding funnel rather than
	-- having to be inferred from retention.
	--
	-- NUMBERED FROM THE JOIN [v3.9.109]: step 1 is arriving, so tutorial step N reports as N + 1. See
	-- the funnel block in TutorialConfig.
	--
	-- TWO REASONS NEVER REACH THE FUNNEL, and both of them used to, and both reported the OPPOSITE of
	-- what happened:
	--
	--   "ExistingPlayer"  a veteran auto-finished on join by the gate below. They never saw a step.
	--                     This logged them as having completed the LAST one - so every returning
	--                     player inflated the completion rate of a tutorial they were never shown.
	--
	--   "Skipped"         jumps TutorialStep straight to the end, which logged as reaching the final
	--                     step. Skippers counted as completions. It goes out as its own event instead,
	--                     carrying the step they actually bailed on.
	--
	-- What is left is genuine forward progress, which is the only thing a funnel should contain.
	if Reason == "Skipped" then
		ReportFunnelEvent(Player, TutorialConfig.FunnelSkipEventName or "TutorialSkipped", Current)
	elseif Reason ~= "ExistingPlayer" then
		local Step = TutorialConfig.GetStep(Wanted)
		local Id = Step and Step.Id or tostring(Reason or "Step")

		if Id == "BuySawmill" then
			TopUpLogsForSawmill(Player)
		end

		-- SOME STEPS DELIBERATELY DO NOT REPORT (v3.9.170). MineStone and AxeStation each measure the
		-- same act as a milestone further down, and firing both put the same moment on the ladder twice.
		-- See TutorialConfig.FunnelSkipSteps.
		if TutorialConfig.StepLogsFunnel == nil or TutorialConfig.StepLogsFunnel(Id) then
			ReportFunnelStep(Player, TutorialConfig.FunnelStepNumber(Wanted), Id)
		end

		-- FINISHING IS ITS OWN RUNG, rather than being inferred from the last step's count. Fired
		-- alongside that step rather than instead of it, so the ladder reads straight through.
		if Wanted >= TutorialConfig.StepCount() then
			ReportFunnelStep(
				Player,
				TutorialConfig.FunnelCompleteNumber and TutorialConfig.FunnelCompleteNumber() or 14,
				TutorialConfig.FunnelCompleteStepName or "Tutorial Complete"
			)
		end
	end

	return true
end

function TutorialService.Finish(Player, Reason)
	return TutorialService.SetStep(Player, TutorialConfig.StepCount(), Reason or "Finished")
end

-- TESTING ONLY - flips the in-memory flag WITHOUT touching the saved step.
--
-- Needed because "no events during the tutorial" is otherwise untestable on any profile that has
-- already finished: TutorialStep is deliberately monotonic, so there is no supported way back into
-- the tutorial, and a developer would have to wipe their save to check the gate works.
--
-- SAFE TO EXPOSE. The only thing this can do is stop a player's OWN events reaching them - there is
-- no reward attached to onboarding, so the worst an exploiter achieves is a quieter game. It is still
-- behind TutorialDebugService's allow list, in line with every other debug command here.
-- AFTER /reset-data, PUT THEM BACK AT STEP ONE (Marc).
--
-- The wipe alone is not enough, and ResetDataService's own step 5 says why in general terms: wiping
-- the SAVE does not touch anything that MIRRORED it or anything already RUNNING. Here it is both.
--
--   the saved step   IS reset by the wipe - TutorialStep is in the template, so it goes back to 0
--   the SERVER flag  is session state. They finished, so InTutorial was nil and stayed nil.
--   the CLIENT       decided once, at startup, that it had nothing to run. Nothing re-asks.
--
-- So without this a reset player gets a brand new island, a saved step of 0, and no tutorial - and
-- the one command whose entire purpose is to reproduce a new player's experience would be the one
-- that could not reproduce the first thing a new player sees.
function TutorialService.ResetPlayer(Player)
	if TutorialConfig.Enabled == false then
		return false
	end

	-- RE-STAMPED, because the wipe cleared it. Without this a reset player who leaves and rejoins hits
	-- test 3 above with a playtime the reset did not zero for long, and is marked finished - the exact
	-- bug this version fixes, re-entered through the back door.
	GameStore.Set(Player, "TutorialStarted", true)
	InTutorial[Player] = true
	InTutorialSince[Player] = os.clock()

	if BeginRemote and Player.Parent then
		BeginRemote:FireClient(Player)
	end

	return true
end

function TutorialService.DebugSetInTutorial(Player, Value)
	if Value then
		InTutorial[Player] = true
		InTutorialSince[Player] = os.clock()
	else
		-- Through MarkLeftTutorial so the event services re-sync immediately, exactly as they would
		-- for a player who really did finish.
		MarkLeftTutorial(Player)
	end
	return true
end

-- NEW PLAYERS ONLY (Marc) - AND ANYONE PART WAY THROUGH (v3.9.88).
--
-- THE ORDER OF THESE THREE TESTS IS THE WHOLE THING.
--
-- This gate used to be two: finished already, or TotalPlaytime > 0 means an existing player, mark
-- them finished. That second test is right for somebody who played before the tutorial existed and
-- CATASTROPHICALLY WRONG for somebody who is halfway through it - because a player who starts the
-- tutorial, plays for thirty seconds and leaves comes back with TotalPlaytime > 0 like anybody else,
-- and was marked finished on the spot. Their step was saved correctly the whole time; this threw it
-- away on the next join. That is Marc's "even when you leave your tutorial status is saved".
--
-- TutorialStarted is what separates the two, because TutorialStep cannot - it reads 0 for a veteran
-- and 0 for someone who left during step one.
local function GateOnJoin(Player)
	task.spawn(function()
		if TutorialConfig.Enabled == false then
			return
		end

		-- 0. DID THE PROFILE ACTUALLY ANSWER? [v3.9.99]
		--
		-- If it did not, every test below reads a veteran as a brand new player - step nil -> 0, no
		-- TutorialStarted, playtime nil -> 0 - and the branch at the bottom would then WRITE
		-- TutorialStarted = true onto their profile and suppress their events. A wrong guess here is
		-- persistent, which is why this bails instead of guessing.
		local Current = ReadNumber(Player, TutorialConfig.DataKey)
		if Current == nil then
			warn(("[TutorialService] %s's %s did not load - leaving them alone rather than treating a "
				.. "returning player as new"):format(Player.Name, tostring(TutorialConfig.DataKey)))
			return
		end

		-- 1. FINISHED. Nothing to do, whoever they are - except the badge.
		--
		--    RETROACTIVE: anyone whose saved step is already at the end gets it on join. That covers
		--    everyone who beat the tutorial before the badge existed, and costs nothing for those who
		--    already have it - BadgeManager checks ownership before awarding.
		if Current >= TutorialConfig.StepCount() then
			AwardTutorialBadge(Player)
			return
		end

		-- 2. ALREADY STARTED IT. Resume, and never mind the playtime - by definition they have some.
		--    The client picks the step back up on its own from the replicated TutorialStep.
		if GameStore.Get(Player, "TutorialStarted", 10) == true then
			if Player.Parent then
				InTutorial[Player] = true
				InTutorialSince[Player] = os.clock()
				-- Step 1, for someone who joined before this existed. The dedupe makes it a no-op for
				-- anyone already counted, so resuming cannot inflate the top of the funnel.
				ReportFunnelStep(Player, 1, TutorialConfig.FunnelJoinStepName or "Joined")
			end
			return
		end

		-- 3. NEVER STARTED IT, AND HAS PLAYED. A profile from before the tutorial existed: marked
		--    finished rather than walked through an island it already built.
		local Playtime = ReadNumber(Player, "TotalPlaytime")
		if Playtime == nil then
			-- Same reasoning as the step read above: without this number the test below cannot tell a
			-- veteran from a new account, and guessing wrong stamps the profile.
			warn(("[TutorialService] %s's TotalPlaytime did not load - not classifying them"):format(Player.Name))
			return
		end

		if Playtime > (tonumber(TutorialConfig.SkipIfPlaytimeOver) or 0) then
			TutorialService.Finish(Player, "ExistingPlayer")
			return
		end

		-- Genuinely new. Admitted, and STAMPED so the playtime test above is never applied to them
		-- again - which is what makes leaving mid-tutorial survivable.
		if Player.Parent then
			GameStore.Set(Player, "TutorialStarted", true)
			InTutorial[Player] = true
			InTutorialSince[Player] = os.clock()

			-- FUNNEL STEP 1 [v3.9.109]. Fired HERE rather than on PlayerAdded, and the difference is the
			-- whole point: this is the branch that decides the tutorial is FOR them. Logging every join
			-- would put returning players at the top of a funnel they were never entered into, and the
			-- drop from 1 to 2 would be dominated by people who were never shown a tutorial at all.
			ReportFunnelStep(Player, 1, TutorialConfig.FunnelJoinStepName or "Joined")
		end
	end)
end

function TutorialService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Tutorial")
	local Advance = Folder:WaitForChild("Advance")
	local Skip = Folder:WaitForChild("Skip")
	BeginRemote = Folder:WaitForChild("Begin")

	Advance.OnServerEvent:Connect(function(Player, Index)
		if typeof(Index) ~= "number" then
			return
		end
		TutorialService.SetStep(Player, Index, "Advance")
	end)

	Skip.OnServerEvent:Connect(function(Player)
		if TutorialConfig.SkipEnabled == false then
			return
		end
		TutorialService.Finish(Player, "Skipped")
	end)

	-- STEP 2: THE CLIENT HAS FINISHED LOADING [v3.9.121].
	--
	-- BORROWED FROM OfflineEarnings.Ready, which the client sends only once PlayerGui and its menu are
	-- up. There is no dedicated "I am loaded" remote and remotes must not be created at runtime, so this
	-- listens to the most honest existing signal rather than inventing a second one that means the same
	-- thing. OfflineEarningsService keeps its own connection - a RemoteEvent takes as many as it likes.
	--
	-- IF THAT REMOTE EVER MOVES, this goes quiet rather than erroring, and the funnel simply loses its
	-- second rung. Hence the warning.
	local OfflineFolder = Communication:WaitForChild("GAME"):FindFirstChild("OfflineEarnings")
	local ReadyRemote = OfflineFolder and OfflineFolder:FindFirstChild("Ready")
	if ReadyRemote and ReadyRemote:IsA("RemoteEvent") then
		ReadyRemote.OnServerEvent:Connect(function(Player)
			ReportFunnelStep(Player, 2, TutorialConfig.FunnelLoadedStepName or "Loaded in")
		end)
	else
		warn("[TutorialService] no OfflineEarnings.Ready - the funnel's 'Loaded in' step will never fire")
	end

	-- STEP 3: THE LOADING SCREEN IS GONE [v3.9.220]. Sent by IntroRunner as its curtain comes down.
	--
	-- ONLY FOR TUTORIAL PLAYERS, like Joined. Every client sends it, veterans included, and counting
	-- those would put people above rung 1 who were never on the ladder. GateOnJoin has settled the flag
	-- long before this can arrive - the curtain waits for the plot, and the plot waits for the profile.
	local IntroDone = Folder:FindFirstChild("IntroDone")
	if IntroDone and IntroDone:IsA("RemoteEvent") then
		IntroDone.OnServerEvent:Connect(function(Player)
			if InTutorial[Player] then
				ReportFunnelStep(Player, TutorialConfig.FunnelIntroStepNumber or 3,
					TutorialConfig.FunnelIntroStepName or "Intro finished")
			end
		end)
	else
		warn("[TutorialService] no Tutorial.IntroDone - the funnel's 'Intro finished' step will never fire")
	end

	local function OnJoin(Player)
		GateOnJoin(Player)
		WatchMilestones(Player)
		WatchFirstLog(Player)
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		OnJoin(Player)
	end
	Players.PlayerAdded:Connect(OnJoin)

	-- Dropped WITHOUT firing the finished callbacks: they left, they did not graduate, and an event
	-- service asked to re-sync a player who is gone would be working on a nil character.
	Players.PlayerRemoving:Connect(function(Player)
		InTutorial[Player] = nil
		InTutorialSince[Player] = nil
	end)
end

return TutorialService
