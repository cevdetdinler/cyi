-- Signal.lua
-- Small client-side signal object used by RIVET client modules.
--
-- API:
--   local Signal = require(Client.RIVET.Core.Signal)
--   local MySignal = Signal.New()
--   local Connection = MySignal:Connect(function(...) end)
--   MySignal:Fire(...)
--   MySignal:Destroy()
--
-- NOTES:
--   This avoids runtime BindableEvent creation in framework code.
--   Connections expose Connected and :Disconnect().

local Signal = {}
Signal.__index = Signal

function Signal.New()
	return setmetatable({
		Listeners = {},
		NextId = 0,
		Destroyed = false,
	}, Signal)
end

function Signal:Connect(Callback)
	if self.Destroyed or type(Callback) ~= "function" then
		return {
			Connected = false,
			Disconnect = function()
			end,
		}
	end

	self.NextId += 1
	local ListenerId = self.NextId
	self.Listeners[ListenerId] = Callback
	local SignalReference = self

	local Connection = {
		Connected = true,
	}

	function Connection:Disconnect()
		if not self.Connected then
			return
		end

		self.Connected = false
		if SignalReference.Destroyed then
			return
		end

		SignalReference.Listeners[ListenerId] = nil
	end

	return Connection
end

function Signal:Fire(...)
	if self.Destroyed then
		return
	end

	for _, Callback in pairs(self.Listeners) do
		task.spawn(Callback, ...)
	end
end

function Signal:Destroy()
	if self.Destroyed then
		return
	end

	self.Destroyed = true
	table.clear(self.Listeners)
end

return Signal
