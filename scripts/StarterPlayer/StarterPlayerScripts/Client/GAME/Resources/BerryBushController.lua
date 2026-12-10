-- BerryBushController.luau
-- The visible side of berry bushes:
--   * every bush's berries (BerriesPartName) hide while it regrows and reappear when it is ripe, driven by
--     the ReadyAttribute the server stamps - so every player sees the same bush state
--   * the player who picked gets a burst of berries flying out of the bush and into them, with a pop
--
-- Purely visual: the server already granted the berries before telling this client.
--
-- API:
--   BerryBushController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BerryBushConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BerryBushConfig"))

local BerryBushController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local MAX_ICONS = 14 -- a double pick of 7 is 14

-- Each berries part's authored transparency, so showing them again restores exactly what was built.
local Authored = setmetatable({}, { __mode = "k" })

local function BerryParts(Bush)
	local Parts = {}
	local Berries = Bush:FindFirstChild(BerryBushConfig.BerriesPartName, true)
	if not Berries then
		return Parts
	end
	if Berries:IsA("BasePart") then
		table.insert(Parts, Berries)
	end
	for _, D in ipairs(Berries:GetDescendants()) do
		if D:IsA("BasePart") then
			table.insert(Parts, D)
		end
	end
	return Parts
end

local function SetBerriesShown(Bush, Shown)
	for _, Part in ipairs(BerryParts(Bush)) do
		if Authored[Part] == nil then
			Authored[Part] = Part.Transparency
		end
		local Target = Shown and Authored[Part] or 1
		if Shown then
			-- Grow back with a little fade rather than popping in.
			TweenService:Create(Part, TweenInfo.new(0.4), { Transparency = Target }):Play()
		else
			Part.Transparency = Target
		end
	end
end

local function IsRipe(Bush)
	local ReadyAt = tonumber(Bush:GetAttribute(BerryBushConfig.ReadyAttribute)) or 0
	return ReadyAt <= 0
end

local Watched = setmetatable({}, { __mode = "k" })

local function Watch(Bush)
	if Watched[Bush] or not Bush:IsA("Model") or not Bush:IsDescendantOf(workspace) then
		return
	end
	Watched[Bush] = true
	SetBerriesShown(Bush, IsRipe(Bush))
	Bush:GetAttributeChangedSignal(BerryBushConfig.ReadyAttribute):Connect(function()
		SetBerriesShown(Bush, IsRipe(Bush))
	end)
end

local function PlaySound(Name, Pitch)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(Name or BerryBushConfig.SoundName or "Pop", true)
	if Template and Template:IsA("Sound") then
		local Sound = Template:Clone()
		if Pitch then
			Sound.PlaybackSpeed = Pitch
		end
		Sound.Parent = SoundService
		Sound:Play()
		Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
	end
end

-- The leaf burst: a copy of the configured FX_Assets effect, emitted once at the bush and cleaned up.
local function PlayBurst(Position)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Folder = Assets and Assets:FindFirstChild("GAME") and Assets.GAME:FindFirstChild("FX_Assets")
	local Template = Folder and Folder:FindFirstChild(BerryBushConfig.BurstVfx or "TreeBreakVFX")
	if not Template then
		return
	end
	local Fx = Template:Clone()
	if Fx:IsA("BasePart") then
		Fx.Anchored = true
		Fx.CanCollide = false
		Fx.CanQuery = false
		Fx.CanTouch = false
		Fx.Transparency = 1
		Fx.CFrame = CFrame.new(Position)
	elseif Fx:IsA("Model") then
		Fx:PivotTo(CFrame.new(Position))
	end
	Fx.Parent = workspace
	local Count = math.max(1, math.floor(tonumber(BerryBushConfig.BurstEmit) or 12))
	for _, Emitter in ipairs(Fx:GetDescendants()) do
		if Emitter:IsA("ParticleEmitter") then
			Emitter.Enabled = false
			Emitter:Emit(Count)
		end
	end
	Debris:AddItem(Fx, 4)
end

-- "2X!" springing up above the bush and fading, for a double pick.
local function PlayDoubleText(Position)
	local Anchor = Instance.new("Part")
	Anchor.Name = "_BerryDouble"
	Anchor.Anchored = true
	Anchor.CanCollide = false
	Anchor.CanQuery = false
	Anchor.CanTouch = false
	Anchor.Transparency = 1
	Anchor.Size = Vector3.new(0.2, 0.2, 0.2)
	Anchor.CFrame = CFrame.new(Position)
	Anchor.Parent = workspace
	local Board = Instance.new("BillboardGui")
	Board.Size = UDim2.fromScale(4, 2)
	Board.AlwaysOnTop = true
	Board.LightInfluence = 0
	Board.Adornee = Anchor
	Board.Parent = Anchor
	local Label = Instance.new("TextLabel")
	Label.BackgroundTransparency = 1
	Label.Size = UDim2.fromScale(1, 1)
	Label.Text = BerryBushConfig.DoubleText or "2X!"
	Label.TextScaled = true
	Label.FontFace = Font.new("rbxasset://fonts/families/SourceSansPro.json", Enum.FontWeight.Heavy)
	Label.TextColor3 = Color3.fromRGB(255, 70, 140)
	Label.Parent = Board
	local Stroke = Instance.new("UIStroke")
	Stroke.Thickness = 3
	Stroke.Color = Color3.fromRGB(70, 0, 30)
	Stroke.Parent = Label
	local Scale = Instance.new("UIScale")
	Scale.Scale = 0.3
	Scale.Parent = Label
	TweenService:Create(Scale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
	TweenService:Create(Anchor, TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { CFrame = CFrame.new(Position + Vector3.new(0, 4, 0)) }):Play()
	task.delay(0.7, function()
		TweenService:Create(Label, TweenInfo.new(0.5), { TextTransparency = 1 }):Play()
		TweenService:Create(Stroke, TweenInfo.new(0.5), { Transparency = 1 }):Play()
	end)
	Debris:AddItem(Anchor, 1.5)
end

local function BuildIcon()
	local Part = Instance.new("Part")
	Part.Name = "_BerryFly"
	Part.Size = Vector3.new(0.2, 0.2, 0.2)
	Part.Transparency = 1
	Part.Anchored = true
	Part.CanCollide = false
	Part.CanQuery = false
	Part.CanTouch = false
	local Studs = tonumber(BerryBushConfig.FlyIconStuds) or 1.1
	local Billboard = Instance.new("BillboardGui")
	Billboard.Size = UDim2.fromScale(Studs, Studs)
	Billboard.LightInfluence = 0
	Billboard.Adornee = Part
	Billboard.Parent = Part
	local Image = Instance.new("ImageLabel")
	Image.BackgroundTransparency = 1
	Image.Size = UDim2.fromScale(1, 1)
	Image.Image = BerryBushConfig.FlyImage or ""
	Image.ScaleType = Enum.ScaleType.Fit
	Image.Parent = Billboard
	return Part, Billboard
end

-- A burst out of the bush, then each berry flies into the picker.
local function PlayPick(Bush, Amount, IsDouble)
	if typeof(Bush) ~= "Instance" or not Bush.Parent then
		return
	end

	local Ok, CF, Size = pcall(function()
		return Bush:GetBoundingBox()
	end)
	if not Ok then
		return
	end
	local Start = CF.Position + Vector3.new(0, Size.Y / 2, 0)

	-- The leaves burst out of the bush the moment it is hit; a double gets its own cue and the "2X!".
	PlayBurst(CF.Position)
	if IsDouble then
		PlaySound(BerryBushConfig.DoubleSoundName or "MysteryPopUp")
		PlayDoubleText(Start + Vector3.new(0, 2, 0))
	end

	local PitchStart = tonumber(BerryBushConfig.PopPitchStart) or 0.95
	local PitchStep = tonumber(BerryBushConfig.PopPitchStep) or 0.06
	local PitchMax = tonumber(BerryBushConfig.PopPitchMax) or 1.8
	local Count = math.clamp(math.floor(tonumber(Amount) or 1), 1, MAX_ICONS)
	local BurstSeconds = tonumber(BerryBushConfig.BurstSeconds) or 0.3
	local BurstHeight = tonumber(BerryBushConfig.BurstHeight) or 3
	local Spread = tonumber(BerryBushConfig.BurstSpread) or 3
	local FlySeconds = tonumber(BerryBushConfig.FlySeconds) or 0.35
	local Stagger = tonumber(BerryBushConfig.FlyStagger) or 0.03

	for Index = 1, Count do
		local Part, Billboard = BuildIcon()
		local Angle = (Index / Count) * math.pi * 2 + (math.random() - 0.5)
		local Out = Start + Vector3.new(math.cos(Angle) * Spread * (0.5 + math.random() * 0.5), 0, math.sin(Angle) * Spread * (0.5 + math.random() * 0.5))
		Part.CFrame = CFrame.new(Start)
		Part.Parent = workspace
		local BaseSize = Billboard.Size

		task.spawn(function()
			local T = 0
			while T < BurstSeconds and Part.Parent do
				T += RunService.Heartbeat:Wait()
				local A = math.clamp(T / BurstSeconds, 0, 1)
				Part.CFrame = CFrame.new(Start:Lerp(Out, A) + Vector3.new(0, BurstHeight * 4 * A * (1 - A), 0))
			end
			task.wait((Index - 1) * Stagger)
			local From = Part.Position
			local F = 0
			while F < FlySeconds and Part.Parent do
				F += RunService.Heartbeat:Wait()
				local Character = LocalPlayer.Character
				local Root = Character and Character:FindFirstChild("HumanoidRootPart")
				if not Root then
					break
				end
				local A = math.clamp(F / FlySeconds, 0, 1)
				local Eased = A * A
				Part.CFrame = CFrame.new(From:Lerp(Root.Position, Eased))
				local S = 1 - 0.5 * Eased
				Billboard.Size = UDim2.fromScale(BaseSize.X.Scale * S, BaseSize.Y.Scale * S)
			end
			-- ONE POP PER BERRY as it lands, each a step higher - pop-pop-pop-POP. (The fruit pickup sound that
			-- used to follow the last berry was removed in v3.9.268 - the pops alone.)
			PlaySound(BerryBushConfig.SoundName or "Pop", math.min(PitchMax, PitchStart + (Index - 1) * PitchStep))
			Part:Destroy()
		end)
		Debris:AddItem(Part, BurstSeconds + FlySeconds + Count * Stagger + 3)
	end
end

function BerryBushController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local Tag = BerryBushConfig.Tag
	CollectionService:GetInstanceAddedSignal(Tag):Connect(function(Bush)
		task.defer(Watch, Bush)
	end)
	for _, Bush in ipairs(CollectionService:GetTagged(Tag)) do
		Watch(Bush)
	end

	task.spawn(function()
		local Remote = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("BerryPicked", 30)
		if Remote then
			Remote.OnClientEvent:Connect(PlayPick)
		end
	end)
end

return BerryBushController
