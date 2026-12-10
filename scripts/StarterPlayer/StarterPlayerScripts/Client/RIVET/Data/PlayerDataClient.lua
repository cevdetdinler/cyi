-- PlayerDataClient.lua
-- Client-facing wrapper around the shared replicated player data proxy.
--
-- API:
--   local PlayerDataClient = require(Client.RIVET.Data.PlayerDataClient)
--   PlayerDataClient.Start()
--   PlayerDataClient.Init()
--   PlayerDataClient.Get(Key)
--   PlayerDataClient.GetMany({ "Wallet", "Inventory" })
--   PlayerDataClient.BindToUpdate(Key):Connect(function(NewValue) end)
--   PlayerDataClient.GetStore() -> LocalStore proxy with :Get(), :GetMany(), and :BindToUpdate()
--
-- NOTES:
--   This is RIVET's replacement for OldCode.LocalDataStore.
--   It preserves the old cache/get/update shape while forwarding to Shared.RIVET.Data.PlayerDataProxy.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlayerDataProxy = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataProxy"))

local PlayerDataClient = {}

local MaxGetRetries = 10
local GetRetryInterval = 2
local IsStarted = false
local StoreProxy = nil

local StoreMethods = {
	Name = "",
}

local function IsCompleteResult(Keys, Result)
	for _, Key in ipairs(Keys) do
		if Result[Key] == nil then
			return false
		end
	end

	return true
end

local function BuildStoreProxy()
	if StoreProxy then
		return StoreProxy
	end

	StoreProxy = setmetatable({ Name = "" }, {
		__index = function(_, Key)
			local Method = StoreMethods[Key]
			if Method ~= nil then
				return Method
			end
			if type(Key) ~= "string" then
				return nil
			end

			return PlayerDataClient.Get(Key)
		end,
	})

	return StoreProxy
end

function PlayerDataClient.Start()
	IsStarted = true
	return BuildStoreProxy()
end

function PlayerDataClient.Init()
	return PlayerDataClient.Start()
end

function PlayerDataClient.Get(Key)
	if type(Key) ~= "string" then
		return nil
	end

	PlayerDataClient.Start()
	for Attempt = 1, MaxGetRetries do
		local Value = PlayerDataProxy.Get(Key)
		if Value ~= nil then
			return Value
		end
		if Attempt < MaxGetRetries then
			task.wait(GetRetryInterval)
		end
	end

	return nil
end

function PlayerDataClient.GetMany(Keys)
	if type(Keys) ~= "table" then
		return {}
	end

	PlayerDataClient.Start()
	local Result = {}
	for Attempt = 1, MaxGetRetries do
		Result = PlayerDataProxy.GetMany(Keys)
		if IsCompleteResult(Keys, Result) then
			return Result
		end
		if Attempt < MaxGetRetries then
			task.wait(GetRetryInterval)
		end
	end

	return Result
end

function PlayerDataClient.BindToUpdate(Key)
	PlayerDataClient.Start()
	return PlayerDataProxy.BindToUpdate(Key)
end

function PlayerDataClient.GetStore()
	PlayerDataClient.Start()
	return BuildStoreProxy()
end

function StoreMethods:Get(Key)
	return PlayerDataClient.Get(Key)
end

function StoreMethods:GetMany(Keys)
	return PlayerDataClient.GetMany(Keys)
end

function StoreMethods:BindToUpdate(Key)
	return PlayerDataClient.BindToUpdate(Key)
end

function StoreMethods:IsStarted()
	return IsStarted
end

return PlayerDataClient
