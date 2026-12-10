-- GalaxyToolsController.luau
--
-- Draws a galaxy swing: a beam from the axe head to each chained node, an explosion on each, and the
-- MagicHit clip.
--
-- PURELY COSMETIC. The server has already felled everything by the time this runs, so a beam that
-- misses or a node that vanishes mid-flight changes nothing - same contract as the rockets.
--
-- API:
--   GalaxyToolsController.Start()

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local GalaxyToolsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("GalaxyToolsConfig"))

local GalaxyToolsController = {}

local IsStarted = false

local function GetFxFolder()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	return GameAssets and GameAssets:FindFirstChild(GalaxyToolsConfig.FxFolder or "GalaxyFX")
end

-- WHERE THE BEAM LEAVES THE TOOL: the top of the axe head, not the handle.
--
-- Taken from the tool's own parts rather than a hardcoded offset, so a re-authored model still fires
-- from its head. The head is the part FURTHEST from the Handle along the model, which is what the axe
-- and the pickaxe both have in common.
local function GetToolMuzzle(Character)
	if not Character then
		return nil
	end

	local Tool
	for _, Child in ipairs(Character:GetChildren()) do
		if Child:IsA("Model") and Child:GetAttribute("ResourceTool") then
			Tool = Child
			break
		end
	end

	if not Tool then
		return nil
	end

	local Handle = Tool:FindFirstChild("Handle") or Tool.PrimaryPart
	if not Handle then
		return nil
	end

	local Furthest, Distance = Handle, 0
	for _, Part in ipairs(Tool:GetDescendants()) do
		if Part:IsA("BasePart") then
			local Away = (Part.Position - Handle.Position).Magnitude
			if Away > Distance then
				Distance = Away
				Furthest = Part
			end
		end
	end

	-- The TOP of that part, so the beam leaves the blade rather than its middle.
	return Furthest.Position + Vector3.new(0, Furthest.Size.Y * 0.5, 0)
end

local function PlayExplosion(Position)
	local Folder = GetFxFolder()
	local Template = Folder and Folder:FindFirstChild(GalaxyToolsConfig.ExplosionName or "GalaxyExplosion")
	if not Template then
		return
	end

	local Burst = Template:Clone()
	Burst.Anchored = true
	Burst.CanCollide = false
	Burst.CanQuery = false
	Burst.CanTouch = false
	Burst.CFrame = CFrame.new(Position)

	local Longest = 0
	for _, Descendant in ipairs(Burst:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Descendant.Enabled = true
			Longest = math.max(Longest, Descendant.Lifetime.Max)
		end
	end

	Burst.Parent = workspace

	-- Emission stops before removal so the tail finishes rather than blinking out.
	task.delay(tonumber(GalaxyToolsConfig.ExplosionSeconds) or 0.35, function()
		for _, Descendant in ipairs(Burst:GetDescendants()) do
			if Descendant:IsA("ParticleEmitter") then
				Descendant.Enabled = false
			end
		end
		Debris:AddItem(Burst, Longest + 0.3)
	end)
end

-- One beam, from the tool to a node.
--
-- The asset carries its own Start and End attachments and the Beams between them, so this only has to
-- put those two attachments in the right places - nothing here rebuilds the look.
local function PlayBeam(From, To)
	local Folder = GetFxFolder()
	local Template = Folder and Folder:FindFirstChild(GalaxyToolsConfig.BeamName or "GalaxyBeam")
	if not Template then
		return
	end

	-- AIMED UP THE NODE, not at its pivot. See the note on BeamTargetHeightStuds: a tree's pivot is at
	-- its roots, and a beam ending there is buried in the trunk.
	To = To + Vector3.new(0, tonumber(GalaxyToolsConfig.BeamTargetHeightStuds) or 0, 0)

	-- Too short to read as a beam. The explosion on that node already carries the moment.
	if (To - From).Magnitude < (tonumber(GalaxyToolsConfig.BeamMinLengthStuds) or 0) then
		return
	end

	local Holder = Template:Clone()
	Holder.Anchored = true
	Holder.CanCollide = false
	Holder.CanQuery = false
	Holder.CanTouch = false
	Holder.Transparency = 1
	-- Parked at the midpoint so both attachments sit within a sensible distance of their own part.
	Holder.CFrame = CFrame.new((From + To) * 0.5)

	local StartAttachment = Holder:FindFirstChild("Start")
	local EndAttachment = Holder:FindFirstChild("End")
	if StartAttachment and EndAttachment then
		StartAttachment.WorldPosition = From
		EndAttachment.WorldPosition = To

		-- Wired defensively: the asset already links them, but a Beam with a missing attachment draws
		-- nothing at all and that failure is silent.
		for _, Descendant in ipairs(Holder:GetDescendants()) do
			if Descendant:IsA("Beam") then
				Descendant.Attachment0 = Descendant.Attachment0 or StartAttachment
				Descendant.Attachment1 = Descendant.Attachment1 or EndAttachment
				Descendant.Enabled = true
			end
		end
	end

	Holder.Parent = workspace

	-- POSITIONED AFTER PARENTING, and again on the next frame.
	--
	-- An attachment's WorldPosition is derived from its parent's CFrame, so setting it before the part
	-- is in the world can be recomputed against a stale frame. Re-asserting once the part is live costs
	-- nothing and removes a whole class of "the beam was in the wrong place or absent".
	if StartAttachment and EndAttachment then
		StartAttachment.WorldPosition = From
		EndAttachment.WorldPosition = To
	end

	Debris:AddItem(Holder, tonumber(GalaxyToolsConfig.BeamSeconds) or 0.35)
end

local function PlaySound(Position)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(GalaxyToolsConfig.SoundName or "MagicHit", true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	-- Carried on a part at the impact, so it is heard where the trees went rather than globally. A
	-- Sound with no parent part plays at full volume everywhere, which is the trap the minecart hit.
	local Anchor = Instance.new("Part")
	Anchor.Anchored = true
	Anchor.CanCollide = false
	Anchor.CanQuery = false
	Anchor.CanTouch = false
	Anchor.Transparency = 1
	Anchor.Size = Vector3.new(1, 1, 1)
	Anchor.CFrame = CFrame.new(Position)
	Anchor.Parent = workspace

	local Sound = Template:Clone()
	Sound.Volume = tonumber(GalaxyToolsConfig.SoundVolume) or Template.Volume
	Sound.RollOffMode = Enum.RollOffMode.InverseTapered
	Sound.RollOffMinDistance = tonumber(GalaxyToolsConfig.SoundMinDistance) or 10
	Sound.RollOffMaxDistance = tonumber(GalaxyToolsConfig.SoundMaxDistance) or 90
	Sound.Parent = Anchor
	Sound:Play()

	Debris:AddItem(Anchor, math.max(Sound.TimeLength, 2))
end

function GalaxyToolsController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if GalaxyToolsConfig.Enabled == false then
		return
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication", 20)
	local GameFolder = Communication and Communication:WaitForChild("GAME", 20)
	local Resources = GameFolder and GameFolder:WaitForChild("Resources", 20)
	local Remote = Resources and Resources:WaitForChild("GalaxyChain", 20)
	if not Remote then
		warn("[GalaxyToolsController] no GalaxyChain remote")
		return
	end

	-- Fired to EVERY client, so a visitor sees the swing rather than trees dropping in silence.
	Remote.OnClientEvent:Connect(function(Swinger, Origin, Positions)
		if typeof(Origin) ~= "Vector3" or type(Positions) ~= "table" then
			return
		end

		-- The beam leaves the SWINGER's tool, which is why the player is sent: on another client that
		-- is not the local character.
		local Character = typeof(Swinger) == "Instance" and Swinger.Character or nil
		local Muzzle = GetToolMuzzle(Character) or Origin

		PlaySound(Origin)

		for _, Position in ipairs(Positions) do
			if typeof(Position) == "Vector3" then
				PlayBeam(Muzzle, Position)
				PlayExplosion(Position)
			end
		end

		-- The struck node gets one too, so the swing reads as three going up rather than two.
		PlayExplosion(Origin)
	end)
end

return GalaxyToolsController
