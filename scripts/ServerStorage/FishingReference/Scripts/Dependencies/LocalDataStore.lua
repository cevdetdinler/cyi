local module = {}

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")
local ReplicationInfo = require(ReplicatedStorage.Modules.ReplicationInfo)


local DataStoreRemotes = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("DataStore")

local DataStore = {}
DataStore.Name = ""

local LoadedDataStore = nil

local RequestedCache = {}

function DataStore:Get(IndexName: string)
	if self._Values[IndexName] ~= nil then return self._Values[IndexName] end
	if not table.find(RequestedCache,IndexName) then
		table.insert(RequestedCache,IndexName)
		local Result = self._RemoteGet:InvokeServer(IndexName)
		if Result ~= nil then
			self._Values[IndexName] = Result
			return Result
		else
			warn("Get failed for "..IndexName)
			
			--EXPERIMENTAL
			table.remove(RequestedCache,table.find(RequestedCache,IndexName))
		end
	else
		repeat task.wait() until self._Values[IndexName] ~= nil
		return self._Values[IndexName]
	end
end

function DataStore:BindToUpdate(IndexName)
	local Event = self._UpdateConnections[IndexName]
	if not Event then
		Event = Instance.new("BindableEvent")
		self._UpdateConnections[IndexName] = Event
	end

	return Event.Event
end

function init(self, index)
	return DataStore[index]
end

local function GetTableType(t)
	assert(type(t) == "table", "Supplied argument is not a table")
	for i,_ in pairs(t) do
		if type(i) == "number" then
			return "arrau"
		end
	end
	return "dictionary"
end

function module:Init()
	local self = setmetatable({},{__index = init})

	self._UpdateConnections = {}

	self._UpdateEvent = Instance.new("BindableEvent")

	local RemoteGet = DataStoreRemotes:WaitForChild("Get")
	local RemoteUpdate = DataStoreRemotes:WaitForChild("Update")

	self._RemoteGet = RemoteGet
	self._RemoteUpdate = RemoteUpdate

	self._Values = {}


	RemoteUpdate.OnClientEvent:Connect(function(Index,NewValue,IsPacket)
		if typeof(NewValue) == "table" and IsPacket then
			if not self._Values[Index] then
				self._Values[Index] = {}
			end
			for i,data in pairs(NewValue) do
				local v = data[1]
				if data == "_" then
					self._Values[Index][i] = nil
				else
					if data[2] ~= nil then
						self._Values[Index][tonumber(i)] = v
					else
						self._Values[Index][i] = v
					end
				end
			end

			self._UpdateEvent:Fire(Index,self._Values[Index])
		else

			self._Values[Index] = NewValue
			self._UpdateEvent:Fire(Index,NewValue)
		end
	end)

	self._UpdateEvent.Event:Connect(function(IndexChanged, New)
		for IndexName,Connection in pairs(self._UpdateConnections) do
			if IndexName == IndexChanged then
				Connection:Fire(New)
			end
		end
	end)

	LoadedDataStore = self

	return self
end

function module:Get()
	repeat
		if LoadedDataStore then break end
		game:GetService("RunService").RenderStepped:Wait()
	until true == false
	return LoadedDataStore
end

return module
