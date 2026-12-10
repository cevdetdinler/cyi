-- PetPerkService.luau
-- What a player's FOLLOWING pets add up to (v3.9.356). Each pet has a PerkType and PerkValue in
-- Shared.CONFIG.Content.EggConfig.Pets; this sums them for the pets following the player right now.
--
--   Duplicates STACK (two Dogs = twice the Dog's value).
--   A HAPPY pet (just petted - the PetHappyUid/Until attributes) counts x(1 + EggConfig.Petting.BoostBonus).
--
-- Read from the PetList attribute PetService sets on the player - written only by the server, so it can be
-- trusted, and reading it costs nothing per hit.
--
-- Perk types and where they are applied:
--   GemChance    ResourceNodeService.RollGemDrop - gems drop that much more often
--   FishingLuck  FishingService cast - luck multiplier x(1 + value)
--   ExtraDrop    ResourceNodeService.ResolveChop - chance per own hit (not workers) of +1 material
--   ShopDiscount MerchantConfig.GetDiscountedPrice - that much off merchant shop prices (v3.9.357)
--   Cash         MerchantService.OnSell Cash lines and InventoryService cash REWARDS that are earned
--                (not purchases, codes or admin grants) - x(1 + value)
--
-- API:
--   PetPerkService.GetBonus(Player, PerkType) -> number (0.10 = +10%)
--   PetPerkService.ApplyCash(Player, Amount, PerkTypes) -> whole number, boosted by those perk types

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local EggConfig = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("EggConfig"))

local PetPerkService = {}

-- One formula for server and client alike (v3.9.357): EggConfig.GetPerkBonus, read from the replicated
-- PetList / PetHappyUid / PetHappyUntil attributes, which only the server writes.
function PetPerkService.GetBonus(Player, PerkType)
	return tonumber(EggConfig.GetPerkBonus(Player, PerkType)) or 0
end

-- Cash boosted by one or more perk types (added together), rounded to the nearest whole number.
function PetPerkService.ApplyCash(Player, Amount, PerkTypes)
	Amount = tonumber(Amount) or 0
	if Amount <= 0 then
		return Amount
	end
	local Bonus = 0
	for _, PerkType in ipairs(PerkTypes) do
		Bonus += PetPerkService.GetBonus(Player, PerkType)
	end
	if Bonus <= 0 then
		return Amount
	end
	return math.floor(Amount * (1 + Bonus) + 0.5)
end

return PetPerkService
