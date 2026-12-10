-- LayoutConfig.luau
-- Per-device overrides for menus that need a different shape on a small screen.
--
-- DESKTOP IS NOT LISTED, DELIBERATELY.
--
-- The controller returns early on desktop and touches nothing, so what is authored in Studio is
-- exactly what a PC player sees. Listing a desktop profile would mean every tweak in Studio had to
-- be mirrored here, and the two would fall out of sync the first time someone forgot.
--
-- Everything below is a DELTA from the authored look. A menu restyled on PC inherits the change on
-- mobile automatically, because only the listed properties are overridden.
--
-- Device comes from GuiService.ViewportDisplaySize, which is Roblox's own classification - it
-- accounts for DPI rather than raw pixel counts, so a high-density phone is not mistaken for a
-- tablet.
--
-- Used by: Client.GAME.UX.LayoutController

local LayoutConfig = {}

-- Which DisplaySize values count as which profile.
--
-- CONSOLE IS NOT IN THIS TABLE. A TV reports Large, indistinguishable from a monitor, so the
-- controller resolves it with GuiService:IsTenFootInterface() before consulting this map.
LayoutConfig.Profiles = {
	[Enum.DisplaySize.Small] = "Phone",
	[Enum.DisplaySize.Medium] = "Desktop",
	[Enum.DisplaySize.Large] = "Desktop",
}
-- ^ Since v3.9.297 this map only decides devices WITH a keyboard (PCs, laptops, iPads with keyboards).
-- A touch-first device (touch screen, no keyboard) is decided by its screen's short side below,
-- because larger phones report DisplaySize.Medium and were being handed the Desktop layout.

-- A touch-first screen whose SHORT side (GUI units, so orientation does not matter) is at most this
-- is a phone. Phones run ~360-430; the smallest iPad is 744, so 600 leaves margin both ways.
LayoutConfig.PhoneMaxShortSide = 600
-- What a touch-first screen ABOVE that gets. Tablets were audited on the Desktop layout (v3.9.282).
LayoutConfig.TabletProfile = "Desktop"

-- TESTING OVERRIDE. Set to "Phone", "Desktop" or "Console" to force that profile regardless of the
-- device, then press Play. nil means detect normally.
--
-- IT EXISTS BECAUSE CONSOLE IS OTHERWISE UNTESTABLE. The Console profile is resolved with
-- GuiService:IsTenFootInterface(), which is false in Studio and false in the device emulator - the
-- emulator changes the viewport and DisplaySize, so it can reach Phone, but nothing short of real
-- console hardware reaches Console. Phone is reachable this way too, which is faster than the
-- emulator when checking a layout change.
--
-- MUST BE nil BEFORE PUBLISHING. It overrides every player's device, not just yours.
LayoutConfig.ForceProfile = nil

-- THERE ARE DELIBERATELY NO "Console" ENTRIES IN LayoutConfig.Menus, and adding some is very
-- probably a mistake.
--
-- Console sizing is handled GLOBALLY by Client.RIVET.UX.PlatformUiScaler, which scales every
-- top-level frame by PlatformUiConfig.ConsoleScale and pulls edge-anchored ones out of the TV
-- overscan band. A per-menu Console SizeMultiply here would compound with that and land the menu at
-- roughly 1.3x rather than the 1.15x intended.
--
-- A console profile would only be worth writing for a menu that needs a different SHAPE on a TV,
-- and a TV is 16:9 exactly like the monitor the UI was authored on, so that case does not exist
-- yet. The profile is resolved and can be used; it simply has nothing to say.

-- Touch targets below this are hard to hit. The figure is the widely used accessibility minimum.
LayoutConfig.MinTouchTargetPixels = 44

-- ONE DIAL FOR "EVERYTHING ON THIS PROFILE IS A BIT TOO BIG / TOO SMALL".
--
-- Multiplies every SizeScale and SizeMultiply in Menus for that profile, so the whole device's UI
-- can be nudged without touching forty individual numbers and without losing the relative sizing
-- between menus that was tuned per menu.
--
-- IT DOES NOT TOUCH AspectRatio, Position OR MinTouch. Shape is a per-menu decision, positions are
-- explicit safe-area anchors, and MinTouchTargetPixels is an accessibility floor - shrinking a
-- button below 44px to honour a global preference is exactly the trade this must not make.
--
-- PHONE SITS AT 0.85, AND THE NUMBER IS MEASURED RATHER THAN CHOSEN.
--
-- Marc reported on a handset that the menus covered the three bottom-bar buttons - Inventory,
-- Achievements and Upgrades - and estimated 10% too large. Rendered and measured at a 2.35 viewport,
-- which is close to a phone held in landscape:
--
--   dial 1.00  every panel overlapped the bar by 34-46 px
--   dial 0.90  every panel STILL overlapped, by 1-12 px
--   dial 0.85  all clear, by 5-15 px
--
-- 0.9 was the honest reading of "about 10%" and it was not quite enough, so this is 0.85. Raising it
-- back to 0.9 puts the widest menus - Inventory and Rewards - under the buttons again.
--
-- Adjust THIS rather than the per-menu values unless one menu specifically is wrong.
LayoutConfig.ProfileSizeMultiplier = {
	-- BACK TO 1.0 IN v3.8.72, because HudPush now moves the bar out of the way instead. The 0.85 below
	-- was only ever there to dodge the three bottom buttons, and shrinking every panel to avoid one
	-- bar was the worse of the two fixes. Set it to 0.85 again if the panels still read too large on
	-- their own merits rather than because of what they overlap.
	Phone = 1.0,
}

-- HUD PUSH
--
-- On a small screen a centred panel and the HUD rails are competing for the same space, and the
-- panel always wins on importance while it is open. Rather than shrink every panel to fit around
-- bars the player is not currently using, the bars slide off the edge for as long as a menu is open
-- and slide back when it closes. This is the approach Timber 2 uses and it is the reason its menus
-- can stay full size on a phone.
--
-- DIRECTION IS DERIVED, NOT LISTED. Each frame leaves by its own nearest edge, worked out from its
-- Position and AnchorPoint - left rails go left, the bottom bar goes down, a top bar goes up - so
-- adding a frame here is one line and moving a frame in Studio needs no config change.
--
-- Driven by Client.GAME.UX.HudPushController off MenuController's MenuOpened / MenuClosed signals.
LayoutConfig.HudPush = {
	Enabled = true,

	-- PHONE ONLY. It was briefly on for every platform (v3.8.73) and Marc pulled it back in v3.8.76.
	--
	-- The problem it solves is specific to a small screen: a centred menu covers the bottom-bar
	-- buttons there and nowhere else. A monitor has room for both, and on CONSOLE moving the rails
	-- away is actively worse - the gamepad cursor can reach them, so sliding them off screen removes
	-- controls the player could otherwise still use while a menu is open.
	Profiles = { Phone = true },

	-- Matches the menu's own open/close tween so the two read as one movement.
	TweenSeconds = 0.15,

	-- Paths from PlayerGui. Anything not listed stays put.
	--
	-- The transient banners are deliberately absent: they are top-anchored, brief, and a banner that
	-- slid away as it appeared would just look broken. Same for the hint tooltips, which are already
	-- suppressed while a menu is open.
	Frames = {
		"RivetUI.GameBars.WalletBar",
		"RivetUI.GameBars.BoostsBar",
		"RivetUI.GameBars.LeftBar",
		"RivetUI.GameBars.BottomBar",
		"RivetUI.GameBars.RightBar",
		-- The settings rail, added v3.9.17. Same treatment as the other four: on a phone a centred menu
		-- covers the corner it sits in.
		"RivetUI.GameBars.SettingsBar",
		"GameUI.PowerTimers",
		"GameUI.MegaTreeBar",
		-- THE TWO EVENT BARS, ADDED v3.9.101. Both are clones of MegaTreeBar in the same screen slot and
		-- should have been here from the day each shipped - MagicEventBar arrived in v3.9.21 and
		-- MeteorEventBar shortly after, and neither was added to this list. So on a phone a centred menu
		-- slid the Mega Tree's bar out of the way and left the event bars sitting on top of it.
		--
		-- PHONE ONLY, like everything else here (Profiles above), so this changes nothing on PC.
		"GameUI.MagicEventBar",
		"GameUI.MeteorEventBar",
		"GameUI.Boat",
	},
}

-- ABSOLUTE-PIXEL CORRECTIONS
--
-- Every frame in this UI is sized in SCALE, so it takes the same fraction of any screen and the
-- TextScaled labels inside it follow. FOUR things do not follow, because they are counted in real
-- pixels, and they are the whole reason the UI does not hold its authored look across resolutions:
--
--   UIStroke.Thickness              649 of them
--   UICorner.CornerRadius (offset)  257 of them
--   UIPadding (offset)               41 of them
--   UITextSizeConstraint.MinTextSize  6 of them
--
-- A 4px stroke on a 0.525-scale menu is 0.71% of that menu's height at 1080p, 1.06% at 720p and
-- 0.35% at 4K. Same UI, three different looks: heavy on a laptop, washed out on a big monitor.
--
-- MEASURED, NOT ASSUMED: a UIScale of 0.25 on a box rendering at 200x200 thins its 16px stroke to
-- 4px. UIScale genuinely does scale strokes. It is still the wrong tool here, because it scales the
-- text too - and the text was already correct. Fixing a stroke by shrinking correct text is how the
-- merchant, inventory and workers menus ended up with text too small on a phone.
--
-- The scale is derived from the viewport rather than being a tuned constant, so it stays right on a
-- device nobody has tested on yet.
-- RivetToasts since GAME v3.9.270 / RIVET v1.13.46: the Toasts folder moved out of RivetUI into its own
-- ScreenGui (drawn above menus), and its strokes and text floors still need the phone correction.
LayoutConfig.StrokeRoots = { "GameUI", "RivetUI", "RivetToasts" }

-- THE VIEWPORT HEIGHT THIS UI WAS AUTHORED AGAINST: 1080, the height of the 1920x1080 window every
-- menu in this game was drawn in. Pixel properties are multiplied by ViewportSize.Y / this.
--
-- It read 800 until v3.8.70, which meant every window between 800 and 1080 tall was told it was at
-- or above the reference and left completely uncorrected.
LayoutConfig.PixelReferenceHeight = 1080

-- The correction runs in BOTH directions - it thins below 1080 and thickens above it, so a 1440p or
-- 4K display finally gets the authored proportions instead of hairlines.
--
-- Capped, because the relationship stops being linear at the top end: a 4px border at 4K does not
-- need to be 8px to read the same, and doubling every radius in the game makes the whole UI look
-- soft. 1.5 covers 1440p properly and takes the edge off 4K without overshooting.
LayoutConfig.MaxPixelScale = 1.5

-- Floors. Below roughly a pixel a border reads as absent rather than thin, text stops being legible
-- well before it stops being rendered, and a corner radius under about 2px is a square corner.
LayoutConfig.MinStrokeThickness = 1
LayoutConfig.MinTextSizeFloorPixels = 8
LayoutConfig.MinCornerRadiusPixels = 2

-- BILLBOARD STROKES
--
-- The same bug as above with DISTANCE standing in for screen size, and it is the worse of the two.
--
-- A BillboardGui sized in STUDS renders at exactly
--     Size.Y.Scale * ViewportSize.Y / (2 * distance * tan(FOV / 2))
-- pixels tall - MEASURED against that formula to the pixel at 10, 20, 40 and 80 studs on a buy
-- prompt. Its UIStroke.Thickness is in pixels and does not follow, so the one 4.5px outline that is
-- 2.7% of the prompt's height at 10 studs is 10.7% of it at 40, and the prompt reads as a black blob
-- with something inside it rather than as a card with a border.
--
-- A billboard sized in OFFSET holds the same pixel size at any distance, so its strokes are already
-- correct and are left alone. That test - Size.Y.Scale > 0 - is the whole rule; there is no list of
-- billboards to keep up to date.
--
-- Applied by Client.GAME.UX.BillboardStrokeController, which OWNS these strokes. LayoutController's
-- own pass skips them for that reason: two modules multiplying the same Thickness is how the wallet
-- rows ended up fighting in 3.6.18.
LayoutConfig.Billboards = {
	Enabled = true,

	-- The distance the art is authored against: at this range and nearer, strokes are exactly as
	-- drawn in Studio. Roughly where a player stands to read a prompt.
	StrokeReferenceStuds = 15,

	-- Past this nobody is reading the billboard - most are past their own MaxDistance and not drawn
	-- at all - so it is dropped from the sweep rather than scaled to nothing.
	MaxTrackedStuds = 120,

	-- Distance changes smoothly and a stroke is one or two pixels, so this does not need a frame.
	-- ~8 times a second is under the threshold where the change is visible as a step.
	UpdateInterval = 0.12,
}

LayoutConfig.Menus = {
	-- ---------------------------------------------------------------------------------------------
	-- PANELS. The recurring problem is the authored 1.8 aspect: on a phone that is a letterbox with
	-- no vertical room, which changelog 3.4.7 identified as the single reason the merchant failed on
	-- mobile while the inventory - which has no aspect constraint at all - did not.
	--
	-- NOTE ON THE MISSING UiScale: the three menus below used to carry UiScale = 0.75 to thin their
	-- strokes. Strokes are now corrected globally, so the UiScale is gone and their text is back to
	-- full size. Add it back only if a menu genuinely needs ALL of its contents smaller.
	-- ---------------------------------------------------------------------------------------------

	MerchantMenu = {
		Phone = {
			-- Nearer square is what actually lets a row of portrait cards fit.
			AspectRatio = 1.25,

			-- Larger share of the screen, since a phone has less of it to give.
			SizeScale = 0.78,

			Grids = {
				-- CellAspect, because the buy card's height is authored in PIXELS (200) while its width
				-- is a scale. Dropping to two columns widens the cell and the pixel height does not
				-- follow, so the card stretched: MEASURED at about 283 x 200 on a 1136-wide phone and
				-- 350 x 200 on a wide window, against an authored 198.7 x 200 on a 1528-wide desktop.
				-- Every child of the card is sized in scale of it, so the icon went oval and the BUY and
				-- Robux buttons splayed along the bottom.
				--
				-- 1 = square, which is what the card measures as authored (198.7/200 = 0.993). Restyling
				-- the card on PC is the only thing that should ever change this number.
				["Inner.BuySection.ScrollingFrame.Hold"] = { PerRow = 2, CellAspect = 1 },
				-- A plain number still means "columns, leave the shape alone". The sell cell is authored
				-- 0.145 x 136px, which is portrait on desktop and comes out near square at 4 columns on a
				-- phone - the same class of drift, far less of it, and not what was reported.
				["Inner.SellSection.ScrollingFrame.Hold"] = 4,
			},

			-- Buttons that fall under the touch minimum on a small screen.
			MinTouch = {
				"Inner.BuySection.ScrollingFrame.Hold.CardTemplate.RobuxButton",
				"Close",
			},
		},
	},

	InventoryMenu = {
		Phone = {
			SizeScale = 0.86,
			Grids = {
				["Inner.ScrollingFrame.Hold"] = 4,
			},
			MinTouch = { "Close" },
		},
	},

	WorkersMenu = {
		Phone = {
			AspectRatio = 1.35,
			SizeScale = 0.8,
			MinTouch = { "Close" },
		},
	},

	GardenMenu = {
		Phone = {
			AspectRatio = 1.3,
			SizeScale = 0.82,
			MinTouch = { "Close" },
		},
	},

	KitchenMenu = {
		Phone = {
			AspectRatio = 1.3,
			SizeScale = 0.82,
			MinTouch = { "Close" },
		},
	},

	-- The two pickers open ON TOP of their parent menu, so they stay smaller than it on purpose.
	-- THE FARM PICKER, same fault and same fix (v3.9.74). Cell authored 0.235 scale by 135 pixels, and
	-- AspectRatio moves from 1.5 to 1.15 here, which is the largest shape change of any menu in this
	-- file - so it stretches hardest.
	--
	-- MEASURED:
	--   desktop   133.9 x 135.0   aspect 0.992
	--   phone     156.8 x 135.0   aspect 1.162   (17% wider than tall)
	--
	-- PerRow 4 is the authored column count, kept deliberately - see the note on RecipePickerMenu.
	SeedPickerMenu = {
		Phone = {
			AspectRatio = 1.15,
			SizeScale = 0.64,
			Grids = {
				["Inner.ScrollingFrame.Hold"] = { PerRow = 4, CellAspect = 1 },
			},
			-- These two dismiss with Back rather than Close, and the hit area measured 105x26.
			MinTouch = { "Inner.Back.ActualButton" },
		},
	},

	-- THE COOKING PICKER STRETCHED ON PHONES (v3.9.74, Marc reported it).
	--
	-- Its recipe cell is authored 0.32 SCALE wide by 196 PIXELS tall - the mixed-unit shape that
	-- MerchantMenu's buy card already documents. Changing AspectRatio from the authored 1.35 to 1.15
	-- widens the menu relative to its height, so the scale-based width grows in pixels while the 196
	-- sits still and the cell goes from square to wide.
	--
	-- MEASURED, both profiles, same cell:
	--   desktop   195.6 x 196.0   aspect 0.998   (square, as authored)
	--   phone     227.1 x 196.0   aspect 1.159   (16% wider than tall)
	--
	-- CellAspect 1 because the authored cell IS square. PerRow 3 is the authored FillDirectionMaxCells
	-- repeated deliberately: the column count was never the problem and changing it would reflow a
	-- layout that is otherwise fine. This entry exists only to hold the SHAPE.
	RecipePickerMenu = {
		Phone = {
			AspectRatio = 1.15,
			SizeScale = 0.68,
			Grids = {
				["Inner.ScrollingFrame.Hold"] = { PerRow = 3, CellAspect = 1 },
			},
			MinTouch = { "Inner.Back.ActualButton" },
		},
	},

	AxeUpgradeMenu = {
		Phone = {
			AspectRatio = 1.3,
			SizeScale = 0.8,
			MinTouch = { "Close" },
		},
	},

	PickaxeUpgradeMenu = {
		Phone = {
			AspectRatio = 1.3,
			SizeScale = 0.8,
			MinTouch = { "Close" },
		},
	},

	-- Sub-panels of the workers menu. Authored very slightly non-square, so they take a multiplier
	-- rather than SizeScale, which would square them off.
	ConfigurePanel = {
		Phone = {
			AspectRatio = 1.3,
			SizeMultiply = 1.7,
			-- Footer buttons measured 76x38, under the 44 minimum on their short axis.
			MinTouch = { "Footer.BackButton.ActualButton", "Footer.DoneButton.ActualButton" },
		},
	},

	HirePanel = {
		Phone = {
			AspectRatio = 1.3,
			SizeMultiply = 1.7,
			MinTouch = { "Footer.BackButton.ActualButton" },
		},
	},

	-- ---------------------------------------------------------------------------------------------
	-- HUD. These are not panels - they keep their authored shape and only grow, because a bar that
	-- holds the same fraction of a phone screen as of a monitor is correctly proportioned but far too
	-- small to read or hit. SizeMultiply preserves the shape; SizeScale would square them.
	-- ---------------------------------------------------------------------------------------------

	-- THIS IS LEGIBILITY ONLY. The bar stays at its AUTHORED position - the 3.6.18 attempt to move it
	-- off the thumbstick was reverted, and the comment that used to sit here still described it.
	--
	-- The thumbstick is handled in MaterialBarController instead, and in two ways that have nothing to
	-- do with this table: the collapsed bar is made INERT so it cannot eat the drag, and the material
	-- list GROWS UPWARD so expanding opens away from the corner. Both run on every device.
	--
	-- KEEP THIS MODEST. The multiplier makes the list taller as well as wider, and the list is 4.2x
	-- the bar's own height; 3.6.17's 1.35 pushed the bottom row off a phone screen entirely. 3.6.32
	-- clamps the list height so that can no longer happen, but a large multiplier just makes the clamp
	-- bite harder and shrink the cells, so 1.15 is the useful ceiling rather than a safety limit.
	WalletBar = {
		Phone = { SizeMultiply = 1.15 },
	},

	BoostsBar = {
		Phone = { SizeMultiply = 1.35 },
	},

	-- The settings gear and the invite/permissions button, v3.9.17. Same authored size as BoostsBar, so
	-- it gets the same multiplier - a phone needs the touch target and the two would otherwise grow
	-- apart and stop reading as a pair.
	--
	-- THE POSITION IS NOT DECORATION, IT IS A LEVER ON WHERE THE CHILDREN LAND. v3.9.21.
	--
	-- Both buttons are parented to this bar at a Y position of 2.3, and that 2.3 is in units of the
	-- BAR'S OWN HEIGHT - so it is not a fixed place on the screen. The bar is anchored (1, 1), which
	-- puts its BOTTOM edge at Position.Y, so:
	--
	--     child centre Y  =  Position.Y + 1.3 x barHeight
	--
	-- and barHeight on Phone is the authored 0.1 times this SizeMultiply. Change either number and the
	-- buttons move; change the authored 2.3 and everything below has to be re-derived.
	--
	-- MOVED TO THE TOP RIGHT ON PHONE ONLY (v3.9.73, Marc's call). They were CLIPPING. Measured at the
	-- phone profile, in viewport scale:
	--
	--     SettingsBar buttons   Y 0.903 .. 0.998   X 0.850 .. 0.995
	--     BoostsBar             Y 0.857 .. 0.992   X 0.860 .. 0.995
	--
	-- - the same corner, overlapping on both axes, with the lower button's edge sitting on the very
	-- bottom of the viewport where a home indicator lives. Three things were competing for that corner
	-- once boosts were running.
	--
	-- DERIVED, NOT GUESSED. The children are 0.7 bar-heights tall, so at SizeMultiply 1.35 they are
	-- 0.0945 of the viewport with a half-height of 0.0473. Putting their TOP edge at 0.04 - a generous
	-- margin, since Marc asked for room rather than a tight fit - wants a centre of 0.0872, and
	-- 0.0872 - 1.3 x 0.135 gives the number below.
	--
	-- NEGATIVE IS CORRECT AND IS NOT A TYPO. It places the bar's own rect above the visible area; only
	-- its two children render, 2.3 bar-heights lower. Safe because SettingsBar is BackgroundTransparency
	-- 1 and neither it nor any ancestor clips - both checked before this was written.
	--
	-- DESKTOP IS UNTOUCHED. There is no Desktop entry here by design (see the file header), so a PC
	-- player keeps the authored bottom-right corner, which is not crowded there.
	SettingsBar = {
		Phone = {
			SizeMultiply = 1.35,
			Position = UDim2.fromScale(0.994791687, -0.0883),
		},
	},

	LeftBar = {
		Phone = { SizeMultiply = 1.2 },
	},

	BottomBar = {
		Phone = {
			SizeMultiply = 1.15,
			-- The on-screen inventory button, which is the only way into the inventory on touch.
			MinTouch = { "Inventory" },
		},
	},

	-- Sits at y = 0.982, hard against the safe-area edge on a phone with a home indicator.
	PowerTimers = {
		Phone = {
			SizeMultiply = 1.35,
			Position = UDim2.fromScale(0.02, 0.955),
		},
	},

	-- ---------------------------------------------------------------------------------------------
	-- HINTS AND BANNERS. The two hints are the only top-level frames sized in OFFSET rather than
	-- scale - 230x247 and a 44px height - so unlike everything else they do not shrink with the
	-- screen at all, and take up far more of a phone than they were meant to.
	-- ---------------------------------------------------------------------------------------------

	InventoryHint = {
		Phone = { SizeMultiply = 0.78 },
	},

	MaterialHint = {
		Phone = { SizeMultiply = 0.85 },
	},

	MaterialUnlockBanner = {
		Phone = { SizeMultiply = 1.25 },
	},

	PlotUnlockBanner = {
		Phone = { SizeMultiply = 1.2 },
	},

	-- ---------------------------------------------------------------------------------------------
	-- ADDED v3.8.70. Everything below shipped after the device layout system was written and had no
	-- profile at all, so on a phone it was showing exactly the desktop layout.
	--
	-- The panels all repeat the SAME authored 1.8 aspect that changelog 3.4.7 identified as the one
	-- reason the merchant failed on mobile: 1.8 on a portrait-ish screen is a letterbox with no
	-- vertical room for its own contents. They get the same treatment as the menus above - nearer
	-- square, and a larger share of the screen because a phone has less of it to give.
	-- ---------------------------------------------------------------------------------------------

	-- ADDED v3.9.17 with the settings menu.
	--
	-- The panel is authored at 1.8, the same letterbox aspect every panel above was pulled back from:
	-- on a phone that leaves the six setting rows squeezed into a band with no vertical room. Nearer
	-- square and a bigger share of the screen, exactly as the panels below it were treated.
	--
	-- NO Grids entry. The rows are positioned by hand in units of the Hold's height rather than laid
	-- out by a UIGridLayout, so there is no cell for LayoutController to resize - the whole block is
	-- proportional to the Hold and follows the aspect change on its own.
	--
	-- PATH ADDED v3.9.21, AND UNTIL IT WAS THIS ENTRY WAS LANDING ON THE WRONG INSTANCE ENTIRELY.
	--
	-- "Settings" is the name of two GuiObjects: this panel at GameUI.Settings, and the HUD gear at
	-- RivetUI.GameBars.SettingsBar.Settings that opens it. A bare name is a recursive FindFirstChild,
	-- and it was reaching the GEAR first - so on a phone the gear was being given SizeScale 0.82 and
	-- having AspectRatio 1.3 written onto its own UIAspectRatioConstraint. Measured: the gear rendered
	-- 113 x 87 instead of 96 x 96 (113/87 = 1.30, the aspect above) and its right edge sat 5px PAST
	-- the right edge of the screen, while the panel this entry was written for got nothing at all.
	--
	-- This is the same trap the Boat entry was given a Path for. Any name that is not unique across
	-- the whole of PlayerGui needs one.
	Settings = {
		Path = "GameUI.Settings",
		Phone = {
			AspectRatio = 1.3,
			-- 0.86 IN v3.9.17 WAS TOO BIG AND CROPPED. These panels draw OUTSIDE their own frame: the
			-- header sits above the top edge and the close button above the top-right corner, so the
			-- drawn union is about 1.09x the frame's height. Measured at 0.86: the frame was 88% of the
			-- screen and the header pushed 4px off the top of a 16:9 viewport - worse on a phone, which
			-- is wider still and has a notch inset on top of that.
			--
			-- 0.82 IS THE CEILING FOR ANY PANEL WITH AN OUTSIDE HEADER. Use it as the default rather
			-- than working it out again per menu.
			SizeScale = 0.82,
			MinTouch = { "Close" },
		},
	},

	-- ADDED v3.9.18. These three shipped with NO profile at all, so a phone got exactly the desktop
	-- layout: the same 1.45-1.8 letterbox aspect that changelog 3.4.7 identified as the reason the
	-- merchant failed on mobile.

	-- The Robux shop. Authored size raised 0.62 -> 0.78 on every device (Marc: "make the frame much
	-- bigger"), and on a phone it takes the largest share a panel with an outside header can - its
	-- Lucky Pack track is a HORIZONTAL scroller of 137px steps, so width is what buys whole cards
	-- instead of sliced ones.
	ExclusiveShopMenu = {
		Phone = {
			AspectRatio = 1.3,
			SizeScale = 0.82,
			MinTouch = { "Close" },
		},
	},

	StarterPackMenu = {
		Phone = {
			AspectRatio = 1.3,
			SizeScale = 0.82,
			MinTouch = { "Close" },
		},
	},

	-- The island-helper permissions list. Its cards are authored in PIXELS because they live in an
	-- AutomaticCanvasSize canvas, so the aspect change alone would not have helped them - the card
	-- scaling is done by PermissionsMenu.Inner.ScrollingFrame.Hold.CardSizer instead.
	PermissionsMenu = {
		Phone = {
			AspectRatio = 1.3,
			SizeScale = 0.82,
			MinTouch = { "Close", "InviteButton" },
		},
	},

	AchievementsMenu = {
		Phone = {
			AspectRatio = 1.3,
			SizeScale = 0.84,
			-- ONE column of full-width rows, WITH CellAspect - and the CellAspect is the whole point.
			--
			-- MEASURED on desktop: the hold is 529 x 249 and the authored cell renders 256.8 x 62.3,
			-- so the card is a 4.12:1 wide row and four of them fit in the scroller.
			--
			-- A BARE 1 HERE WAS WRONG, and shipped that way in v3.8.70. The bare-number path preserves
			-- the ratio between the two SCALE components, so doubling the width from 0.485 to 1.0 also
			-- doubled the height, 0.25 -> 0.5155. Same shape, twice the size: 128px tall instead of
			-- 62px, which is 1.9 rows on a desktop scroller and exactly one on a phone. Marc saw one
			-- achievement at a time.
			--
			-- CellAspect computes the height in PIXELS from the measured width instead, so the card
			-- keeps its authored 4.12:1 shape at its new full width and the row count follows the
			-- screen. Raise PerRow to 2 if more rows on screen matters more than row width.
			Grids = { ["Inner.ScrollingFrame.Hold"] = { PerRow = 1, CellAspect = 4.124 } },
			MinTouch = { "Close" },
		},
	},

	UpgradesMenu = {
		Phone = { AspectRatio = 1.3, SizeScale = 0.84, MinTouch = { "Close" } },
	},

	LighthouseMenu = {
		Phone = { AspectRatio = 1.3, SizeScale = 0.8, MinTouch = { "Close" } },
	},

	-- NO GRID OVERRIDE, deliberately. The fairy cell is authored { 0.313, -7 } x { 0, 0 } - a height
	-- of zero, which means something else is deciding it (an aspect constraint on the cell, or
	-- automatic sizing). Rewriting CellSize would take that decision away and collapse the row.
	FairyMenu = {
		Phone = { AspectRatio = 1.3, SizeScale = 0.82, MinTouch = { "Close" } },
	},

	-- NO GRID OVERRIDE either, for a different reason: the shop cell is 0.32 wide by a FULL-HEIGHT
	-- scale of 1. Dropping to two columns widens it to 0.49 while the height stays pinned at the
	-- hold's full height, so the card would be squashed rather than resized. Three cards inside a
	-- near-square phone menu is legible; changing it wants a measurement on a real device.
	MysteryShopMenu = {
		Phone = { AspectRatio = 1.3, SizeScale = 0.84, MinTouch = { "Close" } },
	},

	-- A clone of the Mystery Shop's menu, so it takes the same phone shape.
	EnchantShopMenu = {
		Phone = { AspectRatio = 1.3, SizeScale = 0.84, MinTouch = { "Close" } },
	},
	-- The Animal Farm (v3.9.369) - a copy of the inventory's Pets tab, so it fits the same way.
	FarmMenu = {
		Phone = { SizeScale = 0.86, MinTouch = { "Close" } },
	},

	-- The pet egg's buy menu (v3.9.335).
	EggBuyMenu = {
		Phone = { AspectRatio = 1.15, SizeScale = 0.8, MinTouch = { "Close" } },
	},

	BoatMenu = {
		Phone = { AspectRatio = 1.25, SizeScale = 0.82, MinTouch = { "Close" } },
	},

	-- Authored smaller than the rest at 0.38, and it is a single message with one button, so it does
	-- not need most of the screen.
	ThankYouMenu = {
		Phone = { AspectRatio = 1.25, SizeScale = 0.7, MinTouch = { "Close" } },
	},

	-- BOTH GRIDS WERE AUTHORED IN PIXELS - 126x126 and 201x164 - so unlike every other grid here they
	-- did not shrink with the screen at all: four 126px cells plus padding is most of a phone's width
	-- before the menu's own margins. CellAspect was the tool for this: 126/126 = 1 and 201/164 = 1.226.
	--
	-- ALL SCALE SINCE v3.9.482 [Marc: "what about the grid in daily gifts"]. The daily grid showed TWO
	-- columns of 201px cards on a smaller desktop window and three at 1080p. Both grids now have a scale
	-- width, a UIAspectRatioConstraint (ScaleWithParentSize, Width) under the grid for the height, and the
	-- row gap INSIDE each cell (cards sit at the top of a taller cell) rather than as pixel CellPadding.
	-- These entries still matter on a phone - CellAspect switches on the sizer that reserves the scrollbar -
	-- but the grid's own constraint now holds the shape, so the sizer writes no pixel height for them.
	RewardsMenu = {
		Phone = {
			AspectRatio = 1.15,
			SizeScale = 0.86,
			Grids = {
				["Inner.TimedSection.ScrollingFrame.Hold"] = { PerRow = 3, CellAspect = 1 },
				["Inner.DailySection.ScrollingFrame.Hold"] = { PerRow = 2, CellAspect = 1.226 },
			},
			MinTouch = { "Close" },
		},
	},

	-- ADDED v3.9.48. It had no profile at all until Alex reported it scaling badly on mobile, which is
	-- the whole explanation: the controller returns early for a menu it does not know, so this one kept
	-- its desktop proportions while every menu around it shrank.
	--
	-- THE GRIDS ARE THE ACTUAL BUG. Both item shelves are authored with a UIGridLayout whose CellSize is
	-- { 0, 120 } - PIXELS, not scale - so the panel got smaller on a phone and the cells did not, and the
	-- items ran out of the shelf. Same shape of fault RewardsMenu above already had to fix, which is why
	-- CellAspect exists.
	--
	-- Structurally this is the Rewards menu: two stacked scrolling sections and a footer, so it borrows
	-- the same 1.15 / 0.86. Four per row rather than three because these cells are square and small.
	--
	-- MinTouch covers the footer as well as Close - Continue and the 2X button are the only things a
	-- player is asked to press here, and the 2X one spends Robux.
	OfflineEarningsMenu = {
		Phone = {
			AspectRatio = 1.15,
			SizeScale = 0.86,
			Grids = {
				["Inner.WorkersSection.ScrollingFrame.Hold"] = { PerRow = 4, CellAspect = 1 },
				["Inner.ProcessorsSection.ScrollingFrame.Hold"] = { PerRow = 4, CellAspect = 1 },
			},
			MinTouch = {
				"Close",
				"Inner.Footer.ContinueButton.ActualButton",
				"Inner.Footer.DoubleButton.ActualButton",
			},
		},
	},

	-- A wide strip at the bottom of the screen rather than a panel - authored aspect 5.0 - so it
	-- keeps its shape and only grows.
	ChooseBoat = {
		Phone = { SizeMultiply = 1.25 },
	},

	-- ---------------------------------------------------------------------------------------------
	-- HUD AND BANNERS. Same rule as the block above: keep the authored shape, only grow, because a
	-- bar holding the same fraction of a phone screen as of a monitor is correctly proportioned and
	-- still too small to read.
	-- ---------------------------------------------------------------------------------------------

	MegaTreeBar = {
		Phone = { SizeMultiply = 1.25 },
	},

	-- The only instruction there is during placement, and it carries a button that has to be hit.
	PlacementPrompt = {
		Phone = {
			SizeMultiply = 1.25,
			MinTouch = { "Cancel.ActualButton" },
		},
	},

	-- PATH, NOT NAME. "Boat" is also a card template at BoatMenu.Inner.ScrollingFrame.Hold.Boat, and
	-- the controller's default lookup is a recursive FindFirstChild that answers with whichever it
	-- reaches first - so without this, the HUD entry could silently resize the template instead.
	-- Any frame whose name is not unique across PlayerGui needs the same treatment.
	Boat = {
		Path = "GameUI.Boat",
		Phone = { SizeMultiply = 1.2 },
	},

	AchievementUnlockBanner = {
		Phone = { SizeMultiply = 1.2 },
	},

	BiomeUnlockBanner = {
		Phone = { SizeMultiply = 1.15 },
	},

	MysteryShopBanner = {
		Phone = { SizeMultiply = 1.2 },
	},

	LootBanner = {
		Phone = { SizeMultiply = 1.25 },
	},

	-- The fourth GameBars rail, missed when the other three were done.
	RightBar = {
		Phone = { SizeMultiply = 1.2 },
	},

	-- ---------------------------------------------------------------------------------------------
	-- RIVET TOASTS. Live on every device and never had a profile. The two bars are authored 0.05 of
	-- the viewport tall, which is about 20px on a phone held in landscape - readable on a monitor,
	-- not on a handset. Shape preserved, since a toast is a fixed-proportion bar.
	--
	-- NOT INCLUDED, deliberately: RivetUI.Menus.GridMenuExample / ListMenuExample / IndexExample and
	-- Popups.Confirm. All four have their client scripts DISABLED and are never shown - they are
	-- RIVET demo content. PersonalUpgrades has no scripts at all. Give them profiles if they are ever
	-- switched on.
	-- ---------------------------------------------------------------------------------------------

	LargeToastHolder = {
		Phone = { SizeMultiply = 1.3 },
	},

	NotificationHolder = {
		Phone = { SizeMultiply = 1.2 },
	},

	-- Pathed for the same reason as Boat: PlacementPrompt.Hint is a TextLabel with the same name, and
	-- a bare lookup could scale that instead of the toast bar.
	ToastHint = {
		Path = "RivetToasts.Toasts.Hint", -- moved out of RivetUI in v3.9.270
		Phone = { SizeMultiply = 1.3 },
	},
}

return LayoutConfig
