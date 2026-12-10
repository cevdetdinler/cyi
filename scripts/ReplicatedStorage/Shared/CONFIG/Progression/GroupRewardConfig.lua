-- GroupRewardConfig.luau
-- The Group Chest on plot 0,2: join the group for a permanent perk and a daily claim.
--
-- TWO SEPARATE THINGS, and only one of them is a reward you collect:
--
--   THE PERK is permanent and passive - double offline earnings, applied for as long as they are in
--   the group. Nothing to claim, nothing to remember; it simply doubles what the welcome-back panel
--   pays. Checked live rather than stored, so leaving the group takes it away.
--
--   THE DAILY is a one-per-24-hours pull from a loot pool. This is the thing that brings them back to
--   the chest, where the perk alone would be a one-time transaction they never think about again.
--
-- Used by:
--   Server.GAME.Progression.GroupRewardService     membership, the daily, and the payout
--   Client.GAME.World.GroupChestController          the panel on the chest

local GroupRewardConfig = {}

GroupRewardConfig.Enabled = true

-- THE GROUP. TBlox Studios, open join - so PromptJoinAsync returns Joined straight away rather than
-- JoinRequestPending, and a player is a member before the prompt closes.
GroupRewardConfig.GroupId = 6039961

-- PRETEND NOT TO BE A MEMBER, for testing.
--
-- The owner of a group cannot leave it, so with the real group set the JOIN half of the panel is
-- otherwise unreachable on the account that built it. Any UserId listed here is treated as a
-- non-member however the membership check actually answers.
--
-- SHIPPING VALUE IS EMPTY. A name left in here would silently deny that person the perk they are
-- entitled to, and it would look exactly like a bug in the membership check.
GroupRewardConfig.ForceNonMemberUserIds = {}

-- Where the chest lives, so the controller can find its panel without hunting the whole plot.
GroupRewardConfig.PlotCoords = "0,2"
GroupRewardConfig.ChestName = "GroupChest"
GroupRewardConfig.PanelName = "GroupPanel"

-- THE PERK.
--
-- Multiplies whatever OfflineEarningsService worked out, AFTER its own caps - so it doubles a four
-- hour payout rather than buying eight hours of accrual. That distinction matters: the cap is what
-- stops people staying away longer, and a perk that raised it would undo that.
GroupRewardConfig.OfflineMultiplier = 2

-- THE DAILY CLAIM.
GroupRewardConfig.ClaimCooldownSeconds = 24 * 60 * 60

-- THE LOOT POOL, weighted. Weights are relative, so adding an entry does not mean rebalancing the
-- others - a weight of 10 against a total of 100 is a one in ten pull whatever else is in the list.
--
-- FLAT EXCEPT THE JACKPOT. Every entry is equally likely apart from the Magic Processing Potion, which
-- is the rare one - it is otherwise only obtainable from felling the Magic Mega Tree or a Lucky Pack,
-- so it should stay something you are pleased to see rather than something you expect.
--
-- ONE CASH ENTRY, not two. Two cash lines meant the chest advertised two money icons out of three and
-- looked like a pool of two things; the range is what makes a claim worth pressing.
GroupRewardConfig.LootPool = {
	{ Weight = 14, Type = "Currency", Name = "Cash", Amount = 5000 },
	{ Weight = 14, Type = "Item", Name = "LuckyButton", Amount = 1 },
	{ Weight = 14, Type = "Item", Name = "ResourcePotion1", Amount = 2 },
	{ Weight = 14, Type = "Item", Name = "StrengthPotion1", Amount = 2 },
	{ Weight = 14, Type = "Item", Name = "ResourcePotion3", Amount = 1 },
	{ Weight = 14, Type = "Item", Name = "StrengthPotion3", Amount = 1 },
	{ Weight = 4, Type = "Item", Name = "MagicProcessingPotion", Amount = 1 },
}

-- WHAT THE CHEST SHOWS.
--
-- The panel lists EVERY reward with its chance, built from the pool above - so what is on the chest is
-- always what a claim can actually give. It used to name three of them, which meant most claims handed
-- over something the player had never seen on the panel.
--
-- Nothing to configure here: add or remove a pool entry and the row follows.

-- ICONS FOR CURRENCY, which has no ItemCatalog entry to read one from.
--
-- The same id PlotExpansionConfig and BoatConfig already use, so all three show the same coin. Worth
-- knowing it is now written in three places: if the art changes, this is one of them.
GroupRewardConfig.CurrencyIcons = {
	Cash = "rbxassetid://94302028312083",
}

-- Panel copy, kept here so the wording can be changed without touching the controller.
GroupRewardConfig.Text = {
	Title = "GROUP REWARDS",
	JoinPrompt = "Join for 2x offline earnings!",
	MemberPrompt = "2x offline earnings active",
	JoinButton = "JOIN GROUP",
	ClaimButton = "CLAIM DAILY",
	Claimed = "Come back in %s",
	Pending = "Request sent - waiting for approval",
	Disabled = "Coming soon",
	-- The banner over a claim, shown through RewardsController like every other payout.
	ClaimedTitle = "Daily Group Reward!",
}

-- How long the loot banner stays up, matching the other events.
GroupRewardConfig.LootHoldSeconds = 5

-- Total weight, so the roll below does not walk the list twice.
function GroupRewardConfig.GetTotalWeight()
	local Total = 0
	for _, Entry in ipairs(GroupRewardConfig.LootPool) do
		Total += math.max(0, tonumber(Entry.Weight) or 0)
	end
	return Total
end

-- One pull. Takes a Random so the SERVER owns the seed - a client-side roll would be a client
-- deciding its own prize.
function GroupRewardConfig.Roll(Generator)
	local Total = GroupRewardConfig.GetTotalWeight()
	if Total <= 0 then
		return nil
	end

	local Pick = (Generator and Generator:NextNumber() or math.random()) * Total
	local Running = 0

	for _, Entry in ipairs(GroupRewardConfig.LootPool) do
		Running += math.max(0, tonumber(Entry.Weight) or 0)
		if Pick <= Running then
			return Entry
		end
	end

	-- Floating point can leave Pick a hair above the last boundary; the last entry is the answer.
	return GroupRewardConfig.LootPool[#GroupRewardConfig.LootPool]
end

-- Seconds until the next claim, or nil when one is available now.
function GroupRewardConfig.GetCooldownLeft(LastClaimAt, Now)
	local Last = tonumber(LastClaimAt) or 0
	if Last <= 0 then
		return nil
	end

	local Left = (Last + (tonumber(GroupRewardConfig.ClaimCooldownSeconds) or 86400)) - (tonumber(Now) or os.time())
	return Left > 0 and Left or nil
end

return GroupRewardConfig
