-- UnderwaterController.luau
-- Fog, depth of field and ambience while the camera is under the sea.
--
-- See Shared.CONFIG.World.UnderwaterConfig for the values and for why this is keyed off the CAMERA
-- rather than the character.
--
-- API:
--   UnderwaterController.Start()
--   UnderwaterController.IsUnderwater() -> boolean
--
-- EDGE-TRIGGERED, NOT PER-FRAME. Timber 2 rewrites Lighting and rebuilds its depth-of-field tween on
-- EVERY RenderStepped - sixty tweens a second, each one pausing the last. It works, and it is waste
-- that shows up on a weak device for no benefit. This fires twice per crossing: once going under, once
-- coming up.
--
-- WHAT "COMING UP" RESTORES is whatever Lighting was authored with, read once at startup and never
-- assumed. Anyone retuning the sky in Studio gets their values back automatically.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Lighting = game:GetService("Lighting")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local UnderwaterConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("UnderwaterConfig"))
-- Sea level lives with the boats because they were floating on it first. Reused rather than copied:
-- two sources for where the water is would be two places to change and one to forget.
local BoatConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BoatConfig"))

local UnderwaterController = {}

local IsStarted = false
local Underwater = false

-- The authored look, captured once. Everything the transition writes has an entry here.
local Surface = nil
local DepthOfField = nil
local Ambient = nil

local ActiveTween = nil
local AmbientTween = nil

-- The music mixing layer. See UnderwaterConfig for why routing this needed no code change.
local MusicGroup = nil
local Equalizer = nil
local PitchShift = nil
local EqualizerTween = nil
local PitchTween = nil

function UnderwaterController.IsUnderwater()
	return Underwater
end

local function Capture()
	DepthOfField = Lighting:FindFirstChildOfClass("DepthOfFieldEffect")

	Surface = {
		FogStart = Lighting.FogStart,
		FogEnd = Lighting.FogEnd,
		FogColor = Lighting.FogColor,
		FarIntensity = DepthOfField and DepthOfField.FarIntensity or 0,
	}
end

local function ResolveAmbient()
	local Path = UnderwaterConfig.AmbientSoundPath
	if type(Path) ~= "table" then
		return nil
	end

	local Node = SoundService
	for _, Name in ipairs(Path) do
		Node = Node and Node:FindFirstChild(Name)
	end

	if Node and Node:IsA("Sound") then
		return Node
	end

	-- Not fatal: the picture is the point and it works without a soundtrack. Said once, at startup,
	-- rather than every time somebody dives.
	warn("UnderwaterController: no Sound at SoundService." .. table.concat(Path, ".")
		.. " - diving will be silent")
	return nil
end

local function ResolveMusic()
	if UnderwaterConfig.MuffleMusic == false then
		return
	end

	local Name = UnderwaterConfig.MusicGroupName
	local Group = (type(Name) == "string") and SoundService:FindFirstChild(Name) or nil
	if not Group or not Group:IsA("SoundGroup") then
		-- Also once, at startup. The group is an authored instance, so if it is missing that is a place
		-- problem to go and fix rather than something to recreate from here.
		warn("UnderwaterController: no SoundGroup named " .. tostring(Name)
			.. " under SoundService - music will not muffle underwater")
		return
	end

	MusicGroup = Group
	Equalizer = Group:FindFirstChildOfClass("EqualizerSoundEffect")
	PitchShift = Group:FindFirstChildOfClass("PitchShiftSoundEffect")
end

local function Apply(GoingUnder)
	local Seconds = math.max(0, tonumber(UnderwaterConfig.TransitionSeconds) or 0)
	local Info = TweenInfo.new(Seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

	local Goal
	if GoingUnder then
		Goal = {
			FogStart = tonumber(UnderwaterConfig.FogStart) or Surface.FogStart,
			FogEnd = tonumber(UnderwaterConfig.FogEnd) or Surface.FogEnd,
			FogColor = UnderwaterConfig.FogColor or Surface.FogColor,
		}
	else
		Goal = {
			FogStart = Surface.FogStart,
			FogEnd = Surface.FogEnd,
			FogColor = Surface.FogColor,
		}
	end

	if ActiveTween then
		ActiveTween:Cancel()
	end
	ActiveTween = TweenService:Create(Lighting, Info, Goal)
	ActiveTween:Play()

	if DepthOfField then
		local Far = GoingUnder
			and (tonumber(UnderwaterConfig.DepthOfFieldFarIntensity) or Surface.FarIntensity)
			or Surface.FarIntensity
		TweenService:Create(DepthOfField, Info, { FarIntensity = Far }):Play()
	end

	-- THE MUFFLE. Gains ride the same transition as the fog rather than being switched on at depth,
	-- because enabling an equaliser at full strength mid-bar is an audible click. The effects are only
	-- ENABLED while they are actually doing something, so nothing is processing at the surface.
	if MusicGroup then
		if GoingUnder then
			if Equalizer then
				Equalizer.Enabled = true
			end
			if PitchShift then
				PitchShift.Enabled = true
			end
		end

		if Equalizer then
			if EqualizerTween then
				EqualizerTween:Cancel()
			end
			-- Neutral is flat zero on all three bands - the surface has no colouring of its own here.
			EqualizerTween = TweenService:Create(Equalizer, Info, {
				HighGain = GoingUnder and (tonumber(UnderwaterConfig.MuffleHighGain) or 0) or 0,
				MidGain = GoingUnder and (tonumber(UnderwaterConfig.MuffleMidGain) or 0) or 0,
				LowGain = GoingUnder and (tonumber(UnderwaterConfig.MuffleLowGain) or 0) or 0,
			})
			EqualizerTween:Play()
		end

		if PitchShift then
			if PitchTween then
				PitchTween:Cancel()
			end
			-- 1 is unshifted, which is the neutral to return to - and, not incidentally, the value Timber 2
			-- leaves its own pitch shift on permanently.
			PitchTween = TweenService:Create(PitchShift, Info, {
				Octave = GoingUnder and (tonumber(UnderwaterConfig.MuffleOctave) or 1) or 1,
			})
			PitchTween:Play()
		end

		if not GoingUnder then
			-- Switched off only once it has finished ramping back, and only if the player has not dived
			-- again meanwhile - disabling mid-ramp would snap the music back to dry.
			task.delay(Seconds, function()
				if not Underwater then
					if Equalizer then
						Equalizer.Enabled = false
					end
					if PitchShift then
						PitchShift.Enabled = false
					end
				end
			end)
		end
	end

	if Ambient then
		local Fade = math.max(0.01, tonumber(UnderwaterConfig.AmbientFadeSeconds) or 1)
		local Volume = GoingUnder and (tonumber(UnderwaterConfig.AmbientVolume) or 0) or 0

		if GoingUnder and not Ambient.IsPlaying then
			-- Started from silence rather than at volume, so surfacing and diving again does not thump.
			Ambient.Volume = 0
			Ambient:Play()
		end

		if AmbientTween then
			AmbientTween:Cancel()
		end
		AmbientTween = TweenService:Create(Ambient, TweenInfo.new(Fade), { Volume = Volume })
		AmbientTween:Play()

		if not GoingUnder then
			-- Stopped only once it has actually faded, and only if the player has not dived again in the
			-- meantime - otherwise a quick duck under cuts its own ambience off mid-fade.
			task.delay(Fade, function()
				if not Underwater and Ambient and Ambient.IsPlaying then
					Ambient:Stop()
				end
			end)
		end
	end
end

local function Update()
	local Camera = workspace.CurrentCamera
	if not Camera then
		return
	end

	local Sea = BoatConfig.GetSeaLevelY()
	local Margin = math.max(0, tonumber(UnderwaterConfig.CameraMarginStuds) or 0)
	local Y = Camera.CFrame.Position.Y

	-- Two thresholds, not one: under only when clearly under, out only when clearly out.
	if Underwater then
		if Y > Sea + Margin then
			Underwater = false
			Apply(false)
		end
	else
		if Y < Sea - Margin then
			Underwater = true
			Apply(true)
		end
	end
end

function UnderwaterController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if UnderwaterConfig.Enabled == false then
		return
	end

	Capture()
	Ambient = ResolveAmbient()
	ResolveMusic()

	-- RenderStepped rather than Heartbeat: this is the picture, and it should be settled before the frame
	-- is drawn rather than after it.
	RunService.RenderStepped:Connect(function()
		local Ok, Err = pcall(Update)
		if not Ok then
			warn("UnderwaterController: " .. tostring(Err))
		end
	end)
end

return UnderwaterController
