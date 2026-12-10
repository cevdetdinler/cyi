-- ProfileBackend.lua
-- Normalizes RIVET's interaction with either ProfileStore or ProfileService.
--
-- API:
--   ProfileBackend.ResolveBackendName(Value?) -> "ProfileStore" | "ProfileService"
--   ProfileBackend.CreateStore(BackendName, DataStoreName, Template) -> StoreObject
--   ProfileBackend.StartSession(BackendName, StoreObject, ProfileKey, Config?) -> Profile?
--   ProfileBackend.BindSessionEnd(BackendName, Profile, Callback) -> Connection?
--   ProfileBackend.EndSession(BackendName, Profile)
--
-- Notes:
--   ProfileStore is the preferred backend and the default when no backend name is configured.
--   ProfileService receives NotReleasedHandler exactly as provided.
--   ProfileStore load behavior can be customized with Config.ProfileStoreSessionParams.
--   Only the legacy "Steal" NotReleasedHandler value maps cleanly to ProfileStore.

local ProfileBackend = {}

local ProfileService = require(script.Parent:WaitForChild("ProfileService"))
local ProfileStore = require(script.Parent:WaitForChild("ProfileStore"))

local function CopyTable(Source)
	if type(Source) ~= "table" then
		return nil
	end

	local Copy = {}
	for Key, Value in pairs(Source) do
		Copy[Key] = Value
	end

	return Copy
end

local function BuildProfileStoreSessionParams(Config)
	local SessionParams = CopyTable(Config.ProfileStoreSessionParams) or {}
	local NotReleasedHandler = Config.NotReleasedHandler

	if NotReleasedHandler == "Steal" then
		SessionParams.Steal = true
	end

	if next(SessionParams) == nil then
		return nil
	end

	return SessionParams
end

function ProfileBackend.ResolveBackendName(Value)
	if type(Value) ~= "string" or Value == "" then
		return "ProfileStore"
	end

	local NormalizedValue = string.upper(Value)
	if NormalizedValue == "PROFILESTORE" then
		return "ProfileStore"
	end
	if NormalizedValue == "PROFILESERVICE" then
		return "ProfileService"
	end

	error("ProfileBackend.ResolveBackendName received an invalid backend name")
end

function ProfileBackend.CreateStore(BackendName, DataStoreName, Template)
	if BackendName == "ProfileStore" then
		return ProfileStore.New(DataStoreName, Template)
	end

	return ProfileService.GetProfileStore(DataStoreName, Template)
end

function ProfileBackend.StartSession(BackendName, StoreObject, ProfileKey, Config)
	local SessionConfig = type(Config) == "table" and Config or {}

	if BackendName == "ProfileStore" then
		local SessionParams = BuildProfileStoreSessionParams(SessionConfig)
		return StoreObject:StartSessionAsync(ProfileKey, SessionParams)
	end

	return StoreObject:LoadProfileAsync(ProfileKey, SessionConfig.NotReleasedHandler)
end

function ProfileBackend.BindSessionEnd(BackendName, Profile, Callback)
	if BackendName == "ProfileStore" then
		return Profile.OnSessionEnd:Connect(Callback)
	end

	return Profile:ListenToRelease(Callback)
end

function ProfileBackend.EndSession(BackendName, Profile)
	if BackendName == "ProfileStore" then
		Profile:EndSession()
		return
	end

	Profile:Release()
end

return ProfileBackend
