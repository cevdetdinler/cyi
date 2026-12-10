-- AfkController.luau
-- Client half of the anti-idle teleport. Notices that nobody is touching the controls and asks the
-- server to teleport this player back into the server they are already in, which resets Roblox's
-- twenty minute idle disconnect.
--
-- See Shared.CONFIG.Core.AfkConfig for the whole picture. The server decides; this only asks.
--
-- WHY THE CLIENT AT ALL. Input exists nowhere else. The server can see a player standing still, but
-- standing still is not idleness - a player reading the shop, watching a build finish or waiting out
-- a processor is doing exactly nothing observable and is not AFK. Only UserInputService knows.
--
-- API:
--   AfkController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local AfkConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("AfkConfig"))

local AfkController = {}

local IsStarted = false
local LastActivity = os.clock()

local function MarkActive()
	LastActivity = os.clock()
end

function AfkController.Start()
	if IsStarted or AfkConfig.Enabled == false then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Afk", 20)
	local Remote = Folder and Folder:WaitForChild("ReportIdle", 20)
	if not Remote then
		warn("[Afk] no ReportIdle remote - this client will be disconnected when idle, as normal")
		return
	end

	-- EVERY KIND OF INPUT COUNTS, and InputChanged is in the list on purpose even though it is by far
	-- the noisiest: mouse movement and thumbstick movement reset Roblox's own idle timer, so leaving
	-- them out here would have this controller believing a player was idle while Roblox did not - and
	-- teleporting someone who was moving their mouse the whole time. Both handlers only assign a
	-- number, which is why the noisy one is affordable.
	--
	-- GameProcessed is NOT filtered out. Typing in chat or clicking a menu button is a person being
	-- present, which is the only question being asked here.
	UserInputService.InputBegan:Connect(MarkActive)
	UserInputService.InputChanged:Connect(MarkActive)
	UserInputService.InputEnded:Connect(MarkActive)

	-- Coming back to the window is activity in itself, and it is the moment a returning player is
	-- most likely to be about to do something.
	UserInputService.WindowFocused:Connect(MarkActive)

	-- CLAMPED TO THE POLL INTERVAL AND NOTHING ELSE.
	--
	-- This used to carry a 60 second floor "for safety", which meant a config asking for less was
	-- silently given 60 - and since AfkService logs the CONFIG value rather than this one, the server
	-- announced a threshold the client was not using. Marc set 12 seconds to test, watched nothing
	-- happen for 40, and the log agreed with him that it should have. A guard that overrides config
	-- without saying so is worse than no guard.
	--
	-- The only floor that is actually needed is the poll interval: a threshold below it cannot be
	-- detected any sooner anyway, because this loop is what does the detecting.
	local Poll = math.max(1, tonumber(AfkConfig.PollSeconds) or 5)
	local Threshold = math.max(Poll, tonumber(AfkConfig.IdleSeconds) or 900)

	-- Logged from the EFFECTIVE values, so this line and the server's can never quietly disagree
	-- about what the threshold is again.
	if AfkConfig.LogToOutput ~= false then
		print(string.format("[Afk] client watching - threshold %ds, poll %ds", Threshold, Poll))
	end

	task.spawn(function()
		while true do
			task.wait(Poll)

			if os.clock() - LastActivity >= Threshold then
				Remote:FireServer()

				-- THE CLOCK IS RESET HERE, NOT WHEN THE TELEPORT LANDS, and it is what stops this asking
				-- every few seconds for as long as somebody is away. A successful teleport ends this
				-- client anyway; a refused or failed one means the next ask is a full threshold later
				-- rather than immediately, which matches what the server would allow in any case.
				MarkActive()
			end
		end
	end)
end

return AfkController