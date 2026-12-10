-- DevModeConfig.luau
-- Access control and tuning for the /dev developer command.
--
-- /dev is a PRICE OVERRIDE, not a free pass. While it is on, every cash price in the game quotes
-- FlatPrice and every plot quotes FREE - the state the whole economy sat in before v3.8.47 priced
-- it. Nothing else changes: the purchase still runs through the normal service, the normal
-- validation and the normal spend.
--
-- WHY AN OVERRIDE RATHER THAN A CASH GRANT
--   Testing a 250,000 cash tool level by granting 250,000 cash first puts the wallet somewhere no
--   real player would ever be, and everything downstream that reads it - achievements, the
--   leaderboard, the merchant's discount maths - is then testing a fiction. Charging 5 keeps the
--   spend real and the wallet honest, and 5 is the number this game was actually tested at for its
--   first three hundred versions.
--
-- ACCESS - read this before widening anything
--   Three gates, all checked SERVER-SIDE and all re-checked on every single use, not just at the
--   moment of the toggle:
--     1. Enabled                master switch; false refuses everyone, Studio included
--     2. StudioAlwaysAllowed    a Studio playtest is the developer's own session
--     3. AllowedUserIds         the only route in on a live server
--   The client half checks NOTHING. It forwards a chat line and nothing else, matching
--   /expand-island, so firing the remote by hand gets exactly the same answer as typing the
--   command.
--
-- WHY THE STATE IS A PLAYER ATTRIBUTE
--   A price is quoted in two places - the server charges it, the client draws it - and the two have
--   to agree or the shop advertises a price it then refuses to honour. An attribute written by the
--   server replicates to every client for free, so both sides read one value and cannot drift.
--
--   A CLIENT CANNOT LIE ITS WAY IN WITH IT. Attributes replicate server -> client only: a client
--   that sets this attribute on its own Player changes nothing the server can see. The worst an
--   exploiter gets out of it is a price LABEL reading 5 while the server charges the real amount
--   and the purchase fails for being unaffordable.
--
-- IT IS SESSION STATE AND IS NEVER SAVED. Nothing writes it to a profile, so it starts OFF on
-- every join, for everyone, every time. A dev mode that survives a rejoin is a dev mode that ends
-- up on during a live session by accident.
--
-- Used by:
--   Server.GAME.Debug.DevModeService          the toggle, the gate and the attribute write
--   Client.GAME.Debug.DevModeController       the chat command
--   Shared.GAME.World.PlotExpansionUtils      GetPlotCost
--   Shared.GAME.Workers.WorkerUtils           GetHireCost / GetUpgradeCost
--   Shared.CONFIG.Progression.UpgradesConfig  GetCost
--   Shared.CONFIG.World.MerchantConfig        GetDiscountedPrice
--   Shared.CONFIG.World.ToolUpgradeConfig     GetCost
--   Server.GAME.Shop.MysteryShopService, Server.GAME.Boats.BoatService

local RunService = game:GetService("RunService")

local DevModeConfig = {}

-- Master switch. False makes the server refuse every request, including in Studio.
DevModeConfig.Enabled = true

-- ACCESS
-- A Studio playtest is always the developer's own session, so it is allowed by default - that is the
-- case this command exists for. On a live server only these UserIds can run it.
DevModeConfig.StudioAlwaysAllowed = true
DevModeConfig.AllowedUserIds = {
	441560575, -- yerboiBanana
	123808660, -- BoxBloxes
	4062263585 -- Vector3
}

-- THE OVERRIDE ITSELF
-- Every cash price quotes this instead. Plots go free rather than to 5, because a plot cost is a
-- material list as well as cash and the pad, the deposit ledger and the purchase already all handle
-- an empty cost - that is exactly what FreePlotUnlocks does.
DevModeConfig.FlatPrice = 5
DevModeConfig.FreePlots = true

-- The attribute carrying the state. Written ONLY by DevModeService.SetActive.
DevModeConfig.AttributeName = "DevMode"

-- THE COMMAND
-- These must match TextChatService.DevModeCommand, which is an AUTHORED instance rather than one
-- built at runtime. Changing an alias here does not move the instance; change both.
DevModeConfig.PrimaryAlias = "/dev"
DevModeConfig.SecondaryAlias = "/devmode"

-- A toggle is cheap and idempotent, so this only has to stop a held key firing the remote hundreds
-- of times a second - it is a rate limit, not a safety interlock.
DevModeConfig.DebounceSeconds = 0.5

-- FEEDBACK (ToastsService)
DevModeConfig.ToastOnMessage = "DEV MODE ON - everything costs 5, plots are free"
DevModeConfig.ToastOffMessage = "DEV MODE OFF - real prices"
DevModeConfig.ToastDeniedMessage = "You can't use that command"
DevModeConfig.ToastSeconds = 3
DevModeConfig.ToastOnColor = Color3.fromRGB(126, 217, 87)
DevModeConfig.ToastOffColor = Color3.fromRGB(255, 206, 76)
DevModeConfig.ToastDeniedColor = Color3.fromRGB(255, 75, 78)

-- Printed server-side on every accepted toggle. A session where prices were not the real prices is
-- worth being able to identify afterwards, and this is the only record that it happened.
DevModeConfig.LogToOutput = true

-- Whether this player may turn dev mode on at all.
--
-- The allow list lives in ReplicatedStorage, matching ResetDataConfig. That is not a leak: UserIds
-- are public - they are in the player list - and knowing one buys nothing, because the only thing
-- that ever acts on this answer is the server.
function DevModeConfig.IsAuthorized(Player)
	if DevModeConfig.Enabled ~= true then
		return false, "Disabled"
	end

	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false, "NoPlayer"
	end

	if DevModeConfig.StudioAlwaysAllowed ~= false and RunService:IsStudio() then
		return true
	end

	if type(DevModeConfig.AllowedUserIds) == "table" and table.find(DevModeConfig.AllowedUserIds, Player.UserId) then
		return true
	end

	return false, "NotAllowed"
end

-- Whether dev mode is on for this player RIGHT NOW.
--
-- RE-CHECKS AUTHORISATION rather than trusting the attribute on its own. The attribute has exactly
-- one writer and that writer checks the gate, so this is belt and braces - but it means dropping a
-- UserId out of the list above takes effect on their NEXT PRICE, not on their next rejoin, and a
-- flipped Enabled switch puts every price in the server back immediately.
function DevModeConfig.IsActive(Player)
	if not DevModeConfig.IsAuthorized(Player) then
		return false
	end

	return Player:GetAttribute(DevModeConfig.AttributeName) == true
end

-- A cash price as dev mode quotes it. Anything not in dev mode gets its price back untouched.
--
-- NON-NUMERIC PRICES PASS STRAIGHT THROUGH. A boat priced in Robux carries a developer product NAME
-- here rather than a number, and a real-money purchase is not something a chat command gets to
-- discount - so the tonumber check is a guardrail, not a convenience.
--
-- IT NEVER RAISES A PRICE either: a 1 cash seed stays 1 rather than becoming 5.
function DevModeConfig.Price(Player, Amount)
	if not DevModeConfig.IsActive(Player) then
		return Amount
	end

	local Real = tonumber(Amount)
	if not Real then
		return Amount
	end

	return math.min(Real, DevModeConfig.FlatPrice)
end

function DevModeConfig.IsPlotFree(Player)
	return DevModeConfig.FreePlots == true and DevModeConfig.IsActive(Player)
end

return DevModeConfig
