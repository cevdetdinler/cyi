-- UpgradesService.luau
-- The central upgrades menu, server side: owns the levels and the charging.
--
-- SEPARATE from the tool stations, which keep their own service. This is the bottom-bar menu.
--
-- Every other system asks UpgradesService.GetValue rather than reading the save itself, so adding an
-- upgrade is a config entry plus one read at the place it applies.
--
-- API:
--   UpgradesService.Start()
--   UpgradesService.GetLevel(Player, UpgradeId) -> number
--   UpgradesService.GetValue(Player, UpgradeId) -> number
--   UpgradesService.Buy(Player, UpgradeId) -> boolean, ResultOrReason

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UpgradesConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("UpgradesConfig"))

local ServerRoot = script:FindFirstAncestor("Server")
local GameFolder = script:FindFirstAncestor("GAME")
local GameStore = require(ServerRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))
local InventoryService = require(GameFolder:WaitForChild("Inventory"):WaitForChild("InventoryService"))

local UpgradesService = {}

local IsStarted = false
local BuyRemote = nil
local InFlight = {}

local function GetAll(Player)
	local Levels = GameStore.Get(Player, UpgradesConfig.StoreKey, 30)
	if type(Levels) ~= "table" then
		Levels = {}
	end
	return Levels
end

function UpgradesService.GetLevel(Player, UpgradeId)
	return UpgradesConfig.ClampLevel(UpgradeId, GetAll(Player)[UpgradeId])
end

-- The EFFECT value for a player, which is what every other system wants.
--
-- Falls back to the level 0 value for an unknown player or upgrade, so a caller never has to guard -
-- the un-upgraded number is always a safe answer.
function UpgradesService.GetValue(Player, UpgradeId)
	if not Player or UpgradesConfig.Enabled == false then
		return UpgradesConfig.GetValue(UpgradeId, 0)
	end

	return UpgradesConfig.GetValue(UpgradeId, UpgradesService.GetLevel(Player, UpgradeId))
end

function UpgradesService.Buy(Player, UpgradeId)
	if UpgradesConfig.Enabled == false then
		return false, "Disabled"
	end

	local Entry = UpgradesConfig.Upgrades[UpgradeId]
	if not Entry then
		return false, "UnknownUpgrade"
	end

	-- One purchase at a time per player. Two clicks landing together would both read the same level
	-- and both charge for it.
	if InFlight[Player] then
		return false, "Busy"
	end
	InFlight[Player] = true

	local function Finish(Ok, Result)
		InFlight[Player] = nil
		return Ok, Result
	end

	local Levels = GetAll(Player)
	local Level = UpgradesConfig.ClampLevel(UpgradeId, Levels[UpgradeId])

	if Level >= (Entry.MaxLevel or 0) then
		return Finish(false, "Maxed")
	end

	-- Player passed so /dev quotes its flat price. This is the AUTHORITATIVE charge: the client's label
	-- asks the same function for the same number, but it is this answer that is spent.
	local Cost = UpgradesConfig.GetCost(UpgradeId, Level, Player)
	if not Cost then
		return Finish(false, "NoCost")
	end

	-- Charged BEFORE the level is written, the same order the merchant uses: a failed charge must never
	-- be able to hand out a level.
	if not InventoryService.SpendCurrency(Player, UpgradesConfig.Currency, Cost) then
		return Finish(false, "CannotAfford")
	end

	Levels[UpgradeId] = Level + 1
	GameStore.Set(Player, UpgradesConfig.StoreKey, Levels)

	-- Applied immediately rather than waiting for the next respawn or tick, so the purchase is felt at
	-- the moment it is made.
	UpgradesService.Apply(Player, UpgradeId)

	return Finish(true, {
		Upgrade = UpgradeId,
		Level = Levels[UpgradeId],
		Paid = Cost,
	})
end

-- Pushes an upgrade's effect onto whatever owns it.
--
-- Most upgrades are PULLED - the system asks GetValue when it needs the number - and need nothing
-- here. Walk speed is pushed, because a Humanoid holds its own copy of the value.
function UpgradesService.Apply(Player, UpgradeId)
	if UpgradeId ~= nil and UpgradeId ~= "WalkSpeed" then
		return
	end

	-- THE YIELD COMES FIRST (v3.9.359) [Marc: "when i rejoin i have equipped the speedy boots and every time
	-- i rejoin i need to unequip and equip it again to get the boost"].
	--
	-- GetValue waits for the profile (GameStore.Get, 30s), and on a live join the character usually
	-- spawns before the profile has loaded. This used to read the multiplier attributes FIRST and then
	-- wait here - so the CharacterAdded call read "no Speedy Boots", sat waiting, and meanwhile the
	-- profile loaded, EnchantmentService stamped EnchantWalkSpeedMultiplier and ran its own Apply
	-- (correct: 32). Then the first call woke up and wrote its stale 16 over it. Re-equipping fixed it
	-- because that Apply had nothing to wait for. Studio never showed it: the profile loads first there.
	--
	-- Waiting first and reading everything AFTER means every call writes from the current state, so
	-- whichever finishes last is also right. The Humanoid is read after the wait too - the character may
	-- have respawned meanwhile.
	local Base = UpgradesService.GetValue(Player, "WalkSpeed")

	local Character = Player.Character
	local Humanoid = Character and Character:FindFirstChildOfClass("Humanoid")
	if Humanoid then
		-- The permanent upgrade times any TEMPORARY multiplier a power has stamped on the player, PLUS
		-- any flat bonus a power has added.
		--
		-- Combined here rather than each side writing WalkSpeed directly, because whichever wrote last
		-- would win: a power ending would wipe the upgrade, or buying a level mid-power would cancel it.
		-- One place computes the number, and both sides just call this.
		--
		-- THE FLAT BONUS BELONGS IN THIS SUM. PowerService used to add it straight onto the Humanoid
		-- while keeping the amount in PowerSpeedBonus - so the next Apply for ANY reason (a multiplier
		-- power starting or ending, a level bought) recomputed WalkSpeed without it and silently threw
		-- the bonus away. The attribute was still set, so when that power expired it subtracted a bonus
		-- that was no longer in the number, leaving the player BELOW their base speed. Stack a few and
		-- you crawl.
		local Multiplier = tonumber(Player:GetAttribute("WalkSpeedMultiplier")) or 1
		Multiplier = math.clamp(Multiplier, 1, 5)

		-- SPEEDY BOOTS (v3.9.224): stamped by EnchantmentService while the enchantment is equipped, and
		-- multiplied on top of any power's multiplier. Same 1..5 clamp.
		local Enchant = math.clamp(tonumber(Player:GetAttribute("EnchantWalkSpeedMultiplier")) or 1, 1, 5)
		Multiplier *= Enchant

		-- Floored at zero: a negative attribute here would be a slow effect nothing in the game grants,
		-- and it must never be able to pin a player at a standstill.
		local Bonus = math.max(tonumber(Player:GetAttribute("PowerSpeedBonus")) or 0, 0)

		Humanoid.WalkSpeed = (Base * Multiplier) + Bonus
	end
end

function UpgradesService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	-- Shouts about a mis-sized Values or Costs table at startup rather than letting a bought level do
	-- nothing at runtime.
	UpgradesConfig.Validate()

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Progression")
	BuyRemote = Folder:WaitForChild("BuyUpgrade")

	if BuyRemote:IsA("RemoteFunction") then
		BuyRemote.OnServerInvoke = function(Player, UpgradeId)
			local Ok, Result = UpgradesService.Buy(Player, UpgradeId)
			if Ok then
				return { Ok = true, Result = Result }
			end
			return { Ok = false, Error = tostring(Result) }
		end
	end

	-- Re-applied on every spawn: a fresh Humanoid comes back at the default 16 whatever the player has
	-- bought, so without this the upgrade silently lapses on death.
	local function Hook(Player)
		Player.CharacterAdded:Connect(function()
			-- The profile may not be loaded yet on a first join; GetValue falls back to the base value,
			-- so this is re-run once data is in rather than left wrong.
			UpgradesService.Apply(Player, "WalkSpeed")
		end)

		if Player.Character then
			UpgradesService.Apply(Player, "WalkSpeed")
		end
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		Hook(Player)
	end
	Players.PlayerAdded:Connect(Hook)

	Players.PlayerRemoving:Connect(function(Player)
		InFlight[Player] = nil
	end)
end

return UpgradesService
