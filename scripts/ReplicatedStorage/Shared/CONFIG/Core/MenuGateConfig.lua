-- MenuGateConfig.luau
-- Debounce for menus that open because the player is STANDING somewhere.
--
-- Three menus open off a pad - the Merchant, the Worker Hut and the axe/pickaxe upgrade stations -
-- and all three ask "am I inside the hitbox" on a poll, opening or closing on the answer. With no
-- hysteresis, the boundary is a coin toss: standing on the edge, jumping, or the character's root
-- bobbing flips it, and every flip replays the open/close sound, rebuilds the menu's contents and
-- runs a tween. MenuExclusivity makes it worse, because each spurious open closes whatever else the
-- player had on screen.
--
-- OPENING IS NEVER DELAYED. Stepping on should feel instant; it is the CLOSE that is held back, and
-- a reopen that is put on a short cooldown. A debounce that made the menu slow to appear would trade
-- one annoyance for a worse one.
--
-- Used by:
--   Client.GAME.UX.MenuGate

local MenuGateConfig = {}

-- How long the player must be CONTINUOUSLY off the pad before the menu closes. Anything shorter than
-- a step off and back on again is absorbed, which is the whole point.
--
-- Must comfortably exceed the controllers' poll interval (0.2s) or it cannot bite.
MenuGateConfig.ExitGraceSeconds = 0.4

-- The earliest a menu may reopen after it has actually closed. Stops a walk along the edge of a pad
-- from producing an open/close/open burst.
MenuGateConfig.ReopenCooldownSeconds = 0.35

return MenuGateConfig
