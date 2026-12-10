-- MysteryShopService.luau
-- The Mystery Shop: three items an hour, ten minutes at the top of each hour.
--
-- NOTHING ABOUT THE ROTATION IS STORED OR REPLICATED. Both the schedule and the three items are
-- computed from os.time() by MysteryShopConfig, so every server agrees without talking to each other,
-- and a player rejoining cannot reroll the shop. The only state kept is what each player has BOUGHT.
--
-- API:
--   MysteryShopService.Start()
--   MysteryShopService.GetState(Player) -> { Open, SecondsLeft, Items = { { Item, Price, Stock, Left } } }

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MysteryShopConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MysteryShopConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local DevModeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("DevModeConfig"))

local ServerRoot = script:FindFirstAncestor("Server")
local GameFolder = script:FindFirstAncestor("GAME")
local GameStore = require(ServerRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))

local MysteryShopService = {}

local IsStarted = false
local StateRemote, BuyRemote = nil, nil
local InFlight = {}

-- Resolved lazily, the way every other cross-service call here does, to avoid a load-time cycle.
local CachedInventory = nil

local function GetInventory()
	if CachedInventory == nil then
		local M = GameFolder:FindFirstChild("Inventory")
		M = M and M:FindFirstChild("InventoryService")
		CachedInventory = M and require(M) or false
	end
	return CachedInventory or nil
end

-- What this player has bought THIS HOUR.
--
-- Stamped with the hour index, so a stale record from an earlier hour is simply ignored rather than
-- needing a sweep to clear it - and a player who was offline across a rotation gets a clean slate
-- without anything having to run while they were away.
local function GetBought(Player, Hour)
	local State = GameStore.Get(Player, MysteryShopConfig.StoreKey, 30)
	if type(State) ~= "table" or State.Hour ~= Hour then
		return {}
	end
	return type(State.Bought) == "table" and State.Bought or {}
end

local function SetBought(Player, Hour, Bought)
	GameStore.Set(Player, MysteryShopConfig.StoreKey, { Hour = Hour, Bought = Bought })
end

function MysteryShopService.GetState(Player)
	local Now = os.time()
	local Hour = MysteryShopConfig.GetCycleIndex(Now)
	local Bought = GetBought(Player, Hour)

	local Items = {}
	for _, Entry in ipairs(MysteryShopConfig.GetOfferedItems(Now)) do
		local Taken = tonumber(Bought[Entry.Item]) or 0
		table.insert(Items, {
			Item = Entry.Item,
			-- Priced PER PLAYER, unlike the rotation itself. The shop's three items are the same for
			-- everyone on every server - that is the whole design - but what they cost is one
			-- player's business, so /dev discounts the payload rather than the schedule.
			Price = DevModeConfig.Price(Player, Entry.Price),
			Stock = Entry.Stock,
			-- Stock is PER PLAYER, so one player clearing the shelf does not empty it for the server.
			Left = math.max(0, Entry.Stock - Taken),
		})
	end

	return {
		Open = MysteryShopConfig.IsOpen(Now),
		SecondsLeft = MysteryShopConfig.SecondsUntilChange(Now),
		Hour = Hour,
		Items = Items,
	}
end

local function Push(Player)
	if StateRemote then
		StateRemote:FireClient(Player, MysteryShopService.GetState(Player))
	end
end

-- Buys one of an offered item for cash.
--
-- Everything is re-derived here rather than trusted from the client: whether the shop is open, whether
-- the item is actually one of this hour's three, its price, and how many the player has left. The
-- client sends a name and nothing else.
local function DoBuy(Player, ItemName)
	local Now = os.time()
	if not MysteryShopConfig.IsOpen(Now) then
		return false, "Closed"
	end

	local Hour = MysteryShopConfig.GetCycleIndex(Now)

	-- Must be one of THIS hour's three. Being in the pool is not enough, or a client could ask for any
	-- item in the game at its pool price whenever the shop happened to be open.
	local Offer
	for _, Entry in ipairs(MysteryShopConfig.GetOfferedItems(Now)) do
		if Entry.Item == ItemName then
			Offer = Entry
			break
		end
	end
	if not Offer then
		return false, "NotOffered"
	end

	if not ItemCatalog.Items[ItemName] then
		return false, "UnknownItem"
	end

	local Bought = GetBought(Player, Hour)
	local Taken = tonumber(Bought[ItemName]) or 0
	if Taken >= Offer.Stock then
		return false, "SoldOut"
	end

	local Inventory = GetInventory()
	if not Inventory then
		return false, "Unavailable"
	end

	-- ONE PRICE, CHARGED AND REFUNDED. Read once into a local rather than off the offer twice: with
	-- /dev able to move it, spending Offer.Price and refunding Offer.Price could otherwise be two
	-- different numbers, and a failed grant would hand back more than it took.
	local Price = DevModeConfig.Price(Player, Offer.Price)

	-- SPENT BEFORE GRANTING. If the grant fails the player is refunded below; the other order hands out
	-- the item first and can leave it free.
	if not Inventory.SpendCurrency(Player, MysteryShopConfig.Currency, Price) then
		return false, "CannotAfford"
	end

	local Granted = Inventory.GrantItem(Player, ItemName, 1, { Source = "MysteryShop" })
	if not Granted then
		Inventory.GrantCurrency(Player, MysteryShopConfig.Currency, Price)
		return false, "GrantFailed"
	end

	Bought[ItemName] = Taken + 1
	SetBought(Player, Hour, Bought)
	return true, ItemName
end

-- Wrapped so the in-flight guard is cleared WHATEVER happens.
--
-- The fairy hut shipped with this guard cleared on each return path instead, and one throw left it set
-- for the rest of the session with every later press refused as Busy.
function MysteryShopService.Buy(Player, ItemName)
	if InFlight[Player] then
		return false, "Busy"
	end

	InFlight[Player] = true
	local NoError, Ok, Why = pcall(DoBuy, Player, ItemName)
	InFlight[Player] = nil

	if not NoError then
		warn("[MysteryShop] buy errored: " .. tostring(Ok))
		return false, "Error"
	end

	if Ok then
		Push(Player)
	end
	return Ok, Why
end

-- Granted after a Robux receipt, which ProductRewardHandler routes. No cash is taken and no stock is
-- checked: the Robux is already spent by the time this runs, so refusing here would take the money and
-- give nothing.
function MysteryShopService.GrantRobuxPurchase(Player, ItemName)
	local Inventory = GetInventory()
	if not Inventory or not ItemCatalog.Items[ItemName] then
		return false
	end

	Inventory.GrantItem(Player, ItemName, 1, { Source = "MysteryShopRobux" })

	local Hour = MysteryShopConfig.GetCycleIndex(os.time())
	local Bought = GetBought(Player, Hour)
	Bought[ItemName] = (tonumber(Bought[ItemName]) or 0) + 1
	SetBought(Player, Hour, Bought)
	Push(Player)
	return true
end

function MysteryShopService.Start()
	if IsStarted or MysteryShopConfig.Enabled == false then
		return
	end
	IsStarted = true

	-- Warns about a pool item that does not exist, at startup rather than at draw time - a bad entry
	-- would otherwise surface as an empty card once an hour, whenever it happened to be drawn.
	for _, Entry in ipairs(MysteryShopConfig.Pool) do
		if not ItemCatalog.Items[Entry.Item] then
			warn(string.format("MysteryShop: pool item %q is not in the ItemCatalog", tostring(Entry.Item)))
		end
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("MysteryShop")
	StateRemote = Folder:WaitForChild("State")
	BuyRemote = Folder:WaitForChild("Buy")

	BuyRemote.OnServerEvent:Connect(function(Player, ItemName)
		if typeof(ItemName) ~= "string" then
			return
		end
		local Ok, Why = MysteryShopService.Buy(Player, ItemName)
		BuyRemote:FireClient(Player, Ok == true, tostring(Why))
	end)

	Players.PlayerAdded:Connect(function(Player)
		task.spawn(Push, Player)
	end)
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(Push, Player)
	end

	Players.PlayerRemoving:Connect(function(Player)
		InFlight[Player] = nil
	end)

	-- Pushed on the SECOND the shop opens or shuts, not on a coarse poll.
	--
	-- The state carries a countdown the client renders, so a late push would show a stale timer and,
	-- worse, let a player press Buy on a shop the server already considers shut.
	task.spawn(function()
		local WasOpen = MysteryShopConfig.IsOpen(os.time())
		while true do
			task.wait(1)
			local Open = MysteryShopConfig.IsOpen(os.time())
			if Open ~= WasOpen then
				WasOpen = Open
				for _, Player in ipairs(Players:GetPlayers()) do
					task.spawn(Push, Player)
				end
			end
		end
	end)
end

return MysteryShopService
