-- SkinConditionVisual.lua
-- Applies or removes condition-based dirt decals across a model.
--
-- API:
--   SkinConditionVisual.Apply(Model, Condition)
--   SkinConditionVisual.Remove(Model)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Storage = ReplicatedStorage:WaitForChild("Storage")
local DirtTemplate = Storage:WaitForChild("SkinDirtTexture")

local DIRT_TAG = "_SkinDirt"

local FACES = {
	Enum.NormalId.Front,
	Enum.NormalId.Back,
	Enum.NormalId.Left,
	Enum.NormalId.Right,
	Enum.NormalId.Top,
	Enum.NormalId.Bottom,
}

local SkinConditionVisual = {}

function SkinConditionVisual.Apply(Model, Condition)
	if not Model or not Condition then
		return
	end
	if Condition == "Perfect" then
		return
	end

	local Transparency = 0.8
	if Condition == "Rusty" then
		Transparency = 0.25
	end

	local TextureId = DirtTemplate.Texture

	for _, Part in ipairs(Model:GetDescendants()) do
		if Part:IsA("BasePart") then
			for _, Face in ipairs(FACES) do
				local Dec = Instance.new("Decal")
				Dec.Name = DIRT_TAG
				Dec.Texture = TextureId
				Dec.Transparency = Transparency
				Dec.Face = Face
				Dec.Parent = Part
			end
		end
	end
end

function SkinConditionVisual.Remove(Model)
	if not Model then
		return
	end
	for _, Desc in ipairs(Model:GetDescendants()) do
		if Desc:IsA("Decal") and Desc.Name == DIRT_TAG then
			Desc:Destroy()
		end
	end
end

return SkinConditionVisual
