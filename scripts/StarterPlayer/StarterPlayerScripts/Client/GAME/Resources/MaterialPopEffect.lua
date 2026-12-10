-- MaterialPopEffect.luau
-- Cosmetic material pops for resource gathering: one icon per unit of material granted, released one
-- at a time so a 3-log hit reads as three separate logs rather than one burst. Each icon plays its own
-- pop as it lands, and a floating "+N" shows the roll at a glance.
--
-- PURELY VISUAL. The server rolls the amount, grants it, and stamps it on the node as LastChopAmount;
-- this module only reads that number back. Nothing here grants, claims, or reports anything. There is
-- no remote and no client authority; if a pop is missed or duplicated the player's inventory is
-- unaffected.
--
-- Tuning lives in Shared.CONFIG.Content.ResourceNodeCatalog.MaterialPop (images per material, count,
-- sizes, timings, sound name, and the rising-pitch streak). A material with no image entry simply
-- pops nothing.
--
-- API:
--   MaterialPopEffect.Play(Position, MaterialName, Amount?)
--   MaterialPopEffect.PlayImage(Position, Image, Count?, ShowLabel?)
--   MaterialPopEffect.ShowBonus(Position, Multiplier)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))
-- Read through SettingsApplyController, not PlayerSettings: POTATO MODE forces Particles off and
-- ReduceOrbs on without writing either into the profile, and only that module knows the effective
-- value. Safe at module scope - it requires nothing but PlayerSettings and a config, and does no work
-- until its Start.
local SettingsApplyController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))
local DetailCullConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DetailCullConfig"))

-- Resolved lazily: this module is required by the resource client, which loads early, and DetailCull
-- reaches for the camera and the settings.
local CachedDetailCull = nil

local function GetDetailCull()
	if CachedDetailCull == nil then
		local UX = script.Parent.Parent:FindFirstChild("UX")
		local Module = UX and UX:FindFirstChild("DetailCull")
		CachedDetailCull = Module and require(Module) or false
	end

	return CachedDetailCull or nil
end

-- ONE GATE FOR BOTH THINGS MARC ASKED FOR, because they are asked at the same moment. v3.9.31.
--
-- PARTICLES OFF NOW HIDES THESE. They are not ParticleEmitters - they are billboard icons flown into
-- the character - so the v3.9.20 emitter sweep never touched them, which is exactly why Marc could
-- turn particles off and still see log icons and fruit. Marc's call: the setting covers them.
--
-- AND THEY ARE CULLED BY DISTANCE. These already only play for the player who was paid, so this is
-- about your OWN effects happening where you are not - a worker felling a tree on your island while
-- you are off across the map still built and animated a stack of icons nobody could see.
local function ShouldPop(Position)
	if SettingsApplyController.GetSetting("Particles") == false then
		return false
	end

	local Cull = GetDetailCull()
	if Cull and not Cull.IsNear(Position, DetailCullConfig.DropRadius) then
		return false
	end

	return true
end

local MaterialPopEffect = {}

-- The ceiling on icons for one grant, which the Reduce Orbs setting lowers (GAME v3.9.17).
--
-- READ PER CALL rather than cached like the underwater ones: a pop happens on a swing, not on a
-- loop, so this runs a few times a second at most and the profile lookup is not worth caching
-- around. It also means the setting takes effect on the very next swing.
--
-- Anything other than an explicit true leaves the full cap in place, so a profile that has not
-- loaded yet behaves exactly as it did before this setting existed.
local function IconCap()
	local Config = ResourceNodeCatalog.MaterialPop or {}
	local Full = math.max(1, math.floor(tonumber(Config.MaxIcons) or 8))
	if SettingsApplyController.GetSetting("ReduceOrbs") ~= true then
		return Full
	end

	return math.clamp(math.floor(tonumber(Config.ReducedMaxIcons) or 2), 1, Full)
end

local LocalPlayer = Players.LocalPlayer

-- Rising-pitch streak. Each collect during a chopping session pitches the pop up a step; the streak
-- resets to base pitch once the player has gone SoundStreakResetSeconds without collecting anything.
local StreakCount = 0
local LastCollectClock = 0

local function GetConfig()
	return ResourceNodeCatalog.MaterialPop
end

local function GetRootPart()
	local Character = LocalPlayer.Character
	return Character and Character:FindFirstChild("HumanoidRootPart")
end

-- Same recursive-by-name lookup RIVET uses for its own SFX, so the sound resolves wherever it lives
-- under SoundService.SFX. Missing sounds are not an error: the pop is silent until one is imported.
local function PlayPopSound()
	local Config = GetConfig()
	local SoundName = Config and Config.SoundName
	if not SoundName or SoundName == "" then
		return
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(SoundName, true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local RootPart = GetRootPart()
	if not RootPart then
		return
	end

	-- Advance the streak. The gap is measured against the previous COLLECT, so a pause mid-tree
	-- resets the climb just as much as finishing one does.
	local Now = os.clock()
	if Now - LastCollectClock > (Config.SoundStreakResetSeconds or 3) then
		StreakCount = 0
	end
	LastCollectClock = Now

	local Step = Config.SoundPitchStep or 0.05
	local Ceiling = Config.SoundPitchMax or 2
	local Speed = math.clamp(Template.PlaybackSpeed * (1 + (StreakCount * Step)), 0.01, Ceiling)
	StreakCount += 1

	local Sound = Template:Clone()
	Sound.PlaybackSpeed = Speed
	Sound.Parent = RootPart
	-- Pitch changes the real duration, so scale the cleanup window with it.
	Debris:AddItem(Sound, math.max(Sound.TimeLength / math.max(Speed, 0.01), 2))
	Sound:Play()
end

local function CreateIcon(Image, Position, IconSize)
	local Part = Instance.new("Part")
	Part.Name = "_MaterialPop"
	Part.Size = Vector3.new(0.2, 0.2, 0.2)
	Part.Transparency = 1
	Part.Anchored = true
	Part.CanCollide = false
	Part.CanQuery = false
	Part.CanTouch = false
	Part.CastShadow = false
	Part.Locked = true
	Part.Position = Position

	local Billboard = Instance.new("BillboardGui")
	Billboard.Size = UDim2.fromScale(IconSize, IconSize)
	Billboard.LightInfluence = 0
	Billboard.Parent = Part

	local Icon = Instance.new("ImageLabel")
	Icon.BackgroundTransparency = 1
	Icon.Size = UDim2.fromScale(1, 1)
	Icon.Image = Image
	Icon.Parent = Billboard

	Part.Parent = workspace
	return Part, Icon
end

-- Some icon artwork reads smaller than the rest at the same size, so a material may override the
-- shared IconSize. Falls back to the default whenever there is no entry, which is everything but Stone.
local function GetIconSize(MaterialName)
	local Config = GetConfig()
	local Overrides = Config and Config.IconSizes
	local Override = Overrides and MaterialName and Overrides[MaterialName]
	return tonumber(Override) or (Config and Config.IconSize) or 1.6
end

local function RunOnePop(Origin, Image, IconSize)
	local Config = GetConfig()
	local Part, Icon = CreateIcon(Image, Origin, IconSize or Config.IconSize or 1.6)

	-- Burst out: a random arc away from the node so a multi-icon pop reads as a scatter.
	local Angle = math.random() * math.pi * 2
	local Spread = Config.PopSpread or 3
	local Peak = Origin + Vector3.new(
		math.cos(Angle) * Spread * (0.5 + math.random()),
		Config.PopHeight or 4,
		math.sin(Angle) * Spread * (0.5 + math.random())
	)

	local PopTween = TweenService:Create(
		Part,
		TweenInfo.new(Config.PopSeconds or 0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Position = Peak }
	)
	PopTween:Play()
	PopTween.Completed:Wait()

	if not Part.Parent then
		return
	end

	-- Home in. Lerped per frame rather than tweened so the icon tracks the player if they keep moving.
	local FlySeconds = Config.FlySeconds or 0.34
	local Start = Part.Position
	local Elapsed = 0

	while Elapsed < FlySeconds and Part.Parent do
		Elapsed += RunService.Heartbeat:Wait()

		local RootPart = GetRootPart()
		if not RootPart then
			break
		end

		local Alpha = math.clamp(Elapsed / FlySeconds, 0, 1)
		Part.Position = Start:Lerp(RootPart.Position, Alpha * Alpha)
		Icon.ImageTransparency = math.clamp((Alpha - 0.6) / 0.4, 0, 1)
	end

	PlayPopSound()
	Part:Destroy()
end

-- Floating "+N" above the node so the amount is readable without counting icons. CLONES the authored
-- asset rather than building a label in code, so the look is owned by the artist and restyling needs
-- no code change - only the number is written in. Motion stays in config.
local function ShowAmountLabel(Origin, Amount, MaterialName)
	local Config = GetConfig()
	local LabelConfig = Config and Config.AmountLabel
	if not LabelConfig or LabelConfig.Enabled == false then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(LabelConfig.AssetFolder or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(LabelConfig.AssetName or "AmountLabel")
	if not Template or not Template:IsA("BasePart") then
		return
	end

	local Part = Template:Clone()
	Part.Anchored = true
	Part.CanCollide = false
	Part.CanQuery = false
	Part.CanTouch = false
	Part.CastShadow = false
	Part.Locked = true
	Part.Transparency = 1
	Part.CFrame = CFrame.new(Origin)

	local Billboard = Part:FindFirstChildWhichIsA("BillboardGui")
	local Text = Billboard and Billboard:FindFirstChildWhichIsA("TextLabel", true)
	if Text then
		Text.Text = string.format(LabelConfig.LabelFormat or "+%d", math.floor(Amount))
	end

	-- The material's own icon beside the number, so a pop reads as "+3 logs" at a glance rather than
	-- just "+3". Taken from the same image table the flying icons use, so the two can never disagree.
	local Icon = Billboard and Billboard:FindFirstChild("Icon")
	if Icon then
		local Image = MaterialName and Config and Config.Images and Config.Images[MaterialName]
		if Image then
			Icon.Image = Image
			Icon.Visible = true
		else
			-- No icon for this material: hide it rather than leave the previous one showing, and the
			-- label falls back to just the number.
			Icon.Visible = false
		end
	end

	Part.Parent = workspace

	local Seconds = LabelConfig.Seconds or 0.9
	TweenService:Create(
		Part,
		TweenInfo.new(Seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ CFrame = CFrame.new(Origin + Vector3.new(0, LabelConfig.RiseStuds or 3.5, 0)) }
	):Play()

	if Text then
		local Fade = TweenInfo.new(Seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		TweenService:Create(Text, Fade, { TextTransparency = 1 }):Play()

		-- The stroke has to fade too, or the outline is left hanging after the text has gone.
		local Stroke = Text:FindFirstChildOfClass("UIStroke")
		if Stroke then
			TweenService:Create(Stroke, Fade, { Transparency = 1 }):Play()
		end

		-- The icon fades on the same curve, or it is left hanging in the air after the number has
		-- faded out.
		if Icon and Icon.Visible then
			TweenService:Create(Icon, Fade, { ImageTransparency = 1 }):Play()
		end
	end

	Debris:AddItem(Part, Seconds + 0.2)
end

-- One-shot sound for a lucky double, resolved the same recursive-by-name way as every other SFX.
local function PlayBonusSound()
	local Config = ResourceNodeCatalog.MaterialBonus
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

-- Image-driven variant, for systems whose payout is not an ItemCatalog material - the merchant pays
-- currency, which has no entry in MaterialPop.Images. Same flight, stagger, pop sounds and rising
-- pitch streak as a material pop, so selling feels of a piece with gathering.
-- ShowLabel defaults to false: a "+8" over the merchant would report the ICON count, not the money
-- earned, which would be actively misleading.
function MaterialPopEffect.PlayImage(Position, Image, Count, ShowLabel)
	local Config = GetConfig()
	local IconSize = nil -- no material name here, so the shared default applies
	if not Config or Config.Enabled == false then
		return
	end

	if not ShouldPop(Position) then
		return
	end

	if typeof(Image) ~= "string" or Image == "" or typeof(Position) ~= "Vector3" then
		return
	end

	local Requested = math.max(1, math.floor(tonumber(Count) or Config.CountPerHit or 1))
	local Total = math.min(Requested, IconCap())

	for Index = 1, Total do
		task.delay((Index - 1) * (Config.SpawnStaggerSeconds or 0.1), RunOnePop, Position, Image, IconSize)
	end

	if ShowLabel then
		ShowAmountLabel(Position, Requested)
	end
end

function MaterialPopEffect.Play(Position, MaterialName, Amount)
	local Config = GetConfig()
	local IconSize = GetIconSize(MaterialName)
	if not Config or Config.Enabled == false then
		return
	end

	if not ShouldPop(Position) then
		return
	end

	local Image = Config.Images and MaterialName and Config.Images[MaterialName]
	if not Image or Image == "" then
		return
	end

	if typeof(Position) ~= "Vector3" then
		return
	end

	local Requested = math.max(1, math.floor(tonumber(Amount) or Config.CountPerHit or 1))
	local Total = math.min(Requested, IconCap())

	-- One icon per unit of material, released one at a time rather than as a single burst, so a 3-log
	-- hit visibly reads as three logs. Each icon plays its own pop on arrival (see RunOnePop), so the
	-- pops stagger with the icons and the count is audible as well as visible. Capped by IconCap,
	-- because a sawmill batch can be hundreds at once - the label still shows the real number.
	for Index = 1, Total do
		task.delay((Index - 1) * (Config.SpawnStaggerSeconds or 0.1), RunOnePop, Position, Image, IconSize)
	end

	ShowAmountLabel(Position, Requested, MaterialName)
end

-- Lucky-double popup. Clones the authored asset rather than building a label in code, so the look is
-- owned by the artist and restyling needs no code change. The server decides whether a bonus happened;
-- this only renders it.
function MaterialPopEffect.ShowBonus(Origin, Multiplier)
	local Config = ResourceNodeCatalog.MaterialBonus
	if not Config or Config.Enabled == false then
		return
	end

	local Value = tonumber(Multiplier) or 1
	if Value <= 1 or typeof(Origin) ~= "Vector3" then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Config.AssetFolder or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(Config.AssetName or "BonusLabel")
	if not Template or not Template:IsA("BasePart") then
		return
	end

	local Part = Template:Clone()
	Part.Anchored = true
	Part.CanCollide = false
	Part.CanQuery = false
	Part.CanTouch = false
	Part.CastShadow = false
	Part.Locked = true
	Part.Transparency = 1

	-- Offset above the material pop so the two labels do not overlap.
	local Start = Origin + Vector3.new(0, Config.HeightOffset or 2.2, 0)
	Part.CFrame = CFrame.new(Start)

	local Billboard = Part:FindFirstChildWhichIsA("BillboardGui")
	local Text = Billboard and Billboard:FindFirstChildWhichIsA("TextLabel", true)
	if Text then
		Text.Text = string.format(Config.LabelFormat or "%dX", Value)
	end

	Part.Parent = workspace

	local Seconds = Config.Seconds or 1.1
	TweenService:Create(
		Part,
		TweenInfo.new(Seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ CFrame = CFrame.new(Start + Vector3.new(0, Config.RiseStuds or 4, 0)) }
	):Play()

	if Text then
		local Fade = TweenInfo.new(Seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		TweenService:Create(Text, Fade, { TextTransparency = 1 }):Play()

		local Stroke = Text:FindFirstChildOfClass("UIStroke")
		if Stroke then
			TweenService:Create(Stroke, Fade, { Transparency = 1 }):Play()
		end
	end

	PlayBonusSound()
	Debris:AddItem(Part, Seconds + 0.2)
end

return MaterialPopEffect