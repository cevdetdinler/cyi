-- SettingsApplyController.luau
-- Turns settings into effect. Two volume sliders into actual volume, and POTATO MODE into shadows,
-- water and post-processing actually being off. Nothing else in the game touches a slider.
--
-- TWO SOUNDGROUPS, NOT A TAG SWEEP.
--
--   Timber 2 did this by walking every descendant of Workspace, ReplicatedStorage, SoundService,
--   StarterPack and the Backpack at startup, tagging every Sound it found, caching each one's volume
--   and multiplying the cache on every slider move. It warned with its own duration, which tells you
--   what its author thought of it. Sounds created AFTER that sweep were never tagged, so it also had
--   to leave a _G.SFXVolume global for runtime-created sounds to read themselves.
--
--   A SoundGroup is the engine doing the same job for free: set the group's Volume and every sound
--   in it scales, including ones that do not exist yet, with nothing cached and nothing swept.
--
-- MUSIC ALREADY HAD A GROUP. SoundService.MusicSoundGroup was created in GAME v3.8.96 so
-- UnderwaterController could hang an equaliser on it for the underwater muffle; the thirteen
-- playlist tracks are already in it. SfxSoundGroup is new (v3.9.17) and this module is what puts
-- the SFX and Ambience sounds into it.
--
-- GROUP VOLUME DOES NOT FIGHT PER-SOUND VOLUME, which matters because three other systems write it:
-- PlaylistController ducks music with its own multiplier against a _BaseVolume attribute,
-- AudioBlackout zeroes and restores individual sounds, and UnderwaterController tweens the ambient
-- loop. All of those write Sound.Volume; this writes SoundGroup.Volume, and the engine multiplies
-- the two. So a player at 50% music still gets the underwater duck, and a blackout still silences
-- everything regardless of where the sliders sit.
--
-- API:
--   SettingsApplyController.Start()
--   SettingsApplyController.IsPotato()                -> boolean
--   SettingsApplyController.GetSetting(Name)          -> drop-in for PlayerSettings.GetSetting
--   SettingsApplyController.BindToUpdate(Name)        -> drop-in for PlayerSettings.BindToUpdate

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlayerSettings = require(Shared:WaitForChild("RIVET"):WaitForChild("Player"):WaitForChild("PlayerSettings"))
local PlayerDataProxy = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataProxy"))
local DetailCullConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DetailCullConfig"))

local SettingsApplyController = {}

local IsStarted = false

SettingsApplyController.MusicGroupName = "MusicSoundGroup"
SettingsApplyController.SfxGroupName = "SfxSoundGroup"

-- Which SoundService folders belong to the SFX slider. Playlists is absent on purpose: those are the
-- music tracks and they are already in MusicSoundGroup.
SettingsApplyController.SfxFolderNames = { "SFX", "Ambience" }

-- What a slider reads as before the profile has arrived. Matches PlayerDataTemplate, so the first
-- frame sounds like the saved default rather than silence or full blast.
SettingsApplyController.DefaultVolume = 0.5

local function ResolveGroup(Name)
	local Group = SoundService:FindFirstChild(Name)
	if Group and Group:IsA("SoundGroup") then
		return Group
	end

	return nil
end

local function ApplyVolume(GroupName, Value)
	local Group = ResolveGroup(GroupName)
	if not Group then
		return
	end

	Group.Volume = math.clamp(tonumber(Value) or SettingsApplyController.DefaultVolume, 0, 1)
end

-- Puts one sound into the SFX group.
--
-- Only if it has no group already: a sound that has been deliberately assigned elsewhere - a music
-- track that happens to live under SFX, say - should keep the assignment it was given.
local function Adopt(Sound, Group)
	if not Sound:IsA("Sound") or Sound.SoundGroup ~= nil then
		return
	end

	Sound.SoundGroup = Group
end

-- THE WORLD SWEEP.
--
-- The folder sweep in Start only reaches sounds AUTHORED under SoundService. A sound built at runtime
-- from a config id never passes through those folders at all - footsteps are assembled from
-- FootstepConfig, and workers, the gold farmer, splashes and node hits all parent theirs to models in
-- the workspace. None of them carried a group, so the SFX slider could not touch any of them: muting
-- SFX left the footsteps going.
--
-- Watching the workspace catches every one of those wherever it is created, without each system
-- having to remember to assign a group itself. A sound CLONED from SoundService already carries its
-- group and is skipped by Adopt.
--
-- Music is not at risk: the playlists live under SoundService and are in MusicSoundGroup long before
-- this ever sees them.
local function AdoptWorld(Group)
	for _, Descendant in ipairs(workspace:GetDescendants()) do
		if Descendant:IsA("Sound") then
			Adopt(Descendant, Group)
		end
	end

	workspace.DescendantAdded:Connect(function(Descendant)
		if Descendant:IsA("Sound") then
			Adopt(Descendant, Group)
		end
	end)
end

-- ============================================================================
-- POTATO MODE
-- ============================================================================
--
-- WHAT IT SWITCHES is entirely in DetailCullConfig.Potato - read the long note there for why each
-- property is on the list and why ColorGrading and ColorCorrection are not. This half is mechanism.
--
-- IT DOES NOT WRITE THE OTHER SETTINGS. Potato mode forces Particles, UnderwaterDetail, ReduceOrbs
-- and NPCSimulationRadius to their cheap values, but it forces them at the point of READING rather
-- than by storing them - so the player's own four choices survive potato mode being switched on and
-- come back untouched when it goes off, and their rows keep showing what they actually picked.
--
-- That is what GetSetting and BindToUpdate below are for: they are shaped exactly like the two
-- PlayerSettings functions so a consumer swaps one word and is done. Anything that reads one of the
-- four forced settings should read it through HERE. Anything reading Music, SFX or CameraShake can
-- keep using PlayerSettings directly - those are not forced, and both paths give the same answer.
--
-- THE BASELINE IS CAPTURED ONCE, at Start, BEFORE anything is applied. Switching potato off restores
-- what the place was authored with rather than a hardcoded guess, which is why the restore survives
-- someone retuning the water or the skybox later without this file knowing.

local PotatoConfig = DetailCullConfig.Potato or {}
local PotatoSettingName = PotatoConfig.SettingName or "PotatoMode"
local PotatoSignals = {}
local PotatoBaseline = nil

-- Forward-declared: ApplyPotato hands the two borrowed post-effects back to it after every toggle.
local RefreshIdleEffects

-- The same tiny signal PlayerSettings uses. Duplicated rather than shared because its copy is a local
-- inside a RIVET module, and lifting it out would be a framework change for four lines.
local function CreateSignal()
	local Signal = {}
	local Listeners = {}
	local NextId = 0

	function Signal:Connect(Callback)
		NextId += 1
		local ListenerId = NextId
		Listeners[ListenerId] = Callback

		local Connection = {
			Connected = true,
		}

		function Connection:Disconnect()
			if not self.Connected then
				return
			end

			self.Connected = false
			Listeners[ListenerId] = nil
		end

		return Connection
	end

	function Signal:Fire(...)
		for _, Callback in pairs(Listeners) do
			task.spawn(Callback, ...)
		end
	end

	return Signal
end

function SettingsApplyController.IsPotato()
	return PlayerSettings.GetSetting(PotatoSettingName) == true
end

-- Drop-in for PlayerSettings.GetSetting. Returns the forced value while potato mode is on and the
-- player's own value the moment it goes off.
function SettingsApplyController.GetSetting(Setting)
	if SettingsApplyController.IsPotato() then
		local Forced = (PotatoConfig.ForcedSettings or {})[Setting]
		if Forced ~= nil then
			return Forced
		end
	end

	return PlayerSettings.GetSetting(Setting)
end

-- Drop-in for PlayerSettings.BindToUpdate, and the reason consumers must not keep using the RIVET one
-- for a forced setting: this fires on EITHER the setting changing OR potato mode flipping, and always
-- carries the EFFECTIVE value. A controller that caches what it is told - FishController and
-- SeabedDecorController both do - would otherwise never hear about potato mode at all and would sit
-- on a stale cache until the player happened to touch that row.
function SettingsApplyController.BindToUpdate(Setting)
	local Signal = PotatoSignals[Setting]
	if Signal then
		return Signal
	end

	Signal = CreateSignal()
	PotatoSignals[Setting] = Signal

	PlayerSettings.BindToUpdate(Setting):Connect(function()
		Signal:Fire(SettingsApplyController.GetSetting(Setting))
	end)

	return Signal
end

local function CapturePotatoBaseline()
	if PotatoBaseline then
		return
	end

	PotatoBaseline = { Lighting = {}, PostEffects = {}, Terrain = {} }

	for Property in pairs(PotatoConfig.Lighting or {}) do
		pcall(function()
			PotatoBaseline.Lighting[Property] = Lighting[Property]
		end)
	end

	for Name in pairs(PotatoConfig.PostEffects or {}) do
		local Effect = Lighting:FindFirstChild(Name)
		if Effect and Effect:IsA("PostEffect") then
			PotatoBaseline.PostEffects[Name] = Effect.Enabled
		end
	end

	for Property in pairs(PotatoConfig.Terrain or {}) do
		pcall(function()
			PotatoBaseline.Terrain[Property] = workspace.Terrain[Property]
		end)
	end
end

-- Every write is pcall'd per property, like LighthouseController does, so one bad config entry cannot
-- leave the world half potato.
local function ApplyPotato(On)
	CapturePotatoBaseline()

	for Property, Value in pairs(PotatoConfig.Lighting or {}) do
		local Wanted = if On then Value else PotatoBaseline.Lighting[Property]
		if Wanted ~= nil then
			pcall(function()
				Lighting[Property] = Wanted
			end)
		end
	end

	for Name, Value in pairs(PotatoConfig.PostEffects or {}) do
		local Effect = Lighting:FindFirstChild(Name)
		if Effect and Effect:IsA("PostEffect") then
			local Wanted = if On then Value else PotatoBaseline.PostEffects[Name]
			if Wanted ~= nil then
				pcall(function()
					Effect.Enabled = Wanted
				end)
			end
		end
	end

	for Property, Value in pairs(PotatoConfig.Terrain or {}) do
		local Wanted = if On then Value else PotatoBaseline.Terrain[Property]
		if Wanted ~= nil then
			pcall(function()
				workspace.Terrain[Property] = Wanted
			end)
		end
	end

	-- DepthOfField and Blur are on Potato's list AND on IdleEffects. Potato's write above is the
	-- "off" half; this decides the "on" half, so switching potato off does not re-enable an effect
	-- that is sitting at zero strength.
	RefreshIdleEffects()

	-- And tell everyone holding a cache that their effective value may have just changed. Fired for
	-- every bound setting rather than only the forced ones: it is four extra no-op fires on a toggle a
	-- player touches once, and it means a setting added to ForcedSettings later needs nothing here.
	for Setting, Signal in pairs(PotatoSignals) do
		Signal:Fire(SettingsApplyController.GetSetting(Setting))
	end
end

-- ============================================================================
-- IDLE POST-EFFECTS
-- ============================================================================
--
-- See DetailCullConfig.IdleEffects. An effect is enabled only while one of its strength properties
-- is above zero and potato mode is off. Driven by property-changed signals, so a menu's blur tween
-- turns the effect on at its first non-zero step and off again when it lands back on 0.

local IdleEffectsConfig = DetailCullConfig.IdleEffects or {}

local function IsEffectActive(Effect, Properties)
	for _, Property in ipairs(Properties) do
		local Ok, Value = pcall(function()
			return Effect[Property]
		end)
		if Ok and type(Value) == "number" and Value > 0 then
			return true
		end
	end

	return false
end

local function RefreshIdleEffect(Name)
	local Effect = Lighting:FindFirstChild(Name)
	local Properties = IdleEffectsConfig[Name]
	if not Effect or not Effect:IsA("PostEffect") or type(Properties) ~= "table" then
		return
	end

	local Wanted = (not SettingsApplyController.IsPotato()) and IsEffectActive(Effect, Properties)
	if Effect.Enabled ~= Wanted then
		Effect.Enabled = Wanted
	end
end

RefreshIdleEffects = function()
	for Name in pairs(IdleEffectsConfig) do
		RefreshIdleEffect(Name)
	end
end

local function BindIdleEffects()
	for Name, Properties in pairs(IdleEffectsConfig) do
		local Effect = Lighting:FindFirstChild(Name)
		if Effect and Effect:IsA("PostEffect") and type(Properties) == "table" then
			for _, Property in ipairs(Properties) do
				local Ok, Signal = pcall(function()
					return Effect:GetPropertyChangedSignal(Property)
				end)
				if Ok and Signal then
					Signal:Connect(function()
						RefreshIdleEffect(Name)
					end)
				end
			end
		end
	end

	RefreshIdleEffects()
end

-- ============================================================================
-- AUTO LITE MODE
-- ============================================================================
--
-- See DetailCullConfig.AutoLite. Writes go through Communication.GAME.Settings.Update, the same
-- remote the settings menu uses, so the profile, the row and ApplyPotato all follow on their own.

local AutoLiteConfig = DetailCullConfig.AutoLite or {}

local function WriteSetting(Name, Value)
	local Communication = ReplicatedStorage:FindFirstChild("Communication")
	local GameFolder = Communication and Communication:FindFirstChild("GAME")
	local SettingsFolder = GameFolder and GameFolder:FindFirstChild("Settings")
	local UpdateRemote = SettingsFolder and SettingsFolder:FindFirstChild("Update")
	if UpdateRemote and UpdateRemote:IsA("RemoteEvent") then
		UpdateRemote:FireServer(Name, Value)
		return true
	end

	return false
end

-- One fps reading per second of frame time while the loading curtain is up, stopping the moment the
-- curtain is about to drop (plot loaded and character in - IntroRunner's own condition) so there is
-- still curtain left to hide the switch behind. Nil if the app lost focus part-way.
local function SampleDuringCurtain(Curtain, Config)
	local Player = game:GetService("Players").LocalPlayer
	local MaxGap = tonumber(Config.MaxFrameGapSeconds) or 0.5
	local Skip = tonumber(Config.SkipFirstSeconds) or 1
	local MaxSeconds = tonumber(Config.MaxSampleSeconds) or 25
	local Samples = {}
	local Frames, Elapsed = 0, 0
	local Started = os.clock()
	local FocusLost = false

	local FrameConn = RunService.RenderStepped:Connect(function(Dt)
		if os.clock() - Started < Skip or Dt > MaxGap then
			return
		end
		Frames += 1
		Elapsed += Dt
		if Elapsed >= 1 then
			table.insert(Samples, Frames / Elapsed)
			Frames, Elapsed = 0, 0
		end
	end)
	local FocusConn = UserInputService.WindowFocusReleased:Connect(function()
		FocusLost = true
	end)

	while Curtain.Parent and not FocusLost and os.clock() - Started < MaxSeconds
		and not (Player:GetAttribute("PlotLoaded") and Player.Character) do
		task.wait(0.1)
	end

	FrameConn:Disconnect()
	FocusConn:Disconnect()

	if FocusLost then
		return nil
	end

	return Samples
end

local function Median(List)
	local Sorted = table.clone(List)
	table.sort(Sorted)
	local Mid = (#Sorted + 1) / 2

	return (Sorted[math.floor(Mid)] + Sorted[math.ceil(Mid)]) / 2
end

function SettingsApplyController.RunAutoLite(Override)
	local Config = setmetatable(Override or {}, { __index = AutoLiteConfig })
	if Config.Enabled == false then
		return "disabled"
	end
	if Config.TouchOnly ~= false and not UserInputService.TouchEnabled then
		return "not touch"
	end

	local FlagName = Config.FlagSettingName or "PotatoAuto"
	local PlayerGui = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")

	-- LOADING SCREEN ONLY [Marc: "we do switch on the lite mode initially when they join right, not
	-- mid gameplay?"]. No curtain means it is already gone - a late start, or the soft-shutdown
	-- waiting room where IntroRunner never runs - and then nothing is judged this session.
	local Curtain = PlayerGui:FindFirstChild(Config.CurtainName or "GameIntro")
	if not Curtain or _G.IntroCompleted then
		return "curtain already gone"
	end

	local Samples = SampleDuringCurtain(Curtain, Config)
	if Samples == nil then
		return "focus lost while loading"
	end
	if #Samples < (tonumber(Config.MinSamples) or 3) then
		-- A load this quick is itself a sign of a fast device.
		return "loading too short to judge"
	end

	-- Median, not mean: one long asset fetch drags a mean down on a phone that is otherwise fine.
	local Fps = Median(Samples)
	if Fps >= (tonumber(Config.FpsThreshold) or 30) then
		return string.format("fps fine (%.1f)", Fps)
	end

	-- The profile can still be in flight this early, and the flag has to be READ before it decides.
	local Deadline = os.clock() + 10
	while PlayerDataProxy.Get("Settings") == nil and os.clock() < Deadline do
		task.wait(0.2)
	end
	if PlayerDataProxy.Get("Settings") == nil then
		return "profile never arrived"
	end
	if PlayerSettings.GetSetting(FlagName) == true then
		return "already auto-switched"
	end
	if SettingsApplyController.IsPotato() then
		return "already potato"
	end

	if not (WriteSetting(FlagName, true) and WriteSetting(PotatoSettingName, true)) then
		return "no settings remote"
	end

	-- Applied locally NOW rather than on the profile's round trip, so the world is already lite
	-- while the curtain still covers it. The profile update lands a moment later and re-applies the
	-- same thing, which is harmless.
	ApplyPotato(true)

	-- The toast waits for the curtain, or it would be shown behind it and missed.
	local ToastDeadline = os.clock() + 30
	while Curtain.Parent and os.clock() < ToastDeadline do
		task.wait(0.2)
	end

	local Ok, Notify = pcall(require, script.Parent:WaitForChild("Notify"))
	if Ok and Notify and Config.ToastMessage then
		Notify.Info(Config.ToastMessage, nil, Config.ToastSeconds)
	end

	return string.format("switched at %.1f fps", Fps)
end

function SettingsApplyController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local SfxGroup = ResolveGroup(SettingsApplyController.SfxGroupName)
	if SfxGroup then
		for _, FolderName in ipairs(SettingsApplyController.SfxFolderNames) do
			local Folder = SoundService:FindFirstChild(FolderName)
			if Folder then
				for _, Descendant in ipairs(Folder:GetDescendants()) do
					Adopt(Descendant, SfxGroup)
				end

				-- Sounds added to these folders later. Not the same as Timber 2's sweep: this is two
				-- folders rather than five service trees, and it is a connection rather than a scan.
				--
				-- A sound CLONED from one of these - which is how Notify and MenuButtonize play them -
				-- copies SoundGroup along with everything else, so clones need no handling at all.
				Folder.DescendantAdded:Connect(function(Descendant)
					Adopt(Descendant, SfxGroup)
				end)
			end
		end

		-- And everything built at runtime out in the world - see the note on AdoptWorld.
		AdoptWorld(SfxGroup)
	else
		warn("SettingsApplyController: no SoundGroup named " .. SettingsApplyController.SfxGroupName
			.. ", so the SFX slider will not change anything")
	end

	local function ApplyMusic(Value)
		ApplyVolume(SettingsApplyController.MusicGroupName, Value)
	end

	local function ApplySfx(Value)
		ApplyVolume(SettingsApplyController.SfxGroupName, Value)
	end

	-- Bound BEFORE the first read, so a profile that arrives between the two is not missed.
	PlayerSettings.BindToUpdate("Music"):Connect(ApplyMusic)
	PlayerSettings.BindToUpdate("SFX"):Connect(ApplySfx)

	-- And read once, because a profile that arrived BEFORE this module loaded fires no event at all -
	-- PlayerSettings only reports keys that CHANGE, and by then nothing has.
	ApplyMusic(PlayerSettings.GetSetting("Music"))
	ApplySfx(PlayerSettings.GetSetting("SFX"))

	-- Potato mode, bound before the first read for exactly the same reason the volumes are: a profile
	-- that arrives between the bind and the read must not be missed.
	PlayerSettings.BindToUpdate(PotatoSettingName):Connect(function(Value)
		ApplyPotato(Value == true)
	end)

	ApplyPotato(SettingsApplyController.IsPotato())

	BindIdleEffects()

	task.spawn(function()
		local Ok, Err = pcall(SettingsApplyController.RunAutoLite)
		if not Ok then
			warn("SettingsApplyController auto lite: " .. tostring(Err))
		end
	end)
end

return SettingsApplyController
