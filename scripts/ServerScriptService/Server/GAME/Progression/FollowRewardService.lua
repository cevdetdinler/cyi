-- FollowRewardService.luau
-- The Follow Chest on plot 3,0: one press to start the wait, a second to claim, then the chest is gone.
--
-- EVERYTHING THAT MATTERS IS ON THE PROFILE, not in memory: who they were told to follow, when the
-- wait began, and whether it has been claimed. So leaving and rejoining does not restart the timer,
-- change the name, or bring the chest back.
--
-- THE WAIT IS NOT A CHECK. Roblox has no in-experience API for follower status, so nothing here can
-- confirm a follow actually happened - the timer is a nudge and the honest framing is that the reward
-- is unconditional. Worth remembering before the rewards grow.
--
-- API:
--   FollowRewardService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FollowChestConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("FollowChestConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local FollowRewardService = {}

local IsStarted = false
local StateRemote, ClaimedRemote = nil, nil

local CLAIMED_KEY = "FollowChestClaimed"
local NAME_KEY = "FollowChestName"
local STARTED_KEY = "FollowChestStartedAt"

-- Seeded once on the server, so the 50/50 is not something a client can fish.
local Generator = Random.new()

-- One claim at a time per player. The grant yields, and without this a second press landing inside
-- that yield passes the same checks and pays the bundle twice - the hole the daily rewards had.
local Claiming = {}

local Cached = {}

local function GetService(FolderName, ModuleName)
	local Key = FolderName .. "." .. ModuleName
	if Cached[Key] == nil then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild(FolderName)
		local Module = Folder and Folder:FindFirstChild(ModuleName)
		Cached[Key] = Module and require(Module) or false
	end
	return Cached[Key] or nil
end

local function GetStore()
	if Cached.Store == nil then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Rivet = Server and Server:FindFirstChild("RIVET")
		local Folder = Rivet and Rivet:FindFirstChild("Data")
		local Module = Folder and Folder:FindFirstChild("GameStore")
		Cached.Store = Module and require(Module) or false
	end
	return Cached.Store or nil
end

-- "Make sure you follow X", shown on every press until the wait is up.
--
-- A toast rather than more text on the panel: the panel already names them, and this is the reminder
-- that lands when they act - which is the moment it is worth repeating.
local function Remind(Player, Name)
	if not Name then
		return
	end

	pcall(function()
		ToastsService:SpawnNotification(
			FollowChestConfig.GetReminder(Name, Generator),
			tonumber(FollowChestConfig.ReminderSeconds) or 4, nil, Player)
	end)
end

local function PushState(Player)
	if not StateRemote then
		return
	end

	local Store = GetStore()
	if not Store then
		return
	end

	local Claimed = Store.Get(Player, CLAIMED_KEY, 10) == true
	local Name = Store.Get(Player, NAME_KEY, 10)
	local Started = tonumber(Store.Get(Player, STARTED_KEY, 10)) or 0

	-- GONE FOR EVERYONE (v3.9.513) [Marc: "if you claimed your follower chest it should not be visible for other
	-- people"]. The owner's own client removes the chest; the flag on their plot model tells every OTHER client
	-- to remove it too (FollowChestController.HideForeignPanels). On the plot, not the player, so it goes with
	-- the island. Set on every push (join + every 5 s), so a plot built after the join still gets it.
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(Player.Name)
	if Plot and Plot:GetAttribute(CLAIMED_KEY) ~= (Claimed or nil) then
		Plot:SetAttribute(CLAIMED_KEY, Claimed or nil)
	end

	-- THE NAME IS PICKED THE FIRST TIME THEY SEE THE CHEST, not on the first press.
	--
	-- The panel says who to follow before it is touched, so pressing is the player acting on something
	-- they have already read rather than the press being what reveals it. Written to the profile the
	-- moment it is chosen, so it cannot change on a rejoin.
	if not Claimed and (type(Name) ~= "string" or Name == "") then
		Name = FollowChestConfig.PickName(Generator)
		Store.Set(Player, NAME_KEY, Name)
	end

	StateRemote:FireClient(Player, {
		Enabled = FollowChestConfig.Enabled ~= false,
		Claimed = Claimed,
		Name = (type(Name) == "string" and Name ~= "") and Name or nil,
		-- HOW LONG IS LEFT IS NOT SENT.
		--
		-- The client has no use for it - there is no countdown on the panel - and a client that knows
		-- the number is one that can be read to find out the wait is the whole mechanic. The server
		-- answers each press instead.
	})
end

-- The first press names someone and starts the clock; the second, once the clock is up, pays out.
local function OnPress(Player)
	if FollowChestConfig.Enabled == false then
		return
	end

	local Store = GetStore()
	if not Store then
		return
	end

	if Store.Get(Player, CLAIMED_KEY, 10) == true then
		PushState(Player)
		return
	end

	local Started = tonumber(Store.Get(Player, STARTED_KEY, 10)) or 0
	local Name = Store.Get(Player, NAME_KEY, 10)
	if type(Name) ~= "string" or Name == "" then
		-- Should already be set by PushState, but a press that somehow arrives first still needs one.
		Name = FollowChestConfig.PickName(Generator)
		Store.Set(Player, NAME_KEY, Name)
	end

	-- FIRST PRESS: start the clock.
	if Started <= 0 then
		Store.Set(Player, STARTED_KEY, os.time())
		Remind(Player, Name)
		PushState(Player)
		return
	end

	-- STILL WAITING. Reminded again rather than ignored: a player pressing repeatedly is asking what is
	-- going on, and the countdown alone does not say what it is counting down TO.
	if (FollowChestConfig.GetWaitLeft(Started) or 0) > 0 then
		Remind(Player, Name)
		PushState(Player)
		return
	end

	-- CLAIMED BEFORE THE GRANT, so a second press arriving while the bundle is being handed out finds
	-- the flag already set.
	Store.Set(Player, CLAIMED_KEY, true)

	local Inventory = GetService("Inventory", "InventoryService")
	if not Inventory then
		warn("[FollowRewardService] no InventoryService to pay the follow reward")
		return
	end

	-- GrantRewards, so the whole bundle is validated against stack caps before any of it lands - a
	-- one-time reward that pays two of its three items cannot be retried.
	local Ok = Inventory.GrantRewards(Player, FollowChestConfig.Rewards, "FollowChest")
	if not Ok then
		-- Put it back: the claim did not happen, so the chest should still be there.
		Store.Set(Player, CLAIMED_KEY, false)
		PushState(Player)
		return
	end

	if ClaimedRemote then
		ClaimedRemote:FireClient(Player, FollowChestConfig.Rewards)
	end

	PushState(Player)
end

function FollowRewardService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Folder = ReplicatedStorage:WaitForChild("Communication")
		:WaitForChild("GAME"):WaitForChild("FollowChest")
	StateRemote = Folder:WaitForChild("State")
	ClaimedRemote = Folder:WaitForChild("Claimed")

	Folder:WaitForChild("Press").OnServerEvent:Connect(function(Player)
		if Claiming[Player] then
			return
		end
		Claiming[Player] = true

		local Ok, Err = pcall(OnPress, Player)

		-- Released whatever happened, or one error locks the chest for the session.
		Claiming[Player] = nil

		if not Ok then
			warn("[FollowRewardService] " .. tostring(Err))
		end
	end)

	Players.PlayerAdded:Connect(function(Player)
		-- Delayed: a FireClient to a client whose listener has not connected yet is simply lost.
		task.delay(4, PushState, Player)
	end)

	Players.PlayerRemoving:Connect(function(Player)
		Claiming[Player] = nil
	end)

	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(PushState, Player)
	end

	-- Refreshed while they play, so the countdown reaching zero opens the claim without a press.
	task.spawn(function()
		while true do
			task.wait(5)
			for _, Player in ipairs(Players:GetPlayers()) do
				PushState(Player)
			end
		end
	end)
end

return FollowRewardService
