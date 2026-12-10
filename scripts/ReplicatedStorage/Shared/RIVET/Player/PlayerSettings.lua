-- PlayerSettings.lua
-- Shared player setting access for server and client code.
--
-- Server:
--   require(Shared.RIVET.Player.PlayerSettings)
--   PlayerSettings.GetSetting(Player, SettingName)
--
-- Client:
--   PlayerSettings.GetSetting(SettingName)
--   PlayerSettings.BindToUpdate(SettingName):Connect(function(NewValue) end)

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local IsServer = RunService:IsServer()
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Communication = ReplicatedStorage:WaitForChild("Communication")

local PlayerSettings = {}

-- THIS TABLE IS THE WHITELIST, and that is the whole security model here.
--
-- UpdateRemote takes a name and a value straight from the client. A name with no entry below is
-- dropped without reply, and a name WITH an entry can only ever store what its function returns - so
-- an exploiter can neither invent a setting nor put a string, a table, or a number out of range into
-- a real one. Nothing downstream re-validates, so nothing downstream has to.
--
-- ADDING A SETTING IS THREE THINGS: a validator here, a default in CONFIG.Data.PlayerDataTemplate
-- under Settings, and a correctly-named row in the menu (SettingsMenuController reads the row's
-- NAME as the setting name). Miss the validator and the row silently does nothing.
--
-- KNOWN WART, and it is worth fixing the next time this framework is lifted into another game: this
-- list is GAME-SPECIFIC but lives in RIVET. It arrived in Timberlike holding a shooter's settings -
-- SpecialGunEffects, ScopeMagnify, Sensitivity, ToggleSprint, CaseOpenConfirm - none of which this
-- game has ever had, and it was replaced wholesale in GAME v3.9.17. The next game will hit exactly
-- the same thing. The real fix is to read the registry from CONFIG and fall back to a built-in list,
-- which keeps RIVET generic; that was deliberately NOT done here to keep this diff small.
local ValidSettings = {
	Music = function(Input)
		return math.clamp(tonumber(Input) or 0.5, 0, 1)
	end,
	SFX = function(Input)
		return math.clamp(tonumber(Input) or 0.5, 0, 1)
	end,
	Particles = function(Input)
		return Input and true or false
	end,
	CameraShake = function(Input)
		return Input and true or false
	end,
	UnderwaterDetail = function(Input)
		return Input and true or false
	end,
	ReduceOrbs = function(Input)
		return Input and true or false
	end,
	-- The first N-WAY setting rather than a slider or a toggle: 1 Small, 2 Medium, 3 Large, and the
	-- settings menu already knows how to draw one (a row whose children are Button1..ButtonN).
	--
	-- Clamped and ROUNDED, so a client sending 2.5, "3", 0 or 99 lands on a real option instead of
	-- indexing past the end of the radius table. Added v3.9.31 with Marc's approval - see the header
	-- note about this list belonging in CONFIG rather than in RIVET.
	NPCSimulationRadius = function(Input)
		return math.clamp(math.round(tonumber(Input) or 2), 1, 3)
	end,
}

local function CreateSignal()
	local Signal = {}
	local Listeners = {}
	local NextId = 0

	function Signal:Connect(Callback)
		NextId += 1
		local ListenerId = NextId
		Listeners[ListenerId] = Callback

		local Connection = {
			Connected = true,
		}

		function Connection:Disconnect()
			if not self.Connected then
				return
			end

			self.Connected = false
			Listeners[ListenerId] = nil
		end

		return Connection
	end

	function Signal:Fire(...)
		for _, Callback in pairs(Listeners) do
			task.spawn(Callback, ...)
		end
	end

	return Signal
end

if IsServer then
	-- RIVET may sync directly under ServerScriptService or wrapped (ServerScriptService.Server.RIVET).
	local RivetFolder = ServerScriptService:FindFirstChild("RIVET")
		or (ServerScriptService:FindFirstChild("Server") and ServerScriptService.Server:WaitForChild("RIVET"))
		or ServerScriptService:WaitForChild("RIVET")
	local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
	local SettingsFolder = Communication:WaitForChild("GAME"):WaitForChild("Settings")
	local UpdateRemote = SettingsFolder:WaitForChild("Update")

	function PlayerSettings.GetSetting(Player, Setting)
		local Settings = GameStore.Get(Player, "Settings") or {}
		return Settings[Setting]
	end

	UpdateRemote.OnServerEvent:Connect(function(Player, Setting, NewValue)
		local Validator = ValidSettings[Setting]
		if not Validator then
			return
		end

		local Settings = GameStore.Get(Player, "Settings") or {}
		Settings[Setting] = Validator(NewValue)
		GameStore.Set(Player, "Settings", Settings)
	end)
else
	local PlayerDataProxy = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataProxy"))
	local Updates = {}
	local LastSettings = PlayerDataProxy.Get("Settings") or {}

	function PlayerSettings.GetSetting(Setting)
		local Settings = PlayerDataProxy.Get("Settings") or {}
		return Settings[Setting]
	end

	function PlayerSettings.BindToUpdate(Setting)
		if not Updates[Setting] then
			Updates[Setting] = CreateSignal()
		end

		return Updates[Setting]
	end

	PlayerDataProxy.BindToUpdate("Settings"):Connect(function(Settings)
		if type(Settings) ~= "table" then
			LastSettings = {}
			return
		end

		for Setting, NewValue in pairs(Settings) do
			if LastSettings[Setting] ~= NewValue and Updates[Setting] then
				Updates[Setting]:Fire(NewValue)
			end
		end

		LastSettings = Settings
	end)
end

PlayerSettings.ValidSettings = ValidSettings

return PlayerSettings
