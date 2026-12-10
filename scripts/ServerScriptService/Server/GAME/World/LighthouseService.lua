-- LighthouseService.luau
-- Server half of the lighthouse day/night toggle.
--
-- THIS SERVICE DOES NOT TOUCH Lighting, AND MUST NOT.
--
-- It used to. Lighting replicates, so applying the preset here changed the sky for EVERYONE on the
-- server: two people testing together fought over it, and one player's night was every player's
-- night. Day and night are a per-player choice.
--
-- Lighting written on a CLIENT does not replicate, so the preset is applied in
-- Client.GAME.World.LighthouseController instead - each player gets their own sky with no per-player
-- lighting containers and nothing to keep in sync. Everything that used to live here (the property
-- lists, the sky cache, the swap) moved there with it.
--
-- What is left is bookkeeping: validate the mode, rate limit the press, and remember what this player
-- last chose. If you ever need the sky to change for one player from the server, FireClient them and
-- let their controller apply it - do not write Lighting here.
--
-- THE CHOICE IS SAVED, in the profile under LighthouseMode, and REPLICATED - so the client can read it
-- back on join and put the player's sky the way they left it. PlayerModes is only a per-session cache
-- in front of that; the profile is the record.
--
-- API:
--   LighthouseService.Start()
--   LighthouseService.GetMode(Player) -> string

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ServerScriptService = game:GetService("ServerScriptService")
local ServerFolder = script:FindFirstAncestor("Server") or ServerScriptService
local GameStore = require(ServerFolder:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LighthouseConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("LighthouseConfig"))

local StoreKey = "LighthouseMode"

local LighthouseService = {}

local IsStarted = false
local PlayerModes = {} -- Player -> "Day" / "Night", the last mode they asked for
local LastUseClock = {} -- Player -> os.clock of last accepted press

-- Defaults to Day because that is what the place is AUTHORED as, and the server no longer changes it -
-- so a player who has never pressed the button is genuinely on Day.
--
-- MAY YIELD on the first call for a player, while the profile loads. The in-memory cache is checked
-- first precisely so it usually does not: after one press, or one read, this is a table lookup.
--
-- Validated on the way out, not just on the way in. A mode saved before a preset was renamed would
-- otherwise be handed to a caller that has no such preset to apply.
function LighthouseService.GetMode(Player)
	local Cached = PlayerModes[Player]
	if Cached then
		return Cached
	end

	local Saved = GameStore.Get(Player, StoreKey, 5)
	if type(Saved) == "string" and type(LighthouseConfig[Saved]) == "table" then
		PlayerModes[Player] = Saved
		return Saved
	end

	return "Day"
end

function LighthouseService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Lighthouse")
	local SetTime = Folder:WaitForChild("SetTime")

	SetTime.OnServerEvent:Connect(function(Player, Mode)
		-- A PRESET, not just any key that exists. LighthouseConfig also holds plain values like
		-- ClickSoundName, so a nil check alone would accept "ClickSoundName" as a mode.
		if type(Mode) ~= "string" or type(LighthouseConfig[Mode]) ~= "table" then
			return
		end

		-- Cheap per-player cooldown. The remote is fired from a menu button, so anything faster than
		-- this is not a person pressing it.
		local Now = os.clock()
		local Last = LastUseClock[Player]
		if Last and Now - Last < (tonumber(LighthouseConfig.PressCooldown) or 0.25) then
			return
		end
		LastUseClock[Player] = Now

		-- RECORDED, NOT APPLIED. The client has already changed its own Lighting by the time this
		-- arrives; writing Lighting here would put the sky back to being server-wide.
		PlayerModes[Player] = Mode

		-- SAVED, so the sky is still the one they chose when they come back tomorrow. Written on every
		-- accepted press rather than on leave: a crash or a Studio stop would lose it otherwise, and the
		-- press rate limit above is what stops this being a write per frame.
		GameStore.Set(Player, StoreKey, Mode)
	end)

	-- Only the CACHES are dropped. The choice itself is in the profile by now, which is the whole point
	-- of writing it on the press.
	game:GetService("Players").PlayerRemoving:Connect(function(Player)
		LastUseClock[Player] = nil
		PlayerModes[Player] = nil
	end)
end

return LighthouseService
