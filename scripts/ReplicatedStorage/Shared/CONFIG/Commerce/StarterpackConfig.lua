-- StarterpackConfig.luau
--
-- The one-time offer shown to a new player.
--
-- MEASURED IN PLAYTIME, NOT WALL CLOCK. A player who joins, plays twenty minutes and comes back a week
-- later still has an hour and forty left - the offer is for someone who is new to the GAME, not for
-- someone who happened to be online on a particular day. Wall-clock expiry punishes exactly the casual
-- player this is aimed at.
--
-- BUYABLE ONCE, EVER. Not once per day, not once per session.

local StarterpackConfig = {}

StarterpackConfig.StoreKey = "Starterpack"

-- FIFTEEN MINUTES of accumulated playtime [Marc, v3.9.155]. Was two hours.
--
-- READ THE NOTE ABOVE FIRST: this is PLAYTIME, not wall clock, so it is fifteen minutes of actually
-- being in the game rather than a quarter hour on the clock.
--
-- AND IT STARTS COUNTING ONLY ONCE THE TUTORIAL IS OVER [Marc, v3.9.157]. That is enforced in
-- StarterPackService.AccrueOne, which banks nothing while IsInTutorialNow is true.
--
-- THE TWO GO TOGETHER AND MUST STAY TOGETHER. Fifteen minutes is SHORTER than onboarding, which runs
-- about twenty to AxeStation - so if the clock ran during the tutorial the window would close before
-- the offer was ever visible: the banner is hidden throughout (TutorialConfig.HideWhileRunning lists
-- StarterPackBanner) and the auto-open deliberately waits for the tutorial to finish, by which point
-- ShouldAutoOpen would refuse on an expired offer. Every new player would have missed it entirely.
--
-- So shortening this further is safe, but making the clock run during the tutorial again is not.
StarterpackConfig.DurationSeconds = 15 * 60

-- TESTING ONLY. While this is true the offer is always available: the banner shows regardless of how
-- much playtime is banked, and the countdown does not close the window.
--
-- The twin of RewardsConfig.TimedTestRewards, and it MUST BE FALSE BEFORE SHIPPING - left on, every
-- player sees a permanent limited-time offer that never expires, which is the opposite of the thing
-- that makes it work.
--
-- It does NOT bypass the one-purchase-ever rule: a pack already bought still refuses a second grant,
-- because that guard is what protects a real receipt.
StarterpackConfig.ForceAvailable = false

-- The dev product the Claim button prompts.
StarterpackConfig.ProductName = "Starterpack"

StarterpackConfig.MenuName = "StarterPackMenu"
StarterpackConfig.BannerName = "StarterPackBanner"

-- Shown on the banner and the panel.
--
-- WAS "20K Robux Value", WHICH THE PRODUCT DOES NOT SUPPORT [Marc, v3.9.155: "change it from 20k value
-- to a more appropriate value"]. The Starterpack dev product (3710789985, "Starterpack - Grasslands")
-- costs 120 R$ - checked live with GetProductInfo, not guessed - so the old line claimed a hundred and
-- sixty-six times the price. Nothing in the pack is priced in Robux at all: it is 15,000 Cash, 500
-- Planks, 5 LuckyButton, a ResourcePotion3 and 2 PhoneAWorker, none of which this game sells for Robux,
-- so no honest Robux figure can be derived from the contents either.
--
-- 499 IS MARC'S NUMBER [v3.9.157], against the product's 120 R$ - a shade over four times the price,
-- which is the sort of claim a starter pack is expected to make and nothing like the old 166x. It is
-- display only: the panel and the banner are the only readers, and nothing computes anything from it.
StarterpackConfig.ValueText = "2K Robux Value"

-- WHAT IS IN IT.
--
-- Ordered as it should read left to right on the panel: the headline first.
StarterpackConfig.Contents = {
	{ Type = "Currency", Name = "Cash", Amount = 15000 },
	{ Type = "Item", Name = "Planks", Amount = 500 },
	{ Type = "Item", Name = "LuckyButton", Amount = 5 },
	{ Type = "Item", Name = "ResourcePotion3", Amount = 1 },
	{ Type = "Item", Name = "PhoneAWorker", Amount = 2 },
}

-- RIVET's own starter pack path reads this. The game's pack is granted by StarterPackService instead,
-- but PurchaseManager still indexes Packs on any product whose name begins "Starterpack" - so the
-- table has to exist even though it is empty, or that lookup throws inside ProcessReceipt.
--
-- A throw there is not a quiet failure: Roblox retries an unhandled receipt forever, so the player is
-- charged and never granted.
StarterpackConfig.Packs = {}

-- How often the client redraws the countdown. The remaining time is worked out from playtime, which
-- the server pushes - this is only how often the text is refreshed between pushes.
StarterpackConfig.TickSeconds = 1

-- THE AUTO-OPEN.
--
-- The panel opens itself ONCE, EVER, so a new player actually sees the offer rather than having to
-- notice the banner. A pop-up that returns every session stops being an offer and starts being a
-- nuisance, and the banner is there for anyone who closes it and wants it back.
--
-- WHEN THE TUTORIAL ENDS, NOT ON A TIMER (Marc, v3.9.104).
--
-- It used to fire at five minutes of playtime, which lands the biggest sales pitch in the game in the
-- MIDDLE of onboarding - on top of the tutorial's own overlay, arrow and spotlight, while the player is
-- being told to go and do something else. Two things are competing for the same attention and one of
-- them is asking for money.
--
-- Finishing onboarding is a much better moment: they have seen what the game is, they know what planks
-- and cash are for, and they are between goals rather than mid-instruction.
StarterpackConfig.AutoOpenOnTutorialFinish = true

-- HOW LONG AFTER THE TUTORIAL ENDS.
--
-- NOT ZERO. Completing the tutorial already has its own celebration - TutorialConfig.CompleteHoldSeconds
-- holds the finish banner for 5 seconds and CompleteFireworks goes off underneath it. Opening a shop
-- panel over the top of that reads as two things fighting, which is the same reason the pack's own loot
-- banner waits 0.35s for the menu to animate away.
--
-- Just past the hold, so the celebration finishes and THEN the offer arrives.
StarterpackConfig.AutoOpenTutorialDelaySeconds = 6

-- THE FALLBACK, for players who are not being shown a tutorial at all.
--
-- STILL NEEDED, and leaving it out was the trap worth avoiding here. Anyone who finished onboarding
-- before the trigger moved - and everyone at all, if TutorialConfig.Enabled is ever turned off - would
-- otherwise never get their one showing, because the event that now triggers it would never fire for
-- them.
--
-- SUPPRESSED WHILE THE TUTORIAL IS RUNNING, which is what stops this quietly re-creating the bug above:
-- a new player passes five minutes of playtime long before they finish, and without that guard the timer
-- would open the panel mid-tutorial exactly as it used to.
--
-- Measured in PLAYTIME like the window itself - five minutes of playing, not of being logged in, so
-- leaving at four and coming back tomorrow still shows it. Set to 0 to disable the fallback entirely.
StarterpackConfig.AutoOpenSeconds = 5 * 60

return StarterpackConfig
