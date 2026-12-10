-- BerryBushService.luau
-- Berry bushes: run into a ripe one and you pick 1-7 berries; its berries vanish and grow back.
-- Tuning: Shared.CONFIG.World.BerryBushConfig.
--
-- DETECTION IS A PROXIMITY CHECK, not Touched. The bush is anchored and its berries do not collide, and
-- Touched between anchored parts and a walking character is unreliable; a few times a second each RIPE
-- bush checks whether any character's root is inside its outline (plus PickPadding). Only ripe bushes
-- are checked, so a picked-clean island costs nothing.
--
-- The bush's state is one attribute (ReadyAttribute = unix time it is ripe again; 0 = ripe now), which
-- replicates, so every client can show or hide the berries without a remote. Only the PICKER is sent
-- BerryPicked, for the fly-in.
--
-- API:
--   BerryBushService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BerryBushConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BerryBushConfig"))

local BerryBushService = {}

local IsStarted = false
local PickedRemote = nil

-- Bush -> { Min = Vector3, Max = Vector3 } (its outline in world space, padded). Ripe and unripe alike;
-- the attribute decides whether it is checked.
local Bushes = {}

local function GetInventory()
	local Server = ServerScriptService:FindFirstChild("Server")
	local Module = Server and Server:FindFirstChild("GAME") and Server.GAME:FindFirstChild("Inventory")
		and Server.GAME.Inventory:FindFirstChild("InventoryService")
	return Module and require(Module) or nil
end

-- The plot's owner, the same way chopping finds it: the nearest "Owner" ObjectValue up the tree.
local function GetPlotOwner(Bush)
	local Current = Bush
	while Current and Current ~= workspace do
		local Owner = Current:FindFirstChild("Owner")
		if Owner and Owner:IsA("ObjectValue") and Owner.Value then
			return Owner.Value
		end
		Current = Current.Parent
	end
	return nil
end

-- Same permission rule as ResourceNodeService.MayWorkNode: your own island, an island whose owner has
-- allowed you, or a bush on no island at all.
local function MayPick(Player, Bush)
	local Owner = GetPlotOwner(Bush)
	if Owner == nil or Owner == Player then
		return true
	end
	local Ok, Allowed = pcall(function()
		local Module = ServerScriptService.Server.GAME.World:FindFirstChild("IslandPermissionService")
		return Module and require(Module).IsAllowed(Owner, Player) == true
	end)
	return Ok and Allowed == true
end

local function IsRipe(Bush)
	local ReadyAt = tonumber(Bush:GetAttribute(BerryBushConfig.ReadyAttribute)) or 0
	return ReadyAt <= os.time()
end

local function Track(Bush)
	if Bushes[Bush] or not Bush:IsA("Model") or not Bush:IsDescendantOf(workspace) then
		return
	end
	local Ok, CF, Size = pcall(function()
		return Bush:GetBoundingBox()
	end)
	if not Ok then
		return
	end
	local Half = Size / 2 + Vector3.new(1, 1, 1) * (tonumber(BerryBushConfig.PickPadding) or 1.5)
	-- Characters stand taller than a bush; anything from the bush's base up to a few studs above it counts.
	Bushes[Bush] = {
		Min = CF.Position - Half - Vector3.new(0, 0, 0),
		Max = CF.Position + Half + Vector3.new(0, 4, 0),
	}
	if Bush:GetAttribute(BerryBushConfig.ReadyAttribute) == nil then
		Bush:SetAttribute(BerryBushConfig.ReadyAttribute, 0)
	end
end

local function Untrack(Bush)
	Bushes[Bush] = nil
end

local function Inside(Position, Box)
	return Position.X >= Box.Min.X and Position.X <= Box.Max.X
		and Position.Y >= Box.Min.Y and Position.Y <= Box.Max.Y
		and Position.Z >= Box.Min.Z and Position.Z <= Box.Max.Z
end

local function Pick(Player, Bush)
	local Inventory = GetInventory()
	if not Inventory then
		return
	end

	-- Marked picked FIRST, so two players arriving on the same frame cannot both take it.
	local Regrow = math.max(1, tonumber(BerryBushConfig.RegrowSeconds) or 60)
	local ReadyAt = os.time() + Regrow
	Bush:SetAttribute(BerryBushConfig.ReadyAttribute, ReadyAt)

	local Min = math.max(1, math.floor(tonumber(BerryBushConfig.MinAmount) or 1))
	local Max = math.max(Min, math.floor(tonumber(BerryBushConfig.MaxAmount) or Min))
	local Amount = math.random(Min, Max)

	-- A DOUBLE PICK (v3.9.265): the whole pick counts twice. Rolled here on the server, so the client is
	-- only ever told about it.
	local IsDouble = math.random() < (tonumber(BerryBushConfig.DoubleChance) or 0)
	if IsDouble then
		Amount *= 2
	end

	-- Told first, then granted - the same order as the gem drop, so a pickup counter can never show the
	-- berries before they fly in.
	if PickedRemote then
		PickedRemote:FireClient(Player, Bush, Amount, IsDouble)
	end
	pcall(Inventory.GrantItem, Player, BerryBushConfig.Item, Amount, { Source = "BerryBush" })

	-- Ripe again. Checked against the stamp, so a bush picked again in between is not reset early.
	task.delay(Regrow, function()
		if Bush.Parent and Bush:GetAttribute(BerryBushConfig.ReadyAttribute) == ReadyAt then
			Bush:SetAttribute(BerryBushConfig.ReadyAttribute, 0)
		end
	end)
end

function BerryBushService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	PickedRemote = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("BerryPicked", 10)

	-- Plots are cloned into the world at runtime, so bushes arrive (and leave) with them.
	local Tag = BerryBushConfig.Tag
	CollectionService:GetInstanceAddedSignal(Tag):Connect(function(Bush)
		task.defer(Track, Bush)
	end)
	CollectionService:GetInstanceRemovedSignal(Tag):Connect(Untrack)
	for _, Bush in ipairs(CollectionService:GetTagged(Tag)) do
		Track(Bush)
	end

	task.spawn(function()
		while true do
			task.wait(0.15)
			for Bush, Box in pairs(Bushes) do
				if not Bush.Parent then
					Bushes[Bush] = nil
				elseif IsRipe(Bush) then
					for _, Player in ipairs(Players:GetPlayers()) do
						local Character = Player.Character
						local Root = Character and Character:FindFirstChild("HumanoidRootPart")
						if Root and Inside(Root.Position, Box) and MayPick(Player, Bush) then
							Pick(Player, Bush)
							break
						end
					end
				end
			end
		end
	end)
end

return BerryBushService
