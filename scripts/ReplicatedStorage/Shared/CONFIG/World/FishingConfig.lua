-- FishingConfig.luau
-- Fishing off the dock on plot 5,5: the rod, the fish, the odds, the prices and the loot.
--
-- THE LOOP. Stand on a 5,5 dock and the rod equips itself. Hold to charge - a luck bar swings and
-- where you let go is your luck - then the bobber arcs onto the ocean. A bite comes in 5-15 seconds,
-- the water splashes round the bobber, and you click to reel against the fish pulling back. Win and
-- the catch lands in your inventory with the usual loot banner.
--
-- THE SERVER DECIDES THE CATCH, at the cast, and the client never learns what is on the line until it
-- lands - only how hard it pulls. A client that could see or choose the catch could fish for sharks.
--
-- Used by:
--   Server.GAME.Fishing.FishingService         casts, bites, catches, payouts
--   Client.GAME.Fishing.FishingController      the rod, bobber, luck bar and reeling
--   Client/Server tool equip                   the dock zone

local FishingConfig = {}

FishingConfig.Enabled = true

-- THE ROD. One model, forever: Assets.GAME.Tools.Fishing_Rod. Upgrades, when they come, are stats.
FishingConfig.ToolName = "Fishing_Rod"

-- THE DOCK PLOT. Standing anywhere on a 5,5 tile - land or the dock over the water - equips the rod.
-- Visitors can fish at anyone's dock, but only if they have unlocked 5,5 on their OWN island, and the
-- catch always goes to the person fishing.
FishingConfig.PlotCoords = "5,5"

-- How far the character may be from the tile's footprint and still count as on it, so the rod does
-- not flicker off at the dock's edge.
FishingConfig.ZoneMargin = 2

-- THE BITE, in seconds after the bobber lands. Rolled by the server.
FishingConfig.BiteMin = 4
FishingConfig.BiteMax = 11

-- CLICK TARGETS while waiting for the bite. One pops up every TargetInterval somewhere near the centre
-- of the screen; clicking it knocks TargetSpeedup seconds off the wait. The server counts them too and
-- shortens its own bite time to match, never below BiteFloor - so they genuinely speed fishing up,
-- but cannot be spammed into an instant bite.
FishingConfig.TargetInterval = 0.7
FishingConfig.TargetSpeedup = 0.5
FishingConfig.TargetLifetime = 4
FishingConfig.BiteFloor = 2

-- How far the bobber may land from the player. Checked on the server.
FishingConfig.MaxCastDistance = 45

-- The water surface the bobber must land on: the existing ocean.
FishingConfig.OceanPartName = "OceanTop"

-- THE LUCK BAR. Where you release, 0 to 1, multiplies the weight of every fish above Common, and the
-- golden and diamond chances, by up to (1 + LuckBonus). A perfect release doubles the odds of rarer
-- fish at 1.
FishingConfig.LuckBonus = 1

-- THE REEL. The fish pulls the bar down at Pull per second and every click pushes it up by ClickPush.
-- Reach the top and it is caught; hit the bottom and it gets away. The bar starts halfway.
--
-- CLICKS PER SECOND TO HOLD STEADY = Pull / ClickPush (v3.9.228, eased): Nibble ~3, Squid ~4, Tuna
-- ~4.5, Shark 5. Before this a Shark needed ~8 a second just to hold, which was too frantic.
FishingConfig.ClickPush = 0.12
FishingConfig.ClickCooldown = 0.06

-- THE FISH - what each one IS: its name, rarity, how hard it fights on the reel (Pull) and its price.
-- How OFTEN each is caught lives in the Catches list below, alongside everything else the line can
-- bring up. Price is in GEMS (v3.9.227) - fish sell for Gems at the merchant; MerchantConfig.SellPrices (v3.9.362: all raised 50%.)
-- carries the same numbers and MerchantConfig.GetSellCurrency says Gems.
FishingConfig.Fish = {
	{ Name = "Nibble_fish", DisplayName = "Nibble Fish", Rarity = "Common", Pull = 0.35, Price = 5,
		Icon = "rbxassetid://104378902239842" },
	{ Name = "Carp", DisplayName = "Carp", Rarity = "Common", Pull = 0.38, Price = 8,
		Icon = "rbxassetid://87665181474447" },
	{ Name = "Goldfish", DisplayName = "Goldfish", Rarity = "Uncommon", Pull = 0.4, Price = 15,
		Icon = "rbxassetid://90151120271321" },
	{ Name = "Catfish", DisplayName = "Catfish", Rarity = "Uncommon", Pull = 0.42, Price = 21,
		Icon = "rbxassetid://104620414994183" },
	{ Name = "Squid", DisplayName = "Squid", Rarity = "Rare", Pull = 0.46, Price = 53,
		Icon = "rbxassetid://96430138850835" },
	{ Name = "Pufferfish", DisplayName = "Pufferfish", Rarity = "Rare", Pull = 0.48, Price = 90,
		Icon = "rbxassetid://92273036427261" },
	{ Name = "Tuna", DisplayName = "Tuna", Rarity = "Epic", Pull = 0.54, Price = 375,
		Icon = "rbxassetid://95218840277707" },
	{ Name = "Shark", DisplayName = "Shark", Rarity = "Legendary", Pull = 0.6, Price = 1800,
		Icon = "rbxassetid://117689104942992" },
}

-- GOLDEN AND DIAMOND FISH: any fish can come up as one. Each is its own inventory item (GoldenCarp,
-- DiamondCarp) so they stack separately and sell for their own price. Rolled AFTER a fish is chosen,
-- so they are a chance on top of it rather than entries in the list below.
FishingConfig.Variants = {
	{ Prefix = "Golden", Chance = 0.05, PriceMultiplier = 2, Rarity = "Epic" },
	{ Prefix = "Diamond", Chance = 0.01, PriceMultiplier = 4, Rarity = "Legendary" },
}

-- EVERYTHING THE LINE CAN BRING UP, in one list.
--
-- Fish and loot share these odds: every cast picks exactly one entry. Weights are written as
-- percentages and add up to 100, so each number reads straight as "this often" - but they are only
-- weights, so adding an entry without rebalancing the rest still works, it just shifts everything.
--
-- A fish entry names a fish from the table above. A loot entry carries its own Reward, and a Pull for
-- how it fights - loot comes up light.
--
-- The luck bar boosts the Weight of every fish ABOVE Common; loot is not boosted, so a good release
-- means better fish rather than more potions.
FishingConfig.Catches = {
	-- Fish
	{ Weight = 36.8, Fish = "Nibble_fish" },
	{ Weight = 25.8, Fish = "Carp" },
	{ Weight = 13.8, Fish = "Goldfish" },
	{ Weight = 9.2, Fish = "Catfish" },
	{ Weight = 4.1, Fish = "Squid" },
	{ Weight = 1.8, Fish = "Pufferfish" },
	{ Weight = 0.37, Fish = "Tuna" },
	{ Weight = 0.09, Fish = "Shark" },

	-- Loot. Tier 1 potions are the usual find; anything stronger is deliberately very rare.
	{ Weight = 2.5, Pull = 0.4, Reward = { Type = "Item", Name = "ResourcePotion1", Amount = 1 } },
	{ Weight = 2.5, Pull = 0.4, Reward = { Type = "Item", Name = "StrengthPotion1", Amount = 1 } },
	{ Weight = 1.3, Pull = 0.4, Reward = { Type = "Item", Name = "LuckyButton", Amount = 1 } },
	{ Weight = 1.3, Pull = 0.4, Reward = { Type = "Currency", Name = "Cash", Amount = 250 } },
	{ Weight = 0.17, Pull = 0.5, Reward = { Type = "Item", Name = "ResourcePotion2", Amount = 1 } },
	{ Weight = 0.17, Pull = 0.5, Reward = { Type = "Item", Name = "StrengthPotion2", Amount = 1 } },
	{ Weight = 0.04, Pull = 0.6, Reward = { Type = "Item", Name = "MagicProcessingPotion", Amount = 1 } },
	{ Weight = 0.04, Pull = 0.6, Reward = { Type = "Item", Name = "GoldPotion", Amount = 1 } },
}

FishingConfig.LootTitle = "You caught..."

-- BONUS DROPS (v3.9.239). Rolled SEPARATELY on every successful catch - fish or loot - and given ON TOP
-- of it, so they never replace a catch. Each entry rolls on its own. Shown in the same loot banner.
-- Lucky Loot (enchantment) multiplies Chance, like the game's other bonus drops.
FishingConfig.BonusDrops = {
	{ Item = "Shell", Chance = 0.3, Amount = 1 }, -- 10% -> 30% (v3.9.316)
}
FishingConfig.LootHoldSeconds = 3

FishingConfig.Text = {
	NoDock = "Unlock the fishing dock first!",
	NoWater = "Cast out over the water!",
	GotAway = "It got away!",
}

-- AFK FISHING (v3.9.276), ported from Timber 2 [Marc: "get the afk fishing place & mechanic from timber 2"].
--
-- Timber 2's version: a glowing pad on the dock tagged "AFKFish". Stand on it holding the rod and the
-- client casts, waits and reels for you. Kept the same here, on top of THIS game's fishing rather than
-- Timber 2's (its fishing is a different system): every 5,5 tile carries an AFKFishPad whose Zone part
-- has the tag, so every island's dock has one.
--
-- What AFK gives up, as in Timber 2: no click targets (the bite comes in its own time) and a FIXED luck
-- instead of the luck bar. Both are enforced on the SERVER - it reads the pad from the player's position
-- at the cast, so a client cannot claim AFK luck from elsewhere or speed an AFK bite up.
--
-- The 18-minute anti-idle teleport (AfkService) carries "was AFK fishing" across the rejoin, and the
-- player is put back on their own pad - without that, AFK fishing would stop for good at 18 minutes.
FishingConfig.Afk = {
	Enabled = true,
	ZoneTag = "AFKFish",
	-- The luck-bar value an AFK cast uses. 0.5 is an "Okay" release; 0.425 is that less 15% (v3.9.292,
	-- Marc: "nerf the fish luck by another 15%"). Lifts rarer fish and golden/diamond by x1.425
	-- against up to x2 for a perfect hand release.
	Luck = 0.425,
	-- AFK IS 15% SLOWER than it was (v3.9.292, Marc: "make it like 15% slower than currently"): every
	-- AFK timing below is the pre-v3.9.292 value x1.15 - the bite (BiteMultiplier, applied by the
	-- server to the bite it rolls), the reel (2.5 -> 2.875) and the recast pause (1.5 -> 1.725).
	BiteMultiplier = 1.15,
	-- The automatic reel: from the bar's middle to the top in this long. AFK never loses a fish.
	-- 3 since v3.9.293 (Marc: "change the auto reel to 3 seconds"; was 2.875).
	ReelSeconds = 3,
	-- Pause after each catch before the next automatic cast.
	RecastSeconds = 1.725,
	-- The toast shown on stepping onto the pad with the rod out, so nobody thinks it matches fishing by
	-- hand. Not repeated within ToastCooldown seconds, so pacing along the pad's edge cannot spam it.
	ToastText = "AFK Fishing - luck and catch speed are lower than fishing by hand",
	ToastSeconds = 4,
	ToastCooldown = 30,
	-- After a REFUSED automatic cast (no dock of your own, no water), wait this long before trying again
	-- so the refusal toast is not repeated every couple of seconds.
	RetrySeconds = 10,
	-- How far above the pad a player still counts as standing on it.
	HeightStuds = 8,
}

-- ---------------------------------------------------------------------------------------------
-- Lookups
-- ---------------------------------------------------------------------------------------------

local ByName = {}
for _, Fish in ipairs(FishingConfig.Fish) do
	ByName[Fish.Name] = Fish
end

function FishingConfig.GetFish(Name)
	return ByName[Name]
end

-- The inventory item a catch becomes: "Carp", or "GoldenCarp" / "DiamondCarp".
function FishingConfig.ItemName(FishName, VariantPrefix)
	return (VariantPrefix or "") .. FishName
end

-- Every fish item in the game, plain and variant, with display name, price and icon - the catalogue
-- and the merchant are both filled from this, so adding a fish is one line above.
--
-- A variant's rarity is whichever is HIGHER of the variant's and the fish's own, so a Golden Shark is
-- never shown as rarer-looking than a plain Shark.
local RarityRank = { Common = 1, Uncommon = 2, Rare = 3, Epic = 4, Legendary = 5, Mythic = 6 }

function FishingConfig.AllItems()
	local List = {}
	for _, Fish in ipairs(FishingConfig.Fish) do
		table.insert(List, {
			Item = Fish.Name,
			DisplayName = Fish.DisplayName,
			Rarity = Fish.Rarity,
			Price = Fish.Price,
			Icon = Fish.Icon,
		})
		for _, Variant in ipairs(FishingConfig.Variants) do
			local Rarity = Variant.Rarity
			if (RarityRank[Fish.Rarity] or 0) > (RarityRank[Rarity] or 0) then
				Rarity = Fish.Rarity
			end
			table.insert(List, {
				Item = Variant.Prefix .. Fish.Name,
				DisplayName = Variant.Prefix .. " " .. Fish.DisplayName,
				Rarity = Rarity,
				Price = Fish.Price * Variant.PriceMultiplier,
				Icon = Fish.Icon,
			})
		end
	end
	return List
end

-- ---------------------------------------------------------------------------------------------
-- The roll
-- ---------------------------------------------------------------------------------------------

local function Weighted(Entries, Generator, WeightOf)
	local Total = 0
	for _, Entry in ipairs(Entries) do
		Total += math.max(0, WeightOf(Entry))
	end
	local Pick = Generator:NextNumber() * Total
	local Running = 0
	for _, Entry in ipairs(Entries) do
		Running += math.max(0, WeightOf(Entry))
		if Pick <= Running then
			return Entry
		end
	end
	return Entries[#Entries]
end

-- WHAT IS ON THE LINE. Luck is the release on the luck bar, 0 to 1.
--
-- One pick from the shared Catches list. A fish then gets its chance to come up golden or diamond.
--
-- LuckMultiplier (optional, default 1) scales that luck on top - Lucky Lure passes 2. It multiplies the
-- same Boost the luck bar makes, so it lifts every non-Common fish and the golden/diamond chance.
--
-- Returns { Reward = <reward table>, Pull = number, Fish = name|nil, Variant = prefix|nil }.
function FishingConfig.Roll(Generator, Luck, LuckMultiplier)
	Luck = math.clamp(tonumber(Luck) or 0, 0, 1)
	local Boost = (1 + Luck * (tonumber(FishingConfig.LuckBonus) or 0))
		* math.max(1, tonumber(LuckMultiplier) or 1)

	local Entry = Weighted(FishingConfig.Catches, Generator, function(E)
		local W = tonumber(E.Weight) or 0
		local Fish = E.Fish and ByName[E.Fish]
		-- The luck bar lifts every fish above Common. Common fish and loot keep their weight.
		if Fish and Fish.Rarity ~= "Common" then
			return W * Boost
		end
		return W
	end)

	-- LOOT: whatever the entry carries.
	if not Entry.Fish then
		return { Reward = Entry.Reward, Pull = tonumber(Entry.Pull) or 0.4 }
	end

	local Fish = ByName[Entry.Fish]
	local VariantPrefix = nil
	local Pull = Fish.Pull
	-- Rarest first, so a roll that would pass both lands on diamond.
	for Index = #FishingConfig.Variants, 1, -1 do
		local Variant = FishingConfig.Variants[Index]
		if Generator:NextNumber() < (Variant.Chance * Boost) then
			VariantPrefix = Variant.Prefix
			Pull += 0.05 -- a golden/diamond fish fights a little harder (was 0.1)
			break
		end
	end

	return {
		Reward = { Type = "Item", Name = FishingConfig.ItemName(Fish.Name, VariantPrefix), Amount = 1 },
		Pull = Pull,
		Fish = Fish.Name,
		Variant = VariantPrefix,
	}
end

-- ---------------------------------------------------------------------------------------------
-- The dock zone, shared by client and server so both agree on where the rod is allowed
-- ---------------------------------------------------------------------------------------------

-- Every 5,5 tile in the world, one per island that has bought it.
function FishingConfig.GetDockTiles()
	local Tiles = {}
	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild("Plots")
	if not Plots then
		return Tiles
	end
	for _, Plot in ipairs(Plots:GetChildren()) do
		local Land = Plot:FindFirstChild("Land")
		local Tile = Land and Land:FindFirstChild(FishingConfig.PlotCoords)
		if Tile then
			table.insert(Tiles, Tile)
		end
	end
	return Tiles
end

-- Is this position on a dock tile? Measured on the flat against each tile's footprint, which takes in
-- the dock over the water because the dock is part of the tile.
--
-- THE DOCK ONLY, NOT THE WHOLE TILE (v3.9.404) [Marc: "make fishing area more accurate (aka reduce the
-- width)"]. The tile's bounding box takes in its land square as well as the dock, so the rod equipped
-- out on the sand and grass. A tile carrying a FishingZone part (authored on Assets.GAME.Plot["5,5"],
-- invisible, sized to the dock) is measured against that part instead; a tile without one falls back to
-- the old bounding box.
FishingConfig.ZonePartName = "FishingZone"

function FishingConfig.IsInZone(Position)
	local Margin = tonumber(FishingConfig.ZoneMargin) or 0
	for _, Tile in ipairs(FishingConfig.GetDockTiles()) do
		local Ok, Frame, Size = pcall(function()
			local Zone = Tile:FindFirstChild(FishingConfig.ZonePartName)
			if Zone and Zone:IsA("BasePart") then
				return Zone.CFrame, Zone.Size
			end
			return Tile:GetBoundingBox()
		end)
		if Ok and Frame then
			local Local = Frame:PointToObjectSpace(Position)
			if math.abs(Local.X) <= Size.X / 2 + Margin and math.abs(Local.Z) <= Size.Z / 2 + Margin
				and math.abs(Local.Y) <= Size.Y / 2 + 12
			then
				return true
			end
		end
	end
	return false
end

-- THE AFK PAD a position is standing on, or nil. Only live pads under workspace.GAME count - the tile
-- template (in ReplicatedStorage, or dragged into Workspace while being edited) carries the tag too.
-- Measured in the pad's own frame, so it is right on every island whatever its rotation. Shared by the
-- client (when to fish automatically) and the server (what AFK luck to apply), so they cannot disagree.
function FishingConfig.GetAfkZoneAt(Position)
	local Afk = FishingConfig.Afk
	if not Afk or Afk.Enabled == false or typeof(Position) ~= "Vector3" then
		return nil
	end
	local World = workspace:FindFirstChild("GAME")
	if not World then
		return nil
	end
	local Height = tonumber(Afk.HeightStuds) or 8
	for _, Zone in ipairs(game:GetService("CollectionService"):GetTagged(Afk.ZoneTag or "AFKFish")) do
		if Zone:IsA("BasePart") and Zone:IsDescendantOf(World) then
			local Local = Zone.CFrame:PointToObjectSpace(Position)
			if math.abs(Local.X) <= Zone.Size.X / 2 and math.abs(Local.Z) <= Zone.Size.Z / 2
				and Local.Y >= -1 and Local.Y <= Height
			then
				return Zone
			end
		end
	end
	return nil
end

-- The AFK pad on this player's OWN island, or nil (no dock yet, or the tile has not loaded).
function FishingConfig.GetOwnAfkZone(Player)
	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(Player.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	local Tile = Land and Land:FindFirstChild(FishingConfig.PlotCoords)
	if not Tile then
		return nil
	end
	local Tag = (FishingConfig.Afk and FishingConfig.Afk.ZoneTag) or "AFKFish"
	for _, Descendant in ipairs(Tile:GetDescendants()) do
		if Descendant:IsA("BasePart") and game:GetService("CollectionService"):HasTag(Descendant, Tag) then
			return Descendant
		end
	end
	return nil
end

-- Has this player unlocked the dock on their OWN island? Needed to fish anywhere, including a
-- friend's dock.
function FishingConfig.OwnsDock(Player)
	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(Player.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	return Land ~= nil and Land:FindFirstChild(FishingConfig.PlotCoords) ~= nil
end

return FishingConfig
