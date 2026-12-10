-- DevModeService.luau
-- Server half of the /dev developer command.
--
-- Turns the caller's prices down to DevModeConfig.FlatPrice and their plots free, and turns them
-- back. See Shared.CONFIG.Data.DevModeConfig for what the override actually does and why it is a
-- price override rather than a cash grant.
--
-- API:
--   DevModeService.Start()
--   DevModeService.IsAllowed(Player) -> boolean, Reason?
--   DevModeService.SetActive(Player, Active) -> boolean, ResultOrReason
--   DevModeService.Toggle(Player, Argument?) -> boolean, ResultOrReason
--
-- IT OWNS NO PRICES. The only thing it writes is one attribute on one player; every price in the
-- game reads that attribute through DevModeConfig at the moment it is quoted. So a system added
-- later gets dev mode by asking DevModeConfig.Price for its number, and nothing has to be
-- registered here.
--
-- ACCESS IS CHECKED HERE, not in the controller, matching ExpandIslandService and
-- SpawnPowerupsService: the client half only forwards a chat line, so firing the remote by hand
-- gets the same answer.
--
-- THE ATTRIBUTE HAS EXACTLY ONE WRITER, and it is SetActive below. That is what makes the gate
-- meaningful: there is no second path that could set it without passing IsAllowed first.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local DevModeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("DevModeConfig"))

local DevModeService = {}

local IsStarted = false
local LastToggle = {}

function DevModeService.IsAllowed(Player)
	return DevModeConfig.IsAuthorized(Player)
end

-- The one place the attribute is ever written.
--
-- Re-gated even when TURNING OFF. Turning dev mode off is harmless, but refusing it for an
-- unauthorised caller keeps the rule "nothing outside the allow list moves this attribute in either
-- direction" true without exception, which is a much easier rule to be sure of than one with a
-- carve-out.
function DevModeService.SetActive(Player, Active)
	local Allowed, Reason = DevModeService.IsAllowed(Player)
	if not Allowed then
		ToastsService:SpawnNotification(DevModeConfig.ToastDeniedMessage, DevModeConfig.ToastSeconds,
			DevModeConfig.ToastDeniedColor, Player)
		return false, Reason
	end

	Active = Active == true
	Player:SetAttribute(DevModeConfig.AttributeName, Active or nil)

	ToastsService:SpawnNotification(
		Active and DevModeConfig.ToastOnMessage or DevModeConfig.ToastOffMessage,
		DevModeConfig.ToastSeconds,
		Active and DevModeConfig.ToastOnColor or DevModeConfig.ToastOffColor,
		Player)

	if DevModeConfig.LogToOutput then
		print(string.format("DevModeService: %s (%d) turned dev mode %s", Player.Name, Player.UserId,
			Active and "ON" or "OFF"))
	end

	return true, Active
end

-- Argument handling:
--   (none)  toggle
--   on      force on
--   off     force off
--
-- An explicit on/off exists because a toggle is ambiguous the moment you are not sure which state
-- you are in, and "which state am I in" is exactly the question a wrong price makes you ask.
function DevModeService.Toggle(Player, Argument)
	local Allowed, Reason = DevModeService.IsAllowed(Player)
	if not Allowed then
		ToastsService:SpawnNotification(DevModeConfig.ToastDeniedMessage, DevModeConfig.ToastSeconds,
			DevModeConfig.ToastDeniedColor, Player)
		return false, Reason
	end

	-- Rate limit only. The toggle is idempotent, so this is here to stop a held key firing the remote
	-- hundreds of times a second, not to protect any state.
	local Now = os.clock()
	local Last = LastToggle[Player]
	if Last and Now - Last < (tonumber(DevModeConfig.DebounceSeconds) or 0) then
		return false, "Debounced"
	end
	LastToggle[Player] = Now

	Argument = type(Argument) == "string" and Argument:lower():match("^%s*(.-)%s*$") or ""

	local Active
	if Argument == "on" or Argument == "1" or Argument == "true" then
		Active = true
	elseif Argument == "off" or Argument == "0" or Argument == "false" then
		Active = false
	else
		Active = not DevModeConfig.IsActive(Player)
	end

	return DevModeService.SetActive(Player, Active)
end

function DevModeService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("DevMode")

	Remote.OnServerEvent:Connect(function(Player, Argument)
		-- The argument is the only thing the client sends and it is a hint, not a permission: an
		-- unauthorised caller sending "on" is refused by Toggle exactly as an empty one is.
		if Argument ~= nil and type(Argument) ~= "string" then
			Argument = nil
		end

		local Ok, Result = DevModeService.Toggle(Player, Argument)
		if not Ok and Result ~= "Debounced" then
			warn(string.format("DevModeService: refused for %s (%s)", Player.Name, tostring(Result)))
		end
	end)

	-- CLEARED ON JOIN, not just on leave.
	--
	-- Belt and braces against a recycled Player instance or anything that ever writes this attribute
	-- into StarterPlayer: the state is meant to be session-only, and the cheapest way to guarantee
	-- that is to assert OFF at the start of every session rather than trust that nothing set it.
	local function ClearOnJoin(Player)
		Player:SetAttribute(DevModeConfig.AttributeName, nil)
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		ClearOnJoin(Player)
	end
	Players.PlayerAdded:Connect(ClearOnJoin)

	Players.PlayerRemoving:Connect(function(Player)
		LastToggle[Player] = nil
	end)

	if DevModeConfig.Enabled and DevModeConfig.LogToOutput and not RunService:IsStudio() then
		print(string.format("DevModeService: live server, %d authorised UserId(s)",
			#(DevModeConfig.AllowedUserIds or {})))
	end
end

return DevModeService
