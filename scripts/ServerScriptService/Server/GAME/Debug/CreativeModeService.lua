-- CreativeModeService.luau
-- Server half of the /creative developer command.
--
-- Turns creative mode on for a NAMED PLAYER, and off again. While it is on, InventoryService waives
-- every item and currency cost for them - see Shared.CONFIG.Data.CreativeModeConfig for why it waives
-- costs rather than granting anything.
--
-- API:
--   CreativeModeService.Start()
--   CreativeModeService.IsAllowed(Player) -> boolean, Reason?
--   CreativeModeService.SetActive(Caller, Target, Active) -> boolean, ResultOrReason
--   CreativeModeService.Handle(Caller, Argument?) -> boolean, ResultOrReason
--
-- IT OWNS NO COSTS. The only thing it writes is one attribute on one player; InventoryService reads
-- that attribute at the moment a cost is checked or paid. So nothing has to be registered here.
--
-- ACCESS IS CHECKED HERE, not in the controller, matching DevModeService and SpawnPowerupsService:
-- the client half only forwards a chat line, so firing the remote by hand gets the same answer.
--
-- THE ATTRIBUTE HAS EXACTLY ONE WRITER, and it is SetActive below. That is what makes the gate
-- meaningful: there is no second path that could set it without passing IsAllowed first.
--
-- THE CALLER IS GATED, THE TARGET IS NOT. Marc asked for a command that hands OTHER people unlimited
-- everything, so requiring the recipient to be on the allow list would refuse every use it exists
-- for. The recipient can be anybody in the server; the caller cannot.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerRoot:WaitForChild("RIVET")

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local CreativeModeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Data"):WaitForChild("CreativeModeConfig"))

local CreativeModeService = {}

local IsStarted = false
local LastUse = {}

-- EnchantmentService, resolved LAZILY like GiveEnchantsService does: it reaches into inventory and
-- upgrades, and a top-level require from a Debug service is not worth a load-order question.
local function GetEnchantments()
	local Module = script.Parent.Parent:FindFirstChild("Shop")
		and script.Parent.Parent.Shop:FindFirstChild("EnchantmentService")
	local Ok, Service = pcall(function()
		return Module and require(Module)
	end)
	return Ok and type(Service) == "table" and Service.GetData and Service.SetData and Service or nil
end

local function EnchantmentGrantOn()
	return (tonumber(CreativeModeConfig.EnchantmentAmount) or 0) > 0
end

-- PetService, lazily for the same reason (v3.9.384, Marc: "can you make /creative give every single pet
-- as well").
local function GetPets()
	local Folder = script.Parent.Parent:FindFirstChild("Pets")
	local Module = Folder and Folder:FindFirstChild("PetService")
	local Ok, Service = pcall(function()
		return Module and require(Module)
	end)
	return Ok and type(Service) == "table" and Service.GetData and Service.SetData and Service.GrantOneOfEach and Service or nil
end

-- DecorationService, lazily too (v3.9.463). Decorations cost Gems, which creative mode hands out, so
-- without parking them a free shopping spree outlived creative mode. Since v3.9.486 creative mode also GIVES
-- every decoration (GrantEach), which the same parking takes back.
local function GetDecorations()
	local Folder = script.Parent.Parent:FindFirstChild("World")
	local Module = Folder and Folder:FindFirstChild("DecorationService")
	local Ok, Service = pcall(function()
		return Module and require(Module)
	end)
	return Ok and type(Service) == "table" and Service.GetData and Service.SetData and Service or nil
end

-- ---------------------------------------------------------------------------------------------
-- Parking and restoring the real values
-- ---------------------------------------------------------------------------------------------

-- True if this player is mid-creative, by the PERSISTENT record rather than the attribute.
--
-- The attribute is what the cost hooks read because it is free to check; the BACKUP is what says
-- whether real values are currently parked, and it is the one that survives a crash. They agree in
-- every normal case - this exists for the abnormal one.
local function HasBackup(Player)
	local Backup = GameStore.Get(Player, CreativeModeConfig.BackupKey, 10)
	return type(Backup) == "table" and next(Backup) ~= nil, Backup
end

-- Everything creative mode overwrites, copied out before it does. GameStore.Get already deep-copies,
-- so these are snapshots rather than live references.
local function ParkRealValues(Player)
	local Backup = {
		Wallet = GameStore.Get(Player, "Wallet", 10),
		Inventory = GameStore.Get(Player, "Inventory", 10),
		MaterialsUnlocked = GameStore.Get(Player, "MaterialsUnlocked", 10),
	}

	-- Refused rather than parked if the profile is not readable. Writing 99M over a wallet we could
	-- not read first would destroy the real one with no way back - the one outcome this whole design
	-- exists to prevent.
	if type(Backup.Wallet) ~= "table" or type(Backup.Inventory) ~= "table" then
		return false
	end

	-- ENCHANTMENTS [v3.9.237], read from EnchantmentService's cache - the live truth - rather than the
	-- store. Refused like the wallet if they cannot be read: granting over a set we never saved would
	-- lose the real one on restore.
	if EnchantmentGrantOn() then
		local Enchantments = GetEnchantments()
		Backup.Enchantments = Enchantments and Enchantments.GetData(Player)
		if type(Backup.Enchantments) ~= "table" then
			return false
		end
	end

	-- PETS [v3.9.384]. NOT a refusal like the wallet when they cannot be read (the pet save loads on its
	-- own and may simply not be ready): no Pets in the backup means no pets are granted and none are
	-- restored, so the real set is never at risk.
	local Pets = GetPets()
	local PetData = Pets and Pets.GetData(Player)
	if type(PetData) == "table" then
		Backup.Pets = PetData
	end

	-- DECORATIONS [v3.9.463], the same not-a-refusal rule as pets: unread means nothing is restored.
	local Decorations = GetDecorations()
	local DecorData = Decorations and Decorations.GetData(Player)
	if type(DecorData) == "table" then
		Backup.Decorations = DecorData
	end

	GameStore.Set(Player, CreativeModeConfig.BackupKey, Backup)
	return true
end

local function ApplyCreativeValues(Player)
	local Wallet = GameStore.Get(Player, "Wallet", 10) or {}
	for Name, Amount in pairs(CreativeModeConfig.CurrencyAmounts or {}) do
		Wallet[Name] = tonumber(Amount) or 0
	end
	GameStore.Set(Player, "Wallet", Wallet)

	local Inventory = GameStore.Get(Player, "Inventory", 10) or {}
	Inventory.Generic = type(Inventory.Generic) == "table" and Inventory.Generic or {}
	Inventory.Metas = type(Inventory.Metas) == "table" and Inventory.Metas or {}

	local Unlocked = GameStore.Get(Player, "MaterialsUnlocked", 10)
	Unlocked = type(Unlocked) == "table" and Unlocked or {}
	local AlreadyUnlocked = {}
	for _, Name in ipairs(Unlocked) do
		AlreadyUnlocked[Name] = true
	end

	local Amount = math.max(1, math.floor(tonumber(CreativeModeConfig.ResourceAmount) or 9999))
	local Types = CreativeModeConfig.GrantItemTypes or {}

	for Name, Definition in pairs(ItemCatalog.Items) do
		if Types[Definition.ItemType] then
			-- CLAMPED TO THE ITEM'S OWN CAP where it has one. This writes the inventory directly rather
			-- than through InventoryService.GrantItem, so nothing else is enforcing MaxAmount here, and
			-- a stack above its authored cap is a state no normal play can reach.
			local Cap = tonumber(Definition.MaxAmount)
			Inventory.Generic[Name] = Cap and math.min(Amount, Cap) or Amount

			-- Or the HUD holds 9,999 Sandstone behind a row it has never revealed.
			if CreativeModeConfig.UnlockGrantedMaterials ~= false and not AlreadyUnlocked[Name] then
				AlreadyUnlocked[Name] = true
				table.insert(Unlocked, Name)
			end
		end
	end

	-- NAMED ITEMS on top of the types above.
	--
	-- Potions and gifts are excluded by type on purpose, but a few specific ones are worth having to
	-- hand for testing - see the note on GrantItems.
	--
	-- NOT ADDED TO MaterialsUnlocked, unlike the type grants above. That list drives the HUD's material
	-- row, and it is a list of MATERIALS - putting a potion in it hands that row a name it has no cell
	-- for. The type grants can do it safely because everything they touch really is a material or a
	-- good; a potion lives in the inventory menu and needs no unlocking at all.
	for _, Entry in ipairs(CreativeModeConfig.GrantItems or {}) do
		local Definition = Entry.Name and ItemCatalog.Items[Entry.Name]
		if Definition then
			local Wanted = math.max(1, math.floor(tonumber(Entry.Amount) or 1))
			local Cap = tonumber(Definition.MaxAmount)

			-- MAX, not overwrite: creative mode should not take away potions the player already had, and
			-- the backup restores whatever they held before anyway.
			local Have = tonumber(Inventory.Generic[Entry.Name]) or 0
			local Give = math.max(Have, Wanted)
			Inventory.Generic[Entry.Name] = Cap and math.min(Give, Cap) or Give
		elseif Entry.Name then
			warn(string.format("CreativeModeService: GrantItems names %q, which is not in the catalogue",
				tostring(Entry.Name)))
		end
	end

	GameStore.Set(Player, "Inventory", Inventory)
	GameStore.Set(Player, "MaterialsUnlocked", Unlocked)

	-- EVERY ENCHANTMENT, EnchantmentAmount copies each [v3.9.237]. MAX, not overwrite, like GrantItems.
	-- Equipped and Slots are kept as they are: the player chooses what to wear, and Cash slots are free
	-- to buy while this is on anyway.
	local Enchantments = EnchantmentGrantOn() and GetEnchantments()
	if Enchantments then
		local Data = Enchantments.GetData(Player)
		local EnchantmentConfig = require(Shared.CONFIG.Content.EnchantmentConfig)
		if Data then
			local Copies = math.floor(tonumber(CreativeModeConfig.EnchantmentAmount) or 0)
			for _, Entry in ipairs(EnchantmentConfig.List or {}) do
				Data.Owned[Entry.Id] = math.max(tonumber(Data.Owned[Entry.Id]) or 0, Copies)
			end
			Enchantments.SetData(Player, Data)
		end
	end

	-- EVERY PET, one each [v3.9.384] - only when the real pets were parked first (see ParkRealValues).
	local _, Parked = HasBackup(Player)
	local Pets = GetPets()
	if Pets and type(Parked) == "table" and type(Parked.Pets) == "table" then
		Pets.GrantOneOfEach(Player)
	end

	-- EVERY DECORATION [v3.9.486, Marc: "make the \"/creative\" command give every single decoration"] -
	-- DecorationConfig.CreativeAmount of each, and the same rule as pets: only when the real set was parked
	-- first, so ending creative mode puts back exactly what the player had.
	local Decorations = GetDecorations()
	if Decorations and Decorations.GrantEach and type(Parked) == "table" and type(Parked.Decorations) == "table" then
		local DecorationConfig = require(Shared.CONFIG.World.DecorationConfig)
		Decorations.GrantEach(Player, DecorationConfig.CreativeAmount or 25)
	end
end

-- Puts back exactly what was parked, then clears the backup so nothing rolls back twice.
--
-- The backup is cleared LAST. If the server dies between the restores and the clear, the next join
-- restores the same values again over themselves, which is harmless; clearing first and dying would
-- lose them.
local function RestoreRealValues(Player, Backup)
	if type(Backup) ~= "table" then
		return false
	end

	if type(Backup.Wallet) == "table" then
		GameStore.Set(Player, "Wallet", Backup.Wallet)
	end
	if type(Backup.Inventory) == "table" then
		GameStore.Set(Player, "Inventory", Backup.Inventory)
	end
	if type(Backup.MaterialsUnlocked) == "table" then
		GameStore.Set(Player, "MaterialsUnlocked", Backup.MaterialsUnlocked)
	end
	-- Only when the backup HAS one: a backup parked before v3.9.237 never granted enchantments, so there
	-- is nothing to take back, and restoring a missing field would wipe the real set.
	if type(Backup.Enchantments) == "table" then
		local Enchantments = GetEnchantments()
		if Enchantments then
			Enchantments.SetData(Player, Backup.Enchantments)
		end
	end
	-- Same rule for pets: only a backup that parked them restores them.
	if type(Backup.Pets) == "table" then
		local Pets = GetPets()
		if Pets then
			Pets.SetData(Player, Backup.Pets)
		end
	end
	-- And decorations: what was bought and placed in creative mode comes off, the real set goes back.
	if type(Backup.Decorations) == "table" then
		local Decorations = GetDecorations()
		if Decorations then
			Decorations.SetData(Player, Backup.Decorations)
		end
	end

	GameStore.Set(Player, CreativeModeConfig.BackupKey, {})
	Player:SetAttribute(CreativeModeConfig.AttributeName, nil)
	return true
end

-- Ends creative mode for a player without needing a caller. Used by leaving, by shutdown, and by the
-- rollback on join.
local function EndFor(Player, Why)
	local Active, Backup = HasBackup(Player)
	if not Active then
		Player:SetAttribute(CreativeModeConfig.AttributeName, nil)
		return false
	end

	RestoreRealValues(Player, Backup)

	if CreativeModeConfig.LogToOutput then
		print(string.format("CreativeModeService: restored %s (%d) - %s",
			Player.Name, Player.UserId, tostring(Why)))
	end

	return true
end

function CreativeModeService.IsAllowed(Player)
	return CreativeModeConfig.IsAuthorized(Player)
end

-- Case-insensitive, and matches a DisplayName as well as a Name.
--
-- Both, because the name a developer reads off the screen is the DISPLAY name while the name the
-- command is documented with is the account name, and typing the one you can see should work. An
-- exact Name match wins over a DisplayName match so a player cannot be shadowed by someone else's
-- display name.
local function FindPlayer(Query)
	if type(Query) ~= "string" or Query == "" then
		return nil
	end

	local Wanted = Query:lower()

	for _, Player in ipairs(Players:GetPlayers()) do
		if Player.Name:lower() == Wanted then
			return Player
		end
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		if Player.DisplayName:lower() == Wanted then
			return Player
		end
	end

	return nil
end

-- The one place the attribute is ever written.
--
-- Re-gated even when TURNING OFF, matching DevModeService: refusing an unauthorised caller in both
-- directions keeps the rule "nothing outside the allow list moves this attribute" true without a
-- carve-out, which is a much easier rule to be sure of.
function CreativeModeService.SetActive(Caller, Target, Active)
	local Allowed, Reason = CreativeModeService.IsAllowed(Caller)
	if not Allowed then
		ToastsService:SpawnNotification(CreativeModeConfig.ToastDeniedMessage,
			CreativeModeConfig.ToastSeconds, CreativeModeConfig.ToastDeniedColor, Caller)
		return false, Reason
	end

	if typeof(Target) ~= "Instance" or not Target:IsA("Player") then
		return false, "NoTarget"
	end

	Active = Active == true

	-- IDEMPOTENT IN BOTH DIRECTIONS, and it has to be. Turning it on twice would park the ALREADY
	-- CREATIVE wallet as the backup, and the player's real values would be gone for good.
	local AlreadyActive, ExistingBackup = HasBackup(Target)

	if Active then
		if AlreadyActive then
			-- Re-asserted rather than ignored: the values are re-applied in case anything has since
			-- eaten into them, and the attribute is put back if it went missing.
			ApplyCreativeValues(Target)
			Target:SetAttribute(CreativeModeConfig.AttributeName, true)
		else
			if not ParkRealValues(Target) then
				ToastsService:SpawnNotification(CreativeModeConfig.ToastNotReadyMessage,
					CreativeModeConfig.ToastSeconds, CreativeModeConfig.ToastDeniedColor, Caller)
				return false, "DataNotReady"
			end

			ApplyCreativeValues(Target)
			Target:SetAttribute(CreativeModeConfig.AttributeName, true)
		end
	else
		if AlreadyActive then
			RestoreRealValues(Target, ExistingBackup)
		else
			Target:SetAttribute(CreativeModeConfig.AttributeName, nil)
		end
	end

	-- The caller is told who it landed on, since they named somebody who may be across the map.
	ToastsService:SpawnNotification(
		string.format(Active and CreativeModeConfig.ToastOnMessage or CreativeModeConfig.ToastOffMessage,
			Target.Name),
		CreativeModeConfig.ToastSeconds,
		Active and CreativeModeConfig.ToastOnColor or CreativeModeConfig.ToastOffColor,
		Caller)

	-- And so is the recipient, unless they ARE the caller - one toast is enough for /creative on self.
	if Target ~= Caller then
		ToastsService:SpawnNotification(
			Active and CreativeModeConfig.ToastReceivedMessage or CreativeModeConfig.ToastRevokedMessage,
			CreativeModeConfig.ToastSeconds,
			Active and CreativeModeConfig.ToastOnColor or CreativeModeConfig.ToastOffColor,
			Target)
	end

	if CreativeModeConfig.LogToOutput then
		print(string.format("CreativeModeService: %s (%d) turned creative mode %s for %s (%d)",
			Caller.Name, Caller.UserId, Active and "ON" or "OFF", Target.Name, Target.UserId))
	end

	return true, Active
end

-- Argument handling:
--   (none)              toggle on the CALLER
--   <username>          turn ON for that player
--   <username> off      turn OFF for that player (also 0, false)
--   <username> on       turn ON explicitly (also 1, true)
--
-- An explicit on/off exists for the same reason /dev has one: a toggle is ambiguous the moment you
-- are not sure which state someone is in, and with a command that targets OTHER people you usually
-- are not sure.
function CreativeModeService.Handle(Caller, Argument)
	local Allowed, Reason = CreativeModeService.IsAllowed(Caller)
	if not Allowed then
		ToastsService:SpawnNotification(CreativeModeConfig.ToastDeniedMessage,
			CreativeModeConfig.ToastSeconds, CreativeModeConfig.ToastDeniedColor, Caller)
		return false, Reason
	end

	-- Rate limit only. Setting an attribute is idempotent, so this is here to stop a held key firing
	-- the remote hundreds of times a second, not to protect any state.
	local Now = os.clock()
	local Last = LastUse[Caller]
	if Last and Now - Last < (tonumber(CreativeModeConfig.DebounceSeconds) or 0) then
		return false, "Debounced"
	end
	LastUse[Caller] = Now

	Argument = type(Argument) == "string" and Argument:match("^%s*(.-)%s*$") or ""

	-- No argument: toggle on yourself, so the command is still useful solo.
	if Argument == "" then
		return CreativeModeService.SetActive(Caller, Caller,
			not CreativeModeConfig.IsActive(Caller))
	end

	local Name, State = Argument:match("^(%S+)%s+(%S+)$")
	if not Name then
		Name = Argument:match("^(%S+)$")
	end

	local Target = FindPlayer(Name)
	if not Target then
		ToastsService:SpawnNotification(
			string.format(CreativeModeConfig.ToastUnknownPlayerMessage, tostring(Name)),
			CreativeModeConfig.ToastSeconds, CreativeModeConfig.ToastDeniedColor, Caller)
		return false, "NoSuchPlayer"
	end

	local Active
	if State then
		State = State:lower()
		if State == "off" or State == "0" or State == "false" then
			Active = false
		elseif State == "on" or State == "1" or State == "true" then
			Active = true
		else
			Active = not CreativeModeConfig.IsActive(Target)
		end
	else
		-- A bare username turns it ON rather than toggling. Naming somebody is a deliberate act and
		-- almost always means "give it to them"; toggling would silently REVOKE it from a player who
		-- already had it, which is the opposite of what was typed.
		Active = true
	end

	return CreativeModeService.SetActive(Caller, Target, Active)
end

function CreativeModeService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Remote = Communication:WaitForChild("GAME"):WaitForChild("Debug"):WaitForChild("CreativeMode")

	Remote.OnServerEvent:Connect(function(Player, Argument)
		-- The argument is the only thing the client sends and it is a hint, not a permission: an
		-- unauthorised caller naming somebody is refused by Handle exactly as an empty one is.
		if Argument ~= nil and type(Argument) ~= "string" then
			Argument = nil
		end

		local Ok, Result = CreativeModeService.Handle(Player, Argument)
		if not Ok and Result ~= "Debounced" then
			warn(string.format("CreativeModeService: refused for %s (%s)", Player.Name, tostring(Result)))
		end
	end)

	-- ROLLED BACK ON JOIN. This is the crash safety net, and the reason the backup lives in the
	-- profile rather than in memory.
	--
	-- Creative mode writes real numbers into a profile that autosaves every 300 seconds, so a server
	-- that dies mid-session banks them. Nothing in that server got to run its restore - but the backup
	-- was saved alongside, so the next session finds it and puts the player back. A crash cannot
	-- strand anybody in creative mode; the worst case is that they arrive rich and are corrected a
	-- moment later, once their profile has loaded.
	local function RollbackOnJoin(Player)
		-- Cleared immediately, before the profile is even read: the attribute is session state and
		-- must never be inherited, whatever the backup turns out to say.
		Player:SetAttribute(CreativeModeConfig.AttributeName, nil)

		task.spawn(function()
			local Active, Backup = HasBackup(Player)
			if Active and Player.Parent then
				RestoreRealValues(Player, Backup)
				warn(string.format("CreativeModeService: %s (%d) joined still parked in creative mode - "
					.. "rolled back to their real wallet and inventory", Player.Name, Player.UserId))
			end
		end)
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		RollbackOnJoin(Player)
	end
	Players.PlayerAdded:Connect(RollbackOnJoin)

	-- RESTORED ON LEAVE, which is the normal path and the one Marc asked for.
	--
	-- Ordering against PlayerDataService's own PlayerRemoving handler is deliberately NOT relied on.
	-- If this wins the race the real values are saved and the backup is empty; if it loses, the
	-- creative values save and the join rollback above corrects them. Both paths end in the same
	-- place, which is why no ordering had to be arranged.
	Players.PlayerRemoving:Connect(function(Player)
		LastUse[Player] = nil
		pcall(EndFor, Player, "left the game")
	end)

	-- AND ON SHUTDOWN. A soft shutdown or a normal restart is not a crash, so there is no reason to
	-- make anybody wait for their next join to be put back.
	game:BindToClose(function()
		for _, Player in ipairs(Players:GetPlayers()) do
			pcall(EndFor, Player, "server shutting down")
		end
	end)

	if CreativeModeConfig.Enabled and CreativeModeConfig.LogToOutput and not RunService:IsStudio() then
		print(string.format("CreativeModeService: live server, %d authorised UserId(s)",
			#(CreativeModeConfig.AllowedUserIds or {})))
	end
end

return CreativeModeService
