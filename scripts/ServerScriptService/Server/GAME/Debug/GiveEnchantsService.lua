-- GiveEnchantsService.luau
-- Server half of the /enchants developer command: gives the caller every enchantment in
-- EnchantmentConfig, for testing. Filling free slots with the first ones, exactly as a real purchase does.
--
-- ACCESS is SpawnPowerupsService's allow list, the same one /give uses - one list for every dev command.
-- It owns no granting: everything goes through EnchantmentService.GrantOwned.
--
-- API:
--   GiveEnchantsService.Start()

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SharedConfig = Shared:WaitForChild("CONFIG")
local EnchantmentConfig = require(SharedConfig:WaitForChild("Content"):WaitForChild("EnchantmentConfig"))
local SpawnPowerupsConfig = require(SharedConfig:WaitForChild("Data"):WaitForChild("SpawnPowerupsConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local GameFolder = script:FindFirstAncestor("GAME")
local SpawnPowerupsService = require(GameFolder:WaitForChild("Debug"):WaitForChild("SpawnPowerupsService"))

local GiveEnchantsService = {}

local IsStarted = false

local function Toast(Player, Message, Ok)
	pcall(function()
		ToastsService:SpawnNotification(
			Message,
			SpawnPowerupsConfig.ToastSeconds or 3,
			Ok and SpawnPowerupsConfig.ToastColor or SpawnPowerupsConfig.ToastDeniedColor,
			Player)
	end)
end

function GiveEnchantsService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Debug = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Debug")
	local Remote = Debug:WaitForChild("GiveEnchants", 20)
	if not Remote then
		warn("GiveEnchantsService: no GiveEnchants remote")
		return
	end

	Remote.OnServerEvent:Connect(function(Player)
		local Allowed = SpawnPowerupsService.IsAllowed(Player)
		if not Allowed then
			Toast(Player, "You can't use that command", false)
			return
		end

		local Module = GameFolder:FindFirstChild("Shop") and GameFolder.Shop:FindFirstChild("EnchantmentService")
		local Service = Module and require(Module)
		if not Service or not Service.GrantOwned then
			Toast(Player, "Enchantments are unavailable", false)
			return
		end

		local Given = 0
		for _, Entry in ipairs(EnchantmentConfig.List) do
			if Service.GrantOwned(Player, Entry.Id) then
				Given += 1
			end
		end
		Toast(Player, "Gave all " .. Given .. " enchantments", Given > 0)
	end)
end

return GiveEnchantsService
