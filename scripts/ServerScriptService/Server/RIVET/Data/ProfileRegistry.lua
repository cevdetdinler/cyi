-- ProfileRegistry.lua
-- Tracks which active profile object is currently attached to each player.
--
-- API:
--   ProfileRegistry.Get(Player) -> Profile?
--   ProfileRegistry.Set(Player, Profile)
--   ProfileRegistry.Remove(Player) -> Profile?
--   ProfileRegistry.Has(Player) -> boolean
--   ProfileRegistry.Count() -> number
--   ProfileRegistry.GetAll() -> table
--   ProfileRegistry.Clear()
--
-- Notes:
--   GetAll returns the live registry table for iteration only.
--   Treat the returned table as read-only outside this module.

local ProfileRegistry = {}

local ProfilesByPlayer = {}

function ProfileRegistry.Get(Player)
	return ProfilesByPlayer[Player]
end

function ProfileRegistry.Set(Player, Profile)
	if Player == nil then
		return
	end

	ProfilesByPlayer[Player] = Profile
end

function ProfileRegistry.Remove(Player)
	local Profile = ProfilesByPlayer[Player]
	ProfilesByPlayer[Player] = nil
	return Profile
end

function ProfileRegistry.Has(Player)
	return ProfilesByPlayer[Player] ~= nil
end

function ProfileRegistry.Count()
	local Total = 0

	for _ in pairs(ProfilesByPlayer) do
		Total += 1
	end

	return Total
end

function ProfileRegistry.GetAll()
	return ProfilesByPlayer
end

function ProfileRegistry.Clear()
	table.clear(ProfilesByPlayer)
end

return ProfileRegistry
