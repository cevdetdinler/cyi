-- GameStore.lua
-- Small compatibility wrapper around RIVET's loaded player data store.
--
-- API:
--   GameStore.Get(Player, Key, Timeout?)
--   GameStore.Set(Player, Key, Value)
--   GameStore.Increment(Player, Key, Amount)
--   GameStore.BindToUpdate(Player, Key)
--   GameStore.Sync(Player, Key)
--
-- This keeps higher-level modules decoupled from the exact data path while still
-- using the new profile system under the hood.

local RivetStore = require(script.Parent:WaitForChild("RivetStore"))

local GameStore = {}

function GameStore.Get(Player, Key, Timeout)
	return RivetStore.Get(Player, Key, Timeout)
end

function GameStore.Set(Player, Key, Value)
	RivetStore.Set(Player, Key, Value)
end

function GameStore.Increment(Player, Key, Amount)
	RivetStore.Increment(Player, Key, Amount)
end

function GameStore.BindToUpdate(Player, Key)
	return RivetStore.BindToUpdate(Player, Key)
end

function GameStore.Sync(Player, Key)
	RivetStore.Sync(Player, Key)
end

return GameStore
