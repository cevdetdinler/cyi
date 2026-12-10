-- MushroomCutscene.luau
-- The first time the Mega Mushroom falls: Spore Bloom -> Path to Autumn (v3.9.283).
-- See Shared.CONFIG.World.MushroomCutsceneConfig for the story and every number.
--
-- ENTIRELY CLIENT SIDE, like the Grasslands void. The spores, the pulsing lights, the Autumn Heights
-- vision and the title card are created on this client and exist in nobody else's game. Nothing is
-- requested, granted or saved here - the seed was granted by the server on the kill already.
--
-- THE PLAYER STAYS ON THEIR ISLAND and the camera travels. That is the difference from the void that
-- matters most for safety: their character is standing among live nodes, machines and prompts the
-- whole time, so movement, the tool and every ProximityPrompt are locked out for the duration and
-- given back on every exit.
--
-- ============================================================================================
-- TEARDOWN IS THE ONLY PART THAT CAN HURT ANYONE, and it is the same five-path guarantee the void
-- has: the normal end, a MaxSeconds timeout, CharacterAdded, Humanoid.Died, and the pcall around the
-- setup and the per-frame step. Stop() is idempotent and every step in it is guarded on its own.
-- Skip goes through the same Stop.
-- ============================================================================================
--
-- API:
--   MushroomCutscene.Play(Biome, Options?) -> boolean Started
--   MushroomCutscene.IsPlaying() -> boolean
--   MushroomCutscene.Stop()
--
-- Options:
--   OnHide      called once, when the Mega Mushroom should vanish (inside the spore burst). If the
--               scene ends before then - skip, death, timeout - Stop() calls it, so the tree is always
--               hidden exactly once.
--   OnFinished  called once, from Stop(), however the scene ended, with one argument: SeedShown
--               (true if the seed-in-hands beat played). MegaTreeController schedules the
--               fireworks from here rather than from a fixed duration, so a skip does not leave them
--               waiting twenty seconds.
--
-- Play returns FALSE if it refuses (disabled, already running, no character, no Mega Mushroom tile on
-- this island). The caller must then fall back to the plain kill.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local StarterGui = game:GetService("StarterGui")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")
local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local ProximityPromptService = game:GetService("ProximityPromptService")

local GameFolder = script.Parent.Parent
local Shared = ReplicatedStorage:WaitForChild("Shared")
local CONFIG = Shared:WaitForChild("CONFIG")

local BaseConfig = require(CONFIG:WaitForChild("World"):WaitForChild("MushroomCutsceneConfig"))

-- ONE SCENE, ANY BOSS (v3.9.290). Every Config.X read in this file goes through this proxy: the
-- running boss biome's entry in MushroomCutsceneConfig.Biomes first, then the shared defaults. So a
-- new biome's scene is a BiomeConfig.MegaTreeCutscenes line plus, optionally, a Biomes entry
-- overriding only what differs (colours, title, which nodes pulse) - never a copy of this module.
-- ActiveOverrides is set by Play and cleared at the very end of Stop.
local ActiveOverrides = nil
local Config = setmetatable({}, {
	__index = function(_, Key)
		if ActiveOverrides ~= nil then
			local Value = ActiveOverrides[Key]
			if Value ~= nil then
				return Value
			end
		end
		return BaseConfig[Key]
	end,
})
local BiomeConfig = require(CONFIG:WaitForChild("World"):WaitForChild("BiomeConfig"))
local ItemCatalog = require(CONFIG:WaitForChild("Content"):WaitForChild("ItemCatalog"))
local MegaTreeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("World"):WaitForChild("MegaTreeUtils"))
local ScreenFade = require(script.Parent:WaitForChild("ScreenFade"))
local AudioBlackout = require(script.Parent:WaitForChild("AudioBlackout"))

local MushroomCutscene = {}

local LocalPlayer = Players.LocalPlayer

local RENDER_NAME = "MushroomCutsceneStep"
local SKIP_ACTION = "MushroomCutsceneSkip"
local SOUND_PREFIX = "_Cutscene"

-- Live state. RunToken rises on every start AND stop, so a delayed callback from an earlier run can
-- tell it is stale and do nothing.
local Running = false
local RunToken = 0
local Saved = nil
local Folder = nil
local Gui = nil
local Grade = nil
local RenderBound = false
local SkipBound = false
local Watchers = {}
local AmbienceSounds = {}
local BlackoutToken = nil
local Hooks = nil -- { OnHide, OnFinished, HideCalled, FinishedCalled }

-- ---------------------------------------------------------------------------------------------
-- Small helpers
-- ---------------------------------------------------------------------------------------------

local function Ease(P)
	P = math.clamp(P, 0, 1)
	return P * P * (3 - 2 * P)
end

local function EaseOutQuad(P)
	P = math.clamp(P, 0, 1)
	return 1 - (1 - P) * (1 - P)
end

local function EaseInQuad(P)
	P = math.clamp(P, 0, 1)
	return P * P
end

local function EaseOutBack(P)
	P = math.clamp(P, 0, 1)
	local C1, C3 = 1.4, 2.4
	return 1 + C3 * (P - 1) ^ 3 + C1 * (P - 1) ^ 2
end

local function Flat(V)
	local F = Vector3.new(V.X, 0, V.Z)
	return F.Magnitude > 0.001 and F.Unit or Vector3.new(0, 0, -1)
end

local function GetCharacter()
	local Character = LocalPlayer.Character
	if not Character then
		return nil, nil, nil, nil
	end
	local Humanoid = Character:FindFirstChildOfClass("Humanoid")
	local Root = Character:FindFirstChild("HumanoidRootPart")
	local Animator = Humanoid and Humanoid:FindFirstChildOfClass("Animator")
	return Character, Humanoid, Root, Animator
end

local function GetGameAssets()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	return Assets and Assets:FindFirstChild("GAME")
end

-- "Cutscene.CutsceneVFX" -> Assets.GAME.Cutscene.CutsceneVFX, or nil.
local function ResolveAssetPath(Path)
	local Node = GetGameAssets()
	for Part in string.gmatch(tostring(Path or ""), "[^%.]+") do
		Node = Node and Node:FindFirstChild(Part)
	end
	return Node
end

local function GetLand()
	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	return Plot and Plot:FindFirstChild("Land")
end

-- ---------------------------------------------------------------------------------------------
-- Sound
-- ---------------------------------------------------------------------------------------------

-- WHAT THE BLACKOUT MUST NOT SILENCE: everything this file plays (by NAME prefix - an ancestry test
-- goes stale across the deferred DescendantAdded, see MegaTreeCutscene) and the Mega Mushroom's own
-- destruction layers, which MegaTreeController started a moment before this scene took over and
-- parents to its "_MegaTreeAudio" holder. Cutting the fall off mid-clip would be the one thing
-- worse than not having a cutscene.
local function IsExemptSound(Sound)
	if string.sub(Sound.Name, 1, #SOUND_PREFIX) == SOUND_PREFIX then
		return true
	end
	local Parent = Sound.Parent
	return Parent ~= nil and Parent.Name == "_MegaTreeAudio"
end

local function CloneSfx(Name)
	if not Name or Name == "" then
		return nil
	end
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(Name, true)
	if not Template or not Template:IsA("Sound") then
		warn(string.format("[MushroomCutscene] sound %q not found in SoundService.SFX", tostring(Name)))
		return nil
	end
	return Template:Clone()
end

local function PlayGlobalSound(Name, Volume, Pitch)
	local Sound = CloneSfx(Name)
	if not Sound then
		return
	end
	if Volume then
		Sound.Volume = Volume
	end
	if Pitch then
		Sound.PlaybackSpeed = Pitch
	end
	Sound.Name = SOUND_PREFIX .. Sound.Name
	Sound.Parent = SoundService
	Sound:Play()
	Debris:AddItem(Sound, math.max(Sound.TimeLength / math.max(0.05, Sound.PlaybackSpeed), 6))
end

local function StopAmbience()
	for _, Sound in ipairs(AmbienceSounds) do
		pcall(function()
			Sound:Destroy()
		end)
	end
	table.clear(AmbienceSounds)
	-- Any one-shot still ringing, so a skip does not leave a sting playing over the real world.
	for _, Child in ipairs(SoundService:GetChildren()) do
		if Child:IsA("Sound") and string.sub(Child.Name, 1, #SOUND_PREFIX) == SOUND_PREFIX then
			pcall(function()
				Child:Destroy()
			end)
		end
	end
end

local function StartAmbience()
	local Bed = CloneSfx(Config.AmbienceBedName)
	if not Bed then
		return
	end
	Bed.Name = SOUND_PREFIX .. "MushroomBed"
	Bed.Looped = true
	Bed.Volume = 0
	Bed.Parent = SoundService
	Bed:Play()
	TweenService:Create(Bed, TweenInfo.new(math.max(0.1, tonumber(Config.AmbienceFadeSeconds) or 2)), {
		Volume = tonumber(Config.AmbienceBedVolume) or 0.5,
	}):Play()
	table.insert(AmbienceSounds, Bed)
end

-- ---------------------------------------------------------------------------------------------
-- Hands empty (copied from MegaTreeCutscene - the same remote, the same reasons)
-- ---------------------------------------------------------------------------------------------

local function UnequipTools()
	pcall(function()
		local Communication = ReplicatedStorage:FindFirstChild("Communication")
		local Game = Communication and Communication:FindFirstChild("GAME")
		local Resources = Game and Game:FindFirstChild("Resources")
		local Remote = Resources and Resources:FindFirstChild("EquipTool")
		if Remote then
			Remote:FireServer(nil)
		end
	end)
	pcall(function()
		local ResourcesFolder = GameFolder:FindFirstChild("Resources")
		local Animator = ResourcesFolder and ResourcesFolder:FindFirstChild("ToolAnimator")
		if Animator then
			require(Animator).SetHeldTool(nil)
		end
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Capture and restore
-- ---------------------------------------------------------------------------------------------

local function Capture()
	local Character, Humanoid, Root = GetCharacter()
	local Camera = workspace.CurrentCamera
	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")

	local Snapshot = {
		CameraType = Camera and Camera.CameraType,
		CameraCFrame = Camera and Camera.CFrame,
		CameraSubject = Camera and Camera.CameraSubject,
		FieldOfView = Camera and Camera.FieldOfView,
		Character = Character,
		Root = Root,
		RootAnchored = Root and Root.Anchored,
		Humanoid = Humanoid,
		WalkSpeed = Humanoid and Humanoid.WalkSpeed,
		JumpPower = Humanoid and Humanoid.JumpPower,
		JumpHeight = Humanoid and Humanoid.JumpHeight,
		AutoRotate = Humanoid and Humanoid.AutoRotate,
		PromptsEnabled = ProximityPromptService.Enabled,
		Guis = {},
	}

	if PlayerGui then
		for _, Child in ipairs(PlayerGui:GetChildren()) do
			if Child:IsA("ScreenGui") and Child.Name ~= "ScreenFade" and Child.Name ~= "MegaTreeFlash"
				and string.sub(Child.Name, 1, #SOUND_PREFIX) ~= SOUND_PREFIX
			then
				table.insert(Snapshot.Guis, { Gui = Child, Enabled = Child.Enabled })
			end
		end
	end

	pcall(function()
		Snapshot.CoreGui = StarterGui:GetCoreGuiEnabled(Enum.CoreGuiType.All)
	end)

	Snapshot.DepthOfField = Lighting:FindFirstChildOfClass("DepthOfFieldEffect")
	if Snapshot.DepthOfField then
		Snapshot.DepthOfFieldEnabled = Snapshot.DepthOfField.Enabled
	end
	local Blur = Lighting:FindFirstChild("Blur")
	if Blur and Blur:IsA("BlurEffect") then
		Snapshot.Blur = Blur
		Snapshot.BlurSize = Blur.Size
	end

	return Snapshot
end

local function SetHudShown(Snapshot, Shown)
	for _, Entry in ipairs(Snapshot.Guis or {}) do
		if Entry.Gui and Entry.Gui.Parent then
			Entry.Gui.Enabled = Shown and Entry.Enabled or false
		end
	end
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, Shown and (Snapshot.CoreGui ~= false) or false)
	end)
	pcall(function()
		StarterGui:SetCore("TopbarEnabled", Shown)
	end)
end

-- STANDING STILL, NOT FLOATING. Unlike the void there is no Physics state here: the player is on
-- solid ground, and the default Animate script should keep them in a natural idle.
local function Freeze(Snapshot)
	local Humanoid, Root = Snapshot.Humanoid, Snapshot.Root
	if Humanoid then
		Humanoid.WalkSpeed = 0
		Humanoid.JumpPower = 0
		Humanoid.JumpHeight = 0
		Humanoid.AutoRotate = false
		Humanoid:Move(Vector3.zero)
	end
	if Root then
		Root.AssemblyLinearVelocity = Vector3.zero
		Root.AssemblyAngularVelocity = Vector3.zero
		Root.Anchored = true
	end
	-- Nothing behind the camera's back: no prompt can be held while the player cannot see it.
	ProximityPromptService.Enabled = false
	if Snapshot.DepthOfField then
		Snapshot.DepthOfField.Enabled = false
	end
	if Snapshot.Blur then
		Snapshot.Blur.Size = 0
	end
	SetHudShown(Snapshot, false)
end

-- ---------------------------------------------------------------------------------------------
-- Stop
-- ---------------------------------------------------------------------------------------------

local function CallHook(Name, Flag, ...)
	if not Hooks or Hooks[Flag] then
		return
	end
	Hooks[Flag] = true
	local Hook = Hooks[Name]
	if type(Hook) == "function" then
		local Ok, Err = pcall(Hook, ...)
		if not Ok then
			warn("[MushroomCutscene] " .. Name .. " threw: " .. tostring(Err))
		end
	end
end

function MushroomCutscene.Stop()
	if not Running then
		return
	end
	Running = false
	RunToken += 1

	local Snapshot = Saved
	Saved = nil

	if RenderBound then
		RenderBound = false
		pcall(function()
			RunService:UnbindFromRenderStep(RENDER_NAME)
		end)
	end

	if SkipBound then
		SkipBound = false
		pcall(function()
			ContextActionService:UnbindAction(SKIP_ACTION)
		end)
	end

	for _, Connection in ipairs(Watchers) do
		pcall(function()
			Connection:Disconnect()
		end)
	end
	table.clear(Watchers)

	pcall(StopAmbience)

	-- The world gets its sound back - the single funnel every exit reaches.
	if BlackoutToken then
		pcall(AudioBlackout.End, BlackoutToken)
		BlackoutToken = nil
	end

	if Folder then
		pcall(function()
			Folder:Destroy()
		end)
		Folder = nil
	end
	if Gui then
		pcall(function()
			Gui:Destroy()
		end)
		Gui = nil
	end
	if Grade then
		pcall(function()
			Grade:Destroy()
		end)
		Grade = nil
	end

	pcall(function()
		LocalPlayer:SetAttribute("InCutscene", nil)
	end)

	-- The tree is hidden exactly once whatever happened: a skip in the first second still takes it.
	CallHook("OnHide", "HideCalled")

	if Snapshot then
		local Root = Snapshot.Root
		if Root and Root.Parent then
			pcall(function()
				Root.AssemblyLinearVelocity = Vector3.zero
				Root.AssemblyAngularVelocity = Vector3.zero
				Root.Anchored = Snapshot.RootAnchored == true
			end)
		end

		local Humanoid = Snapshot.Humanoid
		if Humanoid and Humanoid.Parent then
			pcall(function()
				Humanoid.WalkSpeed = Snapshot.WalkSpeed or 16
				Humanoid.JumpPower = Snapshot.JumpPower or 50
				Humanoid.JumpHeight = Snapshot.JumpHeight or 7.2
				Humanoid.AutoRotate = Snapshot.AutoRotate ~= false
			end)
		end

		pcall(function()
			ProximityPromptService.Enabled = Snapshot.PromptsEnabled ~= false
		end)

		local Camera = workspace.CurrentCamera
		if Camera then
			pcall(function()
				Camera.CameraType = Snapshot.CameraType or Enum.CameraType.Custom
				if Snapshot.CameraSubject and Snapshot.CameraSubject.Parent then
					Camera.CameraSubject = Snapshot.CameraSubject
				elseif Humanoid and Humanoid.Parent then
					Camera.CameraSubject = Humanoid
				end
				Camera.FieldOfView = Snapshot.FieldOfView or 70
				if Snapshot.CameraCFrame then
					Camera.CFrame = Snapshot.CameraCFrame
				end
			end)
		end

		pcall(SetHudShown, Snapshot, true)

		pcall(function()
			if Snapshot.DepthOfField and Snapshot.DepthOfField.Parent then
				Snapshot.DepthOfField.Enabled = Snapshot.DepthOfFieldEnabled ~= false
			end
			if Snapshot.Blur and Snapshot.Blur.Parent then
				Snapshot.Blur.Size = Snapshot.BlurSize or 0
			end
		end)
	end

	-- LAST, after the player has everything back: whoever started us gets to schedule what follows.
	-- SeedShown tells the caller whether the seed was already put in the player's hands, so a skip
	-- before that beat still gets the ordinary seed pop and a full run does not get it twice.
	CallHook("OnFinished", "FinishedCalled", Hooks and Hooks.SeedShown == true)
	Hooks = nil
	ActiveOverrides = nil
end

function MushroomCutscene.IsPlaying()
	return Running
end

-- ---------------------------------------------------------------------------------------------
-- The UI: letterbox, title card, skip
-- ---------------------------------------------------------------------------------------------

local function BuildGui()
	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not PlayerGui then
		return nil
	end

	local Screen = Instance.new("ScreenGui")
	Screen.Name = SOUND_PREFIX .. "MushroomUI"
	Screen.IgnoreGuiInset = true
	Screen.ResetOnSpawn = false
	Screen.DisplayOrder = 40
	Screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	local function Bar(Name, AnchorY)
		local F = Instance.new("Frame")
		F.Name = Name
		F.AnchorPoint = Vector2.new(0, AnchorY)
		F.Position = UDim2.fromScale(0, AnchorY)
		F.Size = UDim2.fromScale(1, 0)
		F.BackgroundColor3 = Color3.new(0, 0, 0)
		F.BorderSizePixel = 0
		F.Parent = Screen
		return F
	end
	Bar("TopBar", 0)
	Bar("BottomBar", 1)

	-- The pop's screen flash: a white sheet behind the bars, kicked to near-opaque and faded.
	local Flash = Instance.new("Frame")
	Flash.Name = "Flash"
	Flash.Size = UDim2.fromScale(1, 1)
	Flash.BackgroundColor3 = Color3.fromRGB(245, 225, 255)
	Flash.BackgroundTransparency = 1
	Flash.BorderSizePixel = 0
	Flash.ZIndex = 0
	Flash.Parent = Screen

	local Card = Instance.new("Frame")
	Card.Name = "Card"
	Card.AnchorPoint = Vector2.new(0.5, 0.5)
	Card.Position = UDim2.fromScale(0.5, 0.42)
	Card.Size = UDim2.fromScale(0.7, 0.24)
	Card.BackgroundTransparency = 1
	Card.Visible = false
	Card.Parent = Screen
	local CardScale = Instance.new("UIScale")
	CardScale.Parent = Card

	-- Source Sans Pro Black (v3.9.269) for the whole title card - kicker, "Autumn Heights" and Skip. Was
	-- Fredoka One.
	-- Heavy, NOT "Black" (v3.9.318): Enum.FontWeight has no Black - 900 is Heavy, which IS Source Sans
	-- Pro Black. "Black" threw here, inside Play's setup pcall, so every cutscene tore itself down before
	-- a frame and players got the plain kill. (First fixed as a live-only hotfix and lost when the place
	-- was next published from CYI - TESTING - this line must exist in BOTH places.)
	local CardFont = Font.new("rbxasset://fonts/families/SourceSansPro.json", Enum.FontWeight.Heavy)

	local Kicker = Instance.new("TextLabel")
	Kicker.Name = "Kicker"
	Kicker.BackgroundTransparency = 1
	Kicker.AnchorPoint = Vector2.new(0.5, 0)
	Kicker.Position = UDim2.fromScale(0.5, 0)
	Kicker.Size = UDim2.fromScale(1, 0.3)
	Kicker.FontFace = CardFont
	Kicker.TextScaled = true
	Kicker.Text = tostring(Config.CardKicker or "")
	Kicker.TextColor3 = Color3.new(1, 1, 1)
	Kicker.Parent = Card
	local KickerStroke = Instance.new("UIStroke")
	KickerStroke.Color = Color3.fromRGB(40, 20, 10)
	KickerStroke.Thickness = 3
	KickerStroke.Parent = Kicker

	local Title = Instance.new("TextLabel")
	Title.Name = "Title"
	Title.BackgroundTransparency = 1
	Title.AnchorPoint = Vector2.new(0.5, 1)
	Title.Position = UDim2.fromScale(0.5, 1)
	Title.Size = UDim2.fromScale(1, 0.68)
	Title.FontFace = CardFont
	Title.TextScaled = true
	Title.Text = tostring(Config.CardTitle or "")
	Title.TextColor3 = Color3.new(1, 1, 1)
	Title.Parent = Card
	local TitleGradient = Instance.new("UIGradient")
	TitleGradient.Rotation = 90
	TitleGradient.Color = ColorSequence.new(Color3.fromRGB(255, 196, 70), Color3.fromRGB(240, 96, 30))
	TitleGradient.Parent = Title
	local TitleStroke = Instance.new("UIStroke")
	TitleStroke.Color = Color3.fromRGB(70, 28, 8)
	TitleStroke.Thickness = 5
	TitleStroke.LineJoinMode = Enum.LineJoinMode.Round
	TitleStroke.Parent = Title

	for _, Label in ipairs({ Kicker, Title }) do
		Label.TextTransparency = 1
	end
	KickerStroke.Transparency = 1
	TitleStroke.Transparency = 1

	local Skip = Instance.new("TextButton")
	Skip.Name = "Skip"
	Skip.AnchorPoint = Vector2.new(1, 1)
	Skip.Position = UDim2.new(1, -24, 1 - (tonumber(Config.LetterboxFraction) or 0.11), -16)
	Skip.Size = UDim2.fromScale(0.09, 0.055)
	Skip.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
	Skip.BackgroundTransparency = 0.35
	Skip.AutoButtonColor = true
	Skip.FontFace = CardFont
	Skip.TextScaled = true
	Skip.Text = tostring(Config.SkipText or "Skip")
	Skip.TextColor3 = Color3.new(1, 1, 1)
	Skip.Visible = false
	Skip.Parent = Screen
	local SkipCorner = Instance.new("UICorner")
	SkipCorner.CornerRadius = UDim.new(0.3, 0)
	SkipCorner.Parent = Skip
	local SkipPad = Instance.new("UIPadding")
	SkipPad.PaddingTop = UDim.new(0.18, 0)
	SkipPad.PaddingBottom = UDim.new(0.18, 0)
	SkipPad.Parent = Skip
	-- Never smaller than a thumb on a phone.
	local SkipMin = Instance.new("UISizeConstraint")
	SkipMin.MinSize = Vector2.new(88, 40)
	SkipMin.Parent = Skip

	Screen.Parent = PlayerGui
	return Screen
end

local function SetBars(Shown)
	if not Gui then
		return
	end
	local Fraction = Shown and (tonumber(Config.LetterboxFraction) or 0.11) or 0
	local Info = TweenInfo.new(tonumber(Config.LetterboxSeconds) or 0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	for _, Name in ipairs({ "TopBar", "BottomBar" }) do
		local BarFrame = Gui:FindFirstChild(Name)
		if BarFrame then
			TweenService:Create(BarFrame, Info, { Size = UDim2.fromScale(1, Fraction) }):Play()
		end
	end
end

local function ShowCard(Token)
	local Card = Gui and Gui:FindFirstChild("Card")
	if not Card then
		return
	end
	Card.Visible = true
	local Scale = Card:FindFirstChildOfClass("UIScale")
	local In = TweenInfo.new(0.7, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
	local Fade = TweenInfo.new(0.55)
	if Scale then
		Scale.Scale = 0.86
		TweenService:Create(Scale, In, { Scale = 1 }):Play()
	end
	local Targets = {}
	for _, Label in ipairs(Card:GetChildren()) do
		if Label:IsA("TextLabel") then
			table.insert(Targets, Label)
			local Stroke = Label:FindFirstChildOfClass("UIStroke")
			TweenService:Create(Label, Fade, { TextTransparency = 0 }):Play()
			if Stroke then
				TweenService:Create(Stroke, Fade, { Transparency = 0 }):Play()
			end
		end
	end
	PlayGlobalSound(Config.CardSoundName, 0.9)

	task.delay(math.max(0.8, (tonumber(Config.CardSeconds) or 4) - 0.6), function()
		if RunToken ~= Token or not Card.Parent then
			return
		end
		for _, Label in ipairs(Targets) do
			local Stroke = Label:FindFirstChildOfClass("UIStroke")
			TweenService:Create(Label, Fade, { TextTransparency = 1 }):Play()
			if Stroke then
				TweenService:Create(Stroke, Fade, { Transparency = 1 }):Play()
			end
		end
	end)
end

-- ---------------------------------------------------------------------------------------------
-- The vision: Autumn Heights tiles, cloned locally and placed where the real ones will go
-- ---------------------------------------------------------------------------------------------

-- Everything that could make a clone DO something is taken out: scripts would run, prompts and
-- click detectors would be live, tags would register nodes/buttons with every client system that
-- watches CollectionService, sounds would play, billboards (buy pad captions) would show.
local function Sanitise(Model)
	for _, Tag in ipairs(CollectionService:GetTags(Model)) do
		CollectionService:RemoveTag(Model, Tag)
	end
	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("LuaSourceContainer") or Descendant:IsA("ProximityPrompt")
			or Descendant:IsA("ClickDetector") or Descendant:IsA("Sound")
			or Descendant:IsA("BillboardGui") or Descendant:IsA("SurfaceGui")
		then
			Descendant:Destroy()
		else
			for _, Tag in ipairs(CollectionService:GetTags(Descendant)) do
				CollectionService:RemoveTag(Descendant, Tag)
			end
			if Descendant:IsA("BasePart") then
				Descendant.Anchored = true
				Descendant.CanCollide = false
				Descendant.CanQuery = false
				Descendant.CanTouch = false
			end
		end
	end
end

-- The rigid transform PlotService applied to this island, recovered from a tile the player owns:
-- owned tile pivot = Transform * template pivot. No dependency on how PlotService computes it.
local function ResolveTransform(Land, TemplateRoot, Coords)
	local Owned = Land:FindFirstChild(Coords)
	local Template = TemplateRoot:FindFirstChild(Coords)
	if not (Owned and Template and Owned:IsA("Model") and Template:IsA("Model")) then
		return nil
	end
	return Owned:GetPivot() * Template:GetPivot():Inverse()
end

-- The tiles to show, nearest first, with their final pivots. Already-owned tiles are skipped.
local function PlanVision(Land, Transform, From)
	local TemplateRoot = GetGameAssets() and GetGameAssets():FindFirstChild("Plot")
	-- No biome to reveal (the LAST boss in BiomeConfig.Order): no vision. Without this guard a nil
	-- RevealBiome would match every template that has NO Biome attribute.
	if not TemplateRoot or type(Config.RevealBiome) ~= "string" then
		return {}
	end
	local Plan = {}
	for _, Template in ipairs(TemplateRoot:GetChildren()) do
		if Template:IsA("Model") and Template:GetAttribute("Biome") == Config.RevealBiome
			and not Land:FindFirstChild(Template.Name)
		then
			local Final = Transform * Template:GetPivot()
			-- WHERE THE GROUND IS. Every plot template's PrimaryPart is its "Land" column (30 wide, 100+
			-- tall, reaching down into the sea), and the walkable surface is its top face. The bounding box
			-- is no use here: its top is the tallest birch.
			local Primary = Template.PrimaryPart
			local SurfaceY = Final.Position.Y
			if Primary then
				SurfaceY = (Transform * Primary.CFrame).Position.Y + Primary.Size.Y / 2
			end
			table.insert(Plan, {
				Template = Template,
				Final = Final,
				Land = Vector3.new(Final.Position.X, SurfaceY + 1, Final.Position.Z),
				Distance = (Vector3.new(Final.Position.X, 0, Final.Position.Z) - Vector3.new(From.X, 0, From.Z)).Magnitude,
			})
		end
	end
	table.sort(Plan, function(A, B)
		return A.Distance < B.Distance
	end)
	return Plan
end

-- Built a few per frame (BuildFrameBudget) while the burst plays, parked RiseDepthStuds below their
-- final height - under the sea, so they are invisible until they rise.
local function BuildVision(Plan, Token)
	local Budget = tonumber(Config.BuildFrameBudget) or 0.004
	local Depth = tonumber(Config.RiseDepthStuds) or 55
	-- DEEP ENOUGH FOR THE TALLEST TILE (v3.9.553) [Marc: "in the cutscene for the mega mushroom tree the autumn's
	-- mega tree leaves pop up through the water"]. A tile parked RiseDepthStuds down is under the sea only if it is
	-- shorter than that; the Autumn Mega Tree's tile is far taller, so its canopy stood out of the water before its
	-- turn. Each tile now sinks until its TOP is 4 studs under the sea (never less than RiseDepthStuds) and rises
	-- from there in the same RiseSeconds. The sea is OceanTop's height, as the pets measure it.
	local SeaPart = workspace:FindFirstChild("OceanTop", true)
	local SeaY = (SeaPart and SeaPart:IsA("BasePart")) and SeaPart.Position.Y or -16.9
	local FrameStart = os.clock()
	for _, Entry in ipairs(Plan) do
		if RunToken ~= Token or not Folder then
			return
		end
		if os.clock() - FrameStart >= Budget then
			task.wait()
			FrameStart = os.clock()
			if RunToken ~= Token or not Folder then
				return
			end
		end
		local Ok, Err = pcall(function()
			local Clone = Entry.Template:Clone()
			Sanitise(Clone)
			Clone:PivotTo(Entry.Final)
			local Box, Size = Clone:GetBoundingBox()
			local Top = Box.Position.Y + Size.Y / 2
			Entry.Depth = math.max(Depth, Top - SeaY + 4)
			Clone:PivotTo(Entry.Final * CFrame.new(0, -Entry.Depth, 0))
			Clone.Parent = Folder
			Entry.Clone = Clone
		end)
		if not Ok then
			warn("[MushroomCutscene] vision tile failed: " .. tostring(Err))
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Spores
-- ---------------------------------------------------------------------------------------------

-- Every borrowed effect is the game's own FX asset, scaled and recoloured on the clone - never on the
-- template, which other systems share.
local function ScaleSequence(Sequence, K)
	local Points = {}
	for _, Point in ipairs(Sequence.Keypoints) do
		table.insert(Points, NumberSequenceKeypoint.new(Point.Time, Point.Value * K, Point.Envelope * K))
	end
	return NumberSequence.new(Points)
end

-- Hot at birth, then the colour: reads as light rather than paint. Never pure white - against this
-- game's bright sky, white-hot plus additive light washes every spore to the same white comet.
local function Tint(Colour)
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0, Colour:Lerp(Color3.new(1, 1, 1), 0.35)),
		ColorSequenceKeypoint.new(0.3, Colour),
		ColorSequenceKeypoint.new(1, Colour),
	})
end

local function PickColour(Index)
	local Colours = Config.SporeColours or { Color3.fromRGB(196, 92, 255) }
	return Colours[(Index - 1) % #Colours + 1]
end

local function NewHolder(Name, Position)
	local Holder = Instance.new("Part")
	Holder.Name = Name
	Holder.Anchored = true
	Holder.CanCollide = false
	Holder.CanQuery = false
	Holder.CanTouch = false
	Holder.CastShadow = false
	Holder.Transparency = 1
	Holder.Size = Vector3.one
	Holder.Position = Position
	return Holder
end

-- Emits a one-shot effect at Position from a list of specs:
--   { Path = "FX_Assets.SmallExplosion", Scale = 6, Count = 10, Colour = Color3?, Skip = { Name = true }?,
--     SkipRings = true? }
-- Each spec's emitters are cloned onto one throwaway holder, scaled (size AND speed, so the shape keeps
-- its proportions), tinted and emitted once. Debris cleans the holder after the longest lifetime.
local function EmitAt(Position, Specs, FallbackColour)
	if not Folder then
		return
	end
	local Holder = NewHolder("Puff", Position)
	local Longest = 1
	for SpecIndex, Spec in ipairs(Specs or {}) do
		local Template = ResolveAssetPath(Spec.Path)
		if Template then
			local Scale = tonumber(Spec.Scale) or 1
			local Colour = Spec.Colour or FallbackColour
			local Sources = Template:IsA("ParticleEmitter") and { Template } or Template:GetDescendants()
			for _, Source in ipairs(Sources) do
				if Source:IsA("ParticleEmitter") and not (Spec.Skip and Spec.Skip[Source.Name])
					and not (Spec.SkipRings and Source.Orientation == Enum.ParticleOrientation.VelocityPerpendicular)
				then
					local Emitter = Source:Clone()
					Emitter.Enabled = false
					Emitter.Size = ScaleSequence(Emitter.Size, Scale)
					Emitter.Speed = NumberRange.new(Emitter.Speed.Min * Scale, Emitter.Speed.Max * Scale)
					Emitter.LightEmission = math.max(Emitter.LightEmission, 0.6)
					if Colour then
						Emitter.Color = Tint(Colour)
					end
					Emitter.Name = "E" .. SpecIndex
					Emitter:SetAttribute("Count", math.max(1, math.floor(tonumber(Spec.Count) or 6)))
					Emitter.Parent = Holder
					Longest = math.max(Longest, Emitter.Lifetime.Max)
				end
			end
		end
	end
	Holder.Parent = Folder
	for _, Emitter in ipairs(Holder:GetChildren()) do
		if Emitter:IsA("ParticleEmitter") then
			Emitter:Emit(Emitter:GetAttribute("Count") or 6)
		end
	end
	Debris:AddItem(Holder, Longest + 0.5)
end

-- A flat ring of light racing outward - the shockwave. A VelocityPerpendicular particle whose velocity
-- points straight up lies flat in the world, so it reads as a ring on the ground, not a disc at the lens.
local function Shockwave(Position, Colour, Studs, Seconds)
	if not Folder then
		return
	end
	local Holder = NewHolder("Shockwave", Position)
	local Ring = Instance.new("ParticleEmitter")
	Ring.Texture = tostring(Config.ShockwaveTexture or "rbxassetid://9797234118")
	Ring.Orientation = Enum.ParticleOrientation.VelocityPerpendicular
	Ring.EmissionDirection = Enum.NormalId.Top
	Ring.SpreadAngle = Vector2.zero
	Ring.Speed = NumberRange.new(0.001)
	Ring.Lifetime = NumberRange.new(Seconds)
	Ring.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 2),
		NumberSequenceKeypoint.new(1, Studs),
	})
	Ring.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.6, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	Ring.Color = ColorSequence.new(Colour)
	Ring.LightEmission = 1
	Ring.Brightness = 3
	Ring.Enabled = false
	Ring.Parent = Holder
	Holder.Parent = Folder
	Ring:Emit(1)
	Debris:AddItem(Holder, Seconds + 0.5)
end

-- A SPORE is the game's MagicOrb: three glow emitters and a trail, recoloured to the spore's colour
-- and scaled up so it still reads from a hundred studs. Unlit (emitters and trail off) until the pop.
local function MakeOrb(Index, Position)
	local Colour = PickColour(Index)
	local Template = ResolveAssetPath(Config.SporeOrbAssetPath)
	local Orb
	if Template and Template:IsA("BasePart") then
		Orb = Template:Clone()
		local GlowScale = tonumber(Config.SporeGlowScale) or 2.2
		local TrailWidth = tonumber(Config.SporeTrailWidthScale) or 2
		for _, Descendant in ipairs(Orb:GetDescendants()) do
			if Descendant:IsA("ParticleEmitter") then
				Descendant.Size = ScaleSequence(Descendant.Size, GlowScale)
				Descendant.Color = Tint(Colour)
				Descendant.LightEmission = tonumber(Config.SporeLightEmission) or 0
				Descendant.Brightness = tonumber(Config.SporeBrightness) or 2.5
				Descendant.Enabled = false
			elseif Descendant:IsA("Trail") then
				Descendant.Color = ColorSequence.new(Colour)
				Descendant.Transparency = NumberSequence.new({
					NumberSequenceKeypoint.new(0, 0.1),
					NumberSequenceKeypoint.new(1, 1),
				})
				Descendant.Lifetime = tonumber(Config.SporeTrailSeconds) or 0.7
				Descendant.LightEmission = tonumber(Config.SporeLightEmission) or 0
				Descendant.Brightness = tonumber(Config.SporeBrightness) or 2.5
				Descendant.FaceCamera = true
				Descendant.Enabled = false
			elseif Descendant:IsA("Attachment") and Descendant.Name ~= "Main" then
				-- The trail is drawn between these two; spreading them widens the ribbon.
				Descendant.Position *= TrailWidth
			elseif Descendant:IsA("LuaSourceContainer") or Descendant:IsA("Sound") then
				Descendant:Destroy()
			end
		end
	else
		-- No orb asset: a plain glowing ball rather than nothing.
		Orb = Instance.new("Part")
		Orb.Shape = Enum.PartType.Ball
		Orb.Size = Vector3.one * 1.2
		Orb.Material = Enum.Material.Neon
		Orb.Color = Colour
		Orb.Transparency = 1
	end
	Orb.Name = "Spore"
	Orb.Anchored = true
	Orb.CanCollide = false
	Orb.CanQuery = false
	Orb.CanTouch = false
	Orb.CastShadow = false
	Orb:SetAttribute("Colour", Colour)
	local Every = math.max(1, math.floor(tonumber(Config.SporeLightEvery) or 4))
	if Index % Every == 0 then
		local Light = Instance.new("PointLight")
		Light.Color = Colour
		Light.Range = tonumber(Config.SporeLightRange) or 16
		Light.Brightness = tonumber(Config.SporeLightBrightness) or 2.5
		Light.Shadows = false
		Light.Enabled = false
		Light.Parent = Orb
	end
	Orb.CFrame = CFrame.new(Position)
	Orb.Parent = Folder
	return Orb
end

local function SetOrbLit(Orb, Lit)
	for _, Descendant in ipairs(Orb:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") or Descendant:IsA("Trail") or Descendant:IsA("PointLight") then
			Descendant.Enabled = Lit
		end
	end
	if not Orb:FindFirstChildWhichIsA("ParticleEmitter", true) then
		Orb.Transparency = Lit and 0 or 1
	end
end

-- ---------------------------------------------------------------------------------------------
-- The mushroom pulse
-- ---------------------------------------------------------------------------------------------

local function SchedulePulses(Land, Stump, Token)
	-- Per biome (MushroomCutsceneConfig.Biomes): which of the boss biome's own nodes light up. A biome
	-- that names none simply skips the pulse.
	if type(Config.PulseTagPrefix) ~= "string" or Config.PulseTagPrefix == "" then
		return
	end
	local Prefix = Config.PulseTagPrefix
	local Nodes = {}
	local Far = 1
	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("Model") then
			for _, Tag in ipairs(CollectionService:GetTags(Descendant)) do
				if string.sub(Tag, 1, #Prefix) == Prefix then
					local Ok, Pivot = pcall(function()
						return Descendant:GetPivot()
					end)
					if Ok then
						local Distance = (Pivot.Position - Stump).Magnitude
						Far = math.max(Far, Distance)
						table.insert(Nodes, { Model = Descendant, Distance = Distance })
					end
					break
				end
			end
		end
	end

	local From = tonumber(Config.PulseWaveFrom) or 2.4
	local To = tonumber(Config.PulseWaveTo) or 7.8
	local Seconds = tonumber(Config.PulseSeconds) or 1.4
	for _, Node in ipairs(Nodes) do
		task.delay(From + (To - From) * (Node.Distance / Far), function()
			if RunToken ~= Token or not Folder or not Node.Model.Parent then
				return
			end
			local Anchor = Node.Model.PrimaryPart or Node.Model:FindFirstChildWhichIsA("BasePart", true)
			if not Anchor then
				return
			end
			-- The light is the cutscene's, parented INTO the node only for its second and a half and
			-- destroyed by Debris - the folder cannot own it, a light has to sit in its part.
			local Light = Instance.new("PointLight")
			Light.Name = "_CutscenePulse"
			Light.Color = Config.PulseColour or Color3.fromRGB(200, 120, 255)
			Light.Range = tonumber(Config.PulseRange) or 22
			Light.Brightness = 0
			Light.Shadows = false
			Light.Parent = Anchor
			local Peak = tonumber(Config.PulseBrightness) or 3
			TweenService:Create(Light, TweenInfo.new(Seconds * 0.35, Enum.EasingStyle.Quad), { Brightness = Peak }):Play()
			task.delay(Seconds * 0.35, function()
				if Light.Parent then
					TweenService:Create(Light, TweenInfo.new(Seconds * 0.65, Enum.EasingStyle.Quad), { Brightness = 0 }):Play()
				end
			end)
			Debris:AddItem(Light, Seconds + 0.2)
		end)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Play
-- ---------------------------------------------------------------------------------------------

-- The overrides for one boss biome: its Biomes entry, plus the values that can be DERIVED so a new
-- biome needs no entry at all - the biome it reveals is the next one in BiomeConfig.Order, the card
-- names it, and the seed is the one BiomeConfig.MegaTreeSeeds says this boss drops.
local function ResolveOverrides(Biome)
	local Overrides = {}
	for Key, Value in pairs((BaseConfig.Biomes or {})[Biome] or {}) do
		Overrides[Key] = Value
	end
	Overrides.BossBiome = Biome

	if Overrides.RevealBiome == nil then
		local Order = BiomeConfig.Order or {}
		local Index = table.find(Order, Biome)
		Overrides.RevealBiome = Index and Order[Index + 1] or nil
	end
	if Overrides.CardTitle == nil and Overrides.RevealBiome then
		Overrides.CardTitle = string.upper(Overrides.RevealBiome)
	end
	if Overrides.SeedItem == nil then
		Overrides.SeedItem = (BiomeConfig.MegaTreeSeeds or {})[Biome]
	end

	-- A BOSS WITH NO SEED (v3.9.552 - the Autumn Heights Mega Tree drops none): no spore drifts into the
	-- player's hands to become nothing. The seed beats are skipped (NoSeed) and the scene ends a breath after
	-- the cut back. The seed times are moved in order just ahead of that end so the camera keys stay sorted.
	if Overrides.SeedItem == nil then
		Overrides.NoSeed = true
		local function Get(Key, Default)
			local Value = Overrides[Key]
			if Value == nil then
				Value = BaseConfig[Key]
			end
			return tonumber(Value) or Default
		end
		local Back = Get("CutBackAt", 17.6) + Get("CutBackIn", 0.45) + Get("CutBackHold", 0.15) + Get("CutBackOut", 0.75)
		if Overrides.EndAt == nil then
			Overrides.EndAt = Back + 1.6
		end
		Overrides.SeedSporeAt = Overrides.EndAt - 1.2
		Overrides.SeedRevealAt = Overrides.EndAt - 0.6
	end

	return Overrides
end

local PlayResolved

function MushroomCutscene.Play(Biome, Options)
	Options = type(Options) == "table" and Options or {}

	-- Checked BEFORE the overrides are swapped, or a second Play during a running scene would repaint
	-- the running one with another biome's values.
	if BaseConfig.Enabled == false or Running then
		return false
	end

	Biome = (type(Biome) == "string" and Biome ~= "") and Biome or BaseConfig.DefaultBossBiome or "Mystical Forest"
	ActiveOverrides = ResolveOverrides(Biome)

	local Started = PlayResolved(Options)
	if not Started then
		-- Refused before anything ran: Stop is not called on a refusal, so the overrides go here.
		ActiveOverrides = nil
	end
	return Started
end

function PlayResolved(Options)
	if Running then
		return false
	end

	local Character, Humanoid, Root, Animator = GetCharacter()
	local Camera = workspace.CurrentCamera
	if not (Character and Humanoid and Root and Camera) or Humanoid.Health <= 0 then
		return false
	end

	-- WHERE IT HAPPENS. The Mega Mushroom's own tile on this island; without it there is no scene.
	local Land = GetLand()
	local BossCoords = (BiomeConfig.MegaTreePlots or {})[Config.BossBiome]
	local BossTile = Land and BossCoords and Land:FindFirstChild(BossCoords)
	local TemplateRoot = GetGameAssets() and GetGameAssets():FindFirstChild("Plot")
	if not (BossTile and TemplateRoot) then
		warn("[MushroomCutscene] no Mega Mushroom tile on this island - refusing")
		return false
	end

	local Tree = MegaTreeUtils.FindTree(Land, Config.BossBiome)
	local Stump, CapTop
	do
		local Ok, Box, Size = pcall(function()
			return (Tree or BossTile):GetBoundingBox()
		end)
		if not Ok or not Box then
			return false
		end
		if Tree then
			Stump = Vector3.new(Box.Position.X, Box.Position.Y - Size.Y / 2, Box.Position.Z)
			CapTop = Vector3.new(Box.Position.X, Box.Position.Y + Size.Y / 2, Box.Position.Z)
		else
			Stump = BossTile:GetPivot().Position
			CapTop = Stump + Vector3.new(0, 45, 0)
		end
	end

	local Transform = ResolveTransform(Land, TemplateRoot, BossCoords)
	if not Transform then
		warn("[MushroomCutscene] could not resolve the island transform - refusing")
		return false
	end
	local Plan = PlanVision(Land, Transform, Stump)

	Running = true
	RunToken += 1
	local Token = RunToken
	Hooks = { OnHide = Options.OnHide, OnFinished = Options.OnFinished }
	LocalPlayer:SetAttribute("InCutscene", true)
	Saved = Capture()
	local Snapshot = Saved

	-- FAILSAFES BEFORE ANYTHING IS BUILT.
	task.delay(math.max(5, tonumber(Config.MaxSeconds) or 40) / math.clamp(tonumber(Config.TimeScale) or 1, 0.05, 1), function()
		if RunToken == Token then
			warn("[MushroomCutscene] hit MaxSeconds without finishing - tearing down")
			MushroomCutscene.Stop()
		end
	end)
	table.insert(Watchers, LocalPlayer.CharacterAdded:Connect(function()
		MushroomCutscene.Stop()
	end))
	table.insert(Watchers, Humanoid.Died:Connect(function()
		MushroomCutscene.Stop()
	end))

	local Ok, Err = pcall(function()
		Folder = Instance.new("Folder")
		Folder.Name = "_MushroomCutscene"
		Folder.Parent = workspace

		Freeze(Snapshot)
		UnequipTools()
		Gui = BuildGui()
		SetBars(true)

		Camera.CameraType = Enum.CameraType.Scriptable

		-- THE GEOMETRY OF THE SHOT, from the stump toward the middle of the vision.
		local Centre = Stump + Vector3.new(0, 0, 60)
		if #Plan > 0 then
			local Sum = Vector3.zero
			for _, Entry in ipairs(Plan) do
				Sum += Entry.Land
			end
			Centre = Sum / #Plan
		end
		local Toward = Flat(Centre - Stump)
		local Side = Toward:Cross(Vector3.yAxis)
		local Up = Vector3.yAxis

		-- THE STRIP. Autumn Heights is a long row of tiles along the island's edge, so the hero shots face
		-- it square-on rather than down the stump-to-centre diagonal. Axis runs along the row (the two
		-- tiles furthest apart); Out is perpendicular to it and points AWAY from the stump - out to sea,
		-- where the camera can look back at the new land with the island behind it.
		local Axis = Side
		do
			local Best = 0
			for I = 1, #Plan do
				for J = I + 1, #Plan do
					local D = Flat(Plan[J].Land - Plan[I].Land)
					local Length = (Vector3.new(Plan[J].Land.X - Plan[I].Land.X, 0, Plan[J].Land.Z - Plan[I].Land.Z)).Magnitude
					if Length > Best then
						Best = Length
						Axis = D
					end
				end
			end
		end
		local Out = Axis:Cross(Up)
		if Out:Dot(Centre - Stump) < 0 then
			Out = -Out
		end
		local TreeBase = Stump
		-- The heart of the cap, where the pop goes off: a little under its very top.
		local CapMid = CapTop - Up * math.min(8, (CapTop.Y - Stump.Y) * 0.15)
		local StartCam = Camera.CFrame
		local Face = Flat(Root.CFrame.LookVector)
		local FaceSide = Face:Cross(Up)

		-- SPORES. Each one is assigned a vision tile to land on (round robin, nearest tiles first) and
		-- its landing time is that tile's rise time - so a tile comes up exactly where a spore touches.
		local Spores = {}
		-- AT LEAST ONE SPORE PER TILE. Spores are dealt to tiles round robin, so with fewer spores than
		-- tiles the extra tiles would rise with nothing landing on them. The tile list is read from the
		-- plot templates' Biome attribute at runtime, so Autumn Heights can grow without touching this.
		local Count = math.max(1, math.floor(tonumber(Config.SporeCount) or 64), #Plan)
		local Rng = Random.new()
		local RiseStart = tonumber(Config.RiseStartAt) or 8.6
		local Spread = tonumber(Config.RiseSpreadSeconds) or 3.6
		for Index, Entry in ipairs(Plan) do
			Entry.RiseAt = RiseStart + (#Plan > 1 and Spread * (Index - 1) / (#Plan - 1) or 0)
		end
		for Index = 1, Count do
			local Dir = Vector3.new(Rng:NextNumber(-1, 1), Rng:NextNumber(0.1, 1), Rng:NextNumber(-1, 1))
			Dir = Dir.Magnitude > 0.001 and Dir.Unit or Vector3.yAxis
			local Target = (#Plan > 0) and Plan[(Index - 1) % #Plan + 1] or nil
			local Spore = {
				Part = MakeOrb(Index, CapMid),
				From = CapMid + Vector3.new(Rng:NextNumber(-4, 4), Rng:NextNumber(-3, 1), Rng:NextNumber(-4, 4)),
				Burst = CapTop + Dir * (tonumber(Config.SporeBurstRadius) or 34) * Rng:NextNumber(0.35, 1)
					+ Up * (tonumber(Config.SporeBurstHeight) or 38) * Rng:NextNumber(0.3, 1),
				Phase = Rng:NextNumber(0, math.pi * 2),
				Target = Target,
				LandAt = Target and (Target.RiseAt + Rng:NextNumber(-0.35, 0.05)) or (tonumber(Config.SporeArriveAt) or 8.4),
				Landed = false,
				Index = Index,
			}
			table.insert(Spores, Spore)
		end

		task.spawn(BuildVision, Plan, Token)
		SchedulePulses(Land, Stump, Token)

		-- THE AUTUMN AIR: Marc's leaves volume, centred over the vision and switched on as it rises.
		local Leaves = ResolveAssetPath(Config.LeavesAssetPath)
		local LeafEmitters = {}
		if Leaves then
			local Copy = Leaves:Clone()
			for _, Descendant in ipairs(Copy:GetDescendants()) do
				if Descendant:IsA("Beam") then
					Descendant:Destroy()
				elseif Descendant:IsA("ParticleEmitter") then
					Descendant.Rate *= tonumber(Config.LeavesRateScale) or 0.8
					Descendant.Enabled = false
					table.insert(LeafEmitters, Descendant)
				elseif Descendant:IsA("BasePart") then
					Descendant.Anchored = true
					Descendant.CanCollide = false
					Descendant.CanQuery = false
					Descendant.CanTouch = false
				end
			end
			pcall(function()
				Copy:PivotTo(CFrame.new(Centre + Up * 18))
			end)
			Copy.Parent = Folder
		end

		-- The swarm's live centre, the seed's spore and the seed itself - all framed by the shots below.
		local SwarmCentre = CapMid
		local SeedSpore = nil
		local SeedPart = nil
		local function SeedPoint()
			local _, _, LiveRoot = GetCharacter()
			local R = LiveRoot or Root
			local Hand = Character:FindFirstChild("RightHand")
			local Base = R.Position + Face * (tonumber(Config.SeedHandOutStuds) or 2.4)
			local Y = (Hand and Hand.Position.Y or R.Position.Y) + (tonumber(Config.SeedHandUpStuds) or 0.6)
			return Vector3.new(Base.X, Y, Base.Z)
		end

		local CutBackAt = tonumber(Config.CutBackAt) or 17.6
		local CutPeak = CutBackAt + (tonumber(Config.CutBackIn) or 0.45)
		local PopAt = tonumber(Config.PopAt) or 0.6

		-- THE SWARM, SMOOTHED. The raw centroid jumps whenever a spore lands and drops out of the
		-- average; the chase shots follow this eased copy instead, so the camera glides.
		local SwarmFocus = CapMid
		local StartFov = Snapshot.FieldOfView or 70
		local StartLook = StartCam.Position + StartCam.LookVector * 40

		-- SHOTS are KEYS: At is when the camera is AT that shot. Between keys the camera follows a
		-- Catmull-Rom spline through them, so it flows through each key instead of stopping on it.
		-- Every Get is evaluated live, so a shot can track the swarm or orbit. A Cut snaps and starts
		-- a new spline.
		local function Orbit(Degrees, Distance, Height)
			local Radians = math.rad(Degrees)
			local Dir = -Toward * math.cos(Radians) + Side * math.sin(Radians)
			return TreeBase + Dir * Distance + Up * Height
		end
		-- The flyby rides above the swarm but never below a floor over the new land's surface, or it
		-- would sink into the sea with the spores as they come down.
		local function FlybyAt(Flat, Above)
			return Vector3.new(Flat.X, math.max(SwarmFocus.Y, Centre.Y + 40) + Above, Flat.Z)
		end
		-- WHAT COUNTS AS IN THE WAY of a close shot. Everything solid the player could see - INCLUDING the
		-- Mega Mushroom's stump, which stays visible and solid after the kill - but not the character,
		-- this scene's own folder, or anything fully transparent (the hidden rest of the mushroom keeps
		-- CanQuery, so it would otherwise block a view of thin air). A transparent hit is added to the
		-- exclusions and the cast repeated.
		local BlockParams = RaycastParams.new()
		BlockParams.FilterType = Enum.RaycastFilterType.Exclude
		local SeeThrough = {}
		local CAMERA_RADIUS = 1.1 -- a sphere, not a line: the lens has width and clips into what it grazes
		local function FirstSolidHit(From, Offset, IgnoreTree)
			local List = { Character, Folder }
			if IgnoreTree and Tree then
				table.insert(List, Tree)
			end
			for _, Part in ipairs(SeeThrough) do
				table.insert(List, Part)
			end
			for _ = 1, 12 do
				BlockParams.FilterDescendantsInstances = List
				local Hit = workspace:Spherecast(From, CAMERA_RADIUS, Offset, BlockParams)
				if not Hit then
					return nil
				end
				local Part = Hit.Instance
				if Part:IsA("BasePart") and Part.Transparency >= 0.95 then
					table.insert(SeeThrough, Part)
					table.insert(List, Part)
				else
					return Hit
				end
			end
			return nil
		end

		-- THE CLOSE-UP'S SIDE, chosen ONCE (the camera must not hop sides mid-shot): the first direction,
		-- front-most first, with a clear view from the player's chest out to the furthest close key.
		-- Front three-quarters before profiles before the back, since only the front shows the seed in
		-- their hands. If nothing is clear, the most open direction wins and Unblock pulls it in.
		local CloseDir, CloseSide = nil, nil
		local function GetCloseDir()
			if CloseDir then
				return CloseDir, CloseSide
			end
			local Chest = Root.Position + Up * 1.2
			local BestDir, BestRoom = Face, -1
			for _, Degrees in ipairs({ 0, 35, -35, 70, -70, 110, -110, 145, -145, 180 }) do
				local Dir = (CFrame.fromAxisAngle(Up, math.rad(Degrees)) * Face).Unit
				local Side = Dir:Cross(Up)
				local Offset = Dir * 9.5 + Side * 3.5 + Up * 1.2
				local Hit = FirstSolidHit(Chest, Offset, false)
				if not Hit then
					BestDir = Dir
					BestRoom = math.huge
					break
				end
				local Room = (Hit.Position - Chest).Magnitude
				if Room > BestRoom then
					BestDir, BestRoom = Dir, Room
				end
			end
			CloseDir = BestDir
			CloseSide = BestDir:Cross(Up)
			return CloseDir, CloseSide
		end

		local function SeedLook()
			local P = Root.Position
			return (SeedPart and SeedPart.Position or SeedPoint()):Lerp(P + Up * 1.2, 0.35)
		end
		local Shots = {
			-- Where the player was looking, turning onto the mushroom as it charges. The position stays
			-- put: the player's own camera already sits clear of the scenery, and pushing it toward the
			-- cap drove it through the smaller mushrooms around the stump.
			{ At = 0, Fov = StartFov, Get = function(T)
				local U = math.clamp(T / PopAt, 0, 1)
				return StartCam.Position, StartLook:Lerp(CapMid, 0.6 + 0.4 * U)
			end },
			-- The pop: low, looking UP at the mushroom, slowly orbiting. The camera whips here DURING
			-- the charge, so the pop always goes off in a framing this scene chose - the player's own
			-- camera may be down among the small mushrooms where it would see none of it.
			{ At = PopAt, Fov = 66, Get = function(T)
				return Orbit(25 - T * 6, 85, 14), TreeBase + Up * 36
			end },
			{ At = 2.9, Fov = 66, Get = function(T)
				return Orbit(25 - T * 6, 95, 20), SwarmFocus:Lerp(TreeBase + Up * 40, 0.4)
			end },
			-- The flyby: tracking the swarm side-on as it streams across the forest, so the island below,
			-- the swarm and the empty sea it is heading for are all in frame. Kept well clear of the
			-- spores - one passing the lens is a white blob.
			{ At = 4.6, Fov = 64, Get = function()
				return FlybyAt(SwarmFocus - Toward * 30 + Side * 85, 18), SwarmFocus + Toward * 40
			end },
			-- Pulling back and up while still ON the swarm, so it never drifts out of frame.
			{ At = 6.5, Fov = 62, Get = function()
				return FlybyAt(SwarmFocus - Toward * 60 + Side * 55, 30), SwarmFocus
			end },
			-- The rain: out over the water, the whole strip of sea in frame as the spores come down on it.
			{ At = 8.3, Fov = 60, Get = function()
				return Centre + Out * 150 - Axis * 50 + Up * 50, SwarmFocus:Lerp(Centre + Up * 20, 0.5)
			end },
			-- The reveal: dropping low over the water, the land rising above the lens.
			{ At = 10.2, Fov = 60, Get = function()
				return Centre + Out * 85 - Axis * 60 + Up * 6, Centre - Axis * 20 + Up * 22
			end },
			{ At = 12.3, Fov = 58, Get = function()
				return Centre + Out * 135 + Axis * 55 + Up * 20, Centre + Axis * 15 + Up * 18
			end },
			-- The card: crane up and back to hold all of Autumn Heights, easing in while the title holds.
			{ At = 14.4, Fov = 54, Get = function()
				return Centre + Out * 185 + Up * 80, Centre + Up * 8
			end },
			{ At = CutPeak, Fov = 52, Get = function()
				return Centre + Out * 165 + Axis * 25 + Up * 64, Centre + Up * 10
			end },
			-- Back with the player, facing their hands where the seed will land - from whichever side is
			-- OPEN (CloseDir, picked once at the cut). Straight in front is the wrong default here: on a
			-- real kill the player is standing at the Mega Mushroom facing it, so "in front" is inside
			-- its stump.
			{ At = CutPeak, Cut = true, Fov = 50, Get = function()
				local P = Root.Position
				local Dir, DirSide = GetCloseDir()
				return P + Dir * 9.5 + DirSide * 3.5 + Up * 2.4, P + Face * 1.2 + Up * 1.2
			end },
			{ At = tonumber(Config.SeedRevealAt) or 20.4, Fov = 46, Get = function()
				local P = Root.Position
				local Dir, DirSide = GetCloseDir()
				return P + Dir * 7 + DirSide * 2.4 + Up * 1.4, SeedLook()
			end },
			{ At = (tonumber(Config.EndAt) or 22.6) + 0.5, Fov = 44, Get = function()
				local P = Root.Position
				local Dir, DirSide = GetCloseDir()
				return P + Dir * 6.2 + DirSide * 2 + Up * 1.3, SeedLook()
			end },
		}

		-- CLOSE AND LOW SHOTS ARE ON THE ISLAND, among buildings, trees and tutorial arrows that the wide
		-- shots fly over. Like the default camera, such a shot is pulled in toward its subject until
		-- nothing stands between them (see FirstSolidHit for what counts).
		--
		-- IgnoreTree is ONLY for the pop orbit, which looks at the Mega Mushroom itself: cast from inside
		-- the mushroom, its own trunk would be the first thing hit every frame. After the cut the stump
		-- counts like anything else - excluding it there is what let the close-up sit inside it.
		local function Unblock(Target, Desired, IgnoreTree)
			local Offset = Desired - Target
			if Offset.Magnitude < 0.05 then
				return Desired
			end
			local Hit = FirstSolidHit(Target, Offset, IgnoreTree)
			if Hit then
				-- The sphere's CENTRE at the moment it touched, which already keeps the lens a radius clear.
				local Along = math.max(1.5, (Hit.Position - Target):Dot(Offset.Unit) - CAMERA_RADIUS * 0.5)
				return Target + Offset.Unit * math.min(Along, Offset.Magnitude)
			end
			return Desired
		end

		-- A Hermite curve through P1 -> P2 whose tangents come from the neighbours, WEIGHTED BY TIME (a
		-- key two seconds away pulls less than one half a second away) and damped by SPLINE_TENSION.
		-- A plain uniform Catmull-Rom overshot badly between keys far apart in space and uneven in
		-- time - it dived the camera into the sea between the flyby and the rain shot.
		local SPLINE_TENSION = 0.75
		local function Spline(P0, P1, P2, P3, T0, T1, T2, T3, U)
			local Span = T2 - T1
			local M1 = (T2 - T0) > 0.001 and (P2 - P0) * (Span / (T2 - T0)) or (P2 - P1)
			local M2 = (T3 - T1) > 0.001 and (P3 - P1) * (Span / (T3 - T1)) or (P2 - P1)
			M1 *= SPLINE_TENSION
			M2 *= SPLINE_TENSION
			local U2, U3 = U * U, U * U * U
			return P1 * (2 * U3 - 3 * U2 + 1) + M1 * (U3 - 2 * U2 + U) + P2 * (3 * U2 - 2 * U3) + M2 * (U3 - U2)
		end

		local function CameraAt(T)
			-- The segment: the last key at or before T (a Cut key counts as reached at its own time).
			local K = 1
			for Index = 1, #Shots do
				if Shots[Index].At <= T then
					K = Index
				end
			end
			local Cur = Shots[K]
			local Nxt = Shots[K + 1]
			local P1, L1 = Cur.Get(T)
			if not Nxt or Nxt.Cut then
				return P1, L1, Cur.Fov
			end
			-- Neighbours never reach across a Cut: the spline on each side of it is its own.
			local Prev = (K > 1 and not Cur.Cut) and Shots[K - 1] or Cur
			local After = Shots[K + 2]
			if not After or After.Cut then
				After = Nxt
			end
			local P0, L0 = Prev.Get(T)
			local P2, L2 = Nxt.Get(T)
			local P3, L3 = After.Get(T)
			local U = math.clamp((T - Cur.At) / math.max(0.01, Nxt.At - Cur.At), 0, 1)
			-- Leave the very first key from rest, so the takeover from the player's camera is gentle.
			if K == 1 then
				U = EaseInQuad(U) * 0.5 + U * 0.5
			end
			local Fov = Cur.Fov + (Nxt.Fov - Cur.Fov) * Ease(U)
			local T0, T1, T2, T3 = Prev.At, Cur.At, Nxt.At, After.At
			return Spline(P0, P1, P2, P3, T0, T1, T2, T3, U), Spline(L0, L1, L2, L3, T0, T1, T2, T3, U), Fov
		end

		local DriftStuds = tonumber(Config.CameraDriftStuds) or 1.6
		local DriftSpeed = tonumber(Config.CameraDriftSpeed) or 0.18
		local Started = os.clock()
		local HideAt = tonumber(Config.HideTreeAt) or 0.7
		local ShakeStuds = tonumber(Config.PopShakeStuds) or 1.4
		local ShakeSeconds = tonumber(Config.PopShakeSeconds) or 0.9
		local FovKick = tonumber(Config.PopFovKick) or 10
		local LastClock = os.clock()

		-- THE CHARGE: the mushroom fills with light for PopAt seconds before it goes. A local Highlight
		-- owned by the scene's folder, so it dies with everything else.
		local Charge = nil
		if Tree then
			Charge = Instance.new("Highlight")
			Charge.Name = "Charge"
			Charge.Adornee = Tree
			Charge.FillColor = Config.ChargeColour or Color3.fromRGB(215, 150, 255)
			Charge.OutlineColor = Color3.new(1, 1, 1)
			Charge.FillTransparency = 1
			Charge.OutlineTransparency = 1
			Charge.DepthMode = Enum.HighlightDepthMode.Occluded
			Charge.Parent = Folder
			TweenService:Create(Charge, TweenInfo.new(PopAt, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				FillTransparency = tonumber(Config.ChargeFillTransparency) or 0.5,
				OutlineTransparency = 0,
			}):Play()
		end
		PlayGlobalSound(Config.ChargeSoundName, 0.6, 0.7)

		-- THE POP, all at once: flash, light, rings, the borrowed explosions, the screen flash, the
		-- spores lit. The camera shake and FOV kick are applied per frame in Step.
		local function Pop()
			local PopColour = Config.PopColour or Color3.fromRGB(200, 120, 255)
			if Charge then
				Charge:Destroy()
				Charge = nil
			end
			PlayGlobalSound(Config.BurstSoundName, 1)
			PlayGlobalSound(Config.BurstLayerSoundName, 0.7)

			local Ball = NewHolder("PopFlash", CapMid)
			Ball.Shape = Enum.PartType.Ball
			Ball.Material = Enum.Material.Neon
			Ball.Color = PopColour:Lerp(Color3.new(1, 1, 1), 0.4)
			Ball.Transparency = 0.35
			Ball.Size = Vector3.one * 6
			local Light = Instance.new("PointLight")
			Light.Color = PopColour
			Light.Range = 60
			Light.Brightness = 10
			Light.Shadows = false
			Light.Parent = Ball
			Ball.Parent = Folder
			local FlashSeconds = tonumber(Config.PopFlashSeconds) or 0.55
			TweenService:Create(Ball, TweenInfo.new(FlashSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Size = Vector3.one * (tonumber(Config.PopFlashStuds) or 70),
				Transparency = 1,
			}):Play()
			TweenService:Create(Light, TweenInfo.new(FlashSeconds * 1.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Brightness = 0,
			}):Play()
			Debris:AddItem(Ball, FlashSeconds * 1.6 + 0.2)

			local Studs = tonumber(Config.ShockwaveStuds) or 170
			local Seconds = tonumber(Config.ShockwaveSeconds) or 1.1
			Shockwave(CapMid, PopColour, Studs, Seconds)
			Shockwave(TreeBase + Up * 1.5, Color3.fromRGB(150, 255, 220), Studs * 0.8, Seconds * 1.15)

			EmitAt(CapMid, Config.PopVfx, PopColour)

			local Sheet = Gui and Gui:FindFirstChild("Flash")
			if Sheet then
				Sheet.BackgroundTransparency = 0.6
				TweenService:Create(Sheet, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					BackgroundTransparency = 1,
				}):Play()
			end

			for _, Spore in ipairs(Spores) do
				SetOrbLit(Spore.Part, true)
			end
		end
		local BurstSeconds = tonumber(Config.SporeBurstSeconds) or 2.6
		local TravelAt = tonumber(Config.SporeTravelAt) or 3.2
		local TravelHeight = tonumber(Config.SporeTravelHeight) or 46
		local Wander = tonumber(Config.SporeWanderStuds) or 7
		local WanderSpeed = tonumber(Config.SporeWanderSpeed) or 0.9
		local RiseSeconds = tonumber(Config.RiseSeconds) or 1.5
		local Depth = tonumber(Config.RiseDepthStuds) or 55
		local CardAt = tonumber(Config.CardAt) or 13.6
		local SkipAt = tonumber(Config.SkipAppearsAt) or 2
		local SeedSporeAt = tonumber(Config.SeedSporeAt) or 18.6
		local SeedRevealAt = tonumber(Config.SeedRevealAt) or 20.4
		local EndAt = tonumber(Config.EndAt) or 22.6

		local Beats = {} -- one-shot flags
		local function Once(Name)
			if Beats[Name] then
				return false
			end
			Beats[Name] = true
			return true
		end

		local function Step()
			if RunToken ~= Token then
				return
			end
			-- TimeScale < 1 is a TEST switch only (slow motion for checking frames); it scales the scene
			-- clock, not tweens or Debris.
			local T = (os.clock() - Started) * (tonumber(Config.TimeScale) or 1)
			local Clock = os.clock()

			local Dt = math.clamp(Clock - LastClock, 0, 0.1)
			LastClock = Clock

			-- BEATS
			if T >= PopAt and Once("Pop") then
				Pop()
			end
			if T >= TravelAt and Once("Travel") then
				PlayGlobalSound(Config.TravelSoundName, 0.55)
			end
			if T >= HideAt and Once("Hide") then
				CallHook("OnHide", "HideCalled")
				-- The world goes quiet once the burst has spoken; the fall itself is exempt.
				BlackoutToken = AudioBlackout.Begin(IsExemptSound)
				StartAmbience()
			end
			if T >= SkipAt and Once("Skip") then
				local Skip = Gui and Gui:FindFirstChild("Skip")
				if Skip then
					Skip.Visible = true
					table.insert(Watchers, Skip.Activated:Connect(function()
						MushroomCutscene.Skip()
					end))
				end
				SkipBound = true
				ContextActionService:BindAction(SKIP_ACTION, function(_, State)
					if State == Enum.UserInputState.Begin then
						MushroomCutscene.Skip()
					end
					return Enum.ContextActionResult.Sink
				end, false, Enum.KeyCode.ButtonB)
			end
			if T >= RiseStart - 0.6 and Once("Autumn") then
				for _, Emitter in ipairs(LeafEmitters) do
					Emitter.Enabled = true
				end
				Grade = Instance.new("ColorCorrectionEffect")
				Grade.Name = "_CutsceneAutumnGrade"
				Grade.TintColor = Color3.new(1, 1, 1)
				Grade.Saturation = 0
				Grade.Parent = Lighting
				TweenService:Create(Grade, TweenInfo.new(tonumber(Config.GradeSeconds) or 3), {
					TintColor = Config.GradeTint or Color3.fromRGB(255, 226, 196),
					Saturation = tonumber(Config.GradeSaturation) or 0.12,
				}):Play()
				PlayGlobalSound(Config.RiseSoundName, 0.7, 0.85)
			end
			if T >= CardAt and Once("Card") then
				ShowCard(Token)
			end
			if T >= CutBackAt and Once("CutBack") then
				ScreenFade.Play({
					InSeconds = tonumber(Config.CutBackIn) or 0.45,
					HoldSeconds = tonumber(Config.CutBackHold) or 0.15,
					OutSeconds = tonumber(Config.CutBackOut) or 0.75,
					-- Prefixed so Capture never mistakes a leftover wash for HUD and hides it.
					Name = SOUND_PREFIX .. "MushroomCut",
					OnPeak = function()
						if RunToken ~= Token then
							return
						end
						-- The vision ends where nobody can see it go.
						for _, Entry in ipairs(Plan) do
							if Entry.Clone then
								pcall(function()
									Entry.Clone:Destroy()
								end)
								Entry.Clone = nil
							end
						end
						for _, Emitter in ipairs(LeafEmitters) do
							Emitter.Enabled = false
						end
						for _, Spore in ipairs(Spores) do
							pcall(function()
								Spore.Part:Destroy()
							end)
						end
						table.clear(Spores)
						if Grade then
							Grade:Destroy()
							Grade = nil
						end
						local Card = Gui and Gui:FindFirstChild("Card")
						if Card then
							Card.Visible = false
						end
					end,
				})
			end
			if not Config.NoSeed and T >= SeedSporeAt and Once("SeedSpore") and Folder then
				SeedSpore = MakeOrb(1, SeedPoint() + Face * 1.5 + Up * 8)
				SetOrbLit(SeedSpore, true)
				local Light = SeedSpore:FindFirstChildOfClass("PointLight") or Instance.new("PointLight")
				Light.Range = 10
				Light.Brightness = 2.5
				Light.Color = SeedSpore:GetAttribute("Colour") or Color3.fromRGB(196, 92, 255)
				Light.Enabled = true
				Light.Parent = SeedSpore
			end
			if not Config.NoSeed and T >= SeedRevealAt and Once("Seed") and Folder then
				local Point = SeedPoint()
				if SeedSpore then
					SeedSpore:Destroy()
					SeedSpore = nil
				end
				EmitAt(Point, Config.SeedVfx, Config.PopColour)
				PlayGlobalSound(Config.SeedSoundName, 0.9)
				if Hooks then
					Hooks.SeedShown = true
				end
				local Entry = ItemCatalog.Items and ItemCatalog.Items[Config.SeedItem]
				local Image = Entry and Entry.Image
				SeedPart = Instance.new("Part")
				SeedPart.Name = "Seed"
				SeedPart.Anchored = true
				SeedPart.CanCollide = false
				SeedPart.CanQuery = false
				SeedPart.CanTouch = false
				SeedPart.Transparency = 1
				SeedPart.Size = Vector3.one * 0.2
				SeedPart.Position = Point
				SeedPart.Parent = Folder
				if Image then
					local Board = Instance.new("BillboardGui")
					Board.Size = UDim2.fromScale(0, 0)
					Board.LightInfluence = 0
					Board.AlwaysOnTop = false
					Board.Parent = SeedPart
					local Icon = Instance.new("ImageLabel")
					Icon.BackgroundTransparency = 1
					Icon.Size = UDim2.fromScale(1, 1)
					Icon.Image = Image
					Icon.Parent = Board
					local Studs = tonumber(Config.SeedSizeStuds) or 2.6
					TweenService:Create(Board, TweenInfo.new(0.6, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
						Size = UDim2.fromScale(Studs, Studs),
					}):Play()
				end
			end
			if T >= EndAt - (tonumber(Config.LetterboxSeconds) or 0.6) and Once("BarsOut") then
				SetBars(false)
				local Skip = Gui and Gui:FindFirstChild("Skip")
				if Skip then
					Skip.Visible = false
				end
			end
			if T >= EndAt then
				MushroomCutscene.Stop()
				return
			end

			-- SPORES
			local Sum, Live = Vector3.zero, 0
			for _, Spore in ipairs(Spores) do
				if Spore.Part.Parent then
					local P
					local Bob = Vector3.new(
						math.sin(Clock * WanderSpeed + Spore.Phase) * Wander,
						math.sin(Clock * WanderSpeed * 1.3 + Spore.Phase * 2) * Wander * 0.4,
						math.cos(Clock * WanderSpeed * 0.8 + Spore.Phase) * Wander
					)
					local BurstEnd = PopAt + BurstSeconds
					if T < PopAt then
						P = Spore.From
					elseif T < BurstEnd then
						P = Spore.From:Lerp(Spore.Burst, EaseOutQuad((T - PopAt) / BurstSeconds))
					elseif T < TravelAt or not Spore.Target then
						P = Spore.Burst + Bob * math.clamp((T - BurstEnd) / 1.2, 0, 1)
						if not Spore.Target and T > TravelAt then
							-- A spore with nowhere to land fades out over the forest.
							if T > TravelAt + 2 and not Spore.Landed then
								Spore.Landed = true
								SetOrbLit(Spore.Part, false)
							end
						end
					else
						local Land = Spore.Target.Land
						local Cruise = Land + Up * TravelHeight
						local DescendAt = Spore.LandAt - 1.2
						if T < DescendAt then
							local U = Ease((T - TravelAt) / math.max(0.1, DescendAt - TravelAt))
							local Mid = Spore.Burst:Lerp(Cruise, 0.5) + Up * 18
							local A = Spore.Burst:Lerp(Mid, U)
							local B = Mid:Lerp(Cruise, U)
							P = A:Lerp(B, U) + Bob * (1 - U * 0.6)
						elseif T < Spore.LandAt then
							local U = EaseInQuad((T - DescendAt) / 1.2)
							P = (Cruise + Bob * 0.4):Lerp(Land, U)
						else
							P = Land
							if not Spore.Landed then
								Spore.Landed = true
								SetOrbLit(Spore.Part, false)
								EmitAt(Land, Config.LandVfx, Spore.Part:GetAttribute("Colour"))
								-- A soft pop on every third landing: enough to hear the land arriving, not a
								-- machine-gun of thirty-one.
								if Spore.Index % 3 == 0 then
									PlayGlobalSound(Config.LandSoundName, 0.35, 0.85 + (Spore.Index % 5) * 0.08)
								end
							end
						end
					end
					-- Pointed along its motion so the trail ribbon streams out behind it.
					local Last = Spore.Part.Position
					if (P - Last).Magnitude > 0.01 then
						Spore.Part.CFrame = CFrame.lookAt(P, P + (P - Last))
					else
						Spore.Part.Position = P
					end
					if not Spore.Landed and T >= PopAt then
						Sum += P
						Live += 1
					end
				end
			end
			if Live > 0 then
				SwarmCentre = Sum / Live
			end
			SwarmFocus = SwarmFocus:Lerp(SwarmCentre, 1 - math.exp(-Dt * 2.2))

			-- AUTUMN RISES
			for _, Entry in ipairs(Plan) do
				if Entry.Clone and Entry.RiseAt and T >= Entry.RiseAt then
					local U = (T - Entry.RiseAt) / RiseSeconds
					if U <= 1.05 then
						Entry.Clone:PivotTo(Entry.Final * CFrame.new(0, -(Entry.Depth or Depth) * (1 - EaseOutBack(U)), 0))
					elseif not Entry.Settled then
						Entry.Settled = true
						Entry.Clone:PivotTo(Entry.Final)
					end
				end
			end

			-- THE SEED SPORE drifting down into the hands, and the seed bobbing once it is there.
			if SeedSpore and SeedSpore.Parent then
				local U = Ease((T - SeedSporeAt) / math.max(0.1, SeedRevealAt - SeedSporeAt))
				local From = SeedPoint() + Face * 1.5 + Up * 8
				local Sway = Vector3.new(math.sin(Clock * 2.2) * 1.2 * (1 - U), 0, math.cos(Clock * 1.7) * 1.2 * (1 - U))
				SeedSpore.CFrame = CFrame.new(From:Lerp(SeedPoint(), U) + Sway)
			end
			if SeedPart and SeedPart.Parent then
				SeedPart.Position = SeedPoint() + Up * (0.25 + math.sin(Clock * 2.4) * 0.15)
			end

			-- CAMERA
			local P, L, Fov = CameraAt(T)
			-- A handheld breath on the wide shots; barely any up close, where 1.6 studs is half a body.
			local DriftNow = T >= CutPeak and DriftStuds * 0.2 or DriftStuds
			local Drift = Vector3.new(
				math.sin(Clock * DriftSpeed * 6.28) * DriftNow,
				math.sin(Clock * DriftSpeed * 4.4) * DriftNow * 0.5,
				math.cos(Clock * DriftSpeed * 5.1) * DriftNow
			)
			-- THE POP HITS THE LENS: a shake that decays to nothing, and an FOV kick outward.
			local SincePop = T - PopAt
			if SincePop >= 0 and SincePop < ShakeSeconds then
				local Fade = (1 - SincePop / ShakeSeconds) ^ 2
				Drift += Vector3.new(
					math.noise(Clock * 22, 1.3),
					math.noise(Clock * 22, 7.1),
					math.noise(Clock * 22, 4.7)
				) * 2 * ShakeStuds * Fade
			end
			if SincePop >= 0 and SincePop < 0.7 then
				local U = SincePop / 0.7
				Fov += FovKick * math.sin(math.min(1, U * 3) * math.pi * 0.5) * (1 - U) ^ 2
			end
			-- Clearance checked on the FINAL position, drift and shake included, so neither can nudge the
			-- lens back into what it was just pulled out of. The low orbit on the pop is down among the
			-- island's other mushrooms too.
			local Final = P + Drift
			if T >= CutPeak then
				Final = Unblock(L, Final, false)
			elseif T >= PopAt and T < 3.4 then
				Final = Unblock(L, Final, true)
			end
			local Cam = workspace.CurrentCamera
			if Cam then
				Cam.CameraType = Enum.CameraType.Scriptable
				Cam.CFrame = CFrame.lookAt(Final, L)
				Cam.FieldOfView = math.clamp(Fov, 20, 100)
			end
		end

		RenderBound = true
		RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Camera.Value + 1, function()
			local StepOk, StepErr = pcall(Step)
			if not StepOk then
				warn("[MushroomCutscene] step threw, tearing down: " .. tostring(StepErr))
				MushroomCutscene.Stop()
			end
		end)
	end)

	if not Ok then
		warn("[MushroomCutscene] threw during setup, tearing down: " .. tostring(Err))
		MushroomCutscene.Stop()
		-- STARTED, then failed: the caller's OnFinished has already run through Stop, so this reports
		-- true - returning false would make the caller ALSO run its fallback and double the rewards.
		return true
	end

	return true
end

-- SKIP: a short white wash and the same Stop() every other exit uses. Ignored once the scene is
-- already on its way out.
function MushroomCutscene.Skip()
	if not Running then
		return
	end
	local Token = RunToken
	if SkipBound then
		SkipBound = false
		pcall(function()
			ContextActionService:UnbindAction(SKIP_ACTION)
		end)
	end
	local Skip = Gui and Gui:FindFirstChild("Skip")
	if Skip then
		Skip.Visible = false
	end
	ScreenFade.Play({
		InSeconds = 0.25,
		HoldSeconds = 0.1,
		OutSeconds = 0.5,
		Name = SOUND_PREFIX .. "MushroomSkip",
		OnPeak = function()
			if RunToken == Token then
				MushroomCutscene.Stop()
			end
		end,
	})
end

return MushroomCutscene
