-- TransitionController.luau
-- Plays Marc's travel wipe - the bubble grid with the running character and the "Traveling..."
-- label, authored as StarterGui.Loading.
--
-- THE SCREEN OWNS ITSELF. All of the animation lives in StarterGui.Loading.TransitionRunner: it sizes
-- the bubble grid from the viewport, sorts the bubbles by distance from the centre so the wipe reads
-- as a ripple, and exposes Toggle(Open, Skip). This module does two things that module cannot do for
-- itself - REQUIRE it so it initialises, and decide when it plays.
--
-- WHY IT NEEDS REQUIRING AT ALL. TransitionRunner is a ModuleScript, so nothing runs until somebody
-- requires it. Until this controller existed, nothing did: the grid was never built and the listener
-- on Communication.SetTransition was never connected, so firing that event did nothing at all.
--
-- AND WHY THAT REQUIRE IS DEFERRED. The module blocks at its own top on
-- `repeat wait() until Camera.ViewportSize.Magnitude > 5`, and it indexes
-- Communication.SetTransition with a plain index rather than WaitForChild - so requiring it too early
-- either hangs this controller or throws. It is required in its own thread for that reason.
--
-- API:
--   TransitionController.Start()
--   TransitionController.Play(HoldSeconds?)   -- open, hold, close
--   TransitionController.Set(Open, Skip?)     -- drive it directly

local Players = game:GetService("Players")

local TransitionController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local Runner = nil

-- One at a time. Two overlapping plays would fight over the same bubbles and could leave the wipe
-- closed over the game.
local IsPlaying = false

local function Resolve()
	if Runner then
		return Runner
	end

	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local Screen = PlayerGui and PlayerGui:FindFirstChild("Loading")
	local Module = Screen and Screen:FindFirstChild("TransitionRunner")
	if not Module then
		return nil
	end

	local Ok, Result = pcall(require, Module)
	if not Ok then
		warn("[Transition] TransitionRunner failed to load: " .. tostring(Result))
		return nil
	end

	Runner = Result
	return Runner
end

function TransitionController.Set(Open, Skip)
	local Target = Resolve()
	if not Target or type(Target.Toggle) ~= "function" then
		return false
	end

	local Ok = pcall(Target.Toggle, Open, Skip)
	return Ok
end

-- Opens the wipe, holds it, and opens the world back up.
--
-- ALWAYS CLOSES, including when the hold errors: a wipe left closed is a player staring at a full
-- screen of bubbles with no way out, which is far worse than one that never played.
function TransitionController.Play(HoldSeconds)
	if IsPlaying then
		return false
	end

	if not TransitionController.Set(true) then
		return false
	end

	IsPlaying = true
	task.spawn(function()
		pcall(task.wait, math.max(0, tonumber(HoldSeconds) or 1.2))
		TransitionController.Set(false)
		IsPlaying = false
	end)

	return true
end

function TransitionController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	-- Warmed in its own thread so the viewport wait inside the runner cannot hold up the bootstrap,
	-- and so the bubble grid is already built before anything asks for a wipe.
	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui", 20)
		local Screen = PlayerGui and PlayerGui:WaitForChild("Loading", 20)
		if not Screen then
			warn("[Transition] no Loading screen in PlayerGui - the travel wipe will not play")
			return
		end
		Screen:WaitForChild("TransitionRunner", 20)
		Resolve()
	end)
end

return TransitionController