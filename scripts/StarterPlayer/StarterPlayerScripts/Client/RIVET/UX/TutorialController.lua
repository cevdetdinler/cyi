-- TutorialController.lua
-- Small client wrapper for tutorial completion hooks.
--
-- API:
--   local TutorialController = require(Client.RIVET.UX.TutorialController)
--   TutorialController.Start()
--   TutorialController.Run()
--   TutorialController.Complete()
--
-- NOTES:
--   The old game-specific tutorial content was intentionally stripped.
--   This controller now only forwards tutorial completion when a matching remote exists.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Communication = ReplicatedStorage:WaitForChild("Communication")

local TutorialController = {}

local function ResolveCompleteRemote()
	local GameFolder = Communication:FindFirstChild("GAME")
	if not GameFolder then
		return nil
	end

	local GameplayFolder = GameFolder:FindFirstChild("Gameplay")
	if not GameplayFolder then
		return nil
	end

	local Remote = GameplayFolder:FindFirstChild("CompleteTutorial")
	if Remote and Remote:IsA("RemoteEvent") then
		return Remote
	end

	return nil
end

function TutorialController.Start()
	return
end

function TutorialController.Complete()
	local Remote = ResolveCompleteRemote()
	if Remote then
		Remote:FireServer()
	end
end

function TutorialController.Run()
	TutorialController.Complete()
end

return TutorialController
