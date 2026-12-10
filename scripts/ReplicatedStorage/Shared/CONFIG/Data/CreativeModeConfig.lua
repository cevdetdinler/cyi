-- CreativeModeConfig.luau
-- Access control and tuning for the /creative developer command.
--
-- /creative <username>        turn creative mode ON for that player
-- /creative <username> off    turn it off again (also: 0, false)
-- /creative                   toggles it on YOURSELF
--
-- While it is on, that player pays for NOTHING: every item cost and every currency cost in the game
-- is waived, so cash is effectively infinite and every material is effectively unlimited.
--
-- WHY IT WAIVES COSTS RATHER THAN GRANTING ANYTHING  (Marc asked for this to be lost on leave)
--   Granting a billion cash and 9,999 of every material would WRITE THOSE NUMBERS INTO THE PROFILE,
--   and a profile is saved. The access would then survive the session, survive the rejoin, and
--   survive any attempt to take it back that the server did not get to run - a crash mid-session
--   would bake it in permanently. It would also put that player's wallet somewhere no real player has
--   ever been, which is the same objection DevModeConfig raises against cash grants.
--
--   Waiving the cost instead means NOTHING IS EVER WRITTEN. The state is one player attribute, the
--   attribute is never saved, and the moment the player leaves it is gone with the Player instance -
--   with no cleanup step that has to succeed, and nothing left behind in their data either way.
--
-- IT ALSO GRANTS THE NUMBERS, so they SHOW (v3.9.64, Marc's call)
--   v3.9.63 only waived costs and left the real balances on screen. Marc asked for the counters to
--   actually read 99,000,000 cash and 9,999 of every resource, still lost on leave - so the amounts
--   below are written into the live profile on activation and rolled back when it ends.
--
--   HOW THAT STAYS SESSION-ONLY, given a profile autosaves every 300 seconds and a crash would
--   otherwise bank it: the player's real Wallet, Inventory and MaterialsUnlocked are parked in the
--   PROFILE first, under PlayerDataTemplate.CreativeBackup. Three things end creative mode and all
--   three restore from that backup - turning it off, leaving, and the server shutting down - and if
--   none of them got to run, the backup is still sitting in the save and the player is rolled back on
--   their NEXT JOIN. There is no crash that can strand somebody in creative mode.
--
--   THE COST WAIVING STAYS ON TOP. Without it 9,999 would tick down as it was spent; with it the
--   counters simply never move, which is what "unlimited" is supposed to look like.
--
--   ANYTHING EARNED WHILE IT IS ON IS ROLLED BACK TOO, because the restore puts back exactly what was
--   parked. That is correct for a sandbox and worth knowing before handing it to somebody mid-run.
--
-- ACCESS - read this before widening anything
--   Three gates, all checked SERVER-SIDE and all re-checked on every single use:
--     1. Enabled                master switch; false refuses everyone, Studio included
--     2. StudioAlwaysAllowed    a Studio playtest is the developer's own session
--     3. AllowedUserIds         the only route in on a live server
--   The client half checks NOTHING - it forwards a chat line, matching /dev and /expand-island, so
--   firing the remote by hand gets exactly the same answer as typing the command.
--
--   THE TARGET DOES NOT NEED TO BE AUTHORISED. That is the entire point of the command: the CALLER
--   must be on the list, the recipient can be anybody in the server.
--
-- ITS OWN ALLOW LIST, NOT /dev's, for the reason GiftConfig gives for keeping its own: this one hands
-- a player unlimited everything, so it is the one command that should be shuttable without dragging
-- the others with it. Seeded with the same ids, so nothing changes until someone diverges them.
--
-- Used by:
--   Server.GAME.Debug.CreativeModeService     the gate, the target lookup and the attribute write
--   Client.GAME.Debug.CreativeModeController  the chat command
--   Server.GAME.Inventory.InventoryService    CanAffordCost / SpendItem / SpendCurrency

local RunService = game:GetService("RunService")

local CreativeModeConfig = {}

-- Master switch. False makes the server refuse every request, including in Studio.
CreativeModeConfig.Enabled = true

-- ACCESS
CreativeModeConfig.StudioAlwaysAllowed = true
CreativeModeConfig.AllowedUserIds = {
	441560575, -- yerboiBanana
	123808660, -- BoxBloxes
	4062263585 -- Vector3
}

-- The attribute carrying the state. Written ONLY by CreativeModeService.SetActive.
--
-- SESSION STATE, NEVER SAVED. Nothing writes it to a profile, so it starts OFF on every join for
-- everyone, and it dies with the Player instance when they leave. That is what makes "they lose it
-- when they leave" true by construction rather than by a cleanup step that has to run.
CreativeModeConfig.AttributeName = "CreativeMode"

-- THE COMMAND
-- These must match TextChatService.CreativeModeCommand, which is an AUTHORED instance rather than one
-- built at runtime. Changing an alias here does not move the instance; change both.
CreativeModeConfig.PrimaryAlias = "/creative"
CreativeModeConfig.SecondaryAlias = "/creativemode"

-- A rate limit, not a safety interlock: the toggle is idempotent, so this only stops a held key
-- firing the remote hundreds of times a second.
CreativeModeConfig.DebounceSeconds = 0.5

-- WHAT GETS HANDED OVER
--
-- The profile key holding the parked real values. Empty table means creative mode is off.
CreativeModeConfig.BackupKey = "CreativeBackup"

-- Per currency. Only the ones named here are touched, so RollCurrency keeps its real value unless
-- somebody adds it.
--
-- GEMS ADDED (v3.9.237, Marc: "make the creative command also give unlimited gems"). Gem spends were
-- already waived by SpendCurrency, but the counter showed the real balance - usually 0 - so the
-- enchant shop looked unaffordable. The whole Wallet is parked, so this is rolled back with the cash.
CreativeModeConfig.CurrencyAmounts = {
	Cash = 99000000,
	Gems = 99000000,
}

-- Every item of these ItemCatalog types is set to ResourceAmount. Material is the raw and refined
-- resource line (Logs, Stone, Bamboo, IronBar, Sandstone...); Good is the processed goods and the
-- consumables that plot costs and recipes ask for (Clothing, Pot, MushroomStew, seeds, Fertilizer).
--
-- Potion and Gift are deliberately NOT here: a bag of 9,999 gifts is 9,999 reward rolls waiting to
-- be opened, and metas are not waived by the spend hooks, so they would be real.
CreativeModeConfig.GrantItemTypes = {
	Material = true,
	Good = true,
}
CreativeModeConfig.ResourceAmount = 9999

-- NAMED ITEMS, granted by name rather than by type.
--
-- GrantItemTypes above is deliberately Material and Good only: a bag of 9,999 gifts is 9,999 reward
-- rolls waiting to be opened, and 9,999 of every potion makes testing anything about scarcity
-- impossible. But a handful of specific things ARE worth having on hand, and adding their whole type
-- to get them would undo that reasoning.
--
-- Small amounts on purpose. Enough to try the thing repeatedly, not enough to stop it being a potion.
CreativeModeConfig.GrantItems = {
	-- Turns the 20 nearest nodes gold. Ten is plenty to test placement, the cap interaction with the
	-- Gold Farmer, and what an island looks like with most of it gilded.
	{ Name = "GoldPotion", Amount = 10 },

	-- Doubles every processor for five minutes. The other potion with no ordinary source.
	{ Name = "MagicProcessingPotion", Amount = 10 },
}

-- EVERY ENCHANTMENT, this many copies each (v3.9.237, Marc: "and enchantment books").
--
-- Enchantments are not inventory items - they live in EnchantmentData and are served from
-- EnchantmentService's cache - so they are granted and restored through EnchantmentService.GetData/
-- SetData, and parked in the same backup as the wallet. Copies stack now (AllowDuplicates), so this is
-- a count; 0 or nil turns the grant off. The real set, equipped slots included, comes back on end.
CreativeModeConfig.EnchantmentAmount = 99

-- Everything granted is also marked discovered, or the HUD would hold 9,999 Sandstone behind a row it
-- has never revealed. MaterialsUnlocked is an ARRAY of item names, not a set - see the note on it in
-- PlayerDataTemplate.
CreativeModeConfig.UnlockGrantedMaterials = true

-- FEEDBACK (ToastsService)
CreativeModeConfig.ToastOnMessage = "CREATIVE MODE ON for %s - everything is free"
CreativeModeConfig.ToastOffMessage = "CREATIVE MODE OFF for %s"
CreativeModeConfig.ToastReceivedMessage = "CREATIVE MODE ON - everything is free until you leave"
CreativeModeConfig.ToastRevokedMessage = "Creative mode ended"
CreativeModeConfig.ToastUnknownPlayerMessage = "No player here called %s"
-- Refused rather than risked: overwriting a wallet that could not be read first would destroy the
-- real one with no backup to come back from.
CreativeModeConfig.ToastNotReadyMessage = "Their data is still loading - try again in a moment"
CreativeModeConfig.ToastDeniedMessage = "You can't use that command"
CreativeModeConfig.ToastSeconds = 3
CreativeModeConfig.ToastOnColor = Color3.fromRGB(126, 217, 87)
CreativeModeConfig.ToastOffColor = Color3.fromRGB(255, 206, 76)
CreativeModeConfig.ToastDeniedColor = Color3.fromRGB(255, 75, 78)

-- Printed server-side on every accepted change. A session where somebody was paying for nothing is
-- worth being able to identify afterwards, and this is the only record that it happened.
CreativeModeConfig.LogToOutput = true

-- Whether this player may USE the command. Says nothing about who may RECEIVE it.
--
-- The allow list lives in ReplicatedStorage, matching DevModeConfig and ResetDataConfig. That is not
-- a leak: UserIds are public - they are in the player list - and knowing one buys nothing, because
-- the only thing that ever acts on this answer is the server.
function CreativeModeConfig.IsAuthorized(Player)
	if CreativeModeConfig.Enabled ~= true then
		return false, "Disabled"
	end

	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false, "NoPlayer"
	end

	if CreativeModeConfig.StudioAlwaysAllowed ~= false and RunService:IsStudio() then
		return true
	end

	if type(CreativeModeConfig.AllowedUserIds) == "table"
		and table.find(CreativeModeConfig.AllowedUserIds, Player.UserId) then
		return true
	end

	return false, "NotAllowed"
end

-- Whether costs are waived for this player RIGHT NOW.
--
-- DELIBERATELY DOES NOT RE-CHECK THE RECIPIENT'S AUTHORISATION, which is where this differs from
-- DevModeConfig.IsActive. The recipient is normally NOT on the allow list - that is the whole point -
-- so gating on their authorisation would refuse every grant the command exists to make. The gate that
-- matters is on the CALLER, and it is checked in CreativeModeService before this is ever set.
--
-- A CLIENT CANNOT LIE ITS WAY IN. Attributes replicate server -> client only, so a client setting
-- this on its own Player changes nothing any server-side cost check reads.
function CreativeModeConfig.IsActive(Player)
	if CreativeModeConfig.Enabled ~= true then
		return false
	end

	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false
	end

	return Player:GetAttribute(CreativeModeConfig.AttributeName) == true
end

return CreativeModeConfig
