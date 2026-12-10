-- IslandPermissionService.luau
--
-- Who is allowed to work on whose island.
--
-- A player grants another player permission, and that player may then chop and mine on their plots.
--
-- THE DROPS GO TO THE ISLAND'S OWNER, NOT TO WHOEVER SWUNG. This header said the opposite until
-- v3.9.24 and had done for a long time; ResourceNodeService pays GetPlotOwner(Node) and its client
-- deliberately withholds the material pop and the fruit pickup from a helper for exactly that reason.
-- Granting access buys you a friend who can work your island for you - the helper gets the swing, the
-- sound and the friendship meter, and no materials.
--
-- PERSISTED SINCE v3.9.23. It was SESSION ONLY, and the paragraph that used to sit here argued that
-- was a safety property: permission is a thing you hand a friend standing next to you, and nothing
-- that gives another account access to your island should survive into a session you did not agree
-- to. Marc asked for the opposite - "when you give your friend permission it should save when you or
-- them leave" - so a grant is now a STANDING ARRANGEMENT that outlives both parties leaving.
--
-- Two things follow from that, and both are load-bearing:
--
--   THE LIST LIVES ON THE OWNER'S SAVE, not the grantee's. It is the owner's decision to make and
--   the owner's to take back, and an island only exists while its owner is in the server - so a
--   grant can never be used against a profile that is not loaded.
--
--   A GRANT MUST STAY REVOKABLE WHEN THE GRANTEE IS NOT HERE. Otherwise the only way to withdraw
--   access would be to wait for that player to rejoin. So a REVOKE is accepted for any user id,
--   while a GRANT still requires the target to be in the server - you hand access to somebody who is
--   standing there, and take it back whenever you like.
--
-- THIS MODULE IS THE AUTHORITY. The menu asks it to change something and redraws from what it pushes
-- back; it never assumes a grant succeeded. Every gate in the resource system asks IsAllowed.
--
-- TWO PERMISSIONS SINCE v3.9.486 [Marc: "make a new permission for decorations"]. "Help" is the one above -
-- chop and mine. "Decorate" lets a friend place and pick up decorations on your island (the island's own,
-- from your inventory - see DecorationService). Separate lists, separately saved (IslandDecorPermissions),
-- granted and revoked one at a time from the same menu, so trusting a friend with your trees does not hand
-- them your layout. Every rule below - the owner's save, grant-needs-presence, revoke-any-time - applies to
-- both exactly the same way.
--
-- API:
--   IslandPermissionService.Start()
--   IslandPermissionService.IsAllowed(Owner, Player, Kind?) -> boolean    Kind "Help" (default) | "Decorate"
--   IslandPermissionService.GetGranted(Owner, Kind?) -> { [UserId] = true }
--
-- WIRE (Permissions.State, server -> client): (OwnerHelpList?, AllowedHelp?, OwnerDecorList?, AllowedDecor?).
-- The first two are what they always were; the decoration halves ride in third and fourth place, so every
-- listener written before them reads exactly what it read before. Permissions.Set takes (TargetId, Allow,
-- Kind?), Kind defaulting to Help.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ServerFolder = script.Parent.Parent.Parent
local GameStore = require(ServerFolder:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))

local IslandPermissionService = {}

local IsStarted = false

-- The profile key. Not replicated: the menu is drawn from this module's own push, and no other
-- player's client has any business holding somebody's access list.
local StoreKey = "IslandPermissions"
local DecorStoreKey = "IslandDecorPermissions"

-- Granted[OwnerUserId][TargetUserId] = true. NUMBERS, and keyed by USER ID rather than by the Player
-- instances this used to hold - an instance stops existing when its player leaves, which was exactly
-- the mechanism that made the old table session-only.
local Granted = {}
-- The same shape for the decoration permission.
local DecorGranted = {}

local function NormaliseKind(Kind)
	return Kind == "Decorate" and "Decorate" or "Help"
end

local function ListFor(Kind)
	return NormaliseKind(Kind) == "Decorate" and DecorGranted or Granted
end

-- Owners whose saved list has been read. A swing checked before the read lands is refused, which is
-- correct rather than merely safe: the owner has only just joined and their island is still building.
local Loaded = {}

-- ON THE WIRE IT IS AN ARRAY OF NUMBERS; IN THE SAVE IT IS A DICTIONARY WITH STRING KEYS.
--
-- The save shape is not a style choice, and the reason is worse than "a DataStore refuses number
-- keys" - MEASURED, it accepts them and hands them back as STRINGS. So a table written as
-- Entries[156] = true reads back as Entries["156"], every lookup by number misses, and the owner
-- silently loses every grant on their next session with nothing logged anywhere.
--
-- Converting in one direction in each of these two functions, and nowhere else, is what stops that:
-- everything above them deals in numbers only.
local function Serialise(Entries)
	local Saved = {}
	for UserId in pairs(Entries or {}) do
		Saved[tostring(UserId)] = true
	end

	return Saved
end

local function Deserialise(Saved)
	local Entries = {}
	for Key, Value in pairs(Saved or {}) do
		local UserId = tonumber(Key)
		if UserId and Value then
			Entries[UserId] = true
		end
	end

	return Entries
end

local StateRemote = nil
local SetRemote = nil

-- Everyone the owner has granted, as a list of user ids the client can draw.
--
-- NO LONGER FILTERED TO PLAYERS WHO ARE HERE. It used to skip anyone whose instance had gone, which
-- was right when a grant died with the session and is wrong now: an absent grantee the owner cannot
-- see is an absent grantee the owner cannot revoke. The menu resolves the names it does not know.
local function BuildState(OwnerUserId, Kind)
	local List = {}
	for UserId in pairs(ListFor(Kind)[OwnerUserId] or {}) do
		table.insert(List, UserId)
	end

	-- Sorted so the menu does not reshuffle its own rows between two pushes that say the same thing.
	table.sort(List)

	return List
end

local function PushState(Owner)
	if StateRemote and Owner.Parent then
		StateRemote:FireClient(Owner, BuildState(Owner.UserId, "Help"), nil, BuildState(Owner.UserId, "Decorate"))
	end
end

-- Also told the player whose access changed, so their own client gate updates without waiting to be
-- refused by the server.
local function PushGrantee(Player)
	if not StateRemote or not Player.Parent then
		return
	end

	-- Only owners who are actually in the server: this is the list of islands the player may work, and
	-- an absent owner has no island loaded to work on.
	local Allowed = {}
	local AllowedDecor = {}
	for _, Owner in ipairs(Players:GetPlayers()) do
		local Entries = Granted[Owner.UserId]
		if Entries and Entries[Player.UserId] then
			table.insert(Allowed, Owner.UserId)
		end
		local DecorEntries = DecorGranted[Owner.UserId]
		if DecorEntries and DecorEntries[Player.UserId] then
			table.insert(AllowedDecor, Owner.UserId)
		end
	end

	-- A second argument rather than a second remote: the client needs both halves and this way they
	-- cannot arrive out of step with each other. The decoration half is the fourth (v3.9.486).
	StateRemote:FireClient(Player, nil, Allowed, nil, AllowedDecor)
end

function IslandPermissionService.IsAllowed(Owner, Player, Kind)
	if typeof(Owner) ~= "Instance" or typeof(Player) ~= "Instance" then
		return false
	end

	-- Your own island is always yours. Checked here rather than at every call site so no gate can
	-- forget it.
	if Owner == Player then
		return true
	end

	local Entries = ListFor(Kind)[Owner.UserId]
	return (Entries ~= nil) and (Entries[Player.UserId] == true)
end

function IslandPermissionService.GetGranted(Owner, Kind)
	return ListFor(Kind)[Owner.UserId] or {}
end

local function SetPermission(Owner, TargetId, Allow, Kind)
	if typeof(Owner) ~= "Instance" or not Owner:IsA("Player") then
		return
	end

	TargetId = tonumber(TargetId)
	-- A whole positive number, because this is about to become a key in the owner's save and anything
	-- else would sit there forever as a row the menu cannot draw.
	if not TargetId or TargetId ~= math.floor(TargetId) or TargetId <= 0 or TargetId == Owner.UserId then
		return
	end

	-- A GRANT NEEDS THE TARGET PRESENT; A REVOKE DOES NOT. See the header. Without the asymmetry a
	-- persisted grant could only be withdrawn while its holder happened to be in the server.
	local Target = Players:GetPlayerByUserId(TargetId)
	if Allow and not Target then
		return
	end

	-- Refused rather than queued: the owner's saved list has not been read yet, and writing now would
	-- overwrite it with whatever this half-built table holds.
	if not Loaded[Owner.UserId] then
		return
	end

	local List = ListFor(Kind)
	local Entries = List[Owner.UserId] or {}
	List[Owner.UserId] = Entries

	-- THE SAVE IS SKIPPED WHEN NOTHING CHANGED; THE PUSH IS NOT. The menu's contract is that a press
	-- repaints from server truth, so a press that turns out to be a no-op still has to answer - a
	-- silent return would leave a row showing whatever the client thought before it pressed.
	if Entries[TargetId] ~= (Allow or nil) then
		Entries[TargetId] = Allow or nil

		-- WRITTEN THROUGH ON EVERY CHANGE, not gathered up at leave time. A grant made a second before
		-- a crash or a rejoin is a grant the owner believes they made.
		GameStore.Set(Owner, NormaliseKind(Kind) == "Decorate" and DecorStoreKey or StoreKey, Serialise(Entries))
	end

	PushState(Owner)
	if Target then
		PushGrantee(Target)
	end
end

-- Reads the owner's saved list into memory, once, on join.
local function Load(Owner)
	if Loaded[Owner.UserId] then
		return
	end

	local Ok, Saved = pcall(function()
		return GameStore.Get(Owner, StoreKey, 30)
	end)
	-- The profile has answered by now, so the second read does not wait.
	local DecorOk, DecorSaved = pcall(function()
		return GameStore.Get(Owner, DecorStoreKey, 5)
	end)

	-- Their instance can be gone by the time the profile arrives.
	if not Owner.Parent then
		return
	end

	Granted[Owner.UserId] = Deserialise(Ok and Saved or nil)
	DecorGranted[Owner.UserId] = Deserialise(DecorOk and DecorSaved or nil)
	Loaded[Owner.UserId] = true

	PushState(Owner)

	-- EVERY GRANTEE ALREADY IN THE SERVER IS RE-TOLD, because their own push happened while this list
	-- was still empty. Without this, a player who was here before the owner joined would be refused
	-- their own swings on an island they have standing access to.
	for _, Player in ipairs(Players:GetPlayers()) do
		if Player ~= Owner and (Granted[Owner.UserId][Player.UserId] or DecorGranted[Owner.UserId][Player.UserId]) then
			PushGrantee(Player)
		end
	end
end

function IslandPermissionService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Permissions")

	StateRemote = Folder:WaitForChild("State")
	SetRemote = Folder:WaitForChild("Set")
	local RequestRemote = Folder:WaitForChild("Request", 10)

	-- CLIENTS ASK, RATHER THAN ONLY BEING TOLD.
	--
	-- Every push is a FireClient, and FireClient to a client whose listener has not connected yet is
	-- simply lost - there is no queue. A client that joins, or whose controller finishes starting a
	-- moment after a grant lands, would otherwise never learn it had access and would refuse its own
	-- swings locally for the rest of the session.
	--
	-- This is the same hole PurchaseManager had with gamepass ownership: pushed once, missed forever.
	if RequestRemote then
		RequestRemote.OnServerEvent:Connect(function(Player)
			PushState(Player)
			PushGrantee(Player)
		end)
	end

	SetRemote.OnServerEvent:Connect(function(Player, TargetId, Allow, Kind)
		-- The OWNER is always the firing player. A client cannot name whose island it is granting
		-- access to, so a forged call can only ever change that player's own permissions.
		SetPermission(Player, TargetId, Allow == true, NormaliseKind(Kind))
	end)

	Players.PlayerRemoving:Connect(function(Player)
		-- NOTHING IS REVOKED HERE ANY MORE, and that is the whole feature. This used to drop the
		-- leaver's own grants AND every grant made to them, which is what made permission last exactly
		-- as long as the shorter of two sessions.
		--
		-- Only the in-memory copy of the LEAVER'S OWN list is dropped, and only because it is now dead
		-- weight - it is already saved, and it would otherwise sit in this table for the life of the
		-- server. Grants made TO them stay exactly where they are, on their owners.
		Granted[Player.UserId] = nil
		DecorGranted[Player.UserId] = nil
		Loaded[Player.UserId] = nil

		-- Owners with the menu open are still repainted, so a row for somebody who has just gone stops
		-- claiming they are here. The grant itself is untouched.
		for _, Owner in ipairs(Players:GetPlayers()) do
			local Entries = Granted[Owner.UserId]
			local DecorEntries = DecorGranted[Owner.UserId]
			if (Entries and Entries[Player.UserId]) or (DecorEntries and DecorEntries[Player.UserId]) then
				PushState(Owner)
			end
		end
	end)

	Players.PlayerAdded:Connect(function(Player)
		task.spawn(Load, Player)

		-- The other half: which islands THIS player may work. Deferred rather than waited on, so a
		-- client that is ready before any profile is gets an answer either way.
		task.defer(function()
			PushGrantee(Player)
		end)
	end)

	-- Anyone already in when this starts. Start() runs from GameBootstrap, which can finish after the
	-- first player has joined in Studio and always does on a server restart.
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(Load, Player)
	end
end

return IslandPermissionService
