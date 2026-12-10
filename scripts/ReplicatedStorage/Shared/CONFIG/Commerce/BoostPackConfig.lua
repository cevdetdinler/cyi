-- BoostPackConfig.luau
-- The limited-time boost pack: a banner that drops in at the top of the screen for five minutes, about
-- once an hour, selling a bundle for Robux.
--
-- THE SCHEDULE IS PER PLAYER, kept on the client. Two minutes after they join, then roughly hourly.
-- There is nothing to agree on between players - each sees their own offer - and the server only gets
-- involved when someone actually buys.
--
-- THREE VARIANTS, ONE LIVE FOR NOW. Each has its own product, so a receipt says exactly what was
-- bought and needs no intent latched beforehand. Only enabled ones can be picked; the other two are
-- placeholders to fill in.
--
-- Used by:
--   Client.GAME.Shop.BoostPackController        the banner, countdown, hover panel and purchase
--   Server.RIVET.Commerce.ProductRewardHandler  pays a receipt out

local BoostPackConfig = {}

BoostPackConfig.Enabled = true

-- HOW OFTEN AND FOR HOW LONG - A SINGLE RUN, EVER, not per session.
--
-- The first offer two minutes into a player's first session with this; the next fifteen minutes after
-- that one leaves; then four more half an hour apart; then never again. Six offers in total across
-- every session the player ever plays, which is what makes them rare and limited rather than a thing
-- that reappears every time you rejoin.
--
-- SAVED ON THE PROFILE (BoostPackRun): how many have been shown, which was last, and how many seconds
-- OF PLAY until the next. It runs on game time - time away does not count toward the gaps - so
-- leaving and rejoining picks the run up exactly where it was.
--
-- Each gap is measured from when the previous banner LEAVES the screen - bought or timed out - so a
-- player is never shown two in quick succession because they bought one fast.
BoostPackConfig.FirstShowSeconds = 2 * 60

-- THE FIRST OFFER FOR A NEW PLAYER comes this many seconds after the tutorial ends - finished or
-- skipped. A short beat rather than zero, so it does not land on the same frame as the tutorial's own
-- ending. FirstShowSeconds above is only for players who finished the tutorial before this existed.
BoostPackConfig.AfterTutorialSeconds = 3
BoostPackConfig.ShowSeconds = 5 * 60
BoostPackConfig.Gaps = { 15 * 60, 30 * 60, 30 * 60, 30 * 60, 30 * 60 }

-- NEVER THE MOMENT THEY LOAD IN. If the next offer is almost due when they rejoin, it still waits this
-- long into the session rather than landing on top of the loading screen.
BoostPackConfig.RejoinDelaySeconds = 2 * 60

-- BUMP THIS TO GIVE EVERYONE A FRESH RUN - for a new batch of packs, say. A profile whose saved run
-- was made under a different number starts again at offer one. What they have BOUGHT is kept.
BoostPackConfig.RunVersion = 1

-- WHICH PACK LEADS. The first offer of a session is weighted toward the Mega pack; after that the
-- run ALTERNATES, so across the session the two are offered evenly.
BoostPackConfig.FirstPickWeights = {
	MegaPotion = 3,
	Potion = 1,
}

-- How long the contents panel opens by itself when the banner slides in. 0: it only ever opens on
-- hover (or a tap on mobile), which is how it is meant to behave.
BoostPackConfig.PreviewSeconds = 0

-- FORCE IT ON, for testing. While true the pack shows straight away rather than two minutes in, and
-- comes straight back after it closes. SHIPPING VALUE IS false.
BoostPackConfig.ForceOpen = false

-- COLLAPSE TO A TAB (v3.9.459 LIVE HOTFIX). This long after the banner lands, an up-arrow appears on it;
-- pressing it parks the banner off the top behind a small tab (icon, time left, down arrow) that brings it
-- back. CollapseArrowImage is the boat bar's arrow; CollapseArrowUpRotation turns it to point UP (the tab's
-- arrow is the same image turned 180 more).
BoostPackConfig.CollapseAfterSeconds = 60
BoostPackConfig.CollapseArrowImage = "rbxassetid://118100827189097"
BoostPackConfig.CollapseArrowUpRotation = 0
-- The saved "keep it collapsed" choice, mirrored onto the player by BoostPackService (profile key
-- BoostPackCollapsed), set through the BoostPack.Collapsed remote when the arrow is pressed.
BoostPackConfig.CollapsedAttribute = "BoostPackCollapsed"

BoostPackConfig.BannerName = "BoostPackBanner"

-- THE VARIANTS.
--
-- ProductName deliberately has NO underscore: PurchaseManager splits product names on "_" and routes
-- some prefixes itself - it is how the cash packs once completed without paying anything.
BoostPackConfig.Variants = {
	{
		Id = "Potion",
		Enabled = true,
		Weight = 1,
		Title = "POTION PACK",
		Icon = "rbxassetid://80941433695499",
		ProductName = "BoostPackPotion",
		Contents = {
			{ Type = "Item", Name = "ResourcePotion2", Amount = 2 },
			{ Type = "Item", Name = "StrengthPotion2", Amount = 2 },
			{ Type = "Item", Name = "GoldPotion", Amount = 1 },
		},
	},

	-- THE MEGA POTION PACK. The two rarest things a player can drink, two of each.
	{
		Id = "MegaPotion",
		Enabled = true,
		Weight = 1,
		Title = "MEGA POTION PACK",
		Icon = "rbxassetid://88774658042493",
		ProductName = "BoostPackMegaPotion",
		Contents = {
			{ Type = "Item", Name = "MagicProcessingPotion", Amount = 2 },
			{ Type = "Item", Name = "GoldPotion", Amount = 2 },
		},
	},

	-- PLACEHOLDER. Give it its own product and contents, then flip Enabled.
	{
		Id = "Variant3",
		Enabled = false,
		Weight = 1,
		Title = "BOOST PACK",
		Icon = "rbxassetid://80941433695499",
		ProductName = "BoostPackVariant3",
		Contents = {},
	},
}

local function EnabledVariants()
	local List = {}
	for _, Variant in ipairs(BoostPackConfig.Variants) do
		if Variant.Enabled and #Variant.Contents > 0 then
			table.insert(List, Variant)
		end
	end
	return List
end

-- EVERY PACK IS A ONE-TIME BUY.
--
-- Once bought it is never offered again - the rest of the run offers whatever is left, and a player who
-- owns every pack is shown none. Recorded on the profile by the server, so it holds across sessions.

-- The enabled packs this player has not bought, in config order.
local function Available(Bought)
	Bought = Bought or {}
	local List = {}
	for _, Variant in ipairs(EnabledVariants()) do
		if not Bought[Variant.Id] then
			table.insert(List, Variant)
		end
	end
	return List
end

-- THE FIRST OFFER OF A SESSION, weighted by FirstPickWeights among the packs not yet bought.
function BoostPackConfig.PickFirst(Generator, Bought)
	local List = Available(Bought)
	if #List == 0 then
		return nil
	end

	local Weights = BoostPackConfig.FirstPickWeights or {}
	local Total = 0
	for _, V in ipairs(List) do
		Total += math.max(0, tonumber(Weights[V.Id]) or tonumber(V.Weight) or 1)
	end
	if Total <= 0 then
		return List[1]
	end

	local Pick = (Generator and Generator:NextNumber() or math.random()) * Total
	local Running = 0
	for _, V in ipairs(List) do
		Running += math.max(0, tonumber(Weights[V.Id]) or tonumber(V.Weight) or 1)
		if Pick <= Running then
			return V
		end
	end
	return List[#List]
end

-- EVERY LATER OFFER: the next unbought pack after the previous one, wrapping round - which with two
-- packs is simply "the other one", and with one left is that one every time.
function BoostPackConfig.PickNext(Previous, Bought)
	local List = Available(Bought)
	if #List == 0 then
		return nil
	end

	local All = EnabledVariants()
	local Start = 0
	for Index, V in ipairs(All) do
		if Previous and V.Id == Previous.Id then
			Start = Index
			break
		end
	end

	for Step = 1, #All do
		local Candidate = All[((Start + Step - 1) % #All) + 1]
		if not (Bought or {})[Candidate.Id] then
			return Candidate
		end
	end
	return List[1]
end

-- How long after offer number Index (1-based) leaves the screen before the next, or nil when the
-- session's run is over.
function BoostPackConfig.GapAfter(Index)
	return (BoostPackConfig.Gaps or {})[Index]
end

-- Reads the bought list off the player attribute the server keeps up to date.
function BoostPackConfig.ParseBought(Attribute)
	local Bought = {}
	if type(Attribute) == "string" then
		for Id in Attribute:gmatch("[^,]+") do
			Bought[Id] = true
		end
	end
	return Bought
end

BoostPackConfig.BoughtAttribute = "BoostPacksBought"

-- THE SAVED RUN, mirrored to the client as "Shown|Last|Wait". Wait is SECONDS OF PLAY until the next
-- offer - game time, so it does not count down while they are away - and -1 means the run is over.
BoostPackConfig.RunAttribute = "BoostPackRun"

function BoostPackConfig.ParseRun(Attribute)
	if type(Attribute) ~= "string" then
		return nil
	end
	local Shown, Last, Wait = Attribute:match("^(%-?%d+)|([^|]*)|(%-?%d+)$")
	if not Shown then
		return nil
	end
	return {
		Shown = tonumber(Shown) or 0,
		Last = Last ~= "" and Last or nil,
		Wait = tonumber(Wait) or 0,
	}
end

function BoostPackConfig.GetById(Id)
	for _, Variant in ipairs(BoostPackConfig.Variants) do
		if Variant.Id == Id then
			return Variant
		end
	end
	return nil
end

function BoostPackConfig.GetByProduct(ProductName)
	for _, Variant in ipairs(BoostPackConfig.Variants) do
		if Variant.ProductName == ProductName then
			return Variant
		end
	end
	return nil
end

return BoostPackConfig
