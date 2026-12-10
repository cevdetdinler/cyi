-- PlayerDataProxy.lua
-- Shared helper for reading replicated player data on the client.
--
-- API:
--   local Proxy = require(Shared.RIVET.Data.PlayerDataProxy)
--   Proxy.Get(Key)
--   Proxy.GetMany({ "Wallet", "Inventory" })
--   Proxy.BindToUpdate(Key):Connect(function(NewValue) end)
--
-- Server code should use Server.RIVET.Data.GameStore instead.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local IsClient = RunService:IsClient()

local PlayerDataProxy = {}

local Cache = {}
local Signals = {}
local IsBound = false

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

local function GetSignal(Key)
	local Signal = Signals[Key]
	if Signal then
		return Signal
	end

	Signal = CreateSignal()
	Signals[Key] = Signal
	return Signal
end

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

-- THE UNWRAP BELOW WAS AN and/or TERNARY, AND IT COULD NOT CARRY A `false`.
--
-- It read:
--     Target[Key] = DeepCopy(type(Value) == "table" and Value[1] ~= nil and Value[2] ~= true
--         and Value[1] or Value)
--
-- Lua's and/or is not a conditional expression: it yields the last truthy operand, or the right-hand
-- side. So when the packet wrapped the scalar `false` as { false }, every test in the chain passed,
-- `and Value[1]` produced `false`, and `false or Value` handed back THE WRAPPER TABLE. The client
-- then stored { [1] = false } where a boolean belonged.
--
-- Every other value survived, which is why this sat here unnoticed: { 0.5 } and { true } unwrap
-- correctly, and nil has its own "_" sentinel above. ONLY `false` was affected - and a table is
-- truthy, so every `Value ~= false` check downstream silently passed.
--
-- FOUND VIA A GAME BUG THAT LOOKED LIKE SOMETHING ELSE ENTIRELY: Marc reported that Timberlike's
-- Particles setting did nothing. Turning it off wrote false, the client received { false }, and
-- `GetSetting("Particles") ~= false` was true, so the particles stayed on. The settings MENU looked
-- correct throughout, because it draws its toggles with `== true` and a table is not == true.
--
-- The scope is wider than settings: any replicated boolean set to false inside a patched table
-- arrived truthy on the client.
local function ApplyPatch(Target, Packet)
	for Key, Value in pairs(Packet) do
		if Value == "_" then
			Target[Key] = nil
		elseif type(Value) == "table" and Value[2] == true then
			Target[tonumber(Key) or Key] = DeepCopy(Value[1])
		else
			-- Written as a statement rather than an expression, so a false payload cannot be mistaken
			-- for "no payload".
			local Unwrapped = Value
			if type(Value) == "table" and Value[1] ~= nil and Value[2] ~= true then
				Unwrapped = Value[1]
			end

			Target[Key] = DeepCopy(Unwrapped)
		end
	end
end

local function GetDataFolder()
	return ReplicatedStorage:WaitForChild("Communication"):WaitForChild("RIVET"):WaitForChild("Data")
end

local function EnsureBound()
	if not IsClient or IsBound then
		return
	end

	IsBound = true
	local UpdateRemote = GetDataFolder():WaitForChild("Update")
	UpdateRemote.OnClientEvent:Connect(function(Key, Value, IsPatch)
		if type(Key) ~= "string" then
			return
		end

		if IsPatch == true then
			if type(Cache[Key]) ~= "table" then
				Cache[Key] = {}
			end
			ApplyPatch(Cache[Key], Value)
		else
			Cache[Key] = DeepCopy(Value)
		end

		GetSignal(Key):Fire(DeepCopy(Cache[Key]))
	end)
end

function PlayerDataProxy.Get(Key)
	if not IsClient or type(Key) ~= "string" then
		return nil
	end

	EnsureBound()

	if Cache[Key] ~= nil then
		return DeepCopy(Cache[Key])
	end

	local GetRemote = GetDataFolder():WaitForChild("Get")
	local Ok, Value = pcall(function()
		return GetRemote:InvokeServer(Key)
	end)
	if not Ok then
		return nil
	end

	Cache[Key] = DeepCopy(Value)
	return DeepCopy(Value)
end

function PlayerDataProxy.GetMany(Keys)
	if not IsClient or type(Keys) ~= "table" then
		return {}
	end

	EnsureBound()

	local MissingKeys = {}
	local Results = {}

	for _, Key in ipairs(Keys) do
		if Cache[Key] ~= nil then
			Results[Key] = DeepCopy(Cache[Key])
		else
			table.insert(MissingKeys, Key)
		end
	end

	if #MissingKeys > 0 then
		local GetRemote = GetDataFolder():WaitForChild("Get")
		local Ok, Values = pcall(function()
			return GetRemote:InvokeServer(MissingKeys)
		end)
		if Ok and type(Values) == "table" then
			for Key, Value in pairs(Values) do
				Cache[Key] = DeepCopy(Value)
				Results[Key] = DeepCopy(Value)
			end
		end
	end

	return Results
end

function PlayerDataProxy.BindToUpdate(Key)
	if type(Key) ~= "string" then
		return CreateSignal()
	end

	EnsureBound()
	return GetSignal(Key)
end

return PlayerDataProxy
