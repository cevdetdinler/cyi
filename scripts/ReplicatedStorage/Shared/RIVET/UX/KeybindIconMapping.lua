-- KeybindIconMapping.lua
-- Shared lookup tables for turning platform input keys into icon asset ids.
--
-- Read by Client.RIVET.UX.KeybindIconManager at bind time, so ADDING A LINE HERE IS THE WHOLE JOB:
-- every prompt already bound to that key picks the glyph up with no code change and no rebinding.
--
-- KEY OFF THE KeyCode, PUT THE RIGHT ART IN EACH TABLE. A PlayStation pad reports ButtonA for the
-- button the player sees as X, and ButtonX for Square - which is why the Playstation table's
-- ButtonX entry below is the SQUARE glyph. It looks wrong and it is correct. Do not "fix" it.
--
-- AN UNMATCHED KEY FAILS SILENTLY TO HIDDEN. BindImageToKeybind hides the ImageLabel when it cannot
-- find art rather than showing a broken image, so a typo'd KeyCode looks exactly like "this key has
-- no glyph on this platform". If a glyph you just added does not appear, check the KeyCode first.
--
-- Use the rbxassetid:// form.
--
-- COMPLETE as of RIVET v1.13.26 for everything this game binds: 13 Keyboard, 13 Xbox, 13 Playstation.
-- Nothing falls back to text any more.
--
-- Do not add speculative entries. Timber 2 drew 29 glyphs and used 29 - art made to order for
-- prompts it had decided to show - and that is why its set has no ButtonA and no WASD. Draw to order
-- here too: the list of what is genuinely missing comes from scanning every Enum.KeyCode the place
-- binds and subtracting what already has art, not from what a controller happens to have on it.
--
-- NOTHING HERE IS NEEDED FOR THE HOTBAR. HotbarPlus binds Backquote and Five..Nine, but
-- MasterConfig.Systems.HotbarPlus is false, so no hotbar exists to prompt for. If that is ever
-- switched on, those keys become real and belong in the Keyboard table.

return {
	Keyboard = {
		[Enum.KeyCode.E] = "rbxassetid://82312126378258",
		[Enum.KeyCode.Y] = "rbxassetid://107807907985960",
		[Enum.KeyCode.U] = "rbxassetid://126318414287011",
		[Enum.KeyCode.R] = "rbxassetid://135190211289619",
		[Enum.KeyCode.F] = "rbxassetid://127392714290921",
		[Enum.KeyCode.Q] = "rbxassetid://71723148876628",
		[Enum.KeyCode.T] = "rbxassetid://134178716631413",
		[Enum.KeyCode.One] = "rbxassetid://116117316955425",
		[Enum.KeyCode.Two] = "rbxassetid://100585731411472",
		[Enum.KeyCode.Three] = "rbxassetid://121815056456011",
		[Enum.KeyCode.Four] = "rbxassetid://77387150134257",
		[Enum.KeyCode.Space] = "rbxassetid://96609282172331",

        -- NEEDED. PlacementController binds Escape to cancel a placement, and the Cancel button's
        -- glyph is therefore INVISIBLE ON PC today - a console player sees a B there and a PC player
        -- sees nothing at all. This is the only keyboard glyph the game is currently missing.
		[Enum.KeyCode.Escape] = "rbxassetid://90902935234358",
    },
    
	Xbox = {
		[Enum.KeyCode.DPadLeft] = "rbxassetid://86066538120426",
		[Enum.KeyCode.DPadUp] = "rbxassetid://79897404919844",
		[Enum.KeyCode.DPadRight] = "rbxassetid://95350360103328",
		[Enum.KeyCode.DPadDown] = "rbxassetid://117755253218068",
		[Enum.KeyCode.ButtonR1] = "rbxassetid://78365691590547",
		[Enum.KeyCode.ButtonL1] = "rbxassetid://129739595842776",
		[Enum.KeyCode.ButtonX] = "rbxassetid://125050959728483",
		[Enum.KeyCode.ButtonB] = "rbxassetid://131124252411369",
		[Enum.KeyCode.ButtonY] = "rbxassetid://103692995889156",

        -- NEEDED, and only these two. Every other console glyph this game binds already has art.
        --
        -- ButtonR2 is bound RIGHT NOW - MegaTreeController swings the boss with it and
        -- PlacementController places with it - and its absence is visible: the placement hint reads
        -- "Press RT to place" as PLAIN TEXT purely because there is no trigger glyph to show.
        --
        -- ButtonA is not bound to anything yet. It is here because console menu confirm is still
        -- owed (the gamepad cursor is never enabled for this game's menus), and A is the button
		-- players will look for the moment that lands.
		[Enum.KeyCode.ButtonR2] = "rbxassetid://101832180102904",      -- RT
		[Enum.KeyCode.ButtonL2] = "rbxassetid://132247258468094",   
		[Enum.KeyCode.ButtonA] = "rbxassetid://78408217049513",       -- A

		-- THE ONE ASSET SHARED WITH THE PLAYSTATION TABLE. A left stick looks the same on both pads,
		-- so unlike every other entry here there is nothing to diverge - Marc's call when he drew it.
		-- Only the LEFT stick exists; Thumbstick2 has no art because nothing prompts it.
		[Enum.KeyCode.Thumbstick1] = "rbxassetid://103478482412940",   -- left stick
    },
	Playstation = {
		[Enum.KeyCode.DPadLeft] = "rbxassetid://95918129084728",
		[Enum.KeyCode.DPadUp] = "rbxassetid://103485611842321",
		[Enum.KeyCode.DPadRight] = "rbxassetid://138674990691352",
		[Enum.KeyCode.DPadDown] = "rbxassetid://127788149954128",
		[Enum.KeyCode.ButtonR1] = "rbxassetid://105729451690820",
		[Enum.KeyCode.ButtonL1] = "rbxassetid://123382337181935",
		[Enum.KeyCode.ButtonX] = "rbxassetid://120787448500313",
		[Enum.KeyCode.ButtonB] = "rbxassetid://122883423217411",
        -- Normalised from the legacy http://www.roblox.com/asset/?id= form in RIVET v1.13.23. Same
        -- asset, same rendering - it was simply the only entry in the file not written this way.
		[Enum.KeyCode.ButtonY] = "rbxassetid://140432520257548",

        -- NEEDED. Same two KeyCodes as Xbox above, DIFFERENT ART: ButtonA on a PlayStation pad is
		-- the CROSS, and the trigger is marked R2 rather than RT.
		[Enum.KeyCode.ButtonR2] = "rbxassetid://108770792351095",      -- R2
		[Enum.KeyCode.ButtonL2] = "rbxassetid://87141710190877",      -- L2
		[Enum.KeyCode.ButtonA] = "rbxassetid://91391668144594",       -- Cross

		-- Same asset as the Xbox table - see the note there.
		[Enum.KeyCode.Thumbstick1] = "rbxassetid://103478482412940",   -- left stick
    }
}
