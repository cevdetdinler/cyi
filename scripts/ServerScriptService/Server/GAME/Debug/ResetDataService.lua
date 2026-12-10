-- ResetDataService.lua
-- Server half of the /reset-data developer command.
--
-- Wipes the caller's profile back to PlayerDataTemplate.Template and then rebuilds their island and
-- workers IN PLACE. No kick, no teleport, no rejoin - the player never leaves the server. A real
-- TeleportService rejoin would have been the obvious way to get a fresh load, but teleports are
-- blocked in Studio playtests, which is the one place this command is actually for.
--
-- API:
--   ResetDataService.Start()
--   ResetDataService.Reset(Player) -> boolean, Reason?
--
-- ACCESS IS CHECKED HERE, NOT IN THE CONTROLLER. The client half only forwards a chat command; it
-- decides nothing, and firing the remote by hand gets the same answer as typing the command.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SharedConfig = Shared:WaitForChild("CONFIG")
local ResetDataConfig = require(SharedConfig:WaitForChild("Data"):WaitForChild("ResetDataConfig"))
local PlayerDataTemplate = require(SharedConfig:WaitForChild("Data"):WaitForChild("PlayerDataTemplate"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local ServerRoot = script:FindFirstAncestor("Server")
local GameFolder = script:FindFirstAncestor("GAME")
local GameStore = require(ServerRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))
local PlotService = require(GameFolder:WaitForChild("World"):WaitForChild("PlotService"))
local WorkerService = require(GameFolder:WaitForChild("Workers"):WaitForChild("WorkerService"))
local ProcessingService = require(GameFolder:WaitForChild("Processing"):WaitForChild("ProcessingService"))
local ItemSpawnService = require(GameFolder:WaitForChild("ItemSpawns"):WaitForChild("ItemSpawnService"))
local ToolUpgradeService = require(GameFolder:WaitForChild("Tools"):WaitForChild("ToolUpgradeService"))
local PowerService = require(GameFolder:WaitForChild("Powers"):WaitForChild("PowerService"))
local MegaTreeService = require(GameFolder:WaitForChild("World"):WaitForChild("MegaTreeService"))
-- Through the shim, not AchievementManager directly: the manager runs remote lookups, a player loop
-- and a timer at module scope, and requiring it here would put all of that in this service's
-- critical path. The shim resolves it lazily and swallows failures.
local Achievements = require(GameFolder:WaitForChild("Progression"):WaitForChild("Achievements"))
local LeaderboardService = require(GameFolder:WaitForChild("Progression"):WaitForChild("LeaderboardService"))

local ResetDataService = {}

local IsStarted = false

-- Both a debounce and a re-entry guard. A reset takes several frames to tear down and rebuild, and
-- running a second one inside that window would destroy the island the first one is still building.
local LastResetClock = {}
local InFlight = {}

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

function ResetDataService.IsAllowed(Player)
	if ResetDataConfig.Enabled == false then
		return false, "Disabled"
	end

	if ResetDataConfig.StudioAlwaysAllowed ~= false and RunService:IsStudio() then
		return true
	end

	local Allowed = ResetDataConfig.AllowedUserIds
	if type(Allowed) == "table" and table.find(Allowed, Player.UserId) then
		return true
	end

	return false, "NotAllowed"
end

-- ORDER MATTERS AND IS THE WHOLE TRICK.
--
-- Teardown has to come BEFORE the wipe, and the wipe BEFORE the rebuild. PlotService caches the
-- player's unlocked plot list in SessionUnlockedPlots and reads it in preference to the save, and only
-- its teardown clears that cache - so a reset that wiped first would clear the profile and then
-- rebuild the old 46-tile island straight back out of memory.
function ResetDataService.Reset(Player)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false, "BadPlayer"
	end

	local Allowed, DeniedReason = ResetDataService.IsAllowed(Player)
	if not Allowed then
		return false, DeniedReason
	end

	if InFlight[Player] then
		return false, "InFlight"
	end

	local Now = os.clock()
	local Last = LastResetClock[Player]
	if Last and Now - Last < (tonumber(ResetDataConfig.DebounceSeconds) or 3) then
		return false, "Debounced"
	end

	InFlight[Player] = true
	LastResetClock[Player] = Now

	local Ok, Err = pcall(function()
		-- 1. The character goes first. Everything it is standing on is about to be destroyed, and a
		--    character left in place would spend the rebuild falling through the hole where the island
		--    used to be. Cleared rather than left for LoadCharacter to replace, so nothing is ever
		--    simulated over empty space.
		local Character = Player.Character
		Player.Character = nil
		if Character then
			Character:Destroy()
		end

		-- 2. Teardown, workers before plots: rigs are parented to the plot folder, so despawning them
		--    through their own service keeps the records and the instances in step instead of letting
		--    Plot:Destroy take the rigs out from under a runtime that still thinks they are alive.
		--
		--    KeepIsland is passed so the Plot, Origin and Land folders SURVIVE and only the tiles inside
		--    Land are removed. A reset is not a leave: the client resolves its LandFolder once at
		--    startup and holds it forever, so replacing the folder leaves every client-side reader
		--    pointing at a dead instance - which showed up first as buy pads that never came back.
		--
		--    AND THE PROCESSORS. A running queue is SESSION state with a live loop behind it, not part of
		--    the profile, so step 3 does not touch it - the machine kept converting straight through the
		--    reset and paid the old queue's output into the brand new profile. Measured before the fix: a
		--    reset with 22 logs queued left the player holding 21 Planks and nothing else.
		--
		--    THE GENERAL TRAP, worth stating once: wiping the SAVE does not stop anything already RUNNING.
		--    Any service holding per-player runtime needs an explicit teardown here; the profile wipe on
		--    its own only ever gets the parts of a player that were written down.
		--    AND THE SPAWNED ITEMS. Bombs and lucky blocks are parented to the PLOT FOLDER, beside Land
		--    rather than inside it, so emptying Land walks straight past them and they were left hanging
		--    over the hole where their tile used to be.
		--    AND THE POWERS. A power won from a lucky block is a timer in PowerService plus a couple of
		--    attributes on the Player, with nothing written down anywhere - so step 3 has nothing to wipe
		--    and a reset player kept felling their brand new island in one hit, aura still on, HUD still
		--    counting down. Which is the same trap as the processors, one layer along.
		--    AND THE MEGA TREE. Its hit count is deliberately SESSION state - a half-chopped tree is whole
		--    again when you rejoin - so the profile has nothing to wipe, and the felled flag sat in memory
		--    through the reset. The rebuild put a whole tree back that the server refused every hit on.
		--    ResetPlayer rather than UnloadPlayer, because the CLIENT caches the count too and a reset,
		--    unlike a leave, has someone left to tell.
		WorkerService.UnloadPlayer(Player)
		PlotService.UnloadPlayer(Player, true)
		ProcessingService.UnloadPlayer(Player)
		ItemSpawnService.UnloadPlayer(Player)
		PowerService.UnloadPlayer(Player)
		MegaTreeService.ResetPlayer(Player)

		-- 3. The wipe. Every key in the template, not a hand-listed subset - a key added to the template
		--    later is then reset by this without anyone remembering to come back here.
		for Key, Value in pairs(PlayerDataTemplate.Template) do
			GameStore.Set(Player, Key, DeepCopy(Value))
		end

		-- 4. Push the whole value to the client for every replicated key. Set alone replicates as a DIFF
		--    patch, and "every field deleted" is exactly the patch worth not relying on; Sync sends the
		--    value entire.
		for _, Key in ipairs(PlayerDataTemplate.ReplicatedKeys) do
			GameStore.Sync(Player, Key)
		end

		-- 5. Re-publish the tool levels. They are MIRRORED from the profile onto the Player as attributes
		--    and the wipe above only touched the profile, so the attribute went on reading the old level
		--    while the save said 1. ResourceNodeService gates a chop on the ATTRIBUTE - which is exactly
		--    how a freshly reset player could still cut bamboo with a level 1 axe.
		--
		--    This is step 2's trap one layer up, and worth stating in its own right: wiping the SAVE does
		--    not update anything that MIRRORED it either. Runtime state needs a teardown; mirrored state
		--    needs a re-publish.
		ToolUpgradeService.PublishAll(Player)

		-- 5b. Drop the cached achievement progress. AchievementManager caches a player's achievements for
		--     as long as they are in the server and only drops that cache on PlayerRemoving - which a
		--     reset deliberately is not. Step 3 wiped the saved key while the old numbers sat in memory,
		--     and the manager's batched save then wrote every one of them straight back. MEASURED before
		--     the fix: a reset left TreesFelled on 507 and re-saved it a minute later, along with
		--     RocksMined, Playtime and the rest.
		--
		--     AFTER THE WIPE, NOT WITH THE TEARDOWNS IN STEP 2, and the ordering is the whole point:
		--     clearing the cache also pushes fresh state to the client, which RE-READS the profile. Run
		--     before step 3 it would read the profile that has not been wiped yet and cache the old
		--     numbers straight back - the same bug, one step earlier.
		--
		--     This is step 5's rule rather than step 2's: cached state that MIRRORS the save has to be
		--     refreshed after the wipe, exactly like the tool levels above.
		Achievements.UnloadPlayer(Player)

		-- 5b-ii. Take them OFF the global leaderboards [v3.9.53, Marc: "reset data should wipe their
		--     data in my opinion"].
		--
		--     THE PROFILE WIPE ALONE DID NOT DO THIS, and the reason is two correct rules colliding.
		--     Step 3 zeroes TotalPlaytime, TotalCashEarned and MaterialsDestroyed - but the leaderboard
		--     refuses to WRITE a zero (v3.9.42, so a young board is not fifty players tied at nothing),
		--     so the reset player's old entry was never overwritten and they kept their rank forever.
		--     Nothing in the game had ever called RemoveAsync on those stores.
		--
		--     AFTER THE WIPE for the same reason as everything else in step 5: the boards are painted
		--     from the ordered store rather than from anyone's profile, so the removal only sticks once
		--     the numbers behind it are already zero.
		LeaderboardService.ClearPlayer(Player)

		-- 5c. Re-seed the passive producers. Step 3 wipes EVERY key in the template, GameInventoryState
		--     included, and that key's template value carries an empty Producers table - so the wipe
		--     deletes them. They are seeded once, on join, and a reset is deliberately not a join, so
		--     nothing put them back: ProducerService then ticked an empty table for the rest of the
		--     session. MEASURED: after a reset the Bee Hive's bar sat empty on a static 3:00 forever and
		--     could never be claimed - and since expanding is how you reach tile 2,6 again after a
		--     reset, it looked like /expand-island had broken the hive.
		--
		--     This is step 5's rule in its third form. Runtime state needs a teardown, mirrored state
		--     needs a re-publish, and state the profile is meant to CARRY but that only a service ever
		--     seeds needs re-seeding. A new producer owner belongs on this list.
		--
		--     Required HERE rather than at the top of the file: BeeHiveService pulls in the whole
		--     inventory stack, and this service's load must not wait on it. Same reasoning as the
		--     Achievements shim above. By the time a reset can run, the module is long since cached.
		local BeeHiveService = require(GameFolder:WaitForChild("World"):WaitForChild("BeeHiveService"))
		BeeHiveService.LoadPlayer(Player)

		-- 5d. Drop the cached gift progress, same story as the achievements above. RewardsService caches
		--     a player's timed and daily state for the whole session and only clears it on
		--     PlayerRemoving, and its accrual loop writes that cache back to the profile every five
		--     seconds - so a reset wiped the key and the loop restored it before the player had finished
		--     reading the toast. Every gift stayed claimed.
		--
		--     ResetPlayer rather than UnloadPlayer, because the CLIENT caches the state too: it would
		--     have kept drawing ticked-off gifts over a profile that no longer had any.
		--
		--     AFTER THE WIPE for the same reason as 5b - it re-reads the profile on its way out.
		local RewardsService = require(GameFolder:WaitForChild("Progression"):WaitForChild("RewardsService"))
		RewardsService.ResetPlayer(Player)

		-- 5e. Same story again for the Lucky Pack ladder. It caches progress for the session and writes
		--     it back, so without this the wipe is undone by the next save and the ladder stays where it
		--     was. AFTER the wipe, for the same reason as 5b and 5d.
		local LuckyPackService = require(GameFolder:WaitForChild("Shop"):WaitForChild("LuckyPackService"))
		LuckyPackService.ResetPlayer(Player)

		-- 5f. And the starter pack, which caches banked playtime and the purchased flag.
		local StarterPackService = require(GameFolder:WaitForChild("Shop"):WaitForChild("StarterPackService"))
		StarterPackService.ResetPlayer(Player)

		-- 5g. And the friendship meter, which caches day-stamped bars.
		local FriendshipService = require(GameFolder:WaitForChild("World"):WaitForChild("FriendshipService"))
		FriendshipService.ResetPlayer(Player)

		-- 5h. PETS, THE FARM AND THE FREE EGG (v3.9.431) [Marc: "why can't i send the dog to the farm"]. All
		--     three mirror the save onto player attributes once, on join, and nothing re-ran that here - so
		--     after a wipe the menus kept showing the old pets, the pet data stayed unconverted, and the
		--     next hatch had no entry: the Farm menu's Dog was a pet the server no longer had, and every tap
		--     on it was refused without a word. Order: pets first (the others read its PetList).
		local PetsFolder = GameFolder:WaitForChild("Pets")
		for _, Name in ipairs({ "PetService", "EggService", "FarmService" }) do
			local Module = PetsFolder:FindFirstChild(Name)
			local Service = Module and require(Module)
			if Service and Service.ResetPlayer then
				Service.ResetPlayer(Player)
			end
		end

		-- 5i. DECORATIONS (v3.9.461). DecorationService caches the inventory and the placed list and mirrors
		--     the inventory onto an attribute, so it re-reads the wiped profile here; its models and what
		--     they were hiding go with the old tiles. BEFORE step 6, so the rebuilt island has nothing on it.
		local DecorationModule = GameFolder:WaitForChild("World"):FindFirstChild("DecorationService")
		if DecorationModule then
			require(DecorationModule).ResetPlayer(Player)
		end

		-- 6. Rebuild. GetUnlockedPlots self-heals an empty PlotsUnlocked back to StartingPlots, so the
		--    wiped save produces a clean single-tile island with no special-casing here.
		PlotService.LoadPlayer(Player)

		-- 7. Workers re-arm behind their own wait on PlotLoaded, so this is safe even though the island
		--    may still be settling.
		WorkerService.LoadPlayer(Player)

		-- 8. A fresh character. PlotService's existing CharacterAdded handler puts it on the new island.
		if Player.Parent then
			Player:LoadCharacter()
		end

		-- 9. RUN THE TUTORIAL AGAIN [v3.9.77, Marc: "when I reset '/reset-data' it should also play the
		--    tutorial"].
		--
		--    Step 3 does reset the saved step - TutorialStep is in the template, so the wipe zeroes it.
		--    But that is only one of the three places the answer lives, which is step 5's rule in yet
		--    another form: the SERVER's in-tutorial flag is session state that was nil and stays nil,
		--    and the CLIENT decided once at startup that it had nothing to run and never re-asks.
		--
		--    LAST, AFTER THE CHARACTER. The first step points an arrow at a tree on the island, so it
		--    needs the island rebuilt (steps 6-7) and somebody standing on it to point from.
		--
		--    Required here rather than at the top of the file, matching BeeHiveService and RewardsService
		--    above: this service's load must not wait on the progression stack.
		local TutorialService = require(GameFolder:WaitForChild("Progression"):WaitForChild("TutorialService"))
		TutorialService.ResetPlayer(Player)
	end)

	InFlight[Player] = nil

	if not Ok then
		warn("ResetDataService: reset failed for " .. Player.Name .. " - " .. tostring(Err))
		return false, "Errored"
	end

	if ResetDataConfig.LogToOutput ~= false then
		print(("ResetDataService: wiped and rebuilt %s (UserId %d)"):format(Player.Name, Player.UserId))
	end

	ToastsService:SpawnNotification(
		ResetDataConfig.ToastMessage or "Data reset",
		ResetDataConfig.ToastSeconds or 3,
		ResetDataConfig.ToastColor,
		Player
	)

	return true
end

function ResetDataService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local DebugCommunication = Communication:WaitForChild("GAME"):WaitForChild("Debug")
	local ResetRemote = DebugCommunication:WaitForChild("ResetData")

	ResetRemote.OnServerEvent:Connect(function(Player)
		local Success, Reason = ResetDataService.Reset(Player)

		-- Only a REFUSED request says so. A debounced or in-flight one is the player's own second press
		-- and telling them off for it would be noise.
		if not Success and Reason == "NotAllowed" then
			ToastsService:SpawnNotification(
				ResetDataConfig.ToastDeniedMessage or "You can't use that command",
				ResetDataConfig.ToastSeconds or 3,
				ResetDataConfig.ToastDeniedColor,
				Player
			)
		end
	end)

	Players.PlayerRemoving:Connect(function(Player)
		LastResetClock[Player] = nil
		InFlight[Player] = nil
	end)
end

return ResetDataService
