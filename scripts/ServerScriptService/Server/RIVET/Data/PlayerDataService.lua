-- PlayerDataService.lua
-- Long-lived profile loading and release service built around a selectable profile backend.
--
-- API:
--   PlayerDataService.Start({
--   	ProfileDataLibrary = "ProfileStore" | "ProfileService", -- defaults to Shared.CONFIG.Core.MasterConfig.ProfileDataLibrary or ProfileStore
--   	DataStoreName = "Release", -- defaults to Shared.CONFIG.Core.MasterConfig.DataStoreKey
--   	StudioDataStoreName = "Release_Studio", -- defaults to Shared.CONFIG.Core.MasterConfig.StudioDataStoreKey
--   	ProfileTemplate = {},
--   	ReplicatedKeys = {},
--   	ForceSyncKeys = {},
--   	ProfileStoreSessionParams = {}, -- only used when ProfileDataLibrary == "ProfileStore"
--   	GetRemote = RemoteFunction?, -- defaults to Communication.RIVET.Data.Get when present
--   	UpdateRemote = RemoteEvent?, -- defaults to Communication.RIVET.Data.Update when present
--   	ProfileKeyPrefix = "Player_",
--   	NotReleasedHandler = nil, -- exact ProfileService behavior; "Steal" also maps onto ProfileStore
--   	OnProfileLoaded = function(Player, Profile) end,
--   	OnBeforeProfileRelease = function(Player, Profile, Reason) end,
--   	OnProfileReleased = function(Player, Profile, Reason) end,
--   	OnProfileLoadFailed = function(Player) end,
--   	KickOnLoadFailure = true,
--   	KickOnExternalRelease = true,
--   	LoadFailedKickMessage = "Failed to load data.",
--   	ExternalReleaseKickMessage = "Your data session was released.",
--   })
--
--   PlayerDataService.IsStarted() -> boolean
--   PlayerDataService.GetSchema() -> ProfileSchemaObject?
--   PlayerDataService.GetProfileStore() -> StoreObject?
--   PlayerDataService.GetBackendName() -> string?
--   PlayerDataService.GetProfile(Player) -> Profile?
--   PlayerDataService.IsLoaded(Player) -> boolean
--   PlayerDataService.LoadPlayer(Player)
--   PlayerDataService.ReleasePlayer(Player, Reason?)
--
-- Notes:
--   This module intentionally keeps game-specific behavior out of the framework core.
--   Datastore names default from Shared.CONFIG.Core.MasterConfig, while template data and replicated key lists still come from CONFIG or game bootstrap code.
--   ProfileStore is the preferred default backend, but ProfileService remains supported for per-game selection.
--   This service never creates remotes. If you want client access, add Communication.RIVET.Data.Get and Update ahead of time.

local PlayerDataService = {}

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ConfigFolder = Shared:WaitForChild("CONFIG"):WaitForChild("Core")

local MasterConfig = require(ConfigFolder:WaitForChild("MasterConfig"))
local ProfileBackend = require(script.Parent:WaitForChild("ProfileBackend"))
local ProfileSchema = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("ProfileSchema"))
local ProfileRegistry = require(script.Parent:WaitForChild("ProfileRegistry"))
local RivetStore = require(script.Parent:WaitForChild("RivetStore"))

local IsStarted = false
local StartConfig = nil
local ActiveSchema = nil
local ActiveProfileStore = nil
local ActiveBackendName = nil

local function IsCallable(Value)
	return type(Value) == "function"
end

local function RunCallback(Callback, ...)
	if not IsCallable(Callback) then
		return
	end

	task.spawn(Callback, ...)
end

local function ResolveDefaultDataFolder()
	local Communication = ReplicatedStorage:FindFirstChild("Communication")
	if not Communication then
		return nil
	end

	local RivetFolder = Communication:FindFirstChild("RIVET")
	if not RivetFolder then
		return nil
	end

	local DataFolder = RivetFolder:FindFirstChild("Data")
	if not DataFolder then
		return nil
	end

	return DataFolder
end

local function ResolveGetRemote(Config)
	if Config.GetRemote then
		return Config.GetRemote
	end

	local DataFolder = ResolveDefaultDataFolder()
	if not DataFolder then
		return nil
	end

	local Remote = DataFolder:FindFirstChild("Get")
	if Remote and Remote:IsA("RemoteFunction") then
		return Remote
	end

	return nil
end

local function ResolveUpdateRemote(Config)
	if Config.UpdateRemote then
		return Config.UpdateRemote
	end

	local DataFolder = ResolveDefaultDataFolder()
	if not DataFolder then
		return nil
	end

	local Remote = DataFolder:FindFirstChild("Update")
	if Remote and Remote:IsA("RemoteEvent") then
		return Remote
	end

	return nil
end

local function ResolveDataStoreName(Config)
	local LiveDataStoreName = Config.DataStoreName
	if type(LiveDataStoreName) ~= "string" or LiveDataStoreName == "" then
		LiveDataStoreName = MasterConfig.DataStoreKey
	end

	local StudioDataStoreName = Config.StudioDataStoreName
	if type(StudioDataStoreName) ~= "string" or StudioDataStoreName == "" then
		StudioDataStoreName = MasterConfig.StudioDataStoreKey
	end

	if RunService:IsStudio() and type(StudioDataStoreName) == "string" and StudioDataStoreName ~= "" then
		return StudioDataStoreName
	end

	return LiveDataStoreName
end

local function ResolveBackendName(Config)
	local BackendName = Config.ProfileDataLibrary
	if type(BackendName) ~= "string" or BackendName == "" then
		BackendName = MasterConfig.ProfileDataLibrary
	end

	return ProfileBackend.ResolveBackendName(BackendName)
end

local function BuildSchema(Config)
	if type(Config.Schema) == "table" and IsCallable(Config.Schema.CloneTemplate) then
		return Config.Schema
	end

	return ProfileSchema.New({
		Template = Config.ProfileTemplate,
		ReplicatedKeys = Config.ReplicatedKeys,
		ForceSyncKeys = Config.ForceSyncKeys,
	})
end

local function BuildProfileKey(Player)
	local Prefix = type(StartConfig.ProfileKeyPrefix) == "string" and StartConfig.ProfileKeyPrefix or "Player_"

	if IsCallable(StartConfig.ProfileKeyBuilder) then
		local CustomKey = StartConfig.ProfileKeyBuilder(Player)
		if type(CustomKey) == "string" and CustomKey ~= "" then
			return CustomKey
		end
	end

	return Prefix .. Player.UserId
end

local function HandleProfileLoadFailure(Player)
	RunCallback(StartConfig.OnProfileLoadFailed, Player)

	if StartConfig.KickOnLoadFailure == false then
		return
	end

	local KickMessage = StartConfig.LoadFailedKickMessage or "Failed to load data."
	if Player.Parent == Players then
		Player:Kick(KickMessage)
	end
end

local function HandleExternalRelease(Player, Profile)
	local LoadedProfile = ProfileRegistry.Get(Player)
	if LoadedProfile ~= Profile then
		return
	end

	ProfileRegistry.Remove(Player)
	RivetStore.ClearPlayer(Player)
	RunCallback(StartConfig.OnProfileReleased, Player, Profile, "ExternalRelease")

	if StartConfig.KickOnExternalRelease == false then
		return
	end

	local KickMessage = StartConfig.ExternalReleaseKickMessage or "Your data session was released."
	if Player.Parent == Players then
		Player:Kick(KickMessage)
	end
end

local function HandleGetRequest(Player, Request)
	if type(Request) == "string" then
		if not ActiveSchema:IsReplicated(Request) then
			return nil
		end

		local Value = RivetStore.Get(Player, Request)
		if Value ~= nil then
			RivetStore.MarkReplicated(Player, Request)
		end
		return Value
	end

	if type(Request) ~= "table" then
		return nil
	end

	local Results = {}
	for _, Key in ipairs(Request) do
		if type(Key) ~= "string" then
			continue
		end
		if not ActiveSchema:IsReplicated(Key) then
			continue
		end

		local Value = RivetStore.Get(Player, Key)
		if Value ~= nil then
			RivetStore.MarkReplicated(Player, Key)
			Results[Key] = Value
		end
	end

	return Results
end

function PlayerDataService.IsStarted()
	return IsStarted
end

function PlayerDataService.GetSchema()
	return ActiveSchema
end

function PlayerDataService.GetProfileStore()
	return ActiveProfileStore
end

function PlayerDataService.GetBackendName()
	return ActiveBackendName
end

function PlayerDataService.GetProfile(Player)
	return ProfileRegistry.Get(Player)
end

function PlayerDataService.IsLoaded(Player)
	return ProfileRegistry.Has(Player)
end

function PlayerDataService.LoadPlayer(Player)
	if ProfileRegistry.Has(Player) then
		return ProfileRegistry.Get(Player)
	end

	local ProfileKey = BuildProfileKey(Player)
	local Profile = ProfileBackend.StartSession(ActiveBackendName, ActiveProfileStore, ProfileKey, StartConfig)
	if not Profile then
		HandleProfileLoadFailure(Player)
		return nil
	end

	Profile:AddUserId(Player.UserId)
	Profile:Reconcile()
	ProfileBackend.BindSessionEnd(ActiveBackendName, Profile, function()
		HandleExternalRelease(Player, Profile)
	end)

	if Player.Parent ~= Players then
		ProfileBackend.EndSession(ActiveBackendName, Profile)
		return nil
	end

	ProfileRegistry.Set(Player, Profile)
	RunCallback(StartConfig.OnProfileLoaded, Player, Profile)
	RivetStore.SyncForceKeys(Player)

	return Profile
end

function PlayerDataService.ReleasePlayer(Player, Reason)
	local Profile = ProfileRegistry.Remove(Player)
	if not Profile then
		RivetStore.ClearPlayer(Player)
		return
	end

	local ReleaseReason = type(Reason) == "string" and Reason or "ManualRelease"
	RunCallback(StartConfig.OnBeforeProfileRelease, Player, Profile, ReleaseReason)
	RivetStore.ClearPlayer(Player)
	ProfileBackend.EndSession(ActiveBackendName, Profile)
	RunCallback(StartConfig.OnProfileReleased, Player, Profile, ReleaseReason)
end

function PlayerDataService.Start(Config)
	if IsStarted then
		return
	end

	if type(Config) ~= "table" then
		error("PlayerDataService.Start requires a config table")
	end

	local ProfileStoreName = ResolveDataStoreName(Config)
	if type(ProfileStoreName) ~= "string" or ProfileStoreName == "" then
		error("PlayerDataService.Start requires a datastore name in Config or Shared.CONFIG.MasterConfig")
	end

	StartConfig = Config
	ActiveBackendName = ResolveBackendName(Config)
	ActiveSchema = BuildSchema(Config)

	local UpdateRemote = ResolveUpdateRemote(Config)
	local GetRemote = ResolveGetRemote(Config)

	RivetStore.Configure({
		ProfileRegistry = ProfileRegistry,
		Schema = ActiveSchema,
		UpdateRemote = UpdateRemote,
	})

	ActiveProfileStore = ProfileBackend.CreateStore(ActiveBackendName, ProfileStoreName, ActiveSchema:CloneTemplate())

	if GetRemote then
		GetRemote.OnServerInvoke = HandleGetRequest
	end

	Players.PlayerAdded:Connect(function(Player)
		PlayerDataService.LoadPlayer(Player)
	end)

	Players.PlayerRemoving:Connect(function(Player)
		PlayerDataService.ReleasePlayer(Player, "PlayerRemoving")
	end)

	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(PlayerDataService.LoadPlayer, Player)
	end

	IsStarted = true
end

return PlayerDataService
