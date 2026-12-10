-- RuntimeConfig.lua
-- Shared wrapper around Roblox ConfigService snapshots.
--
-- Remotes expected:
--   Communication.GAME.RuntimeConfig.Get
--   Communication.GAME.RuntimeConfig.Changed
--
-- API:
--   RuntimeConfig.Init() -- server only, optional eager init
--   RuntimeConfig.Get(Key, Default?)
--   RuntimeConfig.GetJSON(Key, Default?)
--   RuntimeConfig.OnChanged(Key, Callback)
--   RuntimeConfig.GetForPlayer(Player, Key, Default?) -- server only
--   RuntimeConfig.BatchGet({ Keys }, Defaults?) -- client only

local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")

local IsServer = RunService:IsServer()
local IsClient = RunService:IsClient()

local Communication = ReplicatedStorage:WaitForChild("Communication")
local RuntimeConfigFolder = Communication:WaitForChild("GAME"):WaitForChild("RuntimeConfig")
local GetConfigRemote = RuntimeConfigFolder:WaitForChild("Get")
local ConfigChangedRemote = RuntimeConfigFolder:WaitForChild("Changed")

local RuntimeConfig = {}

local Cache = {}
local ChangedCallbacks = {}
local Snapshot = nil
local PlayerSnapshots = {}
local Initialized = false

if IsServer then
	local ConfigService = game:GetService("ConfigService")

	local function InitSnapshot()
		if Snapshot then
			return
		end

		local Ok, NewSnapshot = pcall(function()
			return ConfigService:GetConfigAsync()
		end)
		if not Ok or not NewSnapshot then
			return
		end

		Snapshot = NewSnapshot
		Snapshot.UpdateAvailable:Connect(function()
			Snapshot:Refresh()
			for Key, Callbacks in pairs(ChangedCallbacks) do
				local NewValue = Snapshot:GetValue(Key)
				if Cache[Key] == NewValue then
					continue
				end

				Cache[Key] = NewValue
				for _, Callback in ipairs(Callbacks) do
					task.spawn(Callback, NewValue)
				end
				ConfigChangedRemote:FireAllClients(Key, NewValue)
			end
		end)
		Initialized = true
	end

	function RuntimeConfig.Init()
		InitSnapshot()
	end

	function RuntimeConfig.Get(Key, Default)
		if not Initialized then
			InitSnapshot()
		end
		if Cache[Key] ~= nil then
			return Cache[Key]
		end
		if Snapshot then
			local Value = Snapshot:GetValue(Key)
			if Value ~= nil then
				Cache[Key] = Value
				return Value
			end
		end
		return Default
	end

	function RuntimeConfig.GetForPlayer(Player, Key, Default)
		local PlayerSnapshot = PlayerSnapshots[Player]
		if not PlayerSnapshot then
			local Ok, NewSnapshot = pcall(function()
				return ConfigService:GetConfigForPlayerAsync(Player)
			end)
			if Ok and NewSnapshot then
				PlayerSnapshots[Player] = NewSnapshot
				PlayerSnapshot = NewSnapshot
			end
		end
		if PlayerSnapshot then
			local Value = PlayerSnapshot:GetValue(Key)
			if Value ~= nil then
				return Value
			end
		end
		return RuntimeConfig.Get(Key, Default)
	end

	function RuntimeConfig.GetJSON(Key, Default)
		local Raw = RuntimeConfig.Get(Key)
		if Raw == nil then
			return Default
		end
		if type(Raw) == "table" then
			return Raw
		end
		local Ok, Decoded = pcall(HttpService.JSONDecode, HttpService, Raw)
		return Ok and Decoded or Default
	end

	function RuntimeConfig.OnChanged(Key, Callback)
		if not ChangedCallbacks[Key] then
			ChangedCallbacks[Key] = {}
		end
		table.insert(ChangedCallbacks[Key], Callback)
	end

	GetConfigRemote.OnServerInvoke = function(Player, Request)
		if type(Request) == "string" then
			return RuntimeConfig.GetForPlayer(Player, Request)
		end
		if type(Request) ~= "table" then
			return nil
		end

		local Results = {}
		for _, Key in ipairs(Request) do
			Results[Key] = RuntimeConfig.GetForPlayer(Player, Key)
		end
		return Results
	end

	Players.PlayerRemoving:Connect(function(Player)
		PlayerSnapshots[Player] = nil
	end)
elseif IsClient then
	function RuntimeConfig.Get(Key, Default)
		if Cache[Key] ~= nil then
			return Cache[Key]
		end
		local Ok, Value = pcall(function()
			return GetConfigRemote:InvokeServer(Key)
		end)
		if Ok and Value ~= nil then
			Cache[Key] = Value
			return Value
		end
		return Default
	end

	function RuntimeConfig.BatchGet(Keys, Defaults)
		local Ok, Results = pcall(function()
			return GetConfigRemote:InvokeServer(Keys)
		end)
		if Ok and type(Results) == "table" then
			for Key, Value in pairs(Results) do
				Cache[Key] = Value
			end
			return Results
		end
		return Defaults or {}
	end

	function RuntimeConfig.GetJSON(Key, Default)
		local Raw = RuntimeConfig.Get(Key)
		if Raw == nil then
			return Default
		end
		if type(Raw) == "table" then
			return Raw
		end
		local Ok, Decoded = pcall(HttpService.JSONDecode, HttpService, Raw)
		return Ok and Decoded or Default
	end

	function RuntimeConfig.OnChanged(Key, Callback)
		if not ChangedCallbacks[Key] then
			ChangedCallbacks[Key] = {}
		end
		table.insert(ChangedCallbacks[Key], Callback)
	end

	ConfigChangedRemote.OnClientEvent:Connect(function(Key, NewValue)
		local OldValue = Cache[Key]
		Cache[Key] = NewValue
		if not ChangedCallbacks[Key] then
			return
		end
		for _, Callback in ipairs(ChangedCallbacks[Key]) do
			task.spawn(Callback, NewValue, OldValue)
		end
	end)
end

return RuntimeConfig
