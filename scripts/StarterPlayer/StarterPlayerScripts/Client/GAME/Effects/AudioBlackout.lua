-- AudioBlackout.luau
-- Silences everything the game is playing, and gives it back afterwards.
--
-- WHY THIS IS NOT THREE LINES.
--
-- The obvious version - walk SoundService.SFX and zero the volumes - accomplishes almost nothing in
-- this place, because NOTHING PLAYS THE TEMPLATES. Every sound in this game is a clone: fifteen-odd
-- controllers do Template:Clone(), parent the copy to a part or the character, play it and let Debris
-- take it. PlotExpansionController says so outright - "Cloned onto the character rather than played
-- on the SFX template, matching every other sound in the game". So the sound you actually hear during
-- a cutscene is an instance that DID NOT EXIST when the cutscene started.
--
-- The sweep is therefore the minor half of the job and the DescendantAdded hook is the major half.
-- Remove the hook and the blackout appears to work in a quiet room and fails the moment anything
-- happens.
--
-- There is ALMOST no mixing layer to mute. As of v3.8.96 exactly one SoundGroup exists -
-- SoundService.MusicSoundGroup, carrying the thirteen playlist tracks so UnderwaterController can
-- muffle them - and every other sound in the game, all 75 of them, is still ungrouped. Routing this
-- module through it would therefore cover the music and miss everything else, so snapshotting
-- individual volumes is still the only route that works. Worth knowing before assuming a group exists.
--
-- The music group is left ALONE by the sweep in the ordinary way: its sounds are muted individually
-- like any other, and its equaliser is UnderwaterController's business, not this module's.
--
-- API:
--   AudioBlackout.Begin(ExemptPredicate?) -> Token   -- ExemptPredicate(Sound) -> boolean
--   AudioBlackout.End(Token?)                        -- omit Token to force-release
--   AudioBlackout.IsActive() -> boolean

local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")

local AudioBlackout = {}

-- WHERE PLAYING SOUNDS LIVE. Deliberately not `game` - that is 36k instances to walk and a
-- DescendantAdded hook that fires for every instance the engine creates anywhere. These three cover
-- every container a sound can actually be AUDIBLE in: parts and characters (Workspace), globals
-- (SoundService), and the local player's own PlayerGui and character (Players).
--
-- ReplicatedStorage is excluded on purpose: it holds 17 templates, and a template that plays where it
-- sits would be a bug in the system that owns it, not something for this module to paper over.
local function Roots()
	return { workspace, SoundService, Players }
end

local Token = 0
local Active = false
local Connections = {}
local Muted = {}
local Exempt = nil

-- TEMPLATES ARE NEVER MUTED, and this is a correctness rule rather than an optimisation.
--
-- SoundService.SFX holds 61 Sounds that NOTHING EVER PLAYS - see the header: every controller clones
-- one, parents the copy to a part, and plays the copy. Zeroing a template therefore silences nothing
-- audible. What it DOES do is poison every clone made for the rest of the blackout, because Clone()
-- copies Volume: a sound cloned while we are dark comes out at 0 and STAYS at 0, even when it is
-- exempt by name and the blackout never touches it again.
--
-- That is not hypothetical. It is exactly how the cutscene's own fairy-touch sting ended up playing
-- at volume 0.00 - it was exempt, it was playing, and it was inaudible, because it was cloned off a
-- template this module had already zeroed. Anything that clones a sound without explicitly assigning
-- a volume afterwards has the same bug, silently.
--
-- Same reasoning that keeps ReplicatedStorage out of Roots(). This folder is a template store that
-- happens to sit under a swept root.
local function IsTemplate(Sound)
	local Sfx = SoundService:FindFirstChild("SFX")
	return Sfx ~= nil and Sound:IsDescendantOf(Sfx)
end

local function Silence(Sound, FromSweep)
	if Muted[Sound] then
		return
	end

	if IsTemplate(Sound) then
		return
	end

	if Exempt then
		local Ok, IsExempt = pcall(Exempt, Sound)
		if Ok and IsExempt then
			return
		end
	end

	local Ok, Volume = pcall(function()
		return Sound.Volume
	end)
	if not Ok then
		return
	end

	Muted[Sound] = { Volume = Volume, FromSweep = FromSweep }
	pcall(function()
		Sound.Volume = 0
	end)
end

function AudioBlackout.IsActive()
	return Active
end

function AudioBlackout.Begin(ExemptPredicate)
	-- Re-entry releases the previous blackout rather than stacking. Two overlapping snapshots would
	-- restore each other's zeroes as if they were real volumes.
	if Active then
		AudioBlackout.End()
	end

	Token += 1
	Active = true
	Exempt = ExemptPredicate
	table.clear(Muted)

	for _, Root in ipairs(Roots()) do
		for _, Descendant in ipairs(Root:GetDescendants()) do
			if Descendant:IsA("Sound") then
				Silence(Descendant, true)
			end
		end

		-- The load-bearing half. See the header.
		table.insert(
			Connections,
			Root.DescendantAdded:Connect(function(Descendant)
				if Descendant:IsA("Sound") then
					Silence(Descendant, false)
				end
			end)
		)
	end

	return Token
end

-- Called with no argument, this force-releases whatever is active. Called with a token, it releases
-- only if that token is still the current one, so a stale teardown cannot un-mute a blackout that a
-- later run has since started.
function AudioBlackout.End(Which)
	if not Active then
		return
	end
	if Which ~= nil and Which ~= Token then
		return
	end

	for _, Connection in ipairs(Connections) do
		pcall(function()
			Connection:Disconnect()
		end)
	end
	table.clear(Connections)

	for Sound, Entry in pairs(Muted) do
		pcall(function()
			if not Sound.Parent then
				return
			end

			-- NEVER CLOBBER. If it is no longer at zero, something else set it while we were dark and
			-- that system's value is the current truth. Writing the snapshot back would silently undo
			-- a change we know nothing about.
			if Sound.Volume ~= 0 then
				return
			end

			-- THE RELEASE IS ASYMMETRIC, AND ON PURPOSE.
			--
			-- Sounds that existed before the blackout always come back - they are the world, and the
			-- world is still there when you return.
			--
			-- Sounds CREATED while we were dark are different. They belong to events that happened
			-- while the player was somewhere else, and restoring a half-finished one-shot means a
			-- stray chop or coin sound audible the instant the picture comes back, for something that
			-- already happened. Those are on Debris and die silent.
			--
			-- Looped ones are the exception that forces this to be a rule rather than a blanket
			-- "restore everything from the sweep only": a world ambience that STARTED mid-cutscene
			-- would otherwise be muted for the rest of the session, with nothing to point at.
			if not Entry.FromSweep and not Sound.Looped then
				return
			end

			Sound.Volume = Entry.Volume
		end)
	end
	table.clear(Muted)

	Exempt = nil
	Active = false
end

return AudioBlackout
