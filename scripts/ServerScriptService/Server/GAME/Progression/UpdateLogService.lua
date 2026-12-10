-- UpdateLogService.luau
-- Server half of the Update Log tab, which is one number.
--
-- The whole "you have unread news" feature is: the player's saved LastUpdatePlayed against
-- #UpdateLogConfig.Entries. Lower means unread, and the badge shows. Opening the tab fires MarkSeen,
-- this writes the current count back, replication clears the badge on both the tab and the HUD
-- button. There is no per-entry read state and no list of what has been seen.
--
-- WHY A COUNTER AND NOT A SET. A player who missed four updates gets ONE badge, not four, and
-- catches up by opening the tab once. A set would also grow forever and would have to be migrated
-- every time an entry was renumbered.
--
-- THE CLIENT SENDS NOTHING. MarkSeen carries no arguments on purpose: the value written is decided
-- here from the config, so a client cannot claim to have read an update that does not exist and
-- push its own counter past the count - which would leave it permanently unable to show a badge.
--
-- NEVER GOES BACKWARDS. Writing a lower number would re-badge a player who is up to date, and a
-- rejoin fires this whenever the tab is opened.
--
-- API:
--   UpdateLogService.Start()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local ServerFolder = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerFolder:WaitForChild("RIVET")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UpdateLogConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("UpdateLogConfig"))

local UpdateLogService = {}

local IsStarted = false

function UpdateLogService.GetCurrentUpdate()
	return #(UpdateLogConfig.Entries or {})
end

function UpdateLogService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("UpdateLog")
	local MarkSeen = Folder:WaitForChild("MarkSeen")

	MarkSeen.OnServerEvent:Connect(function(Player)
		local Current = UpdateLogService.GetCurrentUpdate()
		if Current <= 0 then
			return
		end

		-- 30 second timeout for the same reason RewardsService uses one: before the profile has loaded
		-- this returns nil, and nil would read as zero and write a value the player may already be past.
		local Last = GameStore.Get(Player, "LastUpdatePlayed", 30)
		if type(Last) ~= "number" then
			return
		end
		if Last >= Current then
			return
		end

		GameStore.Set(Player, "LastUpdatePlayed", Current)
	end)
end

return UpdateLogService
