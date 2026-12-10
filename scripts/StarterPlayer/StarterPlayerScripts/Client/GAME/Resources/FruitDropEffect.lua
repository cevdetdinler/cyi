-- FruitDropEffect.luau
-- The rare fruit pickup: a fruit arcs out of a felled tree, hovers and spins just above the ground,
-- then homes into the player and vanishes with a sound.
--
-- PURELY VISUAL. The server rolls the drop, grants the fruit and stamps the result on the node before
-- any of this runs, so the pickup is feedback for something the player ALREADY owns. It cannot be
-- missed by walking away, there is no collect remote, and nothing here can be exploited.
--
-- Tuning lives in Shared.CONFIG.Content.ResourceNodeCatalog.FruitDrop.
--
-- API:
--   FruitDropEffect.Play(Origin, FruitName)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))
-- Burst effects have to ask for themselves - Emit fires even when Enabled is false - and they ask
-- HERE rather than PlayerSettings, because POTATO MODE forces Particles off without writing it.
local SettingsApplyController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))
local DetailCullConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DetailCullConfig"))

local FruitDropEffect = {}

-- Resolved lazily, like the material pop's - this loads early with the resource client.
local CachedDetailCull = nil

local function GetDetailCull()
	if CachedDetailCull == nil then
		local UX = script.Parent.Parent:FindFirstChild("UX")
		local Module = UX and UX:FindFirstChild("DetailCull")
		CachedDetailCull = Module and require(Module) or false
	end

	return CachedDetailCull or nil
end

local LocalPlayer = Players.LocalPlayer

local function GetConfig()
	return ResourceNodeCatalog.FruitDrop
end

local function GetRootPart()
	local Character = LocalPlayer.Character
	return Character and Character:FindFirstChild("HumanoidRootPart")
end

local function PlayPickupSound()
	local Config = GetConfig()
	local SoundName = Config and Config.SoundName
	if not SoundName or SoundName == "" then
		return
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(SoundName, true)
	local RootPart = GetRootPart()
	if not Template or not Template:IsA("Sound") or not RootPart then
		return
	end

	local Sound = Template:Clone()
	Sound.Parent = RootPart
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
	Sound:Play()
end

-- The fruit and its orb are moved together as a Model, so the orb's emitters and Trail follow the
-- fruit rather than needing their own per-frame updates.
local function BuildFruit(FruitName)
	local Config = GetConfig()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")

	local FruitFolder = GameAssets and GameAssets:FindFirstChild(Config.AssetFolder or "Fruit")
	local Template = FruitFolder and FruitFolder:FindFirstChild(FruitName)
	if not Template or not Template:IsA("BasePart") then
		return nil
	end

	local Model = Instance.new("Model")
	Model.Name = "_FruitDrop"

	local Fruit = Template:Clone()
	Fruit.Name = "Fruit"
	Fruit.Anchored = true
	Fruit.CanCollide = false
	Fruit.CanQuery = false
	Fruit.CanTouch = false
	Fruit.CastShadow = false
	Fruit.Locked = true
	Fruit.Parent = Model
	Model.PrimaryPart = Fruit

	-- Orb centred on the fruit and parented to it, so it travels with the pickup.
	local OrbFolder = GameAssets and GameAssets:FindFirstChild(Config.OrbFolder or "FX_Assets")
	local OrbTemplate = OrbFolder and OrbFolder:FindFirstChild(Config.OrbName or "MagicOrb")

	if OrbTemplate and OrbTemplate:IsA("BasePart") then
		local Orb = OrbTemplate:Clone()
		Orb.Name = "Orb"
		Orb.Anchored = true
		Orb.CanCollide = false
		Orb.CanQuery = false
		Orb.CanTouch = false
		Orb.CastShadow = false
		Orb.Locked = true
		Orb.Transparency = 1
		-- Centre it on the fruit BEFORE parenting. The model is moved with PivotTo, which treats it as a
		-- rigid body, so whatever offset the orb has from the fruit at this moment is kept for the whole
		-- flight. Cloned straight from the asset it inherits the gap between the two in the Assets
		-- folder - a couple of studs - and trails along beside the fruit looking like a second pickup.
		Orb.CFrame = Fruit.CFrame
		Orb.Parent = Model
	end

	return Model, Fruit
end

function FruitDropEffect.Play(Origin, FruitName)
	local Config = GetConfig()
	if not Config or Config.Enabled == false then
		return
	end

	if typeof(FruitName) ~= "string" or FruitName == "" or typeof(Origin) ~= "Vector3" then
		return
	end

	-- SAME GATE AS THE MATERIAL POP, and for the same two reasons (v3.9.31). The fruit pickup is a MODEL
	-- flown into the character, not a particle, so the v3.9.20 emitter sweep never reached it - which is
	-- half of why Particles-off still showed drops. And it is culled by distance, so a worker's lucky
	-- fruit on an island the player is nowhere near costs nothing.
	--
	-- Checked BEFORE BuildFruit, which clones a model: the point is not to build it at all.
	if SettingsApplyController.GetSetting("Particles") == false then
		return
	end

	local Cull = GetDetailCull()
	if Cull and not Cull.IsNear(Origin, DetailCullConfig.DropRadius) then
		return
	end

	local Model, Fruit = BuildFruit(FruitName)
	if not Model then
		return
	end

	local Start = Origin + Vector3.new(0, Config.SpawnHeight or 3, 0)

	-- Scatter direction, so several drops in a row do not stack on the same spot.
	local Angle = math.random() * math.pi * 2
	local Spread = Config.PopSpread or 4
	local Landing = Start + Vector3.new(
		math.cos(Angle) * Spread * (0.5 + math.random()),
		0,
		math.sin(Angle) * Spread * (0.5 + math.random())
	)

	-- Settle a little above the node base rather than at the arc's origin height, so the fruit hovers
	-- near the ground instead of at chest height.
	local Rest = Vector3.new(Landing.X, Origin.Y + (Config.RestHeight or 2), Landing.Z)
	local Peak = Config.PopHeight or 7

	Model:PivotTo(CFrame.new(Start))
	Model.Parent = workspace

	task.spawn(function()
		local Spin = math.rad(Config.SpinDegreesPerSecond or 90)
		local Elapsed = 0
		local Rotation = 0

		-- Phase 1: arc out of the tree. Hand-stepped rather than tweened so the parabola and the spin
		-- share one clock and stay in sync.
		local PopSeconds = Config.PopSeconds or 0.5
		while Elapsed < PopSeconds and Model.Parent do
			local Delta = RunService.Heartbeat:Wait()
			Elapsed += Delta
			Rotation += Spin * Delta

			local Alpha = math.clamp(Elapsed / PopSeconds, 0, 1)
			local Position = Start:Lerp(Rest, Alpha)
			-- 4a(1-a) peaks at 1 halfway through, giving a clean arc that lands exactly on Rest.
			Position += Vector3.new(0, Peak * 4 * Alpha * (1 - Alpha), 0)

			Model:PivotTo(CFrame.new(Position) * CFrame.Angles(0, Rotation, 0))
		end

		-- Phase 2: hover and bob in place.
		local HoverSeconds = Config.HoverSeconds or 1.1
		local Bob = Config.HoverBob or 0.4
		local HoverElapsed = 0

		while HoverElapsed < HoverSeconds and Model.Parent do
			local Delta = RunService.Heartbeat:Wait()
			HoverElapsed += Delta
			Rotation += Spin * Delta

			local Offset = math.sin(HoverElapsed * 4) * Bob
			Model:PivotTo(CFrame.new(Rest + Vector3.new(0, Offset, 0)) * CFrame.Angles(0, Rotation, 0))
		end

        -- Phase 3: home into the player. Lerped per frame against the CURRENT root position so the
        -- fruit tracks a moving character instead of flying at where they used to be.
		local MagnetSeconds = Config.MagnetSeconds or 0.45
		local From = Model:GetPivot().Position
		local MagnetElapsed = 0

		while MagnetElapsed < MagnetSeconds and Model.Parent do
			local Delta = RunService.Heartbeat:Wait()
			MagnetElapsed += Delta
			Rotation += Spin * Delta * 3

			local RootPart = GetRootPart()
			if not RootPart then
				break
			end

			local Alpha = math.clamp(MagnetElapsed / MagnetSeconds, 0, 1)
			-- Eased so it creeps away then snaps in, which reads as attraction rather than a slide.
			local Position = From:Lerp(RootPart.Position, Alpha * Alpha)
			Model:PivotTo(CFrame.new(Position) * CFrame.Angles(0, Rotation, 0))
		end

		PlayPickupSound()
		Model:Destroy()
	end)

	-- Hard backstop: if the loop is ever interrupted the pickup still cleans itself up.
	Debris:AddItem(Model, (Config.PopSeconds or 0.5) + (Config.HoverSeconds or 1.1) + (Config.MagnetSeconds or 0.45) + 3)
end

return FruitDropEffect
