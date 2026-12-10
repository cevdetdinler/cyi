-- InventoryManager.lua
-- Owns the saved player inventory table and helper operations for generic and meta items.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Communication = ReplicatedStorage:WaitForChild("Communication")
local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerRoot:WaitForChild("RIVET")

local module = {}

local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))

local GameCommunication = Communication:WaitForChild("GAME")
local InventoryFolder = GameCommunication:WaitForChild("Inventory")
local ForceEquip = InventoryFolder:WaitForChild("ForceEquip")

local DefaultParams = {
	IncludeMetas = false,
}

function module.GetAmount(Plr,Item,Params)
	Params = Params or DefaultParams
	local Inventory = GameStore.Get(Plr,"Inventory") or { Generic = {}, Metas = {} }

	if not Params.IncludeMetas then
		return Inventory.Generic[Item] or 0
	else
		local Count = Inventory.Generic[Item] or 0
		for _,Data in pairs(Inventory.Metas) do
			if Data[1] == Item then
				Count +=1
			end
		end
		return Count
	end
end

function module.HasItem(Plr,Item,Count,Params)
	Params = Params or DefaultParams

	if Count < 0 or Count > 999999999999 then return false end


	local Has = module.GetAmount(Plr,Item,Params)
	return Has >= Count
end



function module.GiveItem(Plr,Item,Count,Equip)
	if not Count then Count = 1 end
	local ItemName = typeof(Item) == "string" and Item or Item[1]
	local IsGeneric = typeof(Item) == "string"
	local ForceEquipRequests = {}

	local Data = ItemCatalog.Items[ItemName]


	if not Data then warn("INVALID ITEM",Item,Count) return end
	
	if Data.IsBoost then
		local BoostsFolder = GameCommunication:FindFirstChild("Boosts")
		local ForceUseBoost = BoostsFolder and BoostsFolder:FindFirstChild("ForceUse")
		if ForceUseBoost then
			ForceUseBoost:Fire(Plr,ItemName,Count)
		end
		return
	end
	
	local Inventory = GameStore.Get(Plr,"Inventory") or { Generic = {}, Metas = {} }
	Inventory.Generic = type(Inventory.Generic) == "table" and Inventory.Generic or {}
	Inventory.Metas = type(Inventory.Metas) == "table" and Inventory.Metas or {}

	if IsGeneric then
		if Inventory.Generic[Item] then
			Inventory.Generic[Item] += Count
		else
			Inventory.Generic[Item] = Count
		end

		if Equip then
			table.insert(ForceEquipRequests, {
				Name = Item,
				IsMeta = false,
			})
		end
	
	else
		for i = 1,Count do
			local Hash = 0
			repeat
				Hash += 1
			until not Inventory.Metas[tostring(Hash)]

			Inventory.Metas[tostring(Hash)] = Item
			
			if Equip then
				table.insert(ForceEquipRequests, {
					Name = tostring(Hash),
					IsMeta = true,
				})
			end
		end
	end

	GameStore.Set(Plr,"Inventory",Inventory)

	for _, Request in ipairs(ForceEquipRequests) do
		ForceEquip:FireClient(Plr, Request.Name, Request.IsMeta)
	end
end

function module.NewMeta(Name)
	return {
		[1] = Name,
		[2] = {},
	}
end


function module.RemoveMetaFromHash(Plr,Hash)
	local Inventory = GameStore.Get(Plr,"Inventory") or { Generic = {}, Metas = {} }
	Inventory.Metas[Hash] = nil
	GameStore.Set(Plr,"Inventory",Inventory)
end
function module.ReadMeta(Plr,Hash)
	local Inventory = GameStore.Get(Plr,"Inventory") or { Generic = {}, Metas = {} }
	return Inventory.Metas[tostring(Hash)]
end
function module.RemoveItem(Plr,Item,Count,Params)
	Params = Params or DefaultParams
	local Inventory = GameStore.Get(Plr,"Inventory") or { Generic = {}, Metas = {} }

	if not Params.IncludeMetas then
		if not Inventory.Generic[Item] then
			warn("Invalid generic item","maybe is meta?",debug.traceback())
			return
		end
		Inventory.Generic[Item] -= Count
		if Inventory.Generic[Item] <= 0 then
			Inventory.Generic[Item] = nil
		end
	else
		for i = 1,Count do
			local FoundHash = nil
			for Hash,Data in pairs(Inventory.Metas) do
				if Data[1] == Item then
					FoundHash = Hash
					break
				end
			end

			if FoundHash then
				Inventory.Metas[FoundHash] = nil
			end
		end		
	end


	GameStore.Set(Plr,"Inventory",Inventory)
end

local GiveItemEvent = script:FindFirstChild("GiveItem")
if GiveItemEvent and GiveItemEvent:IsA("BindableEvent") then
	GiveItemEvent.Event:Connect(module.GiveItem)
end

return module
