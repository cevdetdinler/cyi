-- SafeCollector.lua
-- Small CollectionService helper that wraps tagged-instance iteration and
-- observation in a protected callback.
--
-- API:
--   SafeCollector.Observe(Tag, Callback) -> DisconnectFunction
--   SafeCollector.ForEach(Tag, Callback)

local CollectionService = game:GetService("CollectionService")

local SafeCollector = {}

local function RunSafe(Instance, Callback)
	local Ok, Err = pcall(Callback, Instance)
	if not Ok and Err then
		return
	end
end

function SafeCollector.Observe(Tag, Callback)
	if type(Tag) ~= "string" or type(Callback) ~= "function" then
		return function() end
	end
	for _, Instance in CollectionService:GetTagged(Tag) do
		RunSafe(Instance, Callback)
	end
	local Connection = CollectionService:GetInstanceAddedSignal(Tag):Connect(function(Instance)
		RunSafe(Instance, Callback)
	end)
	return function()
		Connection:Disconnect()
	end
end

function SafeCollector.ForEach(Tag, Callback)
	if type(Tag) ~= "string" or type(Callback) ~= "function" then
		return
	end
	for _, Instance in CollectionService:GetTagged(Tag) do
		RunSafe(Instance, Callback)
	end
end

return SafeCollector
