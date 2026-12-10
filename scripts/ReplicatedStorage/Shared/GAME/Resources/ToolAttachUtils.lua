-- ToolAttachUtils.luau
-- Puts a MODEL-style tool in a rig's right hand, at the same frame Roblox welds a real Tool's Handle
-- to. Shared so the player character (ResourceNodeService) and hired workers (WorkerService) arm
-- themselves through one implementation - the grip was drifting the moment there were two copies.
--
-- The frame is RightHand.CFrame * RightGripAttachment.CFrame * ResourceNodeCatalog.ToolGrips[Tool].
-- RightGripAttachment carries a 90 degree pitch on R15, which is why placing a model at RightHand
-- alone comes out rotated. Size comes from ResourceNodeCatalog.ToolScales and is applied BEFORE
-- placement, about the model pivot (the Handle), so scaling never moves the grip point.
--
-- API:
--   ToolAttachUtils.GetToolsFolder()                          -> Folder?
--   ToolAttachUtils.GetToolTemplate(ToolName, Variant?)       -> Instance?
--       Variant is a name SUFFIX ("_Galaxy"); falls back to the plain tool when absent.
--   ToolAttachUtils.GetRightHand(Character)                   -> BasePart?
--   ToolAttachUtils.AttachModelTool(Model, Character, ToolName) -> boolean
--       Destroys the model and returns false if the rig is not assembled yet, so callers never
--       record a tool that was not actually equipped.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))

local ToolAttachUtils = {}

function ToolAttachUtils.GetToolsFolder()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	return GameAssets and GameAssets:FindFirstChild(ResourceNodeCatalog.Settings.ToolsFolderName)
end

function ToolAttachUtils.GetToolTemplate(ToolName, Variant)
	if type(ToolName) ~= "string" or ToolName == "" then
		return nil
	end

	local ToolsFolder = ToolAttachUtils.GetToolsFolder()
	if not ToolsFolder then
		return nil
	end

	-- A VARIANT IS A SUFFIX ON THE SAME NAME, in the same folder - "Axe" and "Axe_Galaxy" sit side by
	-- side. Everything downstream still works off the base ToolName, so grips, scales and animations
	-- need no entry of their own for a variant and cannot fall out of step with one.
	--
	-- Falls back to the plain tool when the variant is missing, so a half-added skin shows the ordinary
	-- axe rather than leaving the player empty-handed.
	if type(Variant) == "string" and Variant ~= "" then
		local Skinned = ToolsFolder:FindFirstChild(ToolName .. Variant)
		if Skinned then
			return Skinned
		end
	end

	return ToolsFolder:FindFirstChild(ToolName) or nil
end

function ToolAttachUtils.GetRightHand(Character)
	if typeof(Character) ~= "Instance" then
		return nil
	end

	return Character:FindFirstChild("RightHand") or Character:FindFirstChild("Right Arm")
end

function ToolAttachUtils.GetToolGrip(ToolName)
	local Grips = ResourceNodeCatalog.ToolGrips
	local Grip = Grips and ToolName and Grips[ToolName]
	return typeof(Grip) == "CFrame" and Grip or CFrame.new()
end

function ToolAttachUtils.GetToolScale(ToolName)
	local Scales = ResourceNodeCatalog.ToolScales
	local Scale = Scales and ToolName and Scales[ToolName]
	return (typeof(Scale) == "number" and Scale > 0) and Scale or 1
end

function ToolAttachUtils.AttachModelTool(Model, Character, ToolName)
	if typeof(Model) ~= "Instance" or not Model:IsA("Model") then
		return false
	end

	local RightHand = ToolAttachUtils.GetRightHand(Character)
	local Root = Model.PrimaryPart or Model:FindFirstChild("Handle") or Model:FindFirstChildWhichIsA("BasePart", true)

	if not RightHand or not Root then
		-- Most often the character is still assembling and RightHand has not replicated yet. Report the
		-- failure so the caller does NOT record the rig as holding a tool that was just destroyed.
		Model:Destroy()
		return false
	end

	Model.PrimaryPart = Root
	for _, Part in ipairs(Model:GetDescendants()) do
		if Part:IsA("BasePart") then
			Part.Anchored = false
			Part.CanCollide = false
			Part.Massless = true
		end
	end

	local Scale = ToolAttachUtils.GetToolScale(ToolName)
	if Scale ~= 1 then
		pcall(function()
			Model:ScaleTo(Scale)
		end)
	end

	local GripAttachment = RightHand:FindFirstChild("RightGripAttachment")
	local GripFrame = (GripAttachment and GripAttachment:IsA("Attachment")) and GripAttachment.CFrame or CFrame.new()

	-- A MOTOR6D INSTEAD OF A WELD, for a tool that is animated as well as held - the fishing rod.
	--
	-- A WeldConstraint pins the model rigidly, which is right for the axe: its swing is the ARM's
	-- animation and the axe just rides along. The rod's animations move the rod itself, and an
	-- animation can only drive a Motor6D. So a model marked MotorGrip is joined the way a Roblox Tool
	-- would be - hand to Handle, C0 the grip attachment, C1 its own grip - without being a Tool, which
	-- is what kept it out of the hotbar.
	--
	-- The joint lives in the Handle rather than the hand, so it goes when the rod does.
	if Model:GetAttribute("MotorGrip") then
		local C1 = Model:GetAttribute("GripC1")
		local Motor = Instance.new("Motor6D")
		Motor.Name = "RightGrip"
		Motor.Part0 = RightHand
		Motor.Part1 = Root
		Motor.C0 = GripFrame
		Motor.C1 = typeof(C1) == "CFrame" and C1 or CFrame.new()
		Motor.Parent = Root
		Model.Parent = Character
		return true
	end

	Model:PivotTo(RightHand.CFrame * GripFrame * ToolAttachUtils.GetToolGrip(ToolName))

	local Weld = Instance.new("WeldConstraint")
	Weld.Part0 = Root
	Weld.Part1 = RightHand
	Weld.Parent = Root

	Model.Parent = Character
	return true
end

return ToolAttachUtils
