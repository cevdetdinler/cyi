-- ToolInventorySync.lua
-- Mirrors saved inventory entries into Backpack and Character tools.
-- Missing Storage.Tools templates materialize as generated placeholder Tools
-- with a 1x1x1 Handle so inventory items are still equippable.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local ServerScriptService = game:GetService("ServerScriptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ServerRoot = script:FindFirstAncestor("Server") or ServerScriptService
local RivetFolder = ServerRoot:WaitForChild("RIVET")

local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local GameStore = require(RivetFolder:WaitForChild("Data"):WaitForChild("GameStore"))

local ToolInventorySync = {}

local PlaceholderToolSize = Vector3.new(1, 1, 1)

local function ToJson(Value)
	local Ok, Result = pcall(HttpService.JSONEncode, HttpService, Value or {})
	return Ok and Result or "{}"
end

local function GenericKey(ItemName)
	return "G:" .. tostring(ItemName)
end

local function MetaKey(MetaId)
	return "M:" .. tostring(MetaId)
end

local function GetToolsFolder()
	local Storage = ReplicatedStorage:FindFirstChild("Storage")
	if not Storage then
		return nil
	end

	return Storage:FindFirstChild("Tools")
end

local function GetToolTemplate(ItemName)
	local ToolsFolder = GetToolsFolder()
	local Template = ToolsFolder and ToolsFolder:FindFirstChild(ItemName)
	if Template and Template:IsA("Tool") then
		return Template
	end

	return nil
end

local function CreatePlaceholderHandle()
	local Handle = Instance.new("Part")
	Handle.Name = "Handle"
	Handle.Size = PlaceholderToolSize
	Handle.Color = Color3.fromRGB(160, 170, 185)
	Handle.Material = Enum.Material.SmoothPlastic
	Handle.CanCollide = false
	Handle.CanTouch = false
	Handle.CanQuery = false
	Handle.Massless = true
	return Handle
end

local function EnsurePlaceholderHandle(Tool)
	if Tool:FindFirstChild("Handle") then
		return
	end

	Tool.RequiresHandle = true
	Tool:SetAttribute("GeneratedPlaceholderTool", true)
	local Handle = CreatePlaceholderHandle()
	Handle.Parent = Tool
end

local function CreatePlaceholderTool(ItemName)
	local Tool = Instance.new("Tool")
	Tool.Name = ItemName
	Tool:SetAttribute("GeneratedPlaceholderTool", true)
	EnsurePlaceholderHandle(Tool)
	return Tool
end

local function CollectPlayerTools(Player)
	local Results = {}

	local function Scan(Container)
		if not Container then
			return
		end
		for _, Child in ipairs(Container:GetChildren()) do
			if Child:IsA("Tool") then
				table.insert(Results, Child)
			end
		end
	end

	Scan(Player:FindFirstChild("Backpack"))
	Scan(Player.Character)

	return Results
end

local function FindToolByKey(Player, InventoryKey)
	for _, Tool in ipairs(CollectPlayerTools(Player)) do
		if Tool:IsA("Tool") and Tool:GetAttribute("InvKey") == InventoryKey then
			return Tool
		end
	end

	return nil
end

local function BuildTool(ItemName, InventoryKey)
	local Template = GetToolTemplate(ItemName)
	local Tool = nil
	if Template then
		Tool = Template:Clone()
	else
		Tool = CreatePlaceholderTool(ItemName)
	end

	local ItemDefinition = ItemCatalog.Items[ItemName]
	Tool.Name = ItemName
	if Template then
		Tool.RequiresHandle = Template.RequiresHandle
	else
		Tool.RequiresHandle = true
	end
	Tool.CanBeDropped = false
	Tool:SetAttribute("InvKey", InventoryKey)
	if ItemDefinition and type(ItemDefinition.Icon) == "string" then
		Tool.TextureId = ItemDefinition.Icon
	end
	return Tool
end

local function UpsertGeneric(Player, ItemName, Count)
	if Count <= 0 then
		return nil
	end

	local InventoryKey = GenericKey(ItemName)
	local Tool = FindToolByKey(Player, InventoryKey)
	if not Tool then
		Tool = BuildTool(ItemName, InventoryKey)
		Tool.Parent = Player:FindFirstChild("Backpack") or Player
	end

	Tool.Name = ItemName
	Tool:SetAttribute("IsMeta", false)
	Tool:SetAttribute("ItemName", ItemName)
	Tool:SetAttribute("Count", Count)
	if not GetToolTemplate(ItemName) then
		EnsurePlaceholderHandle(Tool)
	end
	return Tool
end

local function UpsertMeta(Player, MetaId, ItemName, MetaData)
	local InventoryKey = MetaKey(MetaId)
	local Tool = FindToolByKey(Player, InventoryKey)
	if not Tool then
		Tool = BuildTool(ItemName, InventoryKey)
		Tool.Parent = Player:FindFirstChild("Backpack") or Player
	end

	Tool.Name = ItemName
	Tool:SetAttribute("IsMeta", true)
	Tool:SetAttribute("MetaId", tostring(MetaId))
	Tool:SetAttribute("ItemName", ItemName)
	Tool:SetAttribute("MetaJSON", ToJson(MetaData or {}))
	Tool:SetAttribute("Count", 1)
	if not GetToolTemplate(ItemName) then
		EnsurePlaceholderHandle(Tool)
	end
	return Tool
end

local function ShouldKeepTool(Tool, DesiredKeys)
	local InventoryKey = Tool:GetAttribute("InvKey")
	return InventoryKey ~= nil and DesiredKeys[InventoryKey] == true
end

function ToolInventorySync.SyncInventory(Player)
	local Inventory = GameStore.Get(Player, "Inventory") or {
		Generic = {},
		Metas = {},
	}

	Inventory.Generic = Inventory.Generic or {}
	Inventory.Metas = Inventory.Metas or {}

	local DesiredKeys = {}

	for ItemName, Count in pairs(Inventory.Generic) do
		if type(Count) == "number" and Count > 0 and ItemCatalog.Items[ItemName] then
			local Tool = UpsertGeneric(Player, ItemName, Count)
			if Tool then
				DesiredKeys[Tool:GetAttribute("InvKey")] = true
			end
		end
	end

	for MetaId, Payload in pairs(Inventory.Metas) do
		local ItemName = Payload[1]
		local MetaData = Payload[2] or {}
		if ItemName and ItemCatalog.Items[ItemName] then
			local Tool = UpsertMeta(Player, MetaId, ItemName, MetaData)
			if Tool then
				DesiredKeys[Tool:GetAttribute("InvKey")] = true
			end
		end
	end

	for _, Tool in ipairs(CollectPlayerTools(Player)) do
		if not ShouldKeepTool(Tool, DesiredKeys) then
			Tool:Destroy()
		end
	end
end

function ToolInventorySync.Start()
	local function HookPlayer(Player)
		GameStore.BindToUpdate(Player, "Inventory"):Connect(function()
			ToolInventorySync.SyncInventory(Player)
		end)

		Player.CharacterAdded:Connect(function()
			task.defer(ToolInventorySync.SyncInventory, Player)
		end)

		task.defer(ToolInventorySync.SyncInventory, Player)
	end

	Players.PlayerAdded:Connect(HookPlayer)
	for _, Player in ipairs(Players:GetPlayers()) do
		task.spawn(HookPlayer, Player)
	end
end

return ToolInventorySync
