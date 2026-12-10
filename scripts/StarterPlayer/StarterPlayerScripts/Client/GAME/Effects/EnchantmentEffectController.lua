-- EnchantmentEffectController.luau
-- Plays the visual side of enchantment effects the server tells THIS player about.
--
-- Purely feedback: whatever the effect did (felling nodes, say) already happened on the server.
--
--   "Explosion", Position   Booming Bombs: the ItemExplosion burst plus the bomb's sound
--
-- API:
--   EnchantmentEffectController.Start()

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local EnchantmentEffectController = {}

local IsStarted = false

local EXPLOSION_ASSET = "ItemExplosion" -- ReplicatedStorage.Assets.GAME.FX_Assets
local EXPLOSION_SOUND = "Explosion_Prize" -- the bomb's own sound, SoundService.SFX
local EMIT_SECONDS = 0.35

local function PlaySoundAt(Name, Position)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(Name, true)
	if not Template or not Template:IsA("Sound") then
		return
	end
	local Anchor = Instance.new("Part")
	Anchor.Name = "_EnchantSound"
	Anchor.Anchored = true
	Anchor.CanCollide = false
	Anchor.CanQuery = false
	Anchor.CanTouch = false
	Anchor.Transparency = 1
	Anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	Anchor.CFrame = CFrame.new(Position)
	Anchor.Parent = workspace
	local Sound = Template:Clone()
	Sound.Parent = Anchor
	Sound:Play()
	Debris:AddItem(Anchor, math.max(Sound.TimeLength, 2) + 0.5)
end

local function PlayExplosion(Position)
	if typeof(Position) ~= "Vector3" then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild("FX_Assets")
	local Template = Folder and Folder:FindFirstChild(EXPLOSION_ASSET)
	if Template then
		local Part = Template:Clone()
		Part.Anchored = true
		Part.CanCollide = false
		Part.CanQuery = false
		Part.CanTouch = false
		Part.Transparency = 1
		Part.CFrame = CFrame.new(Position + Vector3.new(0, 2, 0))
		Part.Parent = workspace

		local Emitters = {}
		for _, Descendant in ipairs(Part:GetDescendants()) do
			if Descendant:IsA("ParticleEmitter") then
				table.insert(Emitters, Descendant)
				Descendant.Enabled = true
			end
		end
		task.delay(EMIT_SECONDS, function()
			for _, Emitter in ipairs(Emitters) do
				Emitter.Enabled = false
			end
		end)
		Debris:AddItem(Part, 4)
	end

	PlaySoundAt(EXPLOSION_SOUND, Position)
end

function EnchantmentEffectController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Enchantments")
		Folder:WaitForChild("Effect").OnClientEvent:Connect(function(Kind, ...)
			if Kind == "Explosion" then
				PlayExplosion(...)
			end
		end)
	end)
end

return EnchantmentEffectController
