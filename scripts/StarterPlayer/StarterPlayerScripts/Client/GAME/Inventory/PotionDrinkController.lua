-- PotionDrinkController.luau
-- Plays the drinking animation, with the bottle in hand, when a potion is used.
--
-- LOCAL ONLY. Nobody else sees it. The one thing it changes for the server is timing: the use request
-- is not sent until the animation finishes, so the effect lands as the potion is drained rather than
-- as the button is pressed.
--
-- API:
--   PotionDrinkController.Play(ItemName) -> yields until the animation is done

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PotionDrinkConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("PotionDrinkConfig"))

local PotionDrinkController = {}

local LocalPlayer = Players.LocalPlayer
local Playing = false

local function GetTemplate()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Game = Assets and Assets:FindFirstChild("GAME")
	local Folder = Game and Game:FindFirstChild(PotionDrinkConfig.AssetFolder)
	return Folder and Folder:FindFirstChild(PotionDrinkConfig.AssetName)
end

-- Fades a part out and removes it.
local function FadeOut(Part, Seconds)
	if not Part or not Part:IsA("BasePart") then
		return
	end
	TweenService:Create(Part, TweenInfo.new(Seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Transparency = 1 }):Play()
	Debris:AddItem(Part, Seconds + 0.1)
end

-- Plays the whole thing and returns once the animation is over.
--
-- YIELDS, because the caller uses it to decide when to tell the server. Returns early rather than
-- erroring on anything missing, so a failure here costs the flourish and not the potion.
function PotionDrinkController.Play(ItemName)
	if Playing or not PotionDrinkConfig.IsPotion(ItemName) then
		return false
	end

	local Character = LocalPlayer.Character
	local Humanoid = Character and Character:FindFirstChildOfClass("Humanoid")
	local Animator = Humanoid and Humanoid:FindFirstChildOfClass("Animator")
	local Hand = Character and Character:FindFirstChild(PotionDrinkConfig.HandName)
	if not Animator or not Hand then
		return false
	end

	local Template = GetTemplate()
	if not Template then
		return false
	end

	Playing = true

	-- THE HAND NEEDS THE PROP'S OWN ATTACHMENT.
	--
	-- The bottle rides an AnimationConstraint, which is how Moon Animator rigs a prop - it binds an
	-- attachment on the prop to one on the hand BY NAME. A player's character has never had that
	-- attachment, so it is created here and taken away afterwards.
	--
	-- ITS CFRAME IS COPIED FROM THE RIG'S HAND, not from the prop.
	--
	-- The prop's own attachment is identity - the bottle's pivot, and nothing more. The HAND's is
	-- offset and rotated ninety degrees, and that rotation is the entire description of how the bottle
	-- sits in the fist. Copying the prop's put the bottle at the hand's origin unrotated, which is the
	-- cork facing inward instead of up.
	local HandAttachment = Hand:FindFirstChild(PotionDrinkConfig.PivotAttachmentName)
	local MadeAttachment = false
	if not HandAttachment then
		HandAttachment = Instance.new("Attachment")
		HandAttachment.Name = PotionDrinkConfig.PivotAttachmentName
		HandAttachment.CFrame = PotionDrinkConfig.HandAttachmentCFrame
		HandAttachment.Parent = Hand
		MadeAttachment = true
	end

	local Potion = Template:Clone()
	Potion.Name = "_DrinkPotion"

	-- Nothing about the prop should touch the world: it is scenery hanging off a hand, and a collidable
	-- bottle would shove the player around.
	for _, Part in ipairs(Potion:GetDescendants()) do
		if Part:IsA("BasePart") then
			Part.CanCollide = false
			Part.CanQuery = false
			Part.CanTouch = false
			Part.Massless = true
		end
	end

	-- Tinted per potion. Only the liquid: the glass keeps its authored look.
	local Tint = PotionDrinkConfig.Tints[ItemName]
	if Tint then
		local Liquid = Potion:FindFirstChild(PotionDrinkConfig.LiquidPartName, true)
		if Liquid and Liquid:IsA("BasePart") then
			Liquid.Color = Tint
		end
	end

	-- OFF until the cork comes out. A bottle fizzing while still corked reads as a mistake.
	local Emitters = {}
	for _, Emitter in ipairs(Potion:GetDescendants()) do
		if Emitter:IsA("ParticleEmitter") then
			table.insert(Emitters, Emitter)
			Emitter.Enabled = false
		end
	end

	Potion.Parent = Character

	-- Bind the constraint to the hand's attachment.
	for _, Constraint in ipairs(Potion:GetDescendants()) do
		if Constraint:IsA("AnimationConstraint") then
			Constraint.Attachment0 = HandAttachment
		end
	end

	-- THE TOOL GOES AWAY FOR THE DRINK.
	--
	-- An axe stays welded to the same hand the bottle rides, so both occupy the fist at once. The Mega
	-- Tree cutscene already solved this and needs BOTH halves: the remote takes the model off the
	-- character server-side, and SetHeldTool(nil) stops the client's idle track, which would otherwise
	-- keep posing a hand holding nothing.
	--
	-- The tool is remembered so it can be put back, and re-equipping goes through the same remote rather
	-- than re-parenting a model the server owns.
	local HeldTool = nil
	local ToolAnimator = nil
	pcall(function()
		local Resources = script.Parent.Parent:FindFirstChild("Resources")
		local Module = Resources and Resources:FindFirstChild("ToolAnimator")
		if Module then
			ToolAnimator = require(Module)
		end
	end)

	-- FOUND ON THE CHARACTER, not asked of the animator.
	--
	-- GetHeldTool reports what the IDLE TRACK is posing for, which is not the same question as "is there
	-- an axe welded to this hand" - it comes back nil in cases where the model is plainly there, and the
	-- whole unequip was being skipped on that nil.
	--
	-- EquipTool stamps every tool it places with a ResourceTool attribute, so that is the reliable mark.
	for _, Child in ipairs(Character:GetChildren()) do
		local Marked = Child:GetAttribute("ResourceTool")
		if Marked then
			HeldTool = Marked
			break
		end
	end
	if not HeldTool and ToolAnimator then
		pcall(function()
			HeldTool = ToolAnimator.GetHeldTool()
		end)
	end

	local EquipRemote = nil
	pcall(function()
		EquipRemote = ReplicatedStorage:WaitForChild("Communication", 5)
		EquipRemote = EquipRemote and EquipRemote:FindFirstChild("GAME")
		EquipRemote = EquipRemote and EquipRemote:FindFirstChild("Resources")
		EquipRemote = EquipRemote and EquipRemote:FindFirstChild("EquipTool")
	end)

	local ToolEquipController = nil
	pcall(function()
		local Resources = script.Parent.Parent:FindFirstChild("Resources")
		local Module = Resources and Resources:FindFirstChild("ToolEquipController")
		if Module then
			ToolEquipController = require(Module)
		end
	end)

	if HeldTool then
		-- THE AUTO-EQUIP IS SUSPENDED FIRST.
		--
		-- ToolEquipController RETRIES: standing near a node it notices the tool is missing and asks for it
		-- back within a second, so unequipping without this just handed the axe straight back mid-drink.
		--
		-- SetEnabled is the hook BoatController already uses for sitting down, which is the same problem -
		-- something else owns the hands for a while.
		if ToolEquipController then
			pcall(ToolEquipController.SetEnabled, false)
		end
		if EquipRemote then
			-- nil is the unequip request, the same branch the cutscene uses.
			pcall(function()
				EquipRemote:FireServer(nil)
			end)
		end
		if ToolAnimator then
			pcall(function()
				ToolAnimator.SetHeldTool(nil)
			end)
		end
	end

	local Animation = Instance.new("Animation")
	Animation.AnimationId = PotionDrinkConfig.AnimationId

	local Ok, Track = pcall(function()
		return Animator:LoadAnimation(Animation)
	end)
	if not Ok or not Track then
		Potion:Destroy()
		if MadeAttachment then
			HandAttachment:Destroy()
		end
		Playing = false
		return false
	end

	-- ACTION priority so it overrides the idle but leaves walking alone - the animation is upper body,
	-- and the player stays free to move while drinking.
	Track.Priority = Enum.AnimationPriority.Action
	Track.Looped = false
	Track:Play()

	-- Length reads 0 until the asset resolves, and timing the cork off 0 would drop it instantly.
	local Waited = 0
	while Track.Length <= 0 and Waited < 2 do
		Waited += task.wait()
	end
	local Length = Track.Length > 0 and Track.Length or PotionDrinkConfig.FallbackSeconds

	task.wait(Length * PotionDrinkConfig.UncorkFraction)

	-- THE CORK COMES OFF, and falls on its own.
	--
	-- Detached from the model before the weld is cut, or it inherits the bottle's constraint and rides
	-- the hand down. Unanchored and collidable so gravity does the rest, as asked - a scripted arc would
	-- be steadier but would not react to the player walking.
	local Cork = Potion:FindFirstChild("Cork")
	if Cork and Cork:IsA("BasePart") then
		for _, Weld in ipairs(Potion:GetDescendants()) do
			if (Weld:IsA("WeldConstraint") or Weld:IsA("Weld")) and (Weld.Part0 == Cork or Weld.Part1 == Cork) then
				Weld:Destroy()
			end
		end

		local Where = Cork.CFrame
		Cork.Parent = workspace
		Cork.CFrame = Where
		Cork.Anchored = false
		Cork.CanCollide = true
		Cork.Massless = false
		-- A small pop upward and outward, so it arcs rather than dropping like a stone.
		Cork.AssemblyLinearVelocity = (Where.UpVector * 8) + (Where.LookVector * 3)
		Cork.AssemblyAngularVelocity = Vector3.new(math.random(-8, 8), math.random(-8, 8), math.random(-8, 8))

		task.delay(0.6, function()
			FadeOut(Cork, PotionDrinkConfig.CorkFadeSeconds)
		end)
	end

	for _, Emitter in ipairs(Emitters) do
		if Emitter.Parent then
			Emitter.Enabled = true
		end
	end

	-- The rest of the animation.
	task.wait(Length * (1 - PotionDrinkConfig.UncorkFraction))

	for _, Emitter in ipairs(Emitters) do
		if Emitter.Parent then
			Emitter.Enabled = false
		end
	end

	for _, Part in ipairs(Potion:GetDescendants()) do
		if Part:IsA("BasePart") then
			FadeOut(Part, PotionDrinkConfig.BottleFadeSeconds)
		end
	end
	Debris:AddItem(Potion, PotionDrinkConfig.BottleFadeSeconds + 0.2)

	-- THE TRACK GOES TOO. A fresh one is loaded on every drink, and nothing destroyed it, so each
	-- potion left one more AnimationTrack on the character's Animator until the next respawn. Stopped
	-- tracks do not count toward Roblox's 64-PLAYING limit (measured: 70 loaded-and-stopped, no
	-- warning), so this is memory rather than that warning - but it is a real per-use leak.
	pcall(function()
		Track:Stop(0)
		Track:Destroy()
	end)
	Animation:Destroy()

	if MadeAttachment then
		Debris:AddItem(HandAttachment, PotionDrinkConfig.BottleFadeSeconds + 0.2)
	end

	-- The tool comes back, once the bottle has faded rather than the instant the animation ends - an axe
	-- appearing through a still-visible bottle is worse than a beat without either.
	--
	-- Re-enabling the auto-equip is what actually restores it: that controller asks for whatever tool
	-- the player is standing near, which is more correct than forcing back the one they had. The direct
	-- request covers the case where they have not moved and it therefore sees no change to act on.
	if HeldTool then
		task.delay(PotionDrinkConfig.BottleFadeSeconds, function()
			if ToolEquipController then
				pcall(ToolEquipController.SetEnabled, true)
			end
			if EquipRemote then
				pcall(function()
					EquipRemote:FireServer(HeldTool)
				end)
			end
			if ToolAnimator then
				pcall(function()
					ToolAnimator.SetHeldTool(HeldTool)
				end)
			end
		end)
	end

	Playing = false
	return true
end

return PotionDrinkController
