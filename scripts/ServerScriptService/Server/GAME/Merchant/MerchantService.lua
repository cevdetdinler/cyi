-- MerchantService.luau
-- Server-authoritative selling. The client asks to sell a set of materials; this module decides what
-- is sellable, at what price, and how much the player actually holds. Nothing about the transaction
-- is taken from the client except WHICH items it wants to sell.
--
-- WORLD CONTRACT (see Shared.CONFIG.World.MerchantConfig):
--   A station is a part named StationPartName inside a plot tile, with a StationHitboxName child that
--   is the part actually tested. Resolved under workspace.GAME.Plots.<Player>, so a player can only
--   sell while standing on their OWN merchant, against their OWN inventory.
--
-- REMOTES (pre-created under Communication.GAME.Merchant):
--   Sell (RemoteFunction) client->server: (ItemNames?) -> Result
--     ItemNames = array of item names to sell in full. nil or empty means SELL ALL sellable items.
--     Result = { Sold = { { Item, Amount, Value }, ... }, TotalValue = n } or nil when rejected.
--   SetPurchaseIntent (RemoteEvent) client->server: (Action, ItemName?)
--     Latches WHAT a coming Robux purchase is for, before the purchase prompt opens. Action is one of
--     MerchantConfig.PurchaseActions - Buy, Restock or RestockAll. The merchant's five dev products
--     are rarity TIERS shared between items AND between actions, and a receipt carries only a product
--     id - so without this the server would know a tier was paid for but not whether to hand over an
--     item, refill one shelf, or refill all of them.
--     Safe to take from the client because the tier is re-derived from the action and item on the way
--     in AND again when the receipt lands: a forged intent can only ever be honoured at the price
--     point that was actually paid.
--
-- API:
--   MerchantService.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local GameFolder = script:FindFirstAncestor("GAME") or ServerRoot:WaitForChild("GAME")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local InventoryService = require(GameFolder:WaitForChild("Inventory"):WaitForChild("InventoryService"))
local MerchantConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MerchantConfig"))
local DoubleMoneyConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("DoubleMoneyConfig"))
local PowerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PowerConfig"))
local GameStore = require(ServerRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))

-- Achievements go through a SHIM rather than the manager directly.
--
-- Requiring the manager at the top of a service puts it in that service's critical path, and
-- it runs code at module scope - so anything wrong in it takes this service down and the
-- bootstrap with it. The shim resolves lazily and swallows failures.
local Achievements = require(script:FindFirstAncestor("GAME"):WaitForChild("Progression"):WaitForChild("Achievements"))

local MerchantService = {}

local IsStarted = false
-- How often the restock sweep looks for expired shelves. Well under RestockSeconds, so the refill lands
-- close enough to the countdown hitting zero that the two never visibly disagree.
local SweepSeconds = 5
local SellRemote = nil

local function IsInsideHitbox(Hitbox, Position)
	local Local = Hitbox.CFrame:PointToObjectSpace(Position)
	local Half = Hitbox.Size / 2
	return math.abs(Local.X) <= Half.X and math.abs(Local.Y) <= Half.Y and math.abs(Local.Z) <= Half.Z
end

-- The player must be standing on a merchant inside their own plot. Checked on every sell rather than
-- trusted from an "I opened the menu" flag, so a stale or forged client cannot sell from anywhere.
local function IsAtOwnMerchant(Player)
	local Character = Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return false
	end

	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(Player.Name)
	if not Plot then
		return false
	end

	for _, Descendant in ipairs(Plot:GetDescendants()) do
		if Descendant.Name == MerchantConfig.StationPartName then
			local Hitbox = Descendant:FindFirstChild(MerchantConfig.StationHitboxName)
			if Hitbox and Hitbox:IsA("BasePart") and IsInsideHitbox(Hitbox, Root.Position) then
				return true
			end
		end
	end

	return false
end

-- Resolves the request into a list of item names the server is willing to sell. A nil/empty request
-- means everything sellable. Anything not priced in config is dropped, whatever the client sent.
local function ResolveRequestedItems(ItemNames)
	local Requested = {}

	if typeof(ItemNames) == "table" and #ItemNames > 0 then
		local Seen = {}
		for _, Name in ipairs(ItemNames) do
			if typeof(Name) == "string" and MerchantConfig.SellPrices[Name] and not Seen[Name] then
				Seen[Name] = true
				table.insert(Requested, Name)
			end
		end
	else
		for Name in pairs(MerchantConfig.SellPrices) do
			table.insert(Requested, Name)
		end
	end

	table.sort(Requested)
	return Requested
end

-- Does this player own the 2X Money pass?
--
-- Asked of PurchaseManager rather than cached: it waits for the ownership load, so a sale made moments
-- after joining is not paid single.
--
-- Resolved lazily to keep RIVET's commerce layer off this module's load path.
local function OwnsDoubleMoney(Player)
	if DoubleMoneyConfig.Enabled == false then
		return false
	end

	local Ok, Owned = pcall(function()
		local Server = game:GetService("ServerScriptService"):FindFirstChild("Server")
		local Rivet = Server and Server:FindFirstChild("RIVET")
		local Commerce = Rivet and Rivet:FindFirstChild("Commerce")
		local Module = Commerce and Commerce:FindFirstChild("PurchaseManager")
		if not Module then
			return false
		end
		return require(Module).PlayerOwnsPass(Player, DoubleMoneyConfig.PassName) == true
	end)

	return Ok and Owned == true
end

local function OnSell(Player, ItemNames)
	if not IsAtOwnMerchant(Player) then
		return nil
	end

	local Result = { Sold = {}, TotalValue = 0, TotalGems = 0 }

	-- 2X MONEY, asked ONCE for the whole sale rather than per item.
	--
	-- PlayerOwnsPass can yield while ownership loads, and a twenty-item sale would otherwise ask twenty
	-- times - and worse, could answer differently partway through and pay some lines double and others
	-- single.
	local Multiplier = 1
	if OwnsDoubleMoney(Player) then
		Multiplier = math.max(tonumber(DoubleMoneyConfig.Multiplier) or 1, 1)
	end

	for _, ItemName in ipairs(ResolveRequestedItems(ItemNames)) do
		local Price = MerchantConfig.SellPrices[ItemName]
		local Held = InventoryService.GetAmount(Player, ItemName) or 0
		local Amount = math.floor(Held)

		if Price and Price > 0 and Amount > 0 then
			-- Spend first, pay only on success, so a failed spend can never mint currency.
			local Spent = InventoryService.SpendItem(Player, ItemName, Amount, { Source = "Merchant" })
			if Spent ~= false then
				-- EACH LINE PAYS IN ITS OWN CURRENCY (v3.9.227): fish pay Gems, everything else Cash. The 2X
				-- Money pass is MONEY, so it only doubles Cash lines.
				local Currency = MerchantConfig.GetSellCurrency(ItemName)
				local LineMultiplier = (Currency == MerchantConfig.Currency) and Multiplier or 1

				-- Floored, so a fractional price cannot pay out a fraction of a coin.
				local Value = math.floor(Amount * Price * LineMultiplier)
				-- PET PERKS (v3.9.356): a following Capybara (Cash) adds to Cash lines only - fish-for-Gems lines
				-- are left alone. Rounded to a whole number. (The Cow's perk is a shop discount since v3.9.357 -
				-- MerchantConfig.GetDiscountedPrice.)
				if Currency == MerchantConfig.Currency then
					pcall(function()
						local Module = game:GetService("ServerScriptService").Server.GAME.Pets:FindFirstChild("PetPerkService")
						if Module then
							Value = require(Module).ApplyCash(Player, Value, { "Cash" })
						end
					end)
				end
				InventoryService.GrantCurrency(Player, Currency, Value)

				-- Counted per ITEM sold rather than per sale, so selling twenty logs at once counts twenty.
				-- The achievement is called Merchant's Friend and reads as volume, not visits.
				Achievements.Advance(Player, "ItemsSold", Amount)
				if Currency == MerchantConfig.Currency then
					Result.TotalValue += Value
				else
					Result.TotalGems += Value
				end
				table.insert(Result.Sold, { Item = ItemName, Amount = Amount, Value = Value, Currency = Currency })
			end
		end
	end

	-- Reported so the client can say WHY the number was bigger, if the sale popup ever wants to.
	Result.Multiplier = Multiplier

	return Result
end

-- BUY SIDE ---------------------------------------------------------------------------------------
--
-- Stock has three parts and they are scoped differently:
--   WHICH items are carried  GLOBAL, derived from the clock - MerchantConfig.GetStockedItems
--   the AMOUNT each holds    GLOBAL, one number - MerchantConfig.BuyStock
--   what is LEFT of each     PER PLAYER, profile key MerchantStock
-- See the config for the full note. Only the last of the three is stored.

-- Rebuilds the shelf when the rotation has moved on, and on a profile that has never had one. Cheap to
-- call: it early returns unless the CYCLE INDEX has actually changed, so the sweep in Start can run it
-- on everyone often.
local function EnsureStock(Player)
	local State = GameStore.Get(Player, "MerchantStock")
	if typeof(State) ~= "table" then
		State = { Remaining = {}, RestockAt = 0 }
	end
	if typeof(State.Remaining) ~= "table" then
		State.Remaining = {}
	end

	-- STAMPED WITH THE CYCLE, rather than compared against a per-player deadline.
	--
	-- The rotation is GLOBAL now, so the only question left is "has this player's shelf been built for
	-- the cycle we are currently in". A profile written before this change carries no Cycle at all, so
	-- it rebuilds on the first read and migrates itself with no sweep and no version check. Same trick
	-- the Mystery Shop uses with its Hour stamp.
	local Now = os.time()
	local Cycle = MerchantConfig.GetCycleIndex(Now)
	if State.Cycle == Cycle then
		return State
	end

	-- Dropped first, then refilled. An item taken OUT of BuyStock would otherwise keep its count in
	-- every profile that ever saw it, for ever - dead weight in the save, and a stale number waiting to
	-- be read if that name is ever reused. The catalogue is meant to change; this makes the saved state
	-- follow it.
	--
	-- WHICH items is no longer decided here. MerchantConfig.GetStockedItems derives it from the cycle
	-- index alone, so every server and every player gets the same answer - see the note there, including
	-- why the pool has to be sorted before it is drawn from.
	table.clear(State.Remaining)
	for _, ItemName in ipairs(MerchantConfig.GetStockedItems(Now)) do
		local Entry = MerchantConfig.BuyStock[ItemName]
		if Entry then
			State.Remaining[ItemName] = Entry.Stock
		end
	end

	State.Cycle = Cycle
	-- The boundary of the GLOBAL rotation, not this player's own clock. The client's countdown already
	-- measures this against the server clock, so it needed no change.
	State.RestockAt = MerchantConfig.GetCycleEndsAt(Now)
	GameStore.Set(Player, "MerchantStock", State)

	return State
end

local function WriteStock(Player, State)
	GameStore.Set(Player, "MerchantStock", State)
end

local function OnBuy(Player, ItemName)
	if not IsAtOwnMerchant(Player) then
		return nil
	end

	if typeof(ItemName) ~= "string" then
		return nil
	end

	local Entry = MerchantConfig.BuyStock[ItemName]
	if not Entry then
		return nil
	end

	local State = EnsureStock(Player)
	local Remaining = tonumber(State.Remaining[ItemName]) or 0
	if Remaining <= 0 then
		return nil
	end

	-- Recomputed HERE from the player's own attribute rather than trusted from the client, which is why
	-- the discount cannot be faked: the label the shop drew is only a label.
	local Discount = tonumber(Player:GetAttribute("MerchantDiscount")) or 0
	-- ItemName passed so the exclusion list can hold this one at full price - a Discount Tag must not
	-- discount the next Discount Tag.
	local Price = MerchantConfig.GetDiscountedPrice(Entry.Price, Discount, Player, ItemName)

	-- Charge BEFORE granting, the same way OnSell spends before it pays: a failed charge must never be
	-- able to hand out an item. Stock only moves once the money is actually gone.
	-- SpendCurrency returns false + a reason on every failure path (bad currency, no wallet, bad amount,
	-- not enough). Testing falsiness rather than == false so a nil from a future path cannot read as
	-- success and hand out a free item.
	local Spent = InventoryService.SpendCurrency(Player, MerchantConfig.Currency, Price)
	if not Spent then
		return nil
	end

	InventoryService.GrantItem(Player, ItemName, 1, { Source = "Merchant" })

	State.Remaining[ItemName] = Remaining - 1
	WriteStock(Player, State)

	-- The price ACTUALLY charged goes back, not the list price, so the client's confirmation matches
	-- what left the wallet.
	return { Item = ItemName, Price = Price, Remaining = State.Remaining[ItemName] }
end

-- Robux paths. Both are reached from ProductRewardHandler after a receipt is validated, never from the
-- client, so neither checks anything about where the player is standing.
function MerchantService.GrantRestock(Player)
	local State = EnsureStock(Player)

	-- ONLY WHAT IS ACTUALLY ON THE SHELF. This walked all of BuyStock and refilled every item in the
	-- catalogue, so one paid restock handed that player the entire shop and the rotation stopped meaning
	-- anything to them - which matters far more now that the rotation is the same for everybody.
	--
	-- Assigning to keys that already exist, so mutating during pairs() is safe: nothing is added or
	-- removed.
	for Name in pairs(State.Remaining) do
		local Entry = MerchantConfig.BuyStock[Name]
		if Entry then
			State.Remaining[Name] = Entry.Stock
		end
	end

	-- THE TIMER IS DELIBERATELY NOT TOUCHED. RestockAt is the global rotation boundary now rather than
	-- this player's private clock, so pushing it would desync their countdown from the shop it counts
	-- down to - and would not delay the rotation by one second either way.
	WriteStock(Player, State)
end

-- DELIBERATELY NOT LIMITED TO THIS CYCLE'S ITEMS. The client draws a card for every entry in BuyStock
-- and covers the ones that are not carried with SOLD!, whose only button is this - so paying to stock
-- something the rotation did not offer is the entire point of that button, and refusing it here would
-- take Robux and give nothing. It lasts until the next rotation clears it, like everything else.
function MerchantService.GrantSingleRestock(Player, ItemName)
	local Entry = MerchantConfig.BuyStock[ItemName]
	if not Entry then
		return
	end
	local State = EnsureStock(Player)
	State.Remaining[ItemName] = Entry.Stock
	WriteStock(Player, State)
end

-- Bought with Robux rather than Cash: one item, and one off the shelf.
--
-- It used to bypass stock so it would still work under the SOLD! cover. It no longer does: the Robux
-- buy is an IN-STOCK action, sitting on the face of the card, and the cover has its own restock button
-- for the sold-out case. Buying with Robux is the same transaction as buying with Cash, paid for
-- differently - so it moves the shelf the same way.
--
-- GRANTS FIRST, then decrements. The Robux is already gone by the time this runs, so if only one of
-- the two can happen it must be the one the player paid for.
--
-- Floored at 0 rather than trusting the shelf to be positive. A receipt can land after the shelf has
-- emptied - a slow ProcessReceipt retry, or a restock cycle in between - and a negative Remaining
-- would render as "-1x" and read as sold out for ever.
function MerchantService.GrantPurchasedItem(Player, ItemName)
	if not MerchantConfig.BuyStock[ItemName] then
		return false
	end

	InventoryService.GrantItem(Player, ItemName, 1, { Source = "MerchantRobux" })

	local State = EnsureStock(Player)
	local Remaining = math.floor(tonumber(State.Remaining[ItemName]) or 0)
	State.Remaining[ItemName] = math.max(0, Remaining - 1)
	WriteStock(Player, State)

	return true
end

-- ROBUX BUY INTENT --------------------------------------------------------------------------------
-- Which item the player last pressed BUY WITH ROBUX on, per tier. Held in the PROFILE, not in memory:
-- ProcessReceipt retries, so a player who buys and immediately disconnects has their receipt handled
-- later, and the intent has to survive until it is.

local IntentKey = "MerchantBuyIntent"

local function ReadIntent(Player)
	local State = GameStore.Get(Player, IntentKey)
	if typeof(State) ~= "table" then
		return {}
	end
	return State
end

-- Last resort when a receipt arrives with no intent to match it. Picks the DEAREST item at that tier,
-- tie-broken by name so it is at least deterministic.
--
-- This should never fire: the intent is written before the prompt opens and is not cleared until it is
-- consumed. But HandleReceipt has already returned PurchaseGranted by then and the Robux is spent, so
-- the choice is between the wrong item at the right price and nothing at all.
local function FallbackItemForTier(Tier)
	local Best, BestPrice = nil, -1
	for ItemName, Entry in pairs(MerchantConfig.BuyStock) do
		if MerchantConfig.GetBuyTier(ItemName) == Tier then
			local Price = tonumber(Entry.Price) or 0
			if Price > BestPrice or (Price == BestPrice and Best and ItemName < Best) then
				Best, BestPrice = ItemName, Price
			end
		end
	end
	return Best
end

local function OnSetPurchaseIntent(Player, Action, ItemName)
	-- Refused here rather than stored and refused later: an action the merchant does not offer, or an
	-- item it does not sell, has no tier - so there is nothing to key it under.
	local Tier = MerchantConfig.GetActionTier(Action, ItemName)
	if not Tier then
		return
	end

	local State = ReadIntent(Player)
	State[tostring(Tier)] = { Action = Action, Item = ItemName }
	GameStore.Set(Player, IntentKey, State)
end

-- Reached from ProductRewardHandler once a tier product's receipt is validated, never from the client.
function MerchantService.GrantTierPurchase(Player, Tier)
	Tier = math.floor(tonumber(Tier) or 0)
	if Tier <= 0 then
		return
	end

	local Key = tostring(Tier)
	local State = ReadIntent(Player)
	local Record = State[Key]

	-- Tolerates the older shape, a bare item name meaning a buy, so a profile written before restock
	-- shared these products still resolves instead of falling back.
	if typeof(Record) == "string" then
		Record = { Action = "Buy", Item = Record }
	end

	local Action = typeof(Record) == "table" and Record.Action or nil
	local ItemName = typeof(Record) == "table" and Record.Item or nil

	-- THE TIER IS RE-DERIVED, NOT TRUSTED. The client chose the action and the item, so this is the
	-- check that makes taking either from it safe: whatever it asked for, it can only be given
	-- something that costs the tier it actually paid. Also catches an item whose rarity was re-tiered
	-- between the press and the receipt.
	if MerchantConfig.GetActionTier(Action, ItemName) ~= Tier then
		warn(string.format(
			"MerchantService: tier %d receipt for %s had no matching intent (%s/%s) - falling back to a buy.",
			Tier, Player.Name, tostring(Action), tostring(ItemName)
		))
		Action, ItemName = "Buy", FallbackItemForTier(Tier)
	end

	if Action == "RestockAll" then
		MerchantService.GrantRestock(Player)
	elseif Action == "Restock" and ItemName then
		MerchantService.GrantSingleRestock(Player, ItemName)
	elseif Action == "MysteryBuy" and ItemName then
		-- Handed to the Mystery Shop, which has its own per-cycle stock to decrement and its own
		-- notion of what is on sale this hour.
		--
		-- Resolved lazily for the usual reason, and NOT fatal if it is missing: the Robux is already
		-- spent by the time a receipt reaches here, so the item is granted either way.
		local GameFolder = script:FindFirstAncestor("GAME")
		local Module = GameFolder and GameFolder:FindFirstChild("Shop")
		Module = Module and Module:FindFirstChild("MysteryShopService")
		local Granted = false
		if Module then
			local Ok, Shop = pcall(require, Module)
			if Ok and type(Shop) == "table" and Shop.GrantRobuxPurchase then
				Granted = Shop.GrantRobuxPurchase(Player, ItemName) == true
			end
		end
		if not Granted then
			warn(string.format(
				"MerchantService: mystery shop could not grant %s to %s - granting directly so the Robux "
				.. "is not lost.", tostring(ItemName), Player.Name))
			InventoryService.GrantItem(Player, ItemName, 1, { Source = "MysteryShopRobux" })
		end
	elseif Action == "EnchantBuy" and ItemName then
		-- An ENCHANTMENT, not an item: EnchantmentService owns what is owned. Resolved lazily like the
		-- Mystery Shop above.
		local GameFolder = script:FindFirstAncestor("GAME")
		local Shop = GameFolder and GameFolder:FindFirstChild("Shop")
		local Module = Shop and Shop:FindFirstChild("EnchantmentService")
		local Granted = false
		if Module then
			local Ok, Service = pcall(require, Module)
			if Ok and type(Service) == "table" and Service.GrantOwned then
				Granted = Service.GrantOwned(Player, ItemName) == true
			end
		end
		if not Granted then
			warn(string.format("MerchantService: could not grant enchantment %s to %s", tostring(ItemName), Player.Name))
		end
	elseif ItemName then
		MerchantService.GrantPurchasedItem(Player, ItemName)
	else
		warn(string.format(
			"MerchantService: tier %d receipt for %s could not be granted - no item is stocked at that tier.",
			Tier, Player.Name
		))
		return
	end

	if State[Key] ~= nil then
		State[Key] = nil
		GameStore.Set(Player, IntentKey, State)
	end
end

-- A buy price at or below the same item's SELL price is an infinite money loop - buy it, sell it back,
-- repeat. Nothing in BuyStock has a SellPrices entry today, so nothing trips this; it is here so the
-- trap is already closed when the catalogue grows items that ARE sellable.
--
-- Checked against the DEEPEST discount any power can apply, not the list price. A buy price safely
-- above its sell price at full cost can still cross the line once the Discount Tag is running, and
-- that loop would be just as infinite.
local function AssertNoArbitrage()
	local Deepest = 0
	for _, Entry in pairs(PowerConfig.Powers) do
		Deepest = math.max(Deepest, tonumber(Entry.MerchantDiscount) or 0)
	end

	for ItemName, Entry in pairs(MerchantConfig.BuyStock) do
		local SellPrice = MerchantConfig.SellPrices[ItemName]
		local Cheapest = MerchantConfig.GetDiscountedPrice(Entry.Price, Deepest, nil, ItemName)
		if SellPrice and Cheapest <= SellPrice then
			error(string.format(
				"MerchantConfig: %s buys for %d (%d at the deepest discount) but sells for %d - that is an "
					.. "infinite money loop. Buy price must exceed sell price even when discounted.",
				ItemName, Entry.Price, Cheapest, SellPrice
			), 0)
		end
	end
end

function MerchantService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Merchant")
	SellRemote = Folder:WaitForChild("Sell")

	AssertNoArbitrage()

	local IntentRemote = Folder:WaitForChild("SetPurchaseIntent")
	IntentRemote.OnServerEvent:Connect(function(Player, Action, ItemName)
		pcall(OnSetPurchaseIntent, Player, Action, ItemName)
	end)

	local BuyRemote = Folder:WaitForChild("Buy")
	BuyRemote.OnServerInvoke = function(Player, ItemName)
		local Ok, Result = pcall(OnBuy, Player, ItemName)
		if not Ok then
			return nil
		end
		return Result
	end

	-- Gives a joining player a full shelf and a running clock without waiting for them to open the menu.
	Players.PlayerAdded:Connect(function(Player)
		task.spawn(EnsureStock, Player)
	end)
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(EnsureStock, Player)
	end

	-- THE REFILL NEEDS A PUSH, and finding that out is what testing was for. Refilling purely on read
	-- looked sufficient and is not: nothing on the server reads a player's stock while they are just
	-- standing there, and the one thing that would - OnBuy - is unreachable once an item sells out,
	-- because the BUY button is hidden behind the SOLD! cover. The timer would reach 0:00 and the
	-- shelves would stay empty for ever.
	--
	-- So a sweep, not a per-player timer: EnsureStock returns immediately unless the cycle index has
	-- actually changed, so this is one integer compare per player per tick and it keeps the countdown
	-- honest.
	--
	-- STILL NEEDED NOW THAT THE ROTATION IS GLOBAL, and for the same reason. The rotation happening on a
	-- shared clock does not rebuild anybody's shelf by itself - Remaining is still per player, and
	-- something has to notice.
	task.spawn(function()
		while true do
			task.wait(SweepSeconds)
			for _, Player in ipairs(Players:GetPlayers()) do
				pcall(EnsureStock, Player)
			end
		end
	end)

	SellRemote.OnServerInvoke = function(Player, ItemNames)
		local Ok, Result = pcall(OnSell, Player, ItemNames)
		if not Ok then
			return nil
		end
		return Result
	end
end

return MerchantService
