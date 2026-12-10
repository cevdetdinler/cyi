-- AssetResolver.luau
-- Resolves Studio assets moved into ReplicatedStorage.Assets.RIVET.RollAndUpgrade.
--
-- API:
--   AssetResolver.GetRoot() -> Instance?
--   AssetResolver.GetVfx(Name) -> Instance?
--   AssetResolver.GetRollItemModel(ItemId) -> Model?
--   AssetResolver.GetSurfaceAppearance(ItemId) -> SurfaceAppearance?

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ConfigFolder = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("CONFIG")
local RollAssetConfig = require(ConfigFolder:WaitForChild("Content"):WaitForChild("RollAssetConfig"))
local RollItemCatalogReader = require(script.Parent:WaitForChild("RollItemCatalogReader"))

local AssetResolver = {}

local function FindPath(Parent, Names)
	local Current = Parent
	for _, Name in ipairs(Names) do
		if not Current then
			return nil
		end
		Current = Current:FindFirstChild(Name)
	end

	return Current
end

function AssetResolver.GetRoot()
	return FindPath(ReplicatedStorage, RollAssetConfig.AssetRoot)
end

function AssetResolver.GetVfx(Name)
	if type(Name) ~= "string" or Name == "" then
		return nil
	end

	local Root = AssetResolver.GetRoot()
	local VfxFolder = Root and Root:FindFirstChild(RollAssetConfig.Folders.VFX)
	return VfxFolder and VfxFolder:FindFirstChild(Name) or nil
end

function AssetResolver.GetRollItemModel(ItemId)
	local Item = RollItemCatalogReader.GetItem(ItemId)
	if not Item then
		return nil
	end

	local Root = AssetResolver.GetRoot()
	local ItemsFolder = Root and Root:FindFirstChild(RollAssetConfig.Folders.RollItems)
	local Model = ItemsFolder and ItemsFolder:FindFirstChild(Item.ModelName or Item.Id)

	if Model and Model:IsA("Model") then
		return Model
	end

	return nil
end

function AssetResolver.GetSurfaceAppearance(ItemId)
	local Root = AssetResolver.GetRoot()
	local SurfaceFolder = Root and Root:FindFirstChild(RollAssetConfig.Folders.SurfaceAppearances)
	local Appearance = SurfaceFolder and SurfaceFolder:FindFirstChild(ItemId)

	if Appearance and Appearance:IsA("SurfaceAppearance") then
		return Appearance
	end

	return nil
end

return AssetResolver
