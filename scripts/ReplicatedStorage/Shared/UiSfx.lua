-- UiSfx.lua
-- Lightweight shared UI SFX adapter expected by legacy/RIVET UX helpers.
--
-- API:
--   UiSfx.Play(Name)
--   UiSfx.PlayClick()
--   UiSfx.PlayHover()

local SoundService = game:GetService("SoundService")

local UiSfx = {}

local function GetSfx(Name)
	local SfxFolder = SoundService:FindFirstChild("SFX")
		or SoundService:FindFirstChild("Sfx")
		or SoundService:FindFirstChild("sfx")
	-- Recursive so sounds nested under SFX subfolders (SFX.RIVET.*, SFX.GAME.*) resolve by name.
	local Sound = SfxFolder and SfxFolder:FindFirstChild(Name, true)
	if Sound and Sound:IsA("Sound") then
		return Sound
	end

	return nil
end

-- CLONED, NOT PLAYED IN PLACE, and PlayHover ten lines below has always done it this way - Play was
-- the odd one out.
--
-- Calling Play() on a Sound that is already playing RESTARTS it from zero, and cutting a waveform
-- mid-sample is an audible click. The template under SoundService.SFX is one shared instance, so two
-- presses inside the length of the clip - a button pressed twice, or two systems using the same blip -
-- clicked every time instead of overlapping.
--
-- It also means a caller can never leave the shared template playing, paused or half-faded for
-- everything else that uses it.
function UiSfx.Play(Name)
	if type(Name) ~= "string" then
		return
	end

	local Sound = GetSfx(Name)
	if not Sound then
		return
	end

	local Clone = Sound:Clone()
	Clone.Parent = Sound.Parent
	Clone:Play()

	-- Destroyed when the sound actually ENDS, not after a guessed duration.
	--
	-- The delay below used to be the only cleanup, and TimeLength reads 0 until the asset has loaded on
	-- this client - which is exactly what the 0.5 floor exists for. So the FIRST play of any clip longer
	-- than half a second was cut short: GiftOpen is 2.71s and lost 2.2s of it. Every play after that was
	-- fine because by then it had loaded, which is why it looked intermittent.
	--
	-- The delay is kept as a FALLBACK. Ended never fires for a looped sound, or for one whose asset
	-- fails to load, and a clone left parented forever would leak.
	local Done = false
	Clone.Ended:Once(function()
		Done = true
		if Clone.Parent then
			Clone:Destroy()
		end
	end)

	task.delay(math.max(0.5, Clone.TimeLength), function()
		if Done or not Clone.Parent then
			return
		end

		-- Re-read AFTER the wait: by now the asset has loaded and TimeLength is real, so a clip that is
		-- still going gets the rest of its length instead of being cut at the floor.
		if Clone.IsPlaying then
			local Remaining = Clone.TimeLength - Clone.TimePosition
			if Remaining > 0 then
				task.wait(Remaining + 0.1)
			end
		end

		if Clone.Parent then
			Clone:Destroy()
		end
	end)
end

function UiSfx.PlayClick()
	UiSfx.Play("Click")
end

function UiSfx.PlayHover()
	local Sound = GetSfx("Hover")
	if not Sound then
		return
	end

	local HoverClone = Sound:Clone()
	HoverClone.Parent = Sound.Parent
	HoverClone:Play()
	-- Same floor reasoning as Play above; 0.1 was too tight for an unloaded clip.
	task.delay(math.max(0.5, HoverClone.TimeLength), function()
		if HoverClone.Parent then
			HoverClone:Destroy()
		end
	end)
end

return UiSfx
