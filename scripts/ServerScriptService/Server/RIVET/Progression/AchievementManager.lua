-- AchievementManager.lua
-- Tracks achievement progress, saves batched updates, and grants stage rewards.
--
-- API:
--   AchievementManager.Advance(Player, Name, Increment, SpecificStage?)
--   AchievementManager.UnloadPlayer(Player)   -- drop cached progress and re-read the profile
--
-- THE CACHE IS AUTHORITATIVE WHILE A PLAYER IS IN THE SERVER, which matters to anything that wipes
-- a profile IN PLACE. Cache[Player] outlives a wipe and the batched save below would write it
-- straight back over the fresh data. UnloadPlayer is the way to tell this module the profile moved
-- underneath it; PushUpdate also self-heals if nobody does. See both below.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Communication = ReplicatedStorage:WaitForChild("Communication")
local RivetFolder = (script:FindFirstAncestor("Server") or ServerScriptService):WaitForChild("RIVET")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
-- Resolved the same way RivetFolder is on the line above: ServerRoot was a name I invented and
-- does not exist in this file.
local InventoryService = require((script:FindFirstAncestor("Server") or ServerScriptService)
	:WaitForChild("GAME"):WaitForChild("Inventory"):WaitForChild("InventoryService"))
local InventoryManager = require(RivetFolder:WaitForChild("Inventory"):WaitForChild("InventoryManager"))
local Timer = require(Shared:WaitForChild("RIVET"):WaitForChild("Timing"):WaitForChild("Timer"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local AchievementCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("AchievementCatalog"))

local ClaimedRemote = Communication:WaitForChild("GAME"):WaitForChild("Achievements"):WaitForChild("Claimed")

local AchievementManager = {}

local Cache = {}
local UpdatedPlayers = {}

-- Whether THIS module has written a non-empty save for a player during this session.
--
-- The wipe detector in PushUpdate needs it. "Stored is empty" on its own cannot tell a profile that
-- was just wiped from a player who simply has not earned anything yet - and the second is how every
-- new player starts, so acting on it alone throws away the progress of anyone fresh.
-- Having saved once is what makes a later empty read mean something CHANGED underneath us.
local SavedThisSession = {}
local CollectRemote = Communication:WaitForChild("GAME"):WaitForChild("Achievements"):WaitForChild("Collect")
local StateRemote = Communication:WaitForChild("GAME"):WaitForChild("Achievements"):WaitForChild("State")

-- Sends a player their own progress.
--
-- Separate from PushUpdate, which only SAVES: the two happen at different rates. Saving is batched
-- every two seconds, but the client wants to see a bar move as soon as it moves.
local function SendState(Player)
	if not StateRemote then
		return
	end

	local AchievementData = Cache[Player] or GameStore.Get(Player, "AchievementData") or {}
	Cache[Player] = AchievementData
	StateRemote:FireClient(Player, AchievementData)
end

local function PushUpdate(Player)
	local AchievementData = Cache[Player]
	if not AchievementData then
		return
	end

	-- NEVER WRITE A CACHE THE PROFILE HAS BEEN WIPED OUT FROM UNDER.
	--
	-- An in-place wipe (/reset-data) clears the saved key while this module is still holding the old
	-- progress in Cache, and the next batched save put every achievement straight back - MEASURED: a
	-- reset left TreesFelled on 507 and re-saved it a minute later.
	--
	-- THE SIGNAL IS NOT "STORED IS EMPTY". That was the first attempt and it is wrong: a wipe restores
	-- the template value, which for AchievementData is {}, and that is ALSO exactly what a player who
	-- has never earned anything reads as. Acting on it alone discarded every fresh player's progress
	-- on the first save and no achievement could ever be earned again.
	--
	-- The signal is "stored is empty AND WE HAVE ALREADY SAVED SOMETHING THIS SESSION", which can only
	-- mean the profile changed underneath us. Checking for nil would never fire either, and comparing
	-- table identity cannot work since Get returns a deep copy.
	--
	-- Timeout 0 so this cannot yield: it runs on the 2s save loop for every updated player, and
	-- WaitForProfile with no timeout would sit there waiting on an unloaded profile.
	if SavedThisSession[Player] then
		local Stored = GameStore.Get(Player, "AchievementData", 0)
		if type(Stored) == "table" and next(Stored) == nil then
			Cache[Player] = nil
			UpdatedPlayers[Player] = nil
			SavedThisSession[Player] = nil
			SendState(Player)
			return
		end
	end

	GameStore.Set(Player, "AchievementData", AchievementData)
	if next(AchievementData) ~= nil then
		SavedThisSession[Player] = true
	end
	UpdatedPlayers[Player] = nil
	SendState(Player)
end

-- Advances Playtime once a minute.
--
-- Nothing in the game updates TotalPlaytime, so this counts on its own rather than reading a
-- field that never changes. A minute is the unit the catalogue's stages use.
--
-- One thread per player, cleared on leave so a rejoin cannot stack a second ticker.
local PlaytimeThreads = {}

local function StartPlaytimeTicker(Player)
	if PlaytimeThreads[Player] then
		return
	end

	PlaytimeThreads[Player] = true
	task.spawn(function()
		while Player.Parent do
			task.wait(60)
			if Player.Parent then
				AchievementManager.Advance(Player, "Playtime", 1)
			end
		end
		PlaytimeThreads[Player] = nil
	end)
end

Players.PlayerAdded:Connect(StartPlaytimeTicker)
for _, Player in ipairs(Players:GetPlayers()) do
	StartPlaytimeTicker(Player)
end

Players.PlayerRemoving:Connect(function(Player)
	PlaytimeThreads[Player] = nil
end)

function AchievementManager.Advance(Player, Name, Increment, SpecificStage)
	if type(Name) ~= "string" then
		return
	end

	local Definition = AchievementCatalog.Definitions[Name]
	if not Definition or type(Definition.Stages) ~= "table" then
		return
	end

	if not Cache[Player] then
		Cache[Player] = GameStore.Get(Player, "AchievementData") or {}
	end

	local AchievementData = Cache[Player]
	local Entry = AchievementData[Name] or {
		Stage = 1,
		Progress = 0,
	}
	local StageDefinition = Definition.Stages[Entry.Stage]
	if not StageDefinition then
		return
	end
	if SpecificStage and Entry.Stage ~= SpecificStage then
		return
	end

	local Needed = tonumber(StageDefinition.Needed) or 0
	if SpecificStage then
		Entry.Progress = math.clamp((tonumber(Entry.Progress) or 0) + (tonumber(Increment) or 0), 0, Needed)
	else
		Entry.Progress = (tonumber(Entry.Progress) or 0) + (tonumber(Increment) or 0)
	end

	AchievementData[Name] = Entry
	Cache[Player] = AchievementData
	UpdatedPlayers[Player] = true
end

local function CollectAchievement(Player, Name)
	if type(Name) ~= "string" then
		return
	end

	local Definition = AchievementCatalog.Definitions[Name]
	if not Definition or type(Definition.Stages) ~= "table" then
		return
	end

	if not Cache[Player] then
		Cache[Player] = GameStore.Get(Player, "AchievementData") or {}
	end

	local AchievementData = Cache[Player]
	local Entry = AchievementData[Name] or {
		Stage = 1,
		Progress = 0,
	}
	local StageDefinition = Definition.Stages[Entry.Stage]
	if not StageDefinition then
		return
	end

	local Needed = tonumber(StageDefinition.Needed) or 0
	if Entry.Progress < Needed then
		return
	end

	for ItemName, Count in pairs(StageDefinition.Rewards or {}) do
		-- CURRENCY goes to the wallet, not the item inventory.
		--
		-- GiveItem only handles catalogue items, and Cash is not one - it is a wallet value. Routing
		-- a cash reward through GiveItem would have silently done nothing, which is the worst kind of
		-- failure: the toast still fires and the player is simply not paid.
		if StageDefinition.Currencies and StageDefinition.Currencies[ItemName] then
			InventoryService.GrantCurrency(Player, ItemName, Count)
		else
			InventoryManager.GiveItem(Player, ItemName, Count)
		end
	end

	ToastsService:SpawnNotification("Added to inventory!", 6, Color3.fromRGB(143, 69, 255), Player, "Sparkles", StageDefinition.Rewards)

	-- The client is told so it can celebrate: the server cannot play a local sound or throw
	-- fireworks around one player, and firing this from the client instead would let anyone trigger
	-- the effect without earning it.
	if ClaimedRemote then
		ClaimedRemote:FireClient(Player, Name)
	end

	Entry.Stage += 1
	Entry.Progress -= Needed
	AchievementData[Name] = Entry
	Cache[Player] = AchievementData
	PushUpdate(Player)
end

CollectRemote.OnServerEvent:Connect(CollectAchievement)

Players.PlayerAdded:Connect(function(Player)
	-- Sent on join once the profile has had a chance to load, so the menu is correct the first time
	-- it is opened rather than empty until something advances.
	task.spawn(function()
		task.wait(2)
		if Player.Parent then
			SendState(Player)
		end
	end)
end)

for _, Player in ipairs(Players:GetPlayers()) do
	SendState(Player)
end

Timer.New(2):Connect(function()
	for _, Player in ipairs(Players:GetPlayers()) do
		if UpdatedPlayers[Player] == true then
			PushUpdate(Player)
		end
	end
end)

Players.PlayerRemoving:Connect(function(Player)
	UpdatedPlayers[Player] = nil
	Cache[Player] = nil
	SavedThisSession[Player] = nil
end)

-- Drop everything held for a player who is STAYING in the server.
--
-- Same clearing the PlayerRemoving handler above does, exposed so an in-place profile wipe can say
-- so explicitly rather than relying on PushUpdate noticing. Advance and SendState both re-read the
-- profile when the cache is empty, so this is all that is needed to pick the new data up.
--
-- SendState afterwards so the player's menu clears too - the client holds its own copy of the last
-- state it was sent and would otherwise keep drawing the old bars until something advanced.
function AchievementManager.UnloadPlayer(Player)
	if typeof(Player) ~= "Instance" then
		return
	end

	UpdatedPlayers[Player] = nil
	Cache[Player] = nil
	-- CLEARED TOO, or the wipe detector above would fire on this player's very next save: the profile
	-- is legitimately empty straight after a wipe, and a leftover "we saved once" flag would read that
	-- as a second wipe and discard their fresh progress forever.
	SavedThisSession[Player] = nil
	SendState(Player)
end

return AchievementManager
