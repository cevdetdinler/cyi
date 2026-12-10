-- ProcessingController.luau
-- Client feel for resource processing: the saw sound while a station is converting, the sawmill's own
-- animation (spinning blade, blade particles, a log riding down the bed), and the top banner
-- announcing a material the player has just unlocked for the first time.
--
-- The server owns every conversion and every unlock; this module only reacts to the two remotes it
-- is told about and never grants or claims anything. Every sawmill visual is local-only.
--
-- UI CONTRACT:
--   StarterGui.GameUI.MaterialUnlockBanner.Content (CanvasGroup) { Icon (ImageLabel),
--     Labels { Title (TextLabel), Material (TextLabel) } }
--   The whole banner fades as ONE CanvasGroup, so text, gradients, strokes and icon fade together
--   instead of the text vanishing while its outline stays solid. A missing banner is skipped
--   silently, so the UI can be re-authored freely.
--
-- WORLD CONTRACT (see ProcessingConfig.Sawmill):
--   workspace.GAME.Plots.<LocalPlayer>..Sawmill, containing Sawmill_Base (the bed) and SAWBLADE (the
--   disc, with its ParticleEmitters inside). Resolved lazily and re-resolved if the plot respawns.
--
-- API:
--   ProcessingController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ContentProvider = game:GetService("ContentProvider")
local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ProcessingConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("ProcessingConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))

-- Shared material feedback, also used by resource chopping. It is material-agnostic (keyed by item
-- name), so the sawmill reuses it for planks rather than growing a second copy of the same effect.
-- Worth relocating out of Resources into its own category if a third system picks it up.
local MaterialPopEffect = require(script.Parent.Parent:WaitForChild("Resources"):WaitForChild("MaterialPopEffect"))
local BannerQueue = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("BannerQueue"))

local ProcessingController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local ActiveSaw = nil
local BannerToken = 0

-- Sawmill visuals. Resolved lazily and cached; the cache is dropped whenever any piece leaves the
-- world, so a plot respawn or a re-authored model is picked up without a rejoin.
local Sawmill = nil
local BladeAngle = 0
local SpinUntil = 0
local ParticlesUntil = 0
local LogPassActive = false

-- The saw is a per-tick sound rather than a loop, so overlapping ticks would stack copies. Reusing a
-- single instance and restarting it keeps it to one voice however fast the station ticks.
local function PlaySawSound()
	local SoundName = ProcessingConfig.SoundName
	if not SoundName or SoundName == "" then
		return
	end

	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	if ActiveSaw and ActiveSaw.Parent and ActiveSaw.IsPlaying then
		return
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(SoundName, true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Sound = Template:Clone()
	Sound.Parent = Root
	ActiveSaw = Sound
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
	Sound:Play()
end

-- ---------------------------------------------------------------------------------------------
-- Sawmill visuals
-- ---------------------------------------------------------------------------------------------

-- Resolves the station pad inside the LOCAL player's own plot. Only used to position the burst, so a
-- miss just means no particles rather than anything going wrong.
local function ResolveStationPad()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	if not Plot then
		return nil
	end

	for _, Descendant in ipairs(Plot:GetDescendants()) do
		if Descendant.Name == ProcessingConfig.StationPartName and Descendant:IsA("BasePart") then
			return Descendant
		end
	end

	return nil
end

-- Particle burst on the pad each time a batch converts. The asset is an Attachment, which cannot live
-- in the world alone, so it is parented to a throwaway anchored holder. Cleanup outlives the longest
-- particle so nothing is cut off mid-flight.
local function PlayPadVfx()
	local Config = ProcessingConfig
	local Pad = ResolveStationPad()
	if not Pad then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Config.PadVfxFolderName or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(Config.PadVfxName or "Expand")
	if not Template or not Template:IsA("Attachment") then
		return
	end

	local Holder = Instance.new("Part")
	Holder.Name = "_ProcessPadVfx"
	Holder.Size = Vector3.new(0.2, 0.2, 0.2)
	Holder.Transparency = 1
	Holder.Anchored = true
	Holder.CanCollide = false
	Holder.CanQuery = false
	Holder.CanTouch = false
	Holder.CastShadow = false
	Holder.Locked = true
	Holder.CFrame = CFrame.new(Pad.Position + Vector3.new(0, Config.PadVfxHeight or 0.5, 0))

	local Attachment = Template:Clone()
	Attachment.Parent = Holder

	local Emitters = {}
	local LongestLifetime = 0
	for _, Descendant in ipairs(Attachment:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Emitters[#Emitters + 1] = Descendant
			Descendant.Enabled = true
			LongestLifetime = math.max(LongestLifetime, Descendant.Lifetime.Max)
		end
	end

	if #Emitters == 0 then
		Holder:Destroy()
		return
	end

	Holder.Parent = workspace

	local ActiveSeconds = Config.PadVfxSeconds or 0.15
	task.delay(ActiveSeconds, function()
		for _, Emitter in ipairs(Emitters) do
			if Emitter.Parent then
				Emitter.Enabled = false
			end
		end
	end)

	Debris:AddItem(Holder, ActiveSeconds + LongestLifetime + 0.25)
end

local function IsSawmillValid()
	if not Sawmill then
		return false
	end

	return Sawmill.Base.Parent ~= nil
		and Sawmill.Blade.Parent ~= nil
		and Sawmill.Base:IsDescendantOf(workspace)
end

local function ResolveSawmill()
	if IsSawmillValid() then
		return Sawmill
	end

	Sawmill = nil

	local Config = ProcessingConfig.Sawmill
	if not Config then
		return nil
	end

	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local Model = Plot and Plot:FindFirstChild(Config.ModelName, true)
	if not Model then
		return nil
	end

	local Base = Model:FindFirstChild(Config.BaseName, true)
	local Blade = Model:FindFirstChild(Config.BladeName, true)
	if not Base or not Base:IsA("BasePart") or not Blade or not Blade:IsA("BasePart") then
		return nil
	end

	local Emitters = {}
	for _, Descendant in ipairs(Blade:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			table.insert(Emitters, Descendant)
		end
	end

	-- The blade's authored frame is the rest pose every spin is measured from, so repeated spins can
	-- never drift the blade away from where the artist placed it.
	Sawmill = {
		Base = Base,
		Blade = Blade,
		BladeRest = Blade.CFrame,
		Emitters = Emitters,
	}

	BladeAngle = 0
	return Sawmill
end

-- Sends one log prop down the bed. The bed's LONGEST horizontal axis is the travel axis, so this
-- works whatever way the model is rotated on the island.
local function RunLogPass()
	-- Exactly one log on the bed at a time. With MaxPerTick unlimited a whole stack converts in a
	-- single tick anyway, but this also stops a burst of ticks stacking props on top of each other.
	if LogPassActive then
		return
	end

	local Resolved = ResolveSawmill()
	if not Resolved then
		return
	end

	local Config = ProcessingConfig.Sawmill
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Config.LogAssetFolder)
	local Template = Folder and Folder:FindFirstChild(Config.LogAssetName)
	if not Template or not Template:IsA("BasePart") then
		return
	end

	local Base = Resolved.Base
	local TravelAlongX = Base.Size.X >= Base.Size.Z
	local Length = TravelAlongX and Base.Size.X or Base.Size.Z
	local Axis = TravelAlongX and Vector3.xAxis or Vector3.zAxis

	local Sign = Config.LogTravelReversed and -1 or 1
	local Height = (Base.Size.Y / 2) + (Config.LogHeightOffset or 0.5)
	local Rotation = Config.LogRotation or CFrame.new()

	local StartCFrame = Base.CFrame * CFrame.new((Axis * (-Sign * Length / 2)) + Vector3.new(0, Height, 0)) * Rotation
	local EndCFrame = Base.CFrame * CFrame.new((Axis * (Sign * Length / 2)) + Vector3.new(0, Height, 0)) * Rotation

	local Log = Template:Clone()
	Log.Anchored = true
	Log.CanCollide = false
	Log.CanQuery = false
	Log.CanTouch = false
	Log.CastShadow = false
	Log.Locked = true
	Log.CFrame = StartCFrame

	if Config.LogStripHighlight then
		for _, Descendant in ipairs(Log:GetDescendants()) do
			if Descendant:IsA("Highlight") then
				Descendant:Destroy()
			end
		end
	end

	Log.Parent = workspace
	LogPassActive = true

	local Seconds = Config.LogTravelSeconds or 0.45
	TweenService:Create(Log, TweenInfo.new(Seconds, Enum.EasingStyle.Linear), { CFrame = EndCFrame }):Play()
	Debris:AddItem(Log, Seconds + 0.1)
	task.delay(Seconds, function()
		LogPassActive = false
	end)
end

local function PulseSawmill(OutputName, Amount)
	local Resolved = ResolveSawmill()
	if not Resolved then
		return
	end

	local Config = ProcessingConfig.Sawmill
	local Now = os.clock()
	SpinUntil = Now + (Config.BladeSpinLingerSeconds or 0.6)
	ParticlesUntil = Now + (Config.ParticleSeconds or 0.25)

	for _, Emitter in ipairs(Resolved.Emitters) do
		Emitter.Enabled = true
	end

	RunLogPass()

	-- Output material bursts from the blade and flies to the player, same effect as chopping. The
	-- amount is whatever the server actually granted; MaterialPopEffect caps the icon count itself.
	if OutputName then
		local Origin = Resolved.Blade.Position + Vector3.new(0, Config.PopHeightOffset or 1.5, 0)
		MaterialPopEffect.Play(Origin, OutputName, Amount)
	end
end

-- One shared loop rather than a task per tick: conversions arrive faster than the spin lingers, so
-- per-tick loops would stack and fight over the same blade.
local function StepSawmill(DeltaTime)
	if not IsSawmillValid() then
		return
	end

	local Config = ProcessingConfig.Sawmill
	local Now = os.clock()

	if Now < SpinUntil then
		BladeAngle += (Config.BladeSpinSpeed or 18) * DeltaTime
		-- The blade is a disc, so its THIN axis is the spin axis. On this mesh that is local Z.
		Sawmill.Blade.CFrame = Sawmill.BladeRest * CFrame.Angles(0, 0, BladeAngle)
	end

	if ParticlesUntil > 0 and Now >= ParticlesUntil then
		ParticlesUntil = 0
		for _, Emitter in ipairs(Sawmill.Emitters) do
			if Emitter.Parent then
				Emitter.Enabled = false
			end
		end
	end
end

local function GetBanner()
	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 15)
	local Banner = GameUI and GameUI:FindFirstChild("MaterialUnlockBanner")
	local Content = Banner and Banner:FindFirstChild("Content")
	if Content and Content:FindFirstChild("Title", true) and Content:FindFirstChild("Material", true) then
		return Banner, Content
	end

	return nil, nil
end

local function ShowUnlockBanner(ItemName, DisplayName)
	local Banner, Content = GetBanner()
	if not Banner then
		return
	end

	-- A token guards against a second unlock landing mid-animation and the earlier timer hiding the
	-- banner out from under the newer one.
	BannerToken += 1
	local Token = BannerToken

	-- Headline chosen by the item's TYPE: a crafted Good is not a material, and announcing a pot
	-- as one reads wrong when it never appears in the material row.
	local ItemEntry = ItemCatalog.Items[ItemName]
	local ItemType = ItemEntry and ItemEntry.ItemType or "Material"
	local ByType = ProcessingConfig.UnlockBannerTitleByType or {}
	Content:FindFirstChild("Title", true).Text = ByType[ItemType]
		or ProcessingConfig.UnlockBannerTitle
		or "NEW MATERIAL"
	Content:FindFirstChild("Material", true).Text = tostring(DisplayName)

	-- Icon comes from the item's own catalog entry, so a material shows its real icon with no extra
	-- config. Materials without an Image simply hide the icon and the text re-centres on its own.
	local Icon = Content:FindFirstChild("Icon")
	if Icon then
		local Entry = ItemCatalog.Items and ItemName and ItemCatalog.Items[ItemName]
		local Image = Entry and Entry.Image
		Icon.Image = Image or ""
		Icon.Visible = (Image ~= nil and Image ~= "")
	end

	Banner.Visible = true

	local FadeIn = TweenService:Create(Content, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { GroupTransparency = 0 })
	FadeIn:Play()

	task.delay(ProcessingConfig.UnlockBannerSeconds or 2.5, function()
		if BannerToken ~= Token or not Content.Parent then
			return
		end

		local FadeOut = TweenService:Create(Content, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { GroupTransparency = 1 })
		FadeOut:Play()

		task.delay(0.45, function()
			if BannerToken == Token and Banner.Parent then
				Banner.Visible = false
			end
		end)
	end)
end

-- Same problem, same fix as the plot-unlock banner: the material icon is only fetched at the instant
-- the banner shows, so the first unlock of a session pops in with an empty icon slot. Every material
-- that CAN unlock is pulled resident up front instead.
local function PreloadMaterialIcons()
	local Banner = GetBanner()
	local Parent = Banner and Banner.Parent
	if not Parent then
		return
	end

	local Holders = {}
	local Seen = {}

	for _, Entry in pairs(ItemCatalog.Items or {}) do
		local Image = Entry and Entry.Image
		if typeof(Image) == "string" and Image ~= "" and not Seen[Image] then
			Seen[Image] = true

			local Holder = Instance.new("ImageLabel")
			Holder.Name = "_IconPreload"
			Holder.Image = Image
			Holder.Visible = false
			Holder.Size = UDim2.fromOffset(1, 1)
			Holder.BackgroundTransparency = 1
			Holder.Parent = Parent
			Holders[#Holders + 1] = Holder
		end
	end

	if #Holders == 0 then
		return
	end

	pcall(function()
		ContentProvider:PreloadAsync(Holders)
	end)

	for _, Holder in ipairs(Holders) do
		Holder:Destroy()
	end
end

function ProcessingController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	RunService.Heartbeat:Connect(StepSawmill)

	task.spawn(function()
		-- The banner is left visible in StarterGui during design work, so hide it until something
		-- actually unlocks. PlotExpansionController does the same for its banner.
		local Banner = GetBanner()
		if Banner then
			Banner.Visible = false
		end

		-- Spawned: preloading yields on the network and nothing below should wait on it.
		task.spawn(PreloadMaterialIcons)
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Folder = Communication:WaitForChild("GAME"):WaitForChild("Processing")

		Folder:WaitForChild("Processed").OnClientEvent:Connect(function(_, OutputName, Amount)
			PlaySawSound()
			PlayPadVfx()
			PulseSawmill(OutputName, Amount)
		end)

		Folder:WaitForChild("MaterialUnlocked").OnClientEvent:Connect(function(ItemName, DisplayName)
			-- Queued rather than shown directly: this banner and the plot-unlock banner are both anchored
			-- top-centre, and processing a log right after buying the sawmill plot is enough to collide
			-- them. The queue also guarantees the plot unlock is seen first when both are pending.
			BannerQueue.Enqueue({
				Priority = BannerQueue.Priority.MaterialUnlock,
				Seconds = (ProcessingConfig.UnlockBannerSeconds or 2.5) + 0.45,
				Show = function()
					ShowUnlockBanner(ItemName, DisplayName)
				end,
			})
		end)
	end)
end

return ProcessingController