-- RewardsConfig.luau
-- The two reward tracks behind the Rewards menu: TIMED and DAILY.
--
-- TIMED: twelve rewards unlocked by accumulated playtime. The whole track resets 24 hours after the
-- window opened, and anything unclaimed then is lost - it is a "play today" prompt, so a reward nobody
-- came back for should not still be waiting.
--
-- DAILY: a hundred entries claimed one per calendar day. It does NOT reset and does NOT require
-- consecutive days - day 2 is simply the second day you logged in, whether that is tomorrow or in
-- March. Unclaimed days stay claimable, which is what makes the menu a LIST rather than one card.
--
-- Used by:
--   Server.GAME.Progression.RewardsService
--   Client.GAME.Progression.RewardsController

local RewardsConfig = {}

RewardsConfig.Enabled = true
RewardsConfig.StoreKey = "Rewards"

-- TIMED --------------------------------------------------------------------------------------

-- Seconds of PLAYTIME, not wall clock: time spent away does not count, or the two hour reward would
-- arrive while the player was asleep.
--
-- Accumulated ACROSS sessions inside the window rather than per session, so quitting and rejoining
-- does not throw the progress away - eight hours is not one sitting for anybody.
RewardsConfig.TimedWindowSeconds = 24 * 60 * 60

-- Icon is the GIFT BOX shown in the grid, not a picture of the reward - what is inside stays hidden
-- until it is opened. Every entry carries its own so the twelve can escalate (paper, then ribboned,
-- then a crate) the way the reference layout does.
--
-- All twelve point at the same box for now. An entry with no Icon falls back to DefaultGiftIcon, so a
-- new reward can be added without an asset ready for it.
RewardsConfig.DefaultGiftIcon = "rbxassetid://89095016336819"

-- Twelve gifts inside THREE hours, not eight. Two thirds of them land in the first half hour and the
-- rest thin out - the track is there to get a new player through their first session, and a reward
-- eight hours in was one almost nobody would ever see.
--
-- The VALUES run the other way: small and simple at the start, the best of them at the end. Early
-- gifts are cash because a new player has nothing to spend it on yet and everything to buy; the later
-- ones are consumables that only mean something once there is a plot worth using them on.
-- Four boxes across the twelve, escalating: paper for the first five, ribboned through the middle,
-- then the last two tiers. Set from the art you put on the tiles.
--
-- WHAT EACH GIFT IS WORTH (v3.8.47). One rule, applied at every timestamp: a gift is 5-15 MINUTES OF
-- PLAY AT THE TIER THE PLAYER IS ON WHEN IT OPENS. That is why the numbers climb so hard - a player
-- 60 seconds in earns roughly 120 cash a minute and one three hours in earns 3,000, so the same
-- "ten minutes of work" is 1,200 at the top of the track and 30,000 at the bottom. The old track paid
-- 17,750 across the whole three hours, which was about right for the first half hour and pocket lint
-- by the end.
--
-- The later entries use the Rewards LIST rather than a single Reward, which the loader has always
-- supported and nothing used: past the half hour a potion on its own stopped being a reward, and cash
-- on its own stopped being interesting.
--
-- ============================================================================================
-- THE FIRST SEVEN GIFTS WERE REPRICED AGAINST THE NEW OPENING (v3.8.88).
-- ============================================================================================
--
-- The v3.8.88 rebalance cut the opening ring's CASH costs by about 65% and made the whole route to
-- stone materials-only. Nothing here changed, so every early gift silently tripled in buying power:
-- the first three gifts came to 4,200 Cash by the six minute mark, which under the new prices is the
-- Mine, the Stonecutter and most of the opening ring - handed over for turning up.
--
-- SO THE EARLY GIFTS LEAD WITH ITEMS NOW, AND THAT IS THE REAL FIX RATHER THAN SMALLER NUMBERS.
-- A player sixty seconds in has nothing to spend cash ON - the lane to stone is paid in logs and
-- planks end to end - so cash at that timestamp is a reward they have to wait to use. Fertilizer is
-- instant regrow, and with three trees on "0,0" that is the single most valuable thing in the game to
-- a brand new player. Cash grows into the track as sinks appear: the Mine at 650, the Stonecutter at
-- 900, Axe 2 at 2,500.
--
-- FROM 45 MINUTES ON NOTHING MOVED. The rebalance stopped at the plateau, so the tiers those gifts
-- are priced against are untouched and so are they.
RewardsConfig.Timed = {
	-- ONE MINUTE. The player owns "0,0" and its three trees and is chopping toward "-1,0". Three
	-- Fertilizers is a minute and a half of no regrow wait at the exact moment regrow is the only thing
	-- in their way, and it is worth far more to them than the 500 Cash this used to be.
	{ Seconds = 60, Icon = "rbxassetid://89095016336819", Rewards = {
		{ Type = "Item", Name = "Fertilizer", Amount = 3 },
		{ Type = "Currency", Name = "Cash", Amount = 250 },
	} },
	{ Seconds = 3 * 60, Icon = "rbxassetid://89095016336819", Rewards = {
		{ Type = "Item", Name = "ResourcePotion1", Amount = 1 },
		{ Type = "Currency", Name = "Cash", Amount = 800 },
	} },
	-- Six minutes is about where the Mine (650) and the Stonecutter (900) are the thing being saved
	-- for, so this is the first gift that is straightforwardly money.
	{ Seconds = 6 * 60, Icon = "rbxassetid://89095016336819", Reward = { Type = "Currency", Name = "Cash", Amount = 1500 } },
	{ Seconds = 10 * 60, Icon = "rbxassetid://89095016336819", Rewards = {
		{ Type = "Item", Name = "ResourcePotion1", Amount = 1 },
		{ Type = "Currency", Name = "Cash", Amount = 1500 },
	} },
	{ Seconds = 15 * 60, Icon = "rbxassetid://89095016336819", Reward = { Type = "Currency", Name = "Cash", Amount = 2500 } },
	{ Seconds = 22 * 60, Icon = "rbxassetid://87986196361604", Rewards = {
		{ Type = "Item", Name = "StrengthPotion1", Amount = 1 },
		{ Type = "Currency", Name = "Cash", Amount = 2000 },
	} },
	-- Half an hour in is roughly where bamboo and the Loom come online, so the tier income jumps and
	-- the gifts jump with it. 5,000 clears Axe 2 at 2,500 with room to spare, which is the point.
	{ Seconds = 30 * 60, Icon = "rbxassetid://87986196361604", Reward = { Type = "Currency", Name = "Cash", Amount = 5000 } },
	{ Seconds = 45 * 60, Icon = "rbxassetid://87986196361604", Rewards = {
		{ Type = "Item", Name = "ResourcePotion2", Amount = 1 },
		{ Type = "Currency", Name = "Cash", Amount = 6000 },
	} },
	-- GEMS FROM THE HOUR MARK ON (v3.9.395) [Marc: "for the later gifts should we also add gems"]. Gems buy
	-- eggs (300 / 900 / 2,700) and enchantments - the collecting goals - where late cash matters less and
	-- less. The track repeats daily, so the four gem gifts total 425 a day: a full three-hour session pays
	-- a little over one Grasslands egg. Nothing before the hour mark changed.
	{ Seconds = 60 * 60, Icon = "rbxassetid://87986196361604", Rewards = {
		{ Type = "Item", Name = "LuckyButton", Amount = 1 },
		{ Type = "Currency", Name = "Cash", Amount = 12000 },
		{ Type = "Currency", Name = "Gems", Amount = 50 },
	} },
	{ Seconds = 90 * 60, Icon = "rbxassetid://73806171606060", Rewards = {
		{ Type = "Currency", Name = "Cash", Amount = 20000 },
		{ Type = "Currency", Name = "Gems", Amount = 75 },
	} },
	{ Seconds = 2 * 60 * 60, Icon = "rbxassetid://73806171606060", Rewards = {
		{ Type = "Item", Name = "PhoneAWorker", Amount = 1 },
		{ Type = "Currency", Name = "Cash", Amount = 30000 },
		{ Type = "Currency", Name = "Gems", Amount = 100 },
	} },
	-- The end of the track, and the only gift meant to feel like a windfall: it lands about where the
	-- Mega Tree does, and 60k is a clear step toward it.
	{ Seconds = 3 * 60 * 60, Icon = "rbxassetid://119299179508815", Rewards = {
		{ Type = "Item", Name = "StrengthPotion3", Amount = 1 },
		{ Type = "Item", Name = "ResourcePotion3", Amount = 1 },
		{ Type = "Currency", Name = "Cash", Amount = 60000 },
		{ Type = "Currency", Name = "Gems", Amount = 200 },
	} },
}

-- Every gift hands out a LIST, even where that list is one entry - a gift that drops a potion AND
-- some cash needs no change anywhere else.
function RewardsConfig.GetTimedRewards(Index)
	if type(RewardsConfig.TimedTestRewards) == "table" then
		return RewardsConfig.TimedTestRewards
	end

	local Entry = RewardsConfig.Timed[Index]
	if not Entry then
		return nil
	end

	-- Rewards wins if an entry has one; Reward is the single-reward shorthand the twelve still use.
	if type(Entry.Rewards) == "table" then
		return Entry.Rewards
	end

	return Entry.Reward and { Entry.Reward } or nil
end

-- DAILY --------------------------------------------------------------------------------------

RewardsConfig.DailyCount = 100

-- The first fortnight is HAND WRITTEN, because those are the days that decide whether anyone comes
-- back. Day 2 and day 7 are the landmarks. Everything past it is generated.
-- ONE REWARD PER DAY, NOT A LIST. Unlike the timed track, ClaimDaily grants exactly what
-- GetDailyReward returns, so every entry here has to be a single reward - a { ... } list would be
-- granted as one malformed reward rather than as two. Making the daily track multi-reward is a change
-- in RewardsService, not here.
--
-- The fortnight escalates the way the timed track does, on the same rule: a day's gift is worth
-- 10-20 minutes of play at whatever tier a player that many days in is likely to be on. Day 7 and
-- day 14 are the standouts, so a lapsed player has something specific to come back for.
--
-- DAY 1 IS THE ONE ENTRY THE v3.8.88 OPENING REBALANCE TOUCHED. It paid 1,000 Cash to a player whose
-- entire first ten minutes now costs no cash at all; Fertilizer is what that player can actually use,
-- and the daily track grants exactly one reward so it is one or the other rather than both. Everything
-- from day 2 on lands after the opening and is left as authored.
RewardsConfig.DailyAuthored = {
	[1] = { Type = "Item", Name = "Fertilizer", Amount = 5 },
	-- DAY 2 IS THE HOOK. A single Lucky Button was the weakest thing on the track and it sat on the day
	-- that decides whether someone comes back at all - day 1 is free, day 2 is the first time the player
	-- has to CHOOSE to return. The Magic Processing Potion is the best thing to put there: it is the
	-- rarest consumable in the game, it doubles every processor for five minutes, and a new player has
	-- no other way to get one.
	-- PLUS MIDAS TOUCH (v3.9.400) [Marc: "for day 2 we should have an enchant as a reward" / "let's do midas
	-- touch"]. A Rare enchantment (1,300 Gems in the shop) on the day that decides whether they return at
	-- all. It fits the loop a day-2 player is in - things they break can grow back gold - and the first
	-- enchant slot is free, so it equips itself and works at once.
	-- MIDAS TOUCH IS THE HEADLINE (v3.9.401) [Marc: "the midas touch should be the big reward not the magic
	-- processing potion"]: first in the list, so it is the card's big icon and rarity tint; the potion is
	-- the small tile beside it.
	[2] = {
		{ Type = "Enchant", Name = "MidasTouch", Amount = 1 },
		{ Type = "Item", Name = "MagicProcessingPotion", Amount = 1 },
	},
	[3] = { Type = "Currency", Name = "Cash", Amount = 4000 },
	[4] = { Type = "Item", Name = "ResourcePotion1", Amount = 1 },
	-- GEMS (v3.9.395): days 5, 10 and 14 add gems - 100, then one Grasslands egg (300), then one Mystic egg
	-- (900) to close the fortnight. The pool and the weekly below pay gems too.
	[5] = {
		{ Type = "Currency", Name = "Cash", Amount = 8000 },
		{ Type = "Currency", Name = "Gems", Amount = 100 },
	},
	[6] = { Type = "Item", Name = "StrengthPotion1", Amount = 1 },
	-- THE FIRST-WEEK LANDMARK. 1,000 GEMS IS THE HEADLINE (v3.9.439) - first in the list, so it is the card's
	-- big icon - with potions on the side (the Strength III it used to be on its own, plus a Resource II).
	[7] = {
		{ Type = "Currency", Name = "Gems", Amount = 1000 },
		{ Type = "Item", Name = "StrengthPotion3", Amount = 1 },
		{ Type = "Item", Name = "ResourcePotion2", Amount = 1 },
	},
	[8] = { Type = "Currency", Name = "Cash", Amount = 15000 },
	[9] = { Type = "Item", Name = "PhoneAWorker", Amount = 2 },
	-- THE TEN DAY LANDMARK, and the only day on the track that pays more than one thing.
	--
	-- Three of the potion that day 2 gave one of, plus two Gold Potions - so the payoff is both of the
	-- game's rarest consumables at once rather than cash they already earn faster than this.
	--
	-- A LIST rather than a single reward. Every other day is one entry and still may be; GetDailyRewards
	-- normalises both shapes, so adding a second thing to any day is a config edit.
	[10] = {
		{ Type = "Item", Name = "MagicProcessingPotion", Amount = 3 },
		{ Type = "Item", Name = "GoldPotion", Amount = 2 },
		{ Type = "Currency", Name = "Gems", Amount = 300 }, -- v3.9.395: one Grasslands egg
	},
	[11] = { Type = "Item", Name = "ResourcePotion2", Amount = 1 },
	[12] = { Type = "Currency", Name = "Cash", Amount = 30000 },
	[13] = { Type = "Item", Name = "StrengthPotion2", Amount = 1 },
	[14] = { -- the second-week landmark
		{ Type = "Item", Name = "ResourcePotion3", Amount = 1 },
		{ Type = "Currency", Name = "Gems", Amount = 900 },
	},
}

-- DAYS 15 TO 100, drawn deterministically by day number. A player this deep is past the Mega Tree and
-- earning thousands a minute, so the pool is priced for that - the old one topped out at 5,000 Cash,
-- which by day 15 was under two minutes of income and read as the track having run out.
--
-- Deliberately MIXED rather than all cash: a draw that is always money stops being a reason to open
-- the menu. Every potion here is one the player can already use by day 15.
RewardsConfig.DailyPool = {
	{ Type = "Currency", Name = "Cash", Amount = 25000 },
	{ Type = "Currency", Name = "Cash", Amount = 40000 },
	{ Type = "Currency", Name = "Cash", Amount = 60000 },
	{ Type = "Item", Name = "ResourcePotion2", Amount = 1 },
	-- ResourcePotion3 removed from the pool: between the achievements, the timed ladder, the daily
	-- ladder and the lucky pack, resource potions were arriving from four directions at once. One entry
	-- here rather than two thins the draw without taking the reward away.
	{ Type = "Item", Name = "StrengthPotion2", Amount = 1 },
	{ Type = "Item", Name = "StrengthPotion3", Amount = 1 },
	-- CashPotion (v3.9.387) and MutationPotion (v3.9.388) removed: neither did anything when drunk.
	{ Type = "Item", Name = "LuckyButton", Amount = 2 },
	{ Type = "Item", Name = "PhoneAWorker", Amount = 3 },
	-- v3.9.395: two gem draws, roughly half a Mystic egg and a whole one.
	{ Type = "Currency", Name = "Gems", Amount = 500 },
	{ Type = "Currency", Name = "Gems", Amount = 1000 },
}

-- Every seventh day past the authored fortnight - so days 21, 28, 35 and on. The biggest single daily
-- payout in the game, and cash rather than an item precisely because the pool is already full of
-- potions: the weekly wants to be unmistakably bigger, not just different.
RewardsConfig.DailyMilestoneEvery = 7

-- HOW LONG BETWEEN DAILY CLAIMS.
--
-- A rolling wait measured from the last claim, NOT a calendar day. The old rule compared SyncedTime
-- day numbers, which flip at midnight UTC shifted by MasterConfig.Clock.TimezoneOffsetHours - 8pm for
-- players near the developer. Two claims either side of that line counted as two days however few
-- minutes apart they were, and the boundary fell at an arbitrary hour for everyone else.
--
-- Time offline counts toward it exactly like time spent playing: a player who claims and logs off can
-- claim again 24 hours later whether or not they were here in between.
RewardsConfig.DailyCooldownSeconds = 24 * 60 * 60

-- Seconds a timed gift may be claimed BEFORE the server's own playtime count reaches it (v3.9.268).
-- The client lights the gift off its local count, which can run a few seconds ahead of the server's.
RewardsConfig.TimedClaimGraceSeconds = 3
-- A LIST since v3.9.395 (GetDailyRewards accepts either shape): the weekly adds 1,000 Gems to its cash.
RewardsConfig.DailyMilestone = {
	{ Type = "Currency", Name = "Cash", Amount = 75000 },
	{ Type = "Currency", Name = "Gems", Amount = 1000 },
}

-- TEST OVERRIDE for the daily track, the twin of TimedTestRewards above.
--
-- While this is a table, EVERY day hands out these instead of what GetDailyReward would have chosen.
-- The authored days, the pool and the weekly milestone are all untouched underneath, so going back is
-- deleting this one line.
--
-- Set to nil to ship. NIL SINCE v3.8.47 - the authored days above are what the game hands out.
RewardsConfig.DailyTestReward = nil

-- What day N holds.
--
-- DETERMINISTIC, seeded on the day number: every player and every server agrees on day 43 without any
-- of it being stored, and the list can be shown days ahead. Same reasoning as the Mystery Shop draw,
-- and a local generator for the same reason - seeding the global one would disturb every other roll.
function RewardsConfig.GetDailyReward(Day)
	Day = math.floor(tonumber(Day) or 0)
	if Day < 1 then
		return nil
	end

	-- Checked before anything else, so the whole hundred reads as the test item rather than only the
	-- days that fall through to the pool.
	if type(RewardsConfig.DailyTestReward) == "table" then
		return RewardsConfig.DailyTestReward
	end

	local Authored = RewardsConfig.DailyAuthored[Day]
	if Authored then
		return Authored
	end

	if Day % RewardsConfig.DailyMilestoneEvery == 0 then
		return RewardsConfig.DailyMilestone
	end

	local Generator = Random.new(Day)
	return RewardsConfig.DailyPool[Generator:NextInteger(1, #RewardsConfig.DailyPool)]
end

-- A DAY'S REWARDS, always as a list.
--
-- An authored day may be a single reward table or a list of them - day 10 is a list, everything else is
-- one entry - and callers should not have to tell the two apart. The test is whether the table has a
-- Name: a single reward does, a list does not.
function RewardsConfig.GetDailyRewards(Day)
	local Reward = RewardsConfig.GetDailyReward(Day)
	if type(Reward) ~= "table" then
		return nil
	end

	if Reward.Name or Reward.Type then
		return { Reward }
	end

	return #Reward > 0 and Reward or nil
end

-- UI -----------------------------------------------------------------------------------------

RewardsConfig.MenuName = "RewardsMenu"
RewardsConfig.ButtonIcon = "rbxassetid://89095016336819"
RewardsConfig.ButtonPressedIcon = "rbxassetid://99185269754589"

-- Played on a successful claim, alongside confetti.
RewardsConfig.ClaimSoundName = "GiftOpen"

-- A CLAIM DOES NOT CLOSE THE MENU. Only the player does, with the Close button.
--
-- It used to close on the same frame as the press, and that threw the payoff away twice over: the
-- server's state push turns the opened gift into a grey box with a tick and nobody ever saw it,
-- and a player with several gifts waiting had the panel shut in their face between every one of them.
-- Marc's call, and it is the right one - claiming is not a reason to leave.
--
-- ClaimCloseSeconds is what the close WOULD wait if ClaimClosesMenu were turned back on. Kept rather
-- than deleted so going back to a closing menu is one boolean, not a rewrite; 0 there would be the
-- original instant close.
RewardsConfig.ClaimClosesMenu = false
RewardsConfig.ClaimCloseSeconds = 0.9

-- Opening and closing the menu. MenuController.OpenUI plays "Slide_In", but there is no sound by that
-- name in SFX at all - so every menu in the game opens silently and this one names its own.
RewardsConfig.OpenSoundName = "MenuPopUp"
RewardsConfig.CloseSoundName = "MenuCancel"

-- The bang, separate from GiftOpen: one is the box, the other is the celebration.
RewardsConfig.FireworkSoundName = "Fireworks"

-- How high the claim fireworks climb before bursting, in studs above the player. 16 put them near the
-- top of the screen, above the thing you just opened.
RewardsConfig.FireworkLaunchStuds = 10
RewardsConfig.FireworkStartHeight = 1

-- THE CLAIM BUTTON'S LOOK, written down here and not only in StarterGui.
--
-- Marc styled this by hand and it was lost twice, because the card he could see on screen was a
-- throwaway preview clone rather than the template that ships. Keeping the numbers in config means the
-- controller can reassert them on every card it builds, so nothing that clobbers the template can
-- lose them again.
--
-- The BACKGROUND is white on purpose - the gradient does all the colouring, and a coloured background
-- underneath would tint it.
RewardsConfig.ClaimButtonStyle = {
	Background = Color3.fromRGB(255, 255, 255),
	GradientTop = Color3.fromRGB(17, 255, 0),
	GradientBottom = Color3.fromRGB(179, 255, 0),
	GradientRotation = -90,
	Stroke = Color3.fromRGB(5, 42, 2),
	-- IN SCALE since v3.9.483 (UIStroke ScaledSize): a fraction of the button's SHORTER SIDE, and for the
	-- label a fraction of its TEXT SIZE - both measured, and both what the old 3px drew at 1080p.
	StrokeScale = 0.0886,
	-- The label's outline matches the button's, so recolouring one carries the other.
	TextStroke = Color3.fromRGB(5, 42, 2),
	TextStrokeScale = 0.1669,
}

-- TEST OVERRIDE. While this is a table, EVERY timed gift hands out these rewards instead of its own.
--
-- Deliberately a separate switch rather than editing the twelve entries: the authored schedule above
-- is intact underneath, and going back to it is deleting this one line, not retyping a balance pass.
--
-- Set to nil to ship. NIL SINCE v3.8.47 - the twelve gifts above are what the game hands out.
RewardsConfig.TimedTestRewards = nil

-- THE LOOT BANNER, shown after a gift is opened.
--
-- The menu STAYS OPEN through a claim now, so the banner is no longer the only thing telling you what
-- you got - the tile itself flips to a tick behind it. It still sits above the bottom bar rather than
-- over the middle of the screen, which matters more than ever: it must not cover the grid the player
-- is still standing in.
RewardsConfig.LootBannerSeconds = 4
RewardsConfig.LootBannerTitle = "Loot!"

return RewardsConfig
