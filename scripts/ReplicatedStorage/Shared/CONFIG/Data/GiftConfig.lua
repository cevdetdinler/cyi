-- GiftConfig.luau
-- Tuning for the /gift developer command.
--
--   /gift <username> <PassName>        e.g. "/gift yerboiBanana DoubleMoney"
--   /gift <username> <PassName> off    takes it back again (also: remove, revoke)
--
-- It hands a named player a gamepass BENEFIT permanently, through the same ForcedGamepasses key
-- PurchaseManager already honours - so the recipient gets exactly what a buyer gets, without the
-- pass appearing in their Roblox inventory.
--
-- REVOKING EDITS ONLY THE FORCED LIST, so a pass the player actually BOUGHT is never touched. It
-- also does not take the benefit away for the rest of that session: PurchaseManager caches
-- ownership in memory and has no path that un-marks it, so it goes on the next rejoin.
--
-- ITS OWN ALLOW LIST, NOT /give's.
--   GiveItemService deliberately reuses SpawnPowerupsService's list, on the grounds that two lists
--   means adding a developer to one and forgetting the other. That argument is right for spawning a
--   crate and wrong here: this command gives away REAL PAID PRODUCT, permanently, to anyone in the
--   server. It is the one debug command that should be shuttable without touching the others -
--   which is the same reasoning ResetDataConfig gives for keeping its own.
--   Seeded with the same two ids, so nothing changes until someone deliberately diverges them.

local GiftConfig = {}

GiftConfig.Enabled = true

-- ACCESS
GiftConfig.StudioAlwaysAllowed = true
GiftConfig.AllowedUserIds = {
	441560575, -- yerboiBanana
	123808660, -- BoxBloxes
	4062263585 -- Vector3
}

-- THE COMMAND ITSELF
-- These must match TextChatService.GiftCommand, which is an AUTHORED instance rather than one built
-- at runtime. Changing an alias here does not move the instance; change both.
GiftConfig.PrimaryAlias = "/gift"
GiftConfig.SecondaryAlias = "/gift-pass"

-- WHICH PASSES MAY BE GIFTED.
--
-- nil means "every pass in MarketInfo.Passes". Replace with a list of names to narrow it - the
-- service checks membership when this is a table, so an unlisted pass is refused as if it did not
-- exist.
GiftConfig.GiftablePasses = nil

-- A player who already owns the pass, or has already been gifted it, is reported rather than
-- silently re-granted: the grant is idempotent, so a second /gift would look like it worked.
GiftConfig.ReportAlreadyOwned = true

-- FEEDBACK (ToastsService)
GiftConfig.ToastMessage = "Gifted %s to %s"        -- %s = pass name, %s = recipient
GiftConfig.ToastRevokedMessage = "Took %s back from %s (they keep it until they rejoin)"
GiftConfig.ToastNotGiftedMessage = "%s was not gifted %s"
GiftConfig.ToastReceivedMessage = "You were gifted %s!"
GiftConfig.ToastUnknownPassMessage = "No such pass: %s"
GiftConfig.ToastUnknownPlayerMessage = "No player here called %s"
GiftConfig.ToastAlreadyOwnedMessage = "%s already has %s"
GiftConfig.ToastUsageMessage = "Usage: /gift <username> <pass>"
GiftConfig.ToastDeniedMessage = "You can't use that command"
GiftConfig.ToastSeconds = 3
GiftConfig.ToastColor = Color3.fromRGB(120, 220, 255)
GiftConfig.ToastDeniedColor = Color3.fromRGB(255, 75, 78)

-- Printed server-side on every accepted gift, matching /reset-data and /spawn-powerups. This one
-- hands over paid product, so being able to explain where it came from matters more here than
-- anywhere else.
GiftConfig.LogToOutput = true

return GiftConfig
