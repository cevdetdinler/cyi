-- SpawnPowerupsService.lua
-- Server half of the /spawn-powerups developer command.
--
-- Puts ONE OF EVERY item in ItemSpawnConfig.Items on the caller's island immediately - currently a
-- Bomb and a LuckyBlock - or just the one named, if the command was given an argument. The natural
-- roll is one 12% chance every 45 seconds and picks a single kind at a time, so testing a specific
-- powerup meant either waiting several minutes for the right coin flip or editing the weights.
--
-- API:
--   SpawnPowerupsService.Start()
--   SpawnPowerupsService.Spawn(Player, ItemName?) -> boolean, ResultOrReason
--
-- IT OWNS NO SPAWNING. Every item goes out through ItemSpawnService.SpawnNamed, so a commanded item
-- is the same object as a rolled one - same scaling, seating, hit-count roll, tag, despawn timer and
-- ActiveItems bookkeeping. A second spawn implementation would be a second thing to keep in step, and
-- the first one to drift.
--
-- ACCESS IS CHECKED HERE, NOT IN THE CONTROLLER. The client half only forwards a chat command; it
-- decides nothing, and firing the remote by hand gets the same answer as typing the command.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SharedConfig = Shared:WaitForChild("CONFIG")
local SpawnPowerupsConfig = require(SharedConfig:WaitForChild("Data"):WaitForChild("SpawnPowerupsConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local GameFolder = script:FindFirstAncestor("GAME")
local ItemSpawnService = require(GameFolder:WaitForChild("ItemSpawns"):WaitForChild("ItemSpawnService"))

local SpawnPowerupsService = {}

local IsStarted = false
local LastSpawnClock = {}

function SpawnPowerupsService.IsAllowed(Player)
	if SpawnPowerupsConfig.Enabled == false then
		return false, "Disabled"
	end

	if SpawnPowerupsConfig.StudioAlwaysAllowed ~= false and RunService:IsStudio() then
		return true
	end

	local Allowed = SpawnPowerupsConfig.AllowedUserIds
	if type(Allowed) == "table" and table.find(Allowed, Player.UserId) then
		return true
	end

	return false, "NotAllowed"
end

-- Matched case-insensitively against the configured item names, so "/spawn-powerups bomb" works and
-- the player does not have to know that the catalog key is "LuckyBlock" rather than "luckyblock".
-- Returns the CANONICAL name, because that is what the asset lookup and the tag are keyed on.
local function ResolveItemName(Text)
	if type(Text) ~= "string" then
		return nil
	end

	local Wanted = Text:gsub("%s", ""):lower()
	if Wanted == "" then
		return nil
	end

	for _, Name in ipairs(ItemSpawnService.GetItemNames()) do
		if Name:lower() == Wanted then
			return Name
		end
	end

	return nil
end

-- ItemName is optional: nil means one of every configured item.
function SpawnPowerupsService.Spawn(Player, ItemName)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false, "BadPlayer"
	end

	local Allowed, DeniedReason = SpawnPowerupsService.IsAllowed(Player)
	if not Allowed then
		return false, DeniedReason
	end

	local Now = os.clock()
	local Last = LastSpawnClock[Player]
	if Last and Now - Last < (tonumber(SpawnPowerupsConfig.DebounceSeconds) or 1) then
		return false, "Debounced"
	end

	-- Which ones to place. An argument that matches nothing is an ERROR rather than a silent fallback to
	-- spawning everything: a typo should say so, not quietly hand over a bomb that was not asked for.
	local Wanted
	if ItemName ~= nil and ItemName ~= "" then
		local Resolved = ResolveItemName(ItemName)
		if not Resolved then
			return false, "UnknownItem"
		end
		Wanted = { Resolved }
	else
		Wanted = ItemSpawnService.GetItemNames()
	end

	if #Wanted == 0 then
		return false, "NothingConfigured"
	end

	LastSpawnClock[Player] = Now

	-- Placed one at a time, each told where the previous ones landed, so they do not stack. Spacing is a
	-- preference inside SpawnNamed - an island with no room left still gets its item.
	local Separation = math.max(0, tonumber(SpawnPowerupsConfig.SeparationStuds) or 0)
	local Placed, Points = {}, {}

	for _, Name in ipairs(Wanted) do
		local Item = ItemSpawnService.SpawnNamed(Player, Name, Points, Separation)
		if Item then
			Placed[#Placed + 1] = Name
			local Ok, Pivot = pcall(function()
				return Item:GetPivot().Position
			end)
			if Ok then
				Points[#Points + 1] = Pivot
			end
		end
	end

	-- Nothing placed is a real outcome, not an error: an island with one tile and no trees has no point
	-- that satisfies the "near a node but not inside one" rule. Reported so it does not read as the
	-- command being broken.
	if #Placed == 0 then
		return false, "NoSpace"
	end

	if SpawnPowerupsConfig.LogToOutput ~= false then
		print(("SpawnPowerupsService: spawned %s for %s (UserId %d)")
			:format(table.concat(Placed, ", "), Player.Name, Player.UserId))
	end

	return true, Placed
end

function SpawnPowerupsService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local DebugCommunication = Communication:WaitForChild("GAME"):WaitForChild("Debug")
	local SpawnRemote = DebugCommunication:WaitForChild("SpawnPowerups")

	SpawnRemote.OnServerEvent:Connect(function(Player, ItemName)
		-- A non-string argument is a malformed request. Treated as "no argument" rather than refused, so a
		-- client sending junk gets the default behaviour instead of a way to probe for errors.
		if ItemName ~= nil and type(ItemName) ~= "string" then
			ItemName = nil
		end

		local Success, Result = SpawnPowerupsService.Spawn(Player, ItemName)

		if Success then
			ToastsService:SpawnNotification(
				(SpawnPowerupsConfig.ToastMessage or "Spawned %s"):format(table.concat(Result, ", ")),
				SpawnPowerupsConfig.ToastSeconds or 3,
				SpawnPowerupsConfig.ToastColor,
				Player
			)
			return
		end

		-- A DEBOUNCED request is the player's own second press and saying so would be noise, exactly as in
		-- ResetDataService. Everything else is worth reporting, because "nothing happened" is otherwise
		-- indistinguishable from the command not working at all.
		local Message, Colour
		if Result == "NotAllowed" then
			Message = SpawnPowerupsConfig.ToastDeniedMessage or "You can't use that command"
			Colour = SpawnPowerupsConfig.ToastDeniedColor
		elseif Result == "UnknownItem" then
			Message = (SpawnPowerupsConfig.ToastUnknownMessage or "No such powerup: %s"):format(tostring(ItemName))
			Colour = SpawnPowerupsConfig.ToastDeniedColor
		elseif Result == "NoSpace" then
			Message = SpawnPowerupsConfig.ToastNothingMessage or "Nowhere to put them"
			Colour = SpawnPowerupsConfig.ToastDeniedColor
		end

		if Message then
			ToastsService:SpawnNotification(Message, SpawnPowerupsConfig.ToastSeconds or 3, Colour, Player)
		end
	end)

	Players.PlayerRemoving:Connect(function(Player)
		LastSpawnClock[Player] = nil
	end)
end

return SpawnPowerupsService
