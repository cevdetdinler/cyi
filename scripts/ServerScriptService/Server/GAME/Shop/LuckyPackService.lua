-- LuckyPackService.luau
--
-- The Lucky Pack ladder: eight steps, claimed IN ORDER, some free and some bought with Robux.
--
-- THE PACK IS NOT STORED. LuckyPackConfig generates it from the day number, so every player and every
-- server agrees on today's eight steps without a single row in the datastore. The profile holds only
-- how far along you are and which day that progress belongs to.
--
-- THAT PAIRING IS THE 24 HOUR RESET. There is no scheduled job and no timer to drift: when the day
-- number moves on, the saved day no longer matches, progress reads as zero and the ladder is a new one.
-- A player mid-session at midnight rolls over on their next state push like everyone else.
--
-- BUYING A STEP: a receipt carries only a product id, and three products cover eight steps - so the id
-- alone cannot say WHICH step was bought. The client latches an intent before the prompt and the
-- handler reads it back, exactly as the merchant does. The intent is validated on the way in, so a
-- forged one can only ever point at a step the player could legitimately claim next.
--
-- Saved under GameStore key "LuckyPack":
--   Day     number  the day the progress belongs to
--   Index   number  steps claimed, 0 to StepCount
--   Intent  number  the step a pending purchase is for, cleared once granted
--
-- API:
--   LuckyPackService.Start()
--   LuckyPackService.GrantPurchase(Player, ProductName) -> boolean
--   LuckyPackService.GetState(Player) -> table
--   LuckyPackService.ResetPlayer(Player)
--   LuckyPackService.UnloadPlayer(Player)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local ServerFolder = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerFolder:WaitForChild("RIVET")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local SyncedTime = require(RivetFolder:WaitForChild("Systems"):WaitForChild("SyncedTime"))
local InventoryService = require(ServerFolder:WaitForChild("GAME"):WaitForChild("Inventory"):WaitForChild("InventoryService"))

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LuckyPackConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("LuckyPackConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))

local LuckyPackService = {}

local StoreKey = "LuckyPack"
local IsStarted = false

local Cache = {}
local StateRemote = nil
local ClaimedRemote = nil

local function Today()
	return SyncedTime.GetDay()
end

local function Blank()
	return { Day = Today(), Index = 0, Intent = 0 }
end

-- Repairs rather than rejects, so a profile saved before a field existed still loads. A wrong type
-- here would throw on the first comparison and lock the player out of the pack entirely.
local function Normalize(Data)
	if type(Data) ~= "table" then
		return Blank()
	end

	Data.Day = math.floor(tonumber(Data.Day) or -1)
	Data.Index = math.clamp(math.floor(tonumber(Data.Index) or 0), 0, LuckyPackConfig.StepCount)
	Data.Intent = math.floor(tonumber(Data.Intent) or 0)
	return Data
end

-- Rolls the ladder over if the saved progress belongs to an earlier day. Returns whether it changed.
--
-- NOT a catch-up: a player away for a fortnight gets today's pack from step one, not fourteen packs.
local function RollDay(Data)
	local Now = Today()
	if Data.Day == Now then
		return false
	end

	Data.Day = Now
	Data.Index = 0
	-- A pending purchase cannot survive the rollover: it points at a step in yesterday's ladder.
	Data.Intent = 0
	return true
end

local function Save(Player, Data)
	Cache[Player] = Data
	GameStore.Set(Player, StoreKey, Data)
end

local function Load(Player)
	local Data = Cache[Player]
	if not Data then
		-- 30 second timeout: an untimed Get returns nil before the profile has loaded, and caching that
		-- nil would hand the player a blank ladder and then overwrite their real one.
		Data = Normalize(GameStore.Get(Player, StoreKey, 30))
		Cache[Player] = Data
	end

	if RollDay(Data) then
		Save(Player, Data)
	end

	return Data
end

local function RarityOf(ItemName)
	local Entry = ItemCatalog.Items[ItemName]
	return Entry and Entry.Rarity or nil
end

-- STATE ------------------------------------------------------------------------------------------

function LuckyPackService.GetState(Player)
	local Data = Load(Player)
	local Steps = LuckyPackConfig.GetSteps(Data.Day)

	local Out = {}
	for Index, Step in ipairs(Steps) do
		local Rarity = RarityOf(Step.Item)
		table.insert(Out, {
			Index = Index,
			Item = Step.Item,
			Amount = Step.Amount,
			Rarity = Rarity,
			Free = Step.Free,
			-- Sent so the client never has to work out a price itself; it prompts what it is told.
			Product = (not Step.Free) and LuckyPackConfig.GetProductFor(Rarity) or nil,
			Claimed = Index <= Data.Index,
		})
	end

	return {
		Day = Data.Day,
		Index = Data.Index,
		Steps = Out,
		-- Seconds until the ladder rerolls, worked out here rather than asked of SyncedTime - it has no
		-- until-next-day helper, and inventing a call that does not exist would have thrown on the
		-- first state push.
		SecondsLeft = math.max(((Data.Day + 1) * 86400) - SyncedTime.GetTime(), 0),
	}
end

local function PushState(Player)
	if StateRemote and Player.Parent then
		StateRemote:FireClient(Player, LuckyPackService.GetState(Player))
	end
end

-- CLAIMING ---------------------------------------------------------------------------------------

-- The step the player is allowed to act on: the next unclaimed one, and nothing else.
local function NextStep(Data)
	local Index = Data.Index + 1
	if Index > LuckyPackConfig.StepCount then
		return nil
	end

	local Steps = LuckyPackConfig.GetSteps(Data.Day)
	return Index, Steps[Index]
end

local function GrantStep(Player, Data, Index, Step)
	local Ok = InventoryService.GrantReward(Player, {
		Type = "Item",
		Name = Step.Item,
		Amount = Step.Amount,
	}, "LuckyPack")

	if not Ok then
		return false
	end

	-- Advanced only AFTER the grant lands. A full inventory would otherwise burn the step.
	Data.Index = Index
	Data.Intent = 0
	Save(Player, Data)

	if ClaimedRemote and Player.Parent then
		ClaimedRemote:FireClient(Player, Index, { Type = "Item", Name = Step.Item, Amount = Step.Amount })
	end

	-- AND PUSH THE NEW STATE. Claimed is a one-off "you got this" for the sound and the effects; the
	-- ladder itself only ever repaints from a State push. Without this the server advanced and the
	-- screen did not, so the step you just bought still looked claimable and could be pressed again.
	--
	-- Done here rather than at each call site: every path that advances the ladder comes through this
	-- function, and one of them was already forgetting.
	PushState(Player)

	return true
end

-- PURCHASES --------------------------------------------------------------------------------------

-- Called by ProductRewardHandler when a LuckyPack receipt lands.
--
-- The intent says which step; the PRODUCT is checked against what that step should cost, so a latched
-- intent pointing at a Legendary step cannot be paid for with the 29 Robux tier.
function LuckyPackService.GrantPurchase(Player, ProductName)
	local Data = Load(Player)

	local Index, Step = NextStep(Data)
	if not Index or not Step then
		warn("LuckyPackService: " .. Player.Name .. " bought a step with the ladder already finished")
		return false
	end

	if Step.Free then
		warn("LuckyPackService: " .. Player.Name .. " paid for step " .. Index .. ", which is free")
		return false
	end

	local Expected = LuckyPackConfig.GetProductFor(RarityOf(Step.Item))
	if ProductName ~= Expected then
		warn(string.format("LuckyPackService: %s paid %s for step %d, which costs %s",
			Player.Name, tostring(ProductName), Index, tostring(Expected)))
		return false
	end

	return GrantStep(Player, Data, Index, Step)
end

-- LIFECYCLE --------------------------------------------------------------------------------------

function LuckyPackService.UnloadPlayer(Player)
	if typeof(Player) == "Instance" then
		Cache[Player] = nil
	end
end

-- Drops the cache for a player who is STAYING, and tells their client.
--
-- The cache is what a reset has to get past: it holds the ladder progress for the whole session and
-- the next save would write it straight back over the wipe.
--
-- MUST run AFTER the wipe, or it re-reads a profile that has not been cleared yet.
function LuckyPackService.ResetPlayer(Player)
	LuckyPackService.UnloadPlayer(Player)

	if typeof(Player) ~= "Instance" or not Player.Parent then
		return
	end

	Load(Player)
	PushState(Player)
end

function LuckyPackService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("LuckyPack")

	StateRemote = Folder:WaitForChild("State")
	ClaimedRemote = Folder:WaitForChild("Claimed")

	Folder:WaitForChild("ClaimFree").OnServerEvent:Connect(function(Player)
		local Data = Cache[Player]
		if not Data then
			return
		end

		local Index, Step = NextStep(Data)
		-- Only the next step, and only if it is actually free. The client sends no index at all, so
		-- there is nothing here to forge.
		if Index and Step and Step.Free then
			GrantStep(Player, Data, Index, Step)
		end

		PushState(Player)
	end)

	Folder:WaitForChild("Intent").OnServerEvent:Connect(function(Player)
		local Data = Cache[Player]
		if not Data then
			return
		end

		-- The intent is derived here, not taken from the client: it is always the next unclaimed step.
		-- A client that lies can only ever ask for the step it was already entitled to.
		local Index = NextStep(Data)
		Data.Intent = Index or 0
		Save(Player, Data)
	end)

	Players.PlayerAdded:Connect(function(Player)
		task.spawn(function()
			Load(Player)
			PushState(Player)
		end)
	end)
	Players.PlayerRemoving:Connect(LuckyPackService.UnloadPlayer)

	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(function()
			Load(Player)
			PushState(Player)
		end)
	end

	-- The rollover. Checked on a loop rather than scheduled for midnight, because a scheduled call
	-- would be missed by any server that started after it.
	task.spawn(function()
		while true do
			task.wait(30)
			for Player, Data in pairs(Cache) do
				if Player.Parent and RollDay(Data) then
					Save(Player, Data)
					PushState(Player)
				end
			end
		end
	end)
end

return LuckyPackService
