-- GiftService.luau
-- Server half of the /gift developer command.
--
--   /gift <username> <PassName>        e.g. "/gift yerboiBanana DoubleMoney"
--   /gift <username> <PassName> off    takes it back again
--
-- IT OWNS NO GRANTING. The pass goes out through PurchaseManager.GiveGamepass, which is the same
-- ForcedGamepasses path a starter pack or a promo uses - so a gifted pass is the same thing as a
-- bought one to every consumer in the game, and PurchaseManager's own BindToUpdate marks it owned
-- for the live session without a rejoin. A second grant path would be a second thing to keep in step.
--
-- ACCESS IS CHECKED HERE, NOT IN THE CONTROLLER. The controller forwards text and nothing else, so
-- firing the remote by hand gets exactly the same answer as typing the command.
--
-- API:
--   GiftService.Start()
--   GiftService.IsAllowed(Player) -> boolean, Reason?
--   GiftService.Gift(Player, TargetName, PassName) -> boolean, ResultOrReason, Extra?

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SharedConfig = Shared:WaitForChild("CONFIG")
local GiftConfig = require(SharedConfig:WaitForChild("Data"):WaitForChild("GiftConfig"))
local MarketInfo = require(SharedConfig:WaitForChild("Commerce"):WaitForChild("MarketInfo"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local ServerFolder = script:FindFirstAncestor("Server") or ServerScriptService
local PurchaseManager = require(ServerFolder:WaitForChild("RIVET"):WaitForChild("Commerce"):WaitForChild("PurchaseManager"))
local GameStore = require(ServerFolder:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("GameStore"))

local GiftService = {}

local IsStarted = false

function GiftService.IsAllowed(Player)
	if GiftConfig.Enabled == false then
		return false, "Disabled"
	end
	if typeof(Player) ~= "Instance" or not Player:IsA("Player") then
		return false, "NoPlayer"
	end

	-- Studio is the case this command exists for. On a live server only the listed ids get in.
	if GiftConfig.StudioAlwaysAllowed and RunService:IsStudio() then
		return true
	end

	local Allowed = GiftConfig.AllowedUserIds
	if type(Allowed) == "table" and table.find(Allowed, Player.UserId) then
		return true
	end

	return false, "NotAllowed"
end

-- Matched case-insensitively, exact first and then by prefix, which is what every Roblox admin
-- command does and what anyone typing a name into chat expects.
--
-- A PREFIX THAT MATCHES TWO PEOPLE IS REFUSED rather than resolved to whichever the roster happens
-- to return first. This hands over paid product permanently; guessing is not acceptable here.
local function ResolvePlayer(Text)
	if type(Text) ~= "string" then
		return nil, "Unknown"
	end

	local Wanted = Text:gsub("%s", ""):lower()
	if Wanted == "" then
		return nil, "Unknown"
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		if Player.Name:lower() == Wanted or Player.DisplayName:lower() == Wanted then
			return Player
		end
	end

	local Match = nil
	for _, Player in ipairs(Players:GetPlayers()) do
		if Player.Name:lower():sub(1, #Wanted) == Wanted then
			if Match then
				return nil, "Ambiguous"
			end
			Match = Player
		end
	end

	return Match, Match and nil or "Unknown"
end

-- Against MarketInfo.Passes, so "/gift someone doublemoney" works and nobody has to remember the
-- casing. Returns the CANONICAL name, which is what ForcedGamepasses is keyed on.
local function ResolvePassName(Text)
	if type(Text) ~= "string" then
		return nil
	end

	local Wanted = Text:gsub("%s", ""):lower()
	if Wanted == "" then
		return nil
	end

	for Name in pairs(MarketInfo.Passes or {}) do
		if Name:lower() == Wanted then
			-- An explicit list narrows what may be gifted; nil means everything.
			local Giftable = GiftConfig.GiftablePasses
			if type(Giftable) == "table" and not table.find(Giftable, Name) then
				return nil
			end

			return Name
		end
	end

	return nil
end

-- Takes a gifted pass back off a player.
--
-- WRITTEN AGAINST ForcedGamepasses DIRECTLY because PurchaseManager has no remove - it only ever
-- adds, in GiveGamepass and in its own join sweep. Removing the key is enough for every future
-- session and for anything that reads the profile.
--
-- IT DOES NOT TAKE THE PASS AWAY FOR THE REST OF THIS SESSION. PurchaseManager caches ownership in
-- memory per player and has no path that un-marks it, so the benefit stays live until they rejoin.
-- Reported in the toast rather than hidden, because a command that says "removed" while the player
-- still has double money is worse than one that explains itself.
--
-- A REAL PURCHASE IS NEVER TOUCHED: only the forced list is edited, so revoking a pass the player
-- actually bought removes nothing and they keep it, correctly.
local function RevokePass(Target, Name)
	local Forced = GameStore.Get(Target, "ForcedGamepasses", 10)
	if type(Forced) ~= "table" then
		return false
	end

	local Index = table.find(Forced, Name)
	if not Index then
		return false
	end

	table.remove(Forced, Index)
	GameStore.Set(Target, "ForcedGamepasses", Forced)
	return true
end

function GiftService.Gift(Player, TargetName, PassName, Revoke)
	local Allowed, Reason = GiftService.IsAllowed(Player)
	if not Allowed then
		return false, Reason or "NotAllowed"
	end

	if type(TargetName) ~= "string" or TargetName == "" or type(PassName) ~= "string" or PassName == "" then
		return false, "Usage"
	end

	local Target, TargetProblem = ResolvePlayer(TargetName)
	if not Target then
		return false, TargetProblem == "Ambiguous" and "Ambiguous" or "UnknownPlayer", TargetName
	end

	local Name = ResolvePassName(PassName)
	if not Name then
		return false, "UnknownPass", PassName
	end

	if Revoke == true then
		if not RevokePass(Target, Name) then
			return false, "NotGifted", Name, Target
		end

		if GiftConfig.LogToOutput then
			print(string.format("[GiftService] %s took %s back from %s", Player.Name, Name, Target.Name))
		end

		return true, Name, Target, true
	end

	-- Reported rather than silently re-granted. GiveGamepass is idempotent, so without this a second
	-- /gift would answer "Gifted" and have done nothing.
	if GiftConfig.ReportAlreadyOwned ~= false then
		local Ok, Owns = pcall(function()
			return PurchaseManager.PlayerOwnsPass(Target, Name) == true
		end)
		if Ok and Owns then
			return false, "AlreadyOwned", Name, Target
		end
	end

	local Granted = pcall(function()
		PurchaseManager.GiveGamepass(Target, Name)
	end)
	if not Granted then
		return false, "GrantFailed", Name, Target
	end

	if GiftConfig.LogToOutput then
		print(string.format("[GiftService] %s gifted %s to %s", Player.Name, Name, Target.Name))
	end

	return true, Name, Target
end

local function Toast(Player, Message, IsGood)
	pcall(function()
		ToastsService:SpawnNotification(
			Message,
			GiftConfig.ToastSeconds or 3,
			IsGood and GiftConfig.ToastColor or GiftConfig.ToastDeniedColor,
			Player)
	end)
end

function GiftService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Debug = Communication:WaitForChild("GAME"):WaitForChild("Debug")
	local Remote = Debug:WaitForChild("Gift", 20)
	if not Remote then
		warn("GiftService: no Gift remote")
		return
	end

	Remote.OnServerEvent:Connect(function(Player, TargetName, PassName, Revoke)
		local Ok, Result, Extra, WasRevoke = GiftService.Gift(Player, TargetName, PassName, Revoke == true)

		if Ok then
			local Target = Extra
			if WasRevoke then
				Toast(Player, string.format(GiftConfig.ToastRevokedMessage or "Took %s back from %s (they keep it until they rejoin)",
					Result, Target.Name), true)
				return
			end

			Toast(Player, string.format(GiftConfig.ToastMessage or "Gifted %s to %s", Result, Target.Name), true)
			-- The recipient is told too. A pass that silently switches on is indistinguishable from a bug.
			if Target ~= Player then
				Toast(Target, string.format(GiftConfig.ToastReceivedMessage or "You were gifted %s!", Result), true)
			end
			return
		end

		local Message
		if Result == "Usage" then
			Message = GiftConfig.ToastUsageMessage
		elseif Result == "UnknownPlayer" then
			Message = string.format(GiftConfig.ToastUnknownPlayerMessage or "No player here called %s", tostring(Extra))
		elseif Result == "Ambiguous" then
			Message = string.format("More than one player matches %s - type more of the name", tostring(Extra))
		elseif Result == "UnknownPass" then
			Message = string.format(GiftConfig.ToastUnknownPassMessage or "No such pass: %s", tostring(Extra))
		elseif Result == "AlreadyOwned" then
			Message = string.format(GiftConfig.ToastAlreadyOwnedMessage or "%s already has %s",
				tostring(TargetName), tostring(Extra))
		elseif Result == "NotGifted" then
			Message = string.format(GiftConfig.ToastNotGiftedMessage or "%s was not gifted %s",
				tostring(TargetName), tostring(Extra))
		elseif Result == "NotAllowed" or Result == "Disabled" then
			Message = GiftConfig.ToastDeniedMessage
		else
			Message = "Could not gift that pass"
		end

		Toast(Player, Message or "Could not gift that pass", false)
	end)
end

return GiftService
