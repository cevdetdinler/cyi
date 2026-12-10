-- Timer.lua
-- Repeating timer objects driven by one shared heartbeat connection.
--
-- API:
--   local TimerObject = Timer.New(Rate)
--   TimerObject:Connect(Callback) -> TimerConnection
--   TimerObject:Wait() -> ElapsedTime?
--   TimerObject:Start()
--   TimerObject:Stop()
--   TimerObject:Destroy()
--
-- Notes:
--   Callback and Wait receive the elapsed time since the previous tick for that timer.
--   Rate is clamped to 1/60 so callers cannot request a faster update cadence than frames can provide.
--   Stop pauses the timer without destroying it. Destroy fully cleans it up and resumes pending Wait calls with nil.

local Timer = {}
Timer.__index = Timer

local TimerConnection = {}
TimerConnection.__index = TimerConnection

local RunService = game:GetService("RunService")

local MinimumRate = 1 / 60
local ActiveTimers = {}
local HeartbeatConnection = nil

local function ResumeWaitingThreads(TimerObject, ElapsedTime)
	local WaitingThreads = TimerObject.WaitingThreads
	TimerObject.WaitingThreads = {}

	for Index = 1, #WaitingThreads do
		local WaitingThread = WaitingThreads[Index]
		task.spawn(function()
			coroutine.resume(WaitingThread, ElapsedTime)
		end)
	end
end

local function DisconnectHeartbeatIfIdle()
	if next(ActiveTimers) ~= nil then
		return
	end

	if not HeartbeatConnection then
		return
	end

	HeartbeatConnection:Disconnect()
	HeartbeatConnection = nil
end

local function StepTimer(TimerObject, Dt)
	if TimerObject.IsDestroyed or not TimerObject.IsRunning then
		return
	end

	TimerObject.Accumulator += Dt
	if TimerObject.Accumulator < TimerObject.Rate then
		return
	end

	local ElapsedTime = TimerObject.Accumulator
	TimerObject.Accumulator -= TimerObject.Rate

	for ConnectionObject, Callback in pairs(TimerObject.Connections) do
		if not ConnectionObject.IsConnected then
			continue
		end

		Callback(ElapsedTime)
	end

	ResumeWaitingThreads(TimerObject, ElapsedTime)
end

local function EnsureHeartbeatConnection()
	if HeartbeatConnection then
		return
	end

	HeartbeatConnection = RunService.Heartbeat:Connect(function(Dt)
		for TimerObject in pairs(ActiveTimers) do
			StepTimer(TimerObject, Dt)
		end

		DisconnectHeartbeatIfIdle()
	end)
end

local function ClampRate(Rate)
	local NumericRate = tonumber(Rate)
	if not NumericRate then
		return MinimumRate
	end

	return math.max(NumericRate, MinimumRate)
end

function TimerConnection:Disconnect()
	if not self.IsConnected then
		return
	end

	self.IsConnected = false

	local TimerObject = self.Timer
	if TimerObject then
		TimerObject.Connections[self] = nil
	end

	self.Timer = nil
end

function TimerConnection:Destroy()
	self:Disconnect()
end

function Timer.New(Rate)
	local TimerObject = setmetatable({
		Rate = ClampRate(Rate),
		Accumulator = 0,
		IsRunning = true,
		IsDestroyed = false,
		Connections = {},
		WaitingThreads = {},
	}, Timer)

	ActiveTimers[TimerObject] = true
	EnsureHeartbeatConnection()

	return TimerObject
end

function Timer:Connect(Callback)
	if self.IsDestroyed then
		return nil
	end

	if typeof(Callback) ~= "function" then
		error("Timer:Connect requires a callback function")
	end

	local ConnectionObject = setmetatable({
		Timer = self,
		IsConnected = true,
	}, TimerConnection)

	self.Connections[ConnectionObject] = Callback

	return ConnectionObject
end

function Timer:Wait()
	if self.IsDestroyed then
		return nil
	end

	local WaitingThread = coroutine.running()
	if not WaitingThread then
		return nil
	end

	table.insert(self.WaitingThreads, WaitingThread)
	return coroutine.yield()
end

function Timer:Start()
	if self.IsDestroyed then
		return
	end

	self.IsRunning = true
	ActiveTimers[self] = true
	EnsureHeartbeatConnection()
end

function Timer:Stop()
	if self.IsDestroyed then
		return
	end

	self.IsRunning = false
	self.Accumulator = 0
	ActiveTimers[self] = nil
	DisconnectHeartbeatIfIdle()
end

function Timer:Destroy()
	if self.IsDestroyed then
		return
	end

	self.IsDestroyed = true
	self.IsRunning = false
	self.Accumulator = 0
	ActiveTimers[self] = nil

	local Connections = self.Connections
	self.Connections = {}

	for ConnectionObject in pairs(Connections) do
		ConnectionObject.IsConnected = false
		ConnectionObject.Timer = nil
	end

	ResumeWaitingThreads(self, nil)
	DisconnectHeartbeatIfIdle()
end

return Timer
