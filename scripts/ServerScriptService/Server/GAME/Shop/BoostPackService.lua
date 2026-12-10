-- BoostPackService.luau
-- Remembers which boost packs a player has bought, so each is a one-time offer.
--
-- THE LIST LIVES ON THE PROFILE (BoostPacksBought), and is mirrored onto a player attribute so the
-- client - which runs the offer schedule - knows what not to show without a remote round trip.
--
-- API:
--   BoostPackService.Start()
--   BoostPackService.MarkBought(Player, VariantId)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BoostPackConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("BoostPackConfig"))

local BoostPackService = {}

local KEY = "BoostPacksBought"
local RUN_KEY = "BoostPackRun"
-- The collapse arrow was pressed: packs arrive collapsed to their tab from then on, across sessions
-- (v3.9.459 LIVE HOTFIX) [Marc: "the state should also save when you rejoin, so less annoying"].
local COLLAPSED_KEY = "BoostPackCollapsed"
-- The arrow has been offered once (v3.9.473) [Marc: "first 60 seconds should be for players first" ...
-- "then they can put the arrow up and down depending on their liking"]: only the first pack ever waits.
local ARROW_SEEN_KEY = "BoostPackArrowSeen"
local IsStarted = false
local CachedStore = nil

local function GetStore()
	if CachedStore == nil then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Rivet = Server and Server:FindFirstChild("RIVET")
		local Folder = Rivet and Rivet:FindFirstChild("Data")
		local Module = Folder and Folder:FindFirstChild("GameStore")
		CachedStore = Module and require(Module) or false
	end
	return CachedStore or nil
end

local function Publish(Player, Bought)
	local Ids = {}
	for Id, Owned in pairs(Bought or {}) do
		if Owned then
			table.insert(Ids, Id)
		end
	end
	table.sort(Ids)
	Player:SetAttribute(BoostPackConfig.BoughtAttribute, table.concat(Ids, ","))
end

-- THE RUN - how many offers this player has ever been shown, which was last, and when the next is due.
--
-- The client runs the banner, but the COUNT has to live here: on the client it reset on every rejoin,
-- so the six offers were six per session and a player could rejoin for more. Kept on the profile, a
-- run is six offers ever.
--
-- ON GAME TIME, NOT THE CLOCK. The run keeps its own counter of seconds PLAYED (Played), and the next
-- offer is due at a Played value rather than a date. So the gaps only count down while the player is
-- actually in the game: leave with ten minutes of a gap left and those ten minutes are still waiting
-- when they come back, whether that is an hour later or a month.
--
-- Its own counter rather than TotalPlaytime, so a change to how or when that key is written cannot
-- quietly shift when packs appear.
--
-- A run saved under an older RunVersion is treated as fresh, which is how a new batch of packs gets
-- offered to players who finished the last run.

-- Player -> { Base = Played at join, Since = os.clock() at join }
local Sessions = {}

local function ReadRun(Player)
	local Store = GetStore()
	local Run = Store and Store.Get(Player, RUN_KEY, 10)
	if type(Run) ~= "table" or Run.Version ~= BoostPackConfig.RunVersion then
		return { Version = BoostPackConfig.RunVersion, Shown = 0, Last = "", Played = 0, NextAt = 0 }
	end
	return {
		Version = Run.Version,
		Shown = tonumber(Run.Shown) or 0,
		Last = type(Run.Last) == "string" and Run.Last or "",
		Played = tonumber(Run.Played) or 0,
		NextAt = tonumber(Run.NextAt) or 0,
	}
end

-- Seconds played on this run so far, INCLUDING the current session.
local function LivePlayed(Player, Run)
	local Session = Sessions[Player]
	if not Session then
		return Run.Played
	end
	return Session.Base + (os.clock() - Session.Since)
end

-- Sent to the client as "Shown|Last|Wait": Wait is SECONDS OF PLAY until the next offer, or -1 once
-- the run is over. Relative rather than absolute, so the client needs no idea of the counter at all.
local function PublishRun(Player, Run)
	local Wait = -1
	if Run.NextAt >= 0 then
		Wait = math.max(0, math.floor(Run.NextAt - LivePlayed(Player, Run)))
	end
	Player:SetAttribute(BoostPackConfig.RunAttribute,
		string.format("%d|%s|%d", Run.Shown, Run.Last or "", Wait))
end

local function WriteRun(Player, Run)
	-- The session's play so far is folded in on every write, so nothing depends on the leave write
	-- landing - a crash loses at most the time since the last write.
	Run.Played = LivePlayed(Player, Run)
	if Sessions[Player] then
		Sessions[Player].Base = Run.Played
		Sessions[Player].Since = os.clock()
	end

	local Store = GetStore()
	if Store then
		Store.Set(Player, RUN_KEY, {
			Version = Run.Version,
			Shown = Run.Shown,
			Last = Run.Last,
			Played = Run.Played,
			NextAt = Run.NextAt,
		})
	end
	PublishRun(Player, Run)
end

-- AN OFFER WENT UP. Counted the moment it appears rather than when it leaves, so leaving mid-offer
-- still spends it - otherwise rejoining would be a way to see the same offer again.
--
-- The next one is provisionally booked for after this one's full five minutes plus the gap, in case
-- they leave before it closes and Dismissed never arrives.
local function OnShown(Player, VariantId)
	if type(VariantId) ~= "string" or not BoostPackConfig.GetById(VariantId) then
		return
	end

	local Run = ReadRun(Player)

	-- Nothing left to offer: ignore rather than let a client push the count past the run.
	if Run.NextAt < 0 then
		return
	end

	Run.Shown += 1
	Run.Last = VariantId

	local Now = LivePlayed(Player, Run)
	local Gap = BoostPackConfig.GapAfter(Run.Shown)
	Run.NextAt = Gap and (Now + BoostPackConfig.ShowSeconds + Gap) or -1

	WriteRun(Player, Run)
end

-- THE OFFER LEFT THE SCREEN - bought or timed out. The gap is measured from here, which only moves the
-- next offer EARLIER than the provisional booking (a quick purchase), never later.
local function OnDismissed(Player)
	local Run = ReadRun(Player)
	if Run.Shown <= 0 or Run.NextAt < 0 then
		return
	end

	local Gap = BoostPackConfig.GapAfter(Run.Shown)
	if not Gap then
		Run.NextAt = -1
	else
		Run.NextAt = math.min(Run.NextAt, LivePlayed(Player, Run) + Gap)
	end

	WriteRun(Player, Run)
end

local function Load(Player)
	local Store = GetStore()
	if not Store then
		return
	end

	local Bought = Store.Get(Player, KEY, 10)
	if type(Bought) ~= "table" then
		Bought = {}
	end
	Publish(Player, Bought)

	Player:SetAttribute(BoostPackConfig.CollapsedAttribute or "BoostPackCollapsed",
		Store.Get(Player, COLLAPSED_KEY, 10) == true or nil)
	Player:SetAttribute(ARROW_SEEN_KEY, Store.Get(Player, ARROW_SEEN_KEY, 10) == true or nil)

	-- THE PLAY CLOCK STARTS NOW, from wherever the run left off.
	local Run = ReadRun(Player)
	Sessions[Player] = { Base = Run.Played, Since = os.clock() }
	PublishRun(Player, Run)
end

function BoostPackService.MarkBought(Player, VariantId)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") or type(VariantId) ~= "string" then
		return
	end

	local Store = GetStore()
	if not Store then
		return
	end

	local Bought = Store.Get(Player, KEY, 10)
	if type(Bought) ~= "table" then
		Bought = {}
	end

	-- Copied rather than edited in place, so the store sees a new table and saves it.
	local Next = {}
	for Id, Owned in pairs(Bought) do
		Next[Id] = Owned
	end
	Next[VariantId] = true

	Store.Set(Player, KEY, Next)
	Publish(Player, Next)
end

function BoostPackService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	Players.PlayerAdded:Connect(function(Player)
		task.spawn(Load, Player)
	end)
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(Load, Player)
	end

	-- THE PLAY CLOCK IS BANKED ON LEAVE, and every minute while they play so a crash or a server
	-- shutdown - where PlayerRemoving may not get to run - loses at most a minute of it.
	Players.PlayerRemoving:Connect(function(Player)
		if Sessions[Player] then
			pcall(WriteRun, Player, ReadRun(Player))
			Sessions[Player] = nil
		end
	end)
	task.spawn(function()
		while true do
			task.wait(60)
			for Player in pairs(Sessions) do
				if Player.Parent then
					pcall(WriteRun, Player, ReadRun(Player))
				end
			end
		end
	end)

	local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("BoostPack")
	Folder:WaitForChild("Shown").OnServerEvent:Connect(function(Player, VariantId)
		pcall(OnShown, Player, VariantId)
	end)
	Folder:WaitForChild("Dismissed").OnServerEvent:Connect(function(Player)
		pcall(OnDismissed, Player)
	end)
	-- One-way and harmless (it only hides an offer), so no checks beyond saving it once.
	Folder:WaitForChild("Collapsed").OnServerEvent:Connect(function(Player)
		pcall(function()
			local Store = GetStore()
			if Store and Store.Get(Player, COLLAPSED_KEY, 10) ~= true then
				Store.Set(Player, COLLAPSED_KEY, true)
			end
			Player:SetAttribute(BoostPackConfig.CollapsedAttribute or "BoostPackCollapsed", true)
		end)
	end)
	-- The same shape for the arrow having been offered: one-way, saved once.
	local ArrowSeen = Folder:FindFirstChild("ArrowSeen")
	if ArrowSeen then
		ArrowSeen.OnServerEvent:Connect(function(Player)
			pcall(function()
				local Store = GetStore()
				if Store and Store.Get(Player, ARROW_SEEN_KEY, 10) ~= true then
					Store.Set(Player, ARROW_SEEN_KEY, true)
				end
				Player:SetAttribute(ARROW_SEEN_KEY, true)
			end)
		end)
	end
end

return BoostPackService
