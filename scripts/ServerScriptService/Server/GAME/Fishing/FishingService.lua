-- FishingService.luau
-- The server half of fishing: every cast is checked, every catch is decided and paid here.
--
-- A CAST AND A REEL, two calls:
--   Cast(Luck, BobberPosition)  -> { Ok, Bite, Pull }  or { Ok = false, Reason }
--     Checks the player is on a dock, owns a dock of their own, and landed the bobber on the ocean
--     within reach. Then ROLLS THE CATCH, there and then, and answers with only how long until the
--     bite and how hard it will pull - never what it is.
--   Reel(Won)                    -> { Ok, Reward }
--     Pays the rolled catch if the bite has actually happened and the client says the reel was won.
--
-- The reel minigame itself is the client's: the server cannot watch clicks. What the server does
-- guarantee is that a catch cannot arrive before its bite, cannot be chosen, and cannot be paid twice.
--
-- API:
--   FishingService.Start()
--   FishingService.IsAfkFishing(Player) -> boolean   (standing on an AFK pad - read by AfkService)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local FishingConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("FishingConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local FishingService = {}

local IsStarted = false

-- Seeded once here. The catch is decided on the server with nothing the client sends feeding the seed.
local Generator = Random.new()

-- Player -> { Catch, CastAt, Bite }
local Active = {}

-- Player -> true while a Reel is being paid, so two arriving together cannot both collect.
local Paying = {}

-- A bite reported this much early is still accepted - the client's clock and the round trip.
local BITE_TOLERANCE = 0.75

-- How long after its bite an unreeled catch is forgotten, so an abandoned cast cannot be cashed in
-- ten minutes later.
local CATCH_EXPIRES = 60

local CachedInventory = nil
local function GetInventory()
	if CachedInventory == nil then
		local Server = ServerScriptService:FindFirstChild("Server")
		local Game = Server and Server:FindFirstChild("GAME")
		local Folder = Game and Game:FindFirstChild("Inventory")
		local Module = Folder and Folder:FindFirstChild("InventoryService")
		CachedInventory = Module and require(Module) or false
	end
	return CachedInventory or nil
end

local function Toast(Player, Message)
	pcall(function()
		ToastsService:SpawnNotification(Message, 3, nil, Player)
	end)
end

-- The top of the ocean, which a landed bobber must be sitting on.
local function GetWaterLevel()
	local Ocean = workspace:FindFirstChild(FishingConfig.OceanPartName or "OceanTop", true)
	if Ocean and Ocean:IsA("BasePart") then
		return Ocean.Position.Y + Ocean.Size.Y / 2
	end
	return nil
end

local function OnCast(Player, Luck, BobberPosition)
	if FishingConfig.Enabled == false then
		return { Ok = false }
	end

	local Character = Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return { Ok = false }
	end

	-- ON A DOCK - theirs or anyone's.
	if not FishingConfig.IsInZone(Root.Position) then
		return { Ok = false }
	end

	-- BUT THEY MUST OWN ONE. Fishing at a friend's dock is fine; fishing without having unlocked your
	-- own is not.
	if not FishingConfig.OwnsDock(Player) then
		Toast(Player, FishingConfig.Text.NoDock)
		return { Ok = false, Reason = "NoDock" }
	end

	if typeof(BobberPosition) ~= "Vector3" then
		return { Ok = false }
	end

	-- IN REACH AND ON THE WATER. Flat distance, since the bobber sits well below a player on a dock.
	local Flat = Vector3.new(BobberPosition.X - Root.Position.X, 0, BobberPosition.Z - Root.Position.Z)
	if Flat.Magnitude > (tonumber(FishingConfig.MaxCastDistance) or 45) then
		return { Ok = false }
	end

	local Water = GetWaterLevel()
	if Water and math.abs(BobberPosition.Y - Water) > 4 then
		Toast(Player, FishingConfig.Text.NoWater)
		return { Ok = false, Reason = "NoWater" }
	end

	-- AFK PAD (v3.9.276): decided HERE from where the player stands, never from the client. An AFK cast
	-- uses the fixed AFK luck whatever the client sent, and is marked so its bite cannot be sped up.
	local AfkZone = FishingConfig.GetAfkZoneAt(Root.Position)
	if AfkZone then
		Luck = tonumber(FishingConfig.Afk.Luck) or 0.5
	end

	-- THE CATCH, DECIDED NOW. A new cast replaces any earlier one still on the line.
	-- Lucky Lure (enchantment) multiplies the luck, read here on the server - never from the client.
	local LuckMultiplier = 1
	pcall(function()
		local Module = game:GetService("ServerScriptService").Server.GAME.Shop:FindFirstChild("EnchantmentService")
		local Effect = Module and require(Module).GetEffect(Player, "LuckyLure")
		LuckMultiplier = Effect and (tonumber(Effect.FishingLuckMultiplier) or 1) or 1
	end)
	-- FISH FINDER (power): its own multiplier, MULTIPLIED with Lucky Lure rather than replacing it.
	LuckMultiplier *= math.max(1, tonumber(Player:GetAttribute("FishingLuckMultiplier")) or 1)
	-- A following CAT (FishingLuck perk, v3.9.356): multiplied in like the others.
	pcall(function()
		local Module = game:GetService("ServerScriptService").Server.GAME.Pets:FindFirstChild("PetPerkService")
		if Module then
			LuckMultiplier *= 1 + (tonumber(require(Module).GetBonus(Player, "FishingLuck")) or 0)
		end
	end)
	local Catch = FishingConfig.Roll(Generator, Luck, LuckMultiplier)
	-- AFK casts wait longer for the bite (FishingConfig.Afk.BiteMultiplier, v3.9.292). Applied HERE,
	-- where the bite is decided: the client times its splash from the Bite returned below, and the catch
	-- check reads the same stored value, so the two cannot disagree.
	local BiteScale = AfkZone and math.max(0.1, tonumber(FishingConfig.Afk.BiteMultiplier) or 1) or 1
	local Bite = BiteScale * Generator:NextNumber(
		tonumber(FishingConfig.BiteMin) or 5,
		tonumber(FishingConfig.BiteMax) or 15
	)

	Active[Player] = { Catch = Catch, CastAt = os.clock(), Bite = Bite, LastTarget = 0, Afk = AfkZone ~= nil }

	return { Ok = true, Bite = Bite, Pull = Catch.Pull }
end

-- A CLICK TARGET HIT while waiting. Shortens this server's bite time the same way the client shortens
-- its own, so a sped-up catch is not rejected for arriving "early".
--
-- RATE-LIMITED to roughly one per target, since targets only appear every TargetInterval - firing the
-- remote faster than that is not clicking targets. And never below BiteFloor, so no amount of it makes
-- the bite instant.
local function OnTarget(Player)
	local Current = Active[Player]
	-- AFK casts have no click targets (v3.9.276) - nothing to speed up.
	if not Current or Current.Afk then
		return
	end

	local Now = os.clock()

	-- Only while still waiting: after the bite there is nothing to speed up.
	if Now - Current.CastAt >= Current.Bite then
		return
	end

	local Interval = (tonumber(FishingConfig.TargetInterval) or 0.7) * 0.8
	if Now - Current.LastTarget < Interval then
		return
	end
	Current.LastTarget = Now

	Current.Bite = math.max(
		tonumber(FishingConfig.BiteFloor) or 2,
		Current.Bite - (tonumber(FishingConfig.TargetSpeedup) or 0.5)
	)
end

local function OnReel(Player, Won)
	local Current = Active[Player]
	if not Current or Paying[Player] then
		return { Ok = false }
	end

	local Since = os.clock() - Current.CastAt

	-- NOT BEFORE THE BITE. This is what stops a client skipping the wait.
	if Since < Current.Bite - BITE_TOLERANCE then
		return { Ok = false }
	end

	-- Spent either way: won, lost, or stale.
	Active[Player] = nil

	if Since > Current.Bite + CATCH_EXPIRES or Won ~= true then
		return { Ok = false }
	end

	local Inventory = GetInventory()
	if not Inventory then
		return { Ok = false }
	end

	Paying[Player] = true
	local Ok, Granted = pcall(Inventory.GrantReward, Player, Current.Catch.Reward, "Fishing")
	Paying[Player] = nil

	if not (Ok and Granted) then
		return { Ok = false }
	end

	-- BONUS DROPS (FishingConfig.BonusDrops), each rolled on its own and given on top of the catch.
	-- Lucky Loot multiplies the chance, the same as every other bonus drop in the game.
	local Shown = { Current.Catch.Reward }
	local DropLuck = 1
	pcall(function()
		local Module = game:GetService("ServerScriptService").Server.GAME.Shop:FindFirstChild("EnchantmentService")
		local Effect = Module and require(Module).GetEffect(Player, "LuckyLoot")
		DropLuck = Effect and math.max(1, tonumber(Effect.DropChanceMultiplier) or 1) or 1
	end)
	for _, Bonus in ipairs(FishingConfig.BonusDrops or {}) do
		local Chance = math.min(1, (tonumber(Bonus.Chance) or 0) * DropLuck)
		if Bonus.Item and Chance > 0 and math.random() < Chance then
			local Reward = { Type = "Item", Name = Bonus.Item, Amount = math.max(1, math.floor(tonumber(Bonus.Amount) or 1)) }
			local BonusOk, BonusGranted = pcall(Inventory.GrantReward, Player, Reward, "Fishing")
			if BonusOk and BonusGranted then
				table.insert(Shown, Reward)
			end
		end
	end

	-- THE SAME LOOT BANNER every other reward uses.
	local Communication = ReplicatedStorage:FindFirstChild("Communication")
	local Rewards = Communication and Communication.GAME:FindFirstChild("Rewards")
	local Claimed = Rewards and Rewards:FindFirstChild("Claimed")
	if Claimed then
		Claimed:FireClient(Player, nil, Shown)
	end

	-- FISHERMAN achievement: every FISH landed. Loot catches (potions, cash) carry no Fish name.
	if Current.Catch.Fish then
		pcall(function()
			local Module = game:GetService("ServerScriptService").Server.GAME.Progression:FindFirstChild("Achievements")
			if Module then
				require(Module).Advance(Player, "FishCaught", 1)
			end
		end)
	end

	return { Ok = true, Reward = Current.Catch.Reward }
end

function FishingService.IsAfkFishing(Player)
	local Character = Player and Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	return Root ~= nil and FishingConfig.GetAfkZoneAt(Root.Position) ~= nil
end

-- BACK ON THE PAD AFTER THE ANTI-IDLE REJOIN (v3.9.276). AfkService teleports an idle player into the
-- same server at 18 minutes, and they arrive at the normal spawn - which ended AFK fishing for good the
-- first time it happened. When the teleport carried AfkFishing (set by AfkService only for a player who
-- was on a pad), they are put back on their OWN island's pad once their island and character exist.
--
-- Only ever to the player's own pad, so forged join data can do nothing but move someone onto their
-- own dock. Gives up quietly if the island never loads.
local REJOIN_WAIT_SECONDS = 60

local function PlaceOnOwnPad(Player)
	local Deadline = os.clock() + REJOIN_WAIT_SECONDS
	-- AFTER THE ISLAND MOVE, NEVER BEFORE (v3.9.279). PlotService builds the island over several frames
	-- (v3.9.278), so the dock tile - and this pad - can exist well before the load ends; and the end of
	-- the load runs MoveCharacterToIsland, which anchors the character at the island spawn and may
	-- re-place it for up to 5s while it waits for ground. Placing on the pad first meant being carried
	-- straight back to spawn. So: PlotLoaded set AND the character un-anchored on two checks a second
	-- apart - the move anchors from its first frame and releases only when it is done.
	local Settled = 0
	while Player.Parent and os.clock() < Deadline do
		local Character = Player.Character
		local Root = Character and Character:FindFirstChild("HumanoidRootPart")
		local Humanoid = Character and Character:FindFirstChildOfClass("Humanoid")
		local Zone = FishingConfig.GetOwnAfkZone(Player)
		if Root and Humanoid and Humanoid.Health > 0 and Zone
			and Player:GetAttribute("PlotLoaded") == true and not Root.Anchored
		then
			Settled += 1
		else
			Settled = 0
		end
		if Settled >= 2 and Root and Humanoid and Zone then
			-- Standing height above the pad, facing the water the pad faces.
			local Up = Humanoid.HipHeight + Root.Size.Y / 2 + Zone.Size.Y / 2 + 0.2
			local Spot = Zone.Position + Vector3.new(0, Up, 0)
			local Look = Vector3.new(Zone.CFrame.LookVector.X, 0, Zone.CFrame.LookVector.Z)
			Character:PivotTo(CFrame.lookAt(Spot, Spot + (Look.Magnitude > 0.01 and Look.Unit or Vector3.xAxis)))
			return true
		end
		task.wait(1)
	end
	return false
end
FishingService.PlaceOnOwnPad = PlaceOnOwnPad

local function OnPlayerJoined(Player)
	local Ok, JoinData = pcall(function()
		return Player:GetJoinData()
	end)
	local Data = Ok and type(JoinData) == "table" and JoinData.TeleportData
	if type(Data) ~= "table" or Data.AfkFishing ~= true or JoinData.SourcePlaceId ~= game.PlaceId then
		return
	end
	task.spawn(PlaceOnOwnPad, Player)
end

function FishingService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	Players.PlayerAdded:Connect(OnPlayerJoined)
	for _, Player in ipairs(Players:GetPlayers()) do
		OnPlayerJoined(Player)
	end

	local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Fishing")

	Folder:WaitForChild("Cast").OnServerInvoke = function(Player, Luck, BobberPosition)
		local Ok, Result = pcall(OnCast, Player, Luck, BobberPosition)
		return Ok and Result or { Ok = false }
	end

	Folder:WaitForChild("Reel").OnServerInvoke = function(Player, Won)
		local Ok, Result = pcall(OnReel, Player, Won)
		if not Ok then
			Paying[Player] = nil
			warn("[FishingService] " .. tostring(Result))
			return { Ok = false }
		end
		return Result
	end

	Folder:WaitForChild("TargetClicked").OnServerEvent:Connect(function(Player)
		pcall(OnTarget, Player)
	end)

	Players.PlayerRemoving:Connect(function(Player)
		Active[Player] = nil
		Paying[Player] = nil
	end)
end

return FishingService
