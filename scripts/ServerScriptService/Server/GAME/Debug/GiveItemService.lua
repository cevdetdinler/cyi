-- GiveItemService.luau
-- Server half of the /give developer command.
--
-- Puts any catalogue item straight into the caller's bag: "/give Rocket_Barrel", or "/give Drill 5".
-- Placeables only reach a player through the merchant's rotating shelf, so testing one meant waiting
-- for it to appear in stock.
--
-- API:
--   GiveItemService.Start()
--   GiveItemService.Give(Player, ItemName, Amount?) -> boolean, ResultOrReason
--
-- IT OWNS NO GRANTING. Everything goes out through InventoryService.GrantReward, so a commanded item
-- is the same object as a bought one - same stacking, same cap, same bookkeeping. A second grant path
-- would be a second thing to keep in step, and the first to drift.
--
-- ACCESS IS CHECKED HERE, NOT IN THE CONTROLLER, and it reuses SpawnPowerupsService's own allow list
-- rather than keeping a second one: two lists means adding a developer to one and forgetting the other.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SharedConfig = Shared:WaitForChild("CONFIG")
local ItemCatalog = require(SharedConfig:WaitForChild("Content"):WaitForChild("ItemCatalog"))
local SpawnPowerupsConfig = require(SharedConfig:WaitForChild("Data"):WaitForChild("SpawnPowerupsConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local GameFolder = script:FindFirstAncestor("GAME")
local InventoryService = require(GameFolder:WaitForChild("Inventory"):WaitForChild("InventoryService"))
local SpawnPowerupsService = require(GameFolder:WaitForChild("Debug"):WaitForChild("SpawnPowerupsService"))

local GiveItemService = {}

local IsStarted = false
local DefaultAmount = 1
local MaxAmount = 999

-- Matched case-insensitively against the catalogue, so "/give rocket_barrel" works and nobody has to
-- remember the exact key. Returns the CANONICAL name, which is what the inventory is keyed on.
local function ResolveItemName(Text)
	if type(Text) ~= "string" then
		return nil
	end

	local Wanted = Text:gsub("%s", ""):lower()
	if Wanted == "" then
		return nil
	end

	for Name in pairs(ItemCatalog.Items) do
		if Name:lower() == Wanted then
			return Name
		end
	end

	-- Second pass on the DISPLAY name, so "/give rocket barrel" finds it too.
	for Name, Entry in pairs(ItemCatalog.Items) do
		local Display = tostring(Entry.DisplayName or ""):gsub("%s", ""):lower()
		if Display ~= "" and Display == Wanted then
			return Name
		end
	end

	return nil
end

function GiveItemService.Give(Player, ItemName, Amount)
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false, "NoPlayer"
	end

	local Allowed, Reason = SpawnPowerupsService.IsAllowed(Player)
	if not Allowed then
		return false, Reason or "NotAllowed"
	end

	local Name = ResolveItemName(ItemName)
	if not Name then
		return false, "Unknown"
	end

	-- Clamped rather than trusted: this is a remote, and a hand-fired one could ask for a billion.
	local Count = math.clamp(math.floor(tonumber(Amount) or DefaultAmount), 1, MaxAmount)

	local Ok = InventoryService.GrantReward(Player, {
		Type = "Item",
		Name = Name,
		Amount = Count,
	}, "GiveCommand")

	if not Ok then
		return false, "GrantFailed"
	end

	return true, Name .. " x" .. Count
end

function GiveItemService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Debug = Communication:WaitForChild("GAME"):WaitForChild("Debug")
	local Remote = Debug:WaitForChild("GiveItem", 20)
	if not Remote then
		warn("GiveItemService: no GiveItem remote")
		return
	end

	Remote.OnServerEvent:Connect(function(Player, ItemName, Amount)
		local Ok, Result = GiveItemService.Give(Player, ItemName, Amount)

		local Message
		if Ok then
			Message = "Gave " .. tostring(Result)
		elseif Result == "Unknown" then
			Message = "No such item: " .. tostring(ItemName)
		elseif Result == "NotAllowed" or Result == "Disabled" then
			Message = "You can't use that command"
		else
			Message = "Could not give that item"
		end

		-- ARGUMENT ORDER, not an options table. The signature is
		--   ToastsService:SpawnNotification(Message, Duration, Color, Player, EffectName, Extra)
		-- and this passed (Message, Player, {Duration=, Color=}) - so Player landed in Duration, the
		-- options table landed in Color, and the Player argument was never supplied at all. On the
		-- server that last one is what decides who sees the toast, so /give has been answering into
		-- the void since it was written. Found while adding /gift, which copies this file's shape.
		pcall(function()
			ToastsService:SpawnNotification(
				Message,
				SpawnPowerupsConfig.ToastSeconds or 3,
				Ok and SpawnPowerupsConfig.ToastColor or SpawnPowerupsConfig.ToastDeniedColor,
				Player)
		end)
	end)
end

return GiveItemService
