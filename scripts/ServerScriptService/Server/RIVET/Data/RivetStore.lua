-- RivetStore.lua
-- Primary read/write layer for loaded player profile data inside RIVET.
--
-- API:
--   RivetStore.Configure({
--   	ProfileRegistry = ProfileRegistry,
--   	Schema = ProfileSchemaObject,
--   	UpdateRemote = RemoteEvent?,
--   })
--   RivetStore.Get(Player, Key, Timeout?) -> Value?
--   RivetStore.Set(Player, Key, Value)
--   RivetStore.Increment(Player, Key, Amount)
--   RivetStore.BindToUpdate(Player, Key) -> SignalLike
--   RivetStore.MarkReplicated(Player, Key)
--   RivetStore.Sync(Player, Key)
--   RivetStore.SyncForceKeys(Player)
--   RivetStore.ClearPlayer(Player)
--   RivetStore.IsConfigured() -> boolean
--
-- Notes:
--   BindToUpdate returns a small custom signal object with :Connect().
--   Table writes are deep-copied on both Get and Set so callers do not mutate profile state by reference.
--   Client replication is optional and only runs when UpdateRemote is configured.

local RivetStore = {}

local Players = game:GetService("Players")

local DefaultProfileWaitTimeout = 10

local ActiveProfileRegistry = nil
local ActiveSchema = nil
local UpdateRemote = nil

local PlayerState = {}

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

local function DeepEqual(Left, Right)
	if type(Left) ~= type(Right) then
		return false
	end

	if type(Left) ~= "table" then
		return Left == Right
	end

	for Key, Value in pairs(Left) do
		if not DeepEqual(Value, Right[Key]) then
			return false
		end
	end

	for Key, Value in pairs(Right) do
		if not DeepEqual(Value, Left[Key]) then
			return false
		end
	end

	return true
end

local function CreateSignal()
	local Signal = {}
	local Listeners = {}
	local NextId = 0
	local IsAlive = true

	function Signal:Connect(Callback)
		if not IsAlive then
			return {
				Connected = false,
				Disconnect = function()
				end,
			}
		end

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
		if not IsAlive then
			return
		end

		for _, Callback in pairs(Listeners) do
			task.spawn(Callback, ...)
		end
	end

	function Signal:Destroy()
		if not IsAlive then
			return
		end

		IsAlive = false
		table.clear(Listeners)
	end

	return Signal
end

local function EnsurePlayerState(Player)
	local State = PlayerState[Player]
	if State then
		return State
	end

	State = {
		SignalsByKey = {},
		ReplicatedKeys = {},
	}
	PlayerState[Player] = State

	return State
end

local function GetSignal(Player, Key)
	local State = EnsurePlayerState(Player)
	local Signal = State.SignalsByKey[Key]
	if Signal then
		return Signal
	end

	Signal = CreateSignal()
	State.SignalsByKey[Key] = Signal
	return Signal
end

local function GetProfile(Player)
	if not ActiveProfileRegistry then
		return nil
	end

	return ActiveProfileRegistry.Get(Player)
end

local function WaitForProfile(Player, Timeout)
	local WaitDuration = tonumber(Timeout)
	if not WaitDuration then
		WaitDuration = DefaultProfileWaitTimeout
	end

	local StartTime = os.clock()

	while Player:IsDescendantOf(Players) do
		local Profile = GetProfile(Player)
		if Profile then
			return Profile
		end

		if os.clock() - StartTime >= WaitDuration then
			return nil
		end

		task.wait()
	end

	return nil
end

local function BuildTablePatch(NewValue, LastValue)
	if type(NewValue) ~= "table" or type(LastValue) ~= "table" then
		return nil
	end

	local Packet = {}
	local HasChanges = false

	for Key, Value in pairs(NewValue) do
		if not DeepEqual(Value, LastValue[Key]) then
			Packet[Key] = {
				DeepCopy(Value),
				type(Key) == "number" and true or nil,
			}
			HasChanges = true
		end
	end

	for Key in pairs(LastValue) do
		if NewValue[Key] == nil then
			Packet[Key] = "_"
			HasChanges = true
		end
	end

	if not HasChanges then
		return nil
	end

	return Packet
end

local function FireReplication(Player, Key, NewValue, LastValue)
	if not ActiveSchema or not UpdateRemote then
		return
	end

	if not ActiveSchema:IsReplicated(Key) then
		return
	end

	local State = EnsurePlayerState(Player)
	if State.ReplicatedKeys[Key] then
		local Packet = BuildTablePatch(NewValue, LastValue)
		if Packet then
			UpdateRemote:FireClient(Player, Key, Packet, true)
		elseif type(NewValue) ~= "table" and not DeepEqual(NewValue, LastValue) then
			UpdateRemote:FireClient(Player, Key, DeepCopy(NewValue))
		end
		return
	end

	State.ReplicatedKeys[Key] = true
	UpdateRemote:FireClient(Player, Key, DeepCopy(NewValue))
end

function RivetStore.Configure(Config)
	if type(Config) ~= "table" then
		error("RivetStore.Configure requires a config table")
	end

	if type(Config.ProfileRegistry) ~= "table" then
		error("RivetStore.Configure requires a ProfileRegistry module")
	end

	if type(Config.Schema) ~= "table" then
		error("RivetStore.Configure requires a schema object")
	end

	ActiveProfileRegistry = Config.ProfileRegistry
	ActiveSchema = Config.Schema
	UpdateRemote = Config.UpdateRemote
end

function RivetStore.IsConfigured()
	return ActiveProfileRegistry ~= nil and ActiveSchema ~= nil
end

function RivetStore.Get(Player, Key, Timeout)
	if type(Key) ~= "string" then
		return nil
	end

	local Profile = WaitForProfile(Player, Timeout)
	if not Profile then
		return nil
	end

	return DeepCopy(Profile.Data[Key])
end

function RivetStore.Set(Player, Key, Value)
	if type(Key) ~= "string" then
		return
	end

	local Profile = GetProfile(Player)
	if not Profile then
		return
	end

	local LastValue = DeepCopy(Profile.Data[Key])
	local NewValue = DeepCopy(Value)

	Profile.Data[Key] = NewValue

	local Signal = GetSignal(Player, Key)
	Signal:Fire(DeepCopy(NewValue))

	FireReplication(Player, Key, NewValue, LastValue)
end

-- Adds to a stored number.
--
-- IT ASKS FOR THE PROFILE, NOT FOR THE VALUE (1.13.36), and the difference is the whole fix.
--
-- This used to read `RivetStore.Get(Player, Key) or 0`. Get returns nil for TWO different reasons -
-- the key holds nothing, or the PROFILE COULD NOT BE READ - and `or 0` collapsed them into the same
-- answer. A read that failed because the profile had not loaded was therefore treated as "they have
-- nothing", and the write that followed REPLACED an accumulated total with a single tick of it.
--
-- Found in Timberlike: Marc rejoined and 1840 seconds of playtime had become 2. Playtime was the one
-- that showed it because it is written on a TIMER, so it is the only counter that fires during the
-- join and leave windows where a profile can be absent. Every other caller - RobuxSpent, and the
-- game's own lifetime counters - fires on a gameplay event and so had never hit the window. They were
-- exposed to exactly the same loss.
--
-- Resolving the profile first separates the two cases properly: no profile means SKIP, while a key
-- that simply holds nothing yet still starts from zero as it always did.
function RivetStore.Increment(Player, Key, Amount)
	if type(Key) ~= "string" then
		return
	end

	local Profile = WaitForProfile(Player)
	if not Profile then
		return
	end

	local Delta = tonumber(Amount) or 0
	local CurrentValue = tonumber(Profile.Data[Key]) or 0
	RivetStore.Set(Player, Key, CurrentValue + Delta)
end

function RivetStore.BindToUpdate(Player, Key)
	if type(Key) ~= "string" then
		return CreateSignal()
	end

	return GetSignal(Player, Key)
end

function RivetStore.MarkReplicated(Player, Key)
	if type(Key) ~= "string" then
		return
	end

	local State = EnsurePlayerState(Player)
	State.ReplicatedKeys[Key] = true
end

function RivetStore.Sync(Player, Key)
	if type(Key) ~= "string" then
		return
	end

	if not ActiveSchema or not UpdateRemote then
		return
	end

	if not ActiveSchema:IsReplicated(Key) then
		return
	end

	local Value = RivetStore.Get(Player, Key, 0)
	if Value == nil then
		return
	end

	local State = EnsurePlayerState(Player)
	State.ReplicatedKeys[Key] = true
	UpdateRemote:FireClient(Player, Key, DeepCopy(Value))
end

function RivetStore.SyncForceKeys(Player)
	if not ActiveSchema then
		return
	end

	for _, Key in ipairs(ActiveSchema.ForceSyncKeys) do
		RivetStore.Sync(Player, Key)
	end
end

function RivetStore.ClearPlayer(Player)
	local State = PlayerState[Player]
	if not State then
		return
	end

	for _, Signal in pairs(State.SignalsByKey) do
		Signal:Destroy()
	end

	PlayerState[Player] = nil
end

Players.PlayerRemoving:Connect(function(Player)
	RivetStore.ClearPlayer(Player)
end)

return RivetStore
