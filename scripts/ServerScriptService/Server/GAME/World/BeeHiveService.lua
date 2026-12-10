-- BeeHiveService.luau
-- The Bee Hive plot: a bar that fills while you play, and the honey claiming it pays out.
--
-- THIS SERVICE OWNS ALMOST NOTHING. The filling is a generic Manual producer
-- (GameInventoryConfig.Producers.BeeHiveProducer) running on ProducerService, which already ticks
-- only players who are in the server, banks whole cycles, caps them and grants the rewards. What is
-- left for this file is the WORLD side: which hive belongs to whom, and pushing the bar to the client.
--
-- A CLAIM PAYS HONEY AND NOTHING ELSE. It does not start a boost - see BeeConfig for why, and for
-- where the boost is going instead (a Honey Potion, not yet built).
--
-- SERVER AUTHORITATIVE. The client asks to claim; ProducerService decides whether the bar was
-- actually full. A client cannot conjure a claim, and the honey roll happens here.
--
-- The bee flying around the hive is a separate, purely cosmetic thing - see Client.GAME.World.
-- BeeController. This service never touches it.
--
-- API:
--   BeeHiveService.Start()
--   BeeHiveService.Claim(Player) -> boolean, resultOrError

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BeeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BeeConfig"))
local GameInventoryConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Inventory"):WaitForChild("GameInventoryConfig"))

local GameFolder = script:FindFirstAncestor("GAME")
local InventoryFolder = GameFolder:WaitForChild("Inventory")

local ProducerService = require(InventoryFolder:WaitForChild("ProducerService"))

local BeeHiveService = {}

local IsStarted = false
local StateRemote = nil
local PushThread = nil

-- One re-ensure in flight per player. EnsureProducer waits up to ten seconds on the profile, and the
-- push loop asks every second, so without this a slow profile would pile up ten overlapping waits.
local Ensuring = {}

-- The player's own hive, or nil if they have not unlocked the tile yet.
--
-- Resolved under workspace.GAME.Plots.<Player> like every other station, so a player can only ever
-- claim their OWN hive - BeeController deliberately does the opposite and scans every plot, because
-- a visitor should still SEE the bees.
--
-- Searched recursively by model name rather than by tile coords: the hive sits several models deep
-- inside the authored 2,6 template, and BeeConfig.HiveCoords is recorded for humans only.
local function GetHive(Player)
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(Player.Name)
	if not Plot then
		return nil
	end

	return Plot:FindFirstChild(BeeConfig.HiveModelName or "Beehive", true)
end

local function GetInterval()
	local Definition = GameInventoryConfig.Producers[BeeConfig.ProducerId]
	return math.max(1, tonumber(Definition and Definition.Interval) or 1)
end

-- Re-creates this player's producer if it has gone missing, off the push thread.
--
-- WHY THIS EXISTS: the producer is seeded once, on join. /reset-data wipes every key in the data
-- template - GameInventoryState included, whose template value carries an empty Producers table -
-- and a reset is deliberately not a rejoin, so nothing put the hive producer back. The tick loop
-- then iterated an empty table, GetProducerState returned nil forever, and the panel sat on the
-- "profile still loading" fallback below: an empty bar reading a static 3:00 that never filled and
-- could never be claimed, for the rest of the session. It looked like /expand-island had broken the
-- hive, because expanding is how you reach tile 2,6 again after a reset.
--
-- Healing HERE rather than only in ResetDataService means any future path that clears the profile is
-- covered too, including a join-time ensure that failed because the profile was slow to load.
local function EnsureProducerAsync(Player)
	if Ensuring[Player] then
		return
	end
	Ensuring[Player] = true

	task.spawn(function()
		ProducerService.EnsureProducer(Player, BeeConfig.ProducerId)
		Ensuring[Player] = nil
	end)
end

-- What the panel needs to draw itself.
--
-- Progress is sent as a FRACTION rather than raw seconds so the client never needs the fill time,
-- and Remaining rides along so the countdown does not have to derive it and round differently.
local function BuildState(Player)
	if not GetHive(Player) then
		return { Unlocked = false }
	end

	local ProducerState = ProducerService.GetProducerState(Player, BeeConfig.ProducerId)
	if not ProducerState then
		-- Either the profile is still loading, or the producer is gone and needs re-seeding. Both are
		-- answered by asking for it again - see EnsureProducerAsync. Without that this state is a dead
		-- end rather than a wait.
		EnsureProducerAsync(Player)

		-- Reported as unlocked-but-empty rather than locked, so the panel does not flicker away for
		-- the first second of a session.
		return { Unlocked = true, Progress = 0, Remaining = GetInterval(), Claimable = false }
	end

	local Interval = GetInterval()
	local Stored = math.max(0, math.floor(tonumber(ProducerState.StoredCycles) or 0))
	local Progress = math.clamp((tonumber(ProducerState.Progress) or 0) / Interval, 0, 1)

	-- A banked claim reads as a FULL bar, whatever the producer has accumulated since. Capacity is 1,
	-- so once a cycle is stored the bar has nowhere further to go and showing it half full while a
	-- claim waits would be a lie.
	if Stored > 0 then
		Progress = 1
	end

	return {
		Unlocked = true,
		Progress = Progress,
		-- Real seconds left: divided by the producer's speed, so Busy Bee's 2x shows a countdown that halves
		-- rather than one that ticks down two seconds every second (v3.9.300).
		Remaining = math.max(0, Interval - (tonumber(ProducerState.Progress) or 0))
			/ ProducerService.GetSpeedMultiplier(Player, BeeConfig.ProducerId),
		Claimable = Stored > 0,
	}
end

local function Push(Player)
	if StateRemote then
		StateRemote:FireClient(Player, BuildState(Player))
	end
end

-- Claim a full hive. Pays HONEY and nothing else.
--
-- THE PRODUCER IS THE GATE. Claim fails with "NothingToClaim" unless a whole cycle is banked, so
-- nothing here needs its own is-it-full check and the two can never disagree.
function BeeHiveService.Claim(Player)
	if not GetHive(Player) then
		return false, "HiveLocked"
	end

	local Claimed, Result = ProducerService.Claim(Player, BeeConfig.ProducerId)
	if not Claimed then
		return false, Result
	end

	Push(Player)

	return true, {
		Rewards = Result and Result.Rewards,
	}
end

-- Seeds this player's producer and pushes them a first state.
--
-- The producer is ensured on JOIN rather than when the tile is bought. ProducerService only ticks
-- producers a player actually has, and the hive is not in DefaultUnlockedProducers, so without this
-- the bar would never start. Ensuring it early is harmless: the panel is gated on the hive model
-- existing, so a player who has not bought tile 2,6 cannot see or claim the bar their producer is
-- quietly filling.
--
-- PUBLIC because a wipe has to be able to re-run it. ResetDataService calls this after the wipe for
-- the same reason it re-publishes tool levels: state the profile is meant to CARRY, and that only
-- something else seeds, has to be seeded again.
function BeeHiveService.LoadPlayer(Player)
	task.spawn(function()
		ProducerService.EnsureProducer(Player, BeeConfig.ProducerId)
		Push(Player)
	end)
end

local function StartPushLoop()
	if PushThread then
		return
	end

	PushThread = task.spawn(function()
		while IsStarted do
			task.wait(math.max(0.25, tonumber(BeeConfig.PushSeconds) or 1))
			for _, Player in ipairs(Players:GetPlayers()) do
				Push(Player)
			end
		end
	end)
end

function BeeHiveService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if BeeConfig.Enabled == false then
		return
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local BeeHive = Communication:WaitForChild("GAME"):WaitForChild("BeeHive")

	StateRemote = BeeHive:WaitForChild("HiveState")

	BeeHive:WaitForChild("ClaimHive").OnServerInvoke = function(Player)
		local Ok, Result = BeeHiveService.Claim(Player)
		if Ok then
			return { Ok = true, Rewards = Result.Rewards }
		end
		return { Ok = false, Error = tostring(Result or "Failed") }
	end

	Players.PlayerAdded:Connect(BeeHiveService.LoadPlayer)
	for _, Player in ipairs(Players:GetPlayers()) do
		BeeHiveService.LoadPlayer(Player)
	end

	Players.PlayerRemoving:Connect(function(Player)
		Ensuring[Player] = nil
	end)

	StartPushLoop()
end

return BeeHiveService
