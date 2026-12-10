-- UpdateLogConfig.luau
-- The player-facing update log: what the Update Log tab of the settings menu shows.
--
-- THIS IS NOT GAME_CHANGELOG. That file is the internal record, versioned to the patch and written
-- for whoever works on this next. This is the curated, player-facing list: fewer entries, plainer
-- words, and only things a player would notice.
--
-- THE ARRAY INDEX IS THE UPDATE NUMBER. `#UpdateLogConfig.Entries` is "the current update", and the
-- player's saved LastUpdatePlayed is compared against it to decide whether the unread badge shows.
-- So:
--   * ADD NEW ENTRIES AT THE END, never in the middle. Inserting one would silently mark every
--     player as having unread news, and renumber everything after it.
--   * Never remove an entry. Removing one lowers the count, and a player whose LastUpdatePlayed is
--     higher than the count simply never sees a badge again.
--
-- THERE IS NO Version FIELD ANY MORE (Marc, v3.9.122). Entries used to carry one and the detail pane
-- appended it to the title as "RELEASE  v1.0". A version number is an internal handle - it means
-- something to whoever ships the build and nothing to the player reading what changed - and the LIST
-- tab never showed one, so the two halves of the same panel disagreed about what an update was called.
--
-- Adding one back does nothing: SettingsMenuController no longer reads it.
--
-- TimeAdded is a unix timestamp, used for the "3 days ago" line. os.time() at the moment you ship.
--
-- Icon is OPTIONAL and per-entry: an rbxassetid string, drawn as a banner above the title. An entry
-- without one simply hides the image rather than showing an empty box, so old entries need no edit.

local UpdateLogConfig = {}

UpdateLogConfig.Entries = {
	[1] = {
		Title = "Release",
		-- The banner above the title. Set it to "" or delete the line to give an entry no picture - the
		-- image then hides itself and the text moves up to close the gap.
		Icon = "rbxassetid://130876005677111",
		-- 2026-09-04. SET THIS TO os.time() ON THE DAY YOU SHIP, or the panel greets players with
		-- "52 Weeks ago!" - which is exactly what the first draft of this entry did.
		-- 2026-09-20 07:00 BST, which is 06:00 UTC - BST is UTC+1 and is still in effect in September
		-- [Marc, v3.9.169: "can you make that today 7am bst"]. Verified by round-trip rather than
		-- arithmetic: DateTime.fromUniversalTime(2026, 9, 20, 6, 0, 0) reads back as 07:00 London.
		--
		-- IT IS A TIMESTAMP, NOT A SCHEDULE. Nothing releases at this moment; it is only what the
		-- "x ago" line on the update log counts from. Setting it in the past is correct and intended -
		-- the entry should read as having landed this morning.
		TimeAdded = 1789884000,
		Content = {
			"Enjoy the game!",
			"Thanks for playing!",
		},
	},
	[2] = {
		Title = "Update 1",
		-- Update 1's own banner (v3.9.310), replacing the temporary copy of Release's.
		Icon = "rbxassetid://137181076996384",
		-- 2026-10-03 18:00 BST = 17:00 UTC (BST runs to 25 October) [Marc, v3.9.294: "tmrw 6pm bst"].
		-- Round-tripped: DateTime.fromUniversalTime(2026, 10, 3, 17, 0, 0).UnixTimestamp.
		TimeAdded = 1791046800,
		-- ITS OWN BUTTON LOOK in the list (v3.9.313), taken from the restyle done in Studio: an orange-to-
		-- yellow gradient with dark red outline and text, instead of the template's blue. Optional on any
		-- entry - Gradient (two colours, bottom to top), Stroke and Text colours.
		ButtonStyle = {
			Gradient = { Color3.fromRGB(255, 64, 0), Color3.fromRGB(255, 234, 0) },
			Stroke = Color3.fromRGB(86, 7, 0),
			Text = Color3.fromRGB(86, 7, 0),
		},
		Content = {
			"FISHING",
			"GEMS",
			"ENCHANTMENTS",
			"New biome: Autumn Heights",
			"New machines: Birch Sawmill, Copper Furnace, Cactus Spindel, Apple Juice Keg & Jam Press",
			"Inventory filters & search",
			"New Items in the Mystery Shop",
			"3 new achievements",
			"Better console & mobile support",
			"Bug fixes & performance improvements",
			"and more!"
		},
	},
	[3] = {
		Title = "Update 2",
		-- Update 2's own banner (v3.9.432; replaced the temporary Update 1 image).
		Icon = "rbxassetid://117320104596201",
		-- 2026-10-10 18:00 BST = 17:00 UTC (BST runs to 25 October) [Marc, v3.9.415: "tomorrow 6pm bst"].
		-- Round-tripped: DateTime.fromUniversalTime(2026, 10, 10, 17, 0, 0).UnixTimestamp. Published before
		-- then, the line reads UpdateLogConfig.JustNowText rather than a negative time.
		TimeAdded = 1791651600,
		Content = {
			"PETS!",
			"Hatch 3 eggs: Grasslands, Mystic & Autumn",
			"LIMITED TIME: the Puppy Egg - 5 puppies to collect!",
			"15 pets, each with its own perk",
			"Pets follow you around - pet them for a boost!",
			"THE ANIMAL FARM: your pets dig up Cash, Gems, materials & potions",
			"Gems in Daily & Timed rewards",
			"Rockets now knock down every tree they hit",
			"Better mobile support",
			"Bug fixes & performance improvements",
			"and more!",
		},
	},
	[4] = {
		Title = "Update 3",
		-- Update 3's own banner [Marc, v3.9.557: "i also added the new icon for the update log"], replacing the
		-- temporary copy of Update 2's that went in minutes earlier.
		Icon = "rbxassetid://75403975585133",
		-- 2026-10-17 18:00 BST = 17:00 UTC (BST runs to 25 October) [Marc, v3.9.555: "can you write an update log
		-- for today 6pm bst with green button for this week"]. Round-tripped:
		-- DateTime.fromUniversalTime(2026, 10, 17, 17, 0, 0).UnixTimestamp, which reads back as 18:00 London.
		TimeAdded = 1792256400,
		-- GREEN, like Update 1's orange (v3.9.313): a dark-to-light green gradient with dark green outline and text.
		ButtonStyle = {
			Gradient = { Color3.fromRGB(0, 150, 40), Color3.fromRGB(150, 255, 80) },
			Stroke = Color3.fromRGB(0, 64, 14),
			Text = Color3.fromRGB(0, 64, 14),
		},
		-- KEPT SHORT ON PURPOSE [Marc, v3.9.557: "keep it simple just add the main stuff ... as the first sentence
		-- just say use the new code dont say the reward"]. The code line names the code only - the reward is a
		-- surprise at the Redeem tab - and has no trailing "!", so nobody types "D3COR!" into the box.
		Content = {
			"Use the new code: D3COR",
			"DECORATIONS!",
			"Decorate your island & your friends' islands",
			"New biome: the Savannah",
			"4 new machines",
			"New Mega Tree in Autumn Heights",
			"Bug fixes & performance improvements",
			"and more!",
		},
	},
	[5] = {
		Title = "Update 3.5",
		-- Reuses Update 3's banner and green button [Marc, v3.9.575: "add an update log called update 3.5 ... keep
		-- that update's image icon"]. Lists the v3.9.570-574 live hotfixes.
		Icon = "rbxassetid://75403975585133",
		-- 2026-10-20 16:15 BST = 15:15 UTC [Marc: "change the time for the update published to 16:15"].
		-- Round-tripped: DateTime.fromUniversalTime(2026, 10, 20, 15, 15, 0).UnixTimestamp.
		TimeAdded = 1792509300,
		ButtonStyle = {
			Gradient = { Color3.fromRGB(0, 150, 40), Color3.fromRGB(150, 255, 80) },
			Stroke = Color3.fromRGB(0, 64, 14),
			Text = Color3.fromRGB(0, 64, 14),
		},
		Content = {
			"EGG PITY!",
			"A guaranteed Legendary pet every 50 hatches",
			"Lucky Blocks now shine a gold beam",
			"Hire a 6th Lumberjack & a 6th Miner",
			"Buy 10 decorations at once",
			"The Acacia Sawmill no longer needs coal",
			"Bug fixes & performance improvements",
			"and more!",
		},
	},
}

-- Shown on the Date line for an entry stamped less than a minute ago - or still in the FUTURE, which is
-- what an entry stamped for a release time reads as if the place is published a little early. Without
-- it the line read "-3 Hours ago!" (v3.9.294).
UpdateLogConfig.JustNowText = "Just now!"

-- Shown on the Date line when an entry has no TimeAdded, rather than a nonsense duration.
UpdateLogConfig.UnknownDateText = "Recently"

-- How the relative date reads: "<N> <Unit> ago!"
UpdateLogConfig.DateSuffix = " ago!"

-- THE PANEL SHOWS ITSELF ONCE ON JOIN when there is an update this player has not read. Ported from
-- nomnomnom, which does the same thing, because a badge on a button in the corner is not news - it is
-- an invitation to notice news, and most players do not take it.
--
-- It is deliberately timid, and every one of these guards exists because the alternative is a panel
-- landing on top of something the player was already doing:
--
--   * NOT DURING THE TUTORIAL. Only a player whose TutorialStep is already finished gets this. A
--     player who finishes the tutorial DURING this session is not interrupted either - they keep the
--     badge and the panel greets them next time.
--   * NOT OVER ANOTHER MENU. If anything else is open when the timer lands, this stays shut.
--   * NOT BEHIND THE CURTAIN. It waits for the loading screen to tear itself down first.
--   * ONCE PER SESSION, and opening it marks the update read, so it never does this twice.
--
-- Set AutoOpen to false to go back to badge-only.
UpdateLogConfig.AutoOpen = true

-- Counted from the moment the loading screen lifts, not from join - see the note above.
UpdateLogConfig.AutoOpenDelaySeconds = 5

return UpdateLogConfig
