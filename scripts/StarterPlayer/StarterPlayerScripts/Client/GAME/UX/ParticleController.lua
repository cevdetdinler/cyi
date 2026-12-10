-- ParticleController.luau
-- Makes the Particles setting mean something, everywhere, instead of in two places.
--
-- WHAT WAS WRONG
--   GAME v3.9.17 shipped the setting wired into exactly TWO call sites - FireworkEffect.Play and
--   PowerController's worn VFX. The game has about twenty-five. Every one a player sees constantly
--   was ungated: the chop hit VFX on every swing, the tree falling, item spawns, the processing
--   machines, the gold-tree flash, swim splashes, the drill, the rocket, plot expansion. Turning the
--   setting off changed almost nothing on screen, which is exactly how Marc reported it.
--
-- WHY THIS IS A WATCHER AND NOT TWENTY-FIVE EDITS
--   Those call sites nearly all share one idiom: clone an effect, walk its descendants, set
--   ParticleEmitter.Enabled = true. Editing each one means finding the next one by hand forever, and
--   several of them belong to other people's systems. Watching the property instead covers all of
--   them at once, covers RIVET's and anything written later, and needs no cooperation from any of it.
--
--   This is NOT the startup sweep that Timber 2 used for sounds and that SettingsApplyController
--   exists to avoid. That one scanned five service trees once and permanently missed everything made
--   afterwards. This is reactive: it hooks DescendantAdded, so an emitter created in an hour's time
--   is handled the same as one that was there at join.
--
-- WHAT IT CANNOT DO
--   ParticleEmitter:Emit(n) FIRES EVEN WHEN Enabled IS FALSE. That is Roblox behaviour, not a bug
--   here, and no property watcher can intercept a method call. Burst effects therefore have to ask
--   for themselves, which seven of them now do - ItemSpawnController's chop VFX, GoldTreeController's
--   flash, SwimController's splash, ProcessorPanelController's press, FruitDropEffect,
--   FireworkEffect and PowerController's two. They ask SettingsApplyController.GetSetting("Particles")
--   rather than calling into here, so there is one source of truth and no UX module hanging off the
--   World and Workers controllers.
--
--   THEY ASK SettingsApplyController, NOT PlayerSettings, and that distinction matters: POTATO MODE
--   forces Particles off at the point of reading without writing it into the profile, so a burst that
--   asks PlayerSettings directly would keep firing with potato mode on.
--
-- WHAT IT DELIBERATELY LEAVES ALONE
--   The Mega Tree cutscene. It is a one-off, full-screen, scripted spectacle that the player has
--   worked hours for; a graphics toggle should thin the ambient noise of play, not gut the payoff.
--
-- API:
--   ParticleController.Start()

local Players = game:GetService("Players")

-- Read through SettingsApplyController, not PlayerSettings: POTATO MODE forces Particles off without
-- writing it into the profile, and only that module knows the effective value.
local SettingsApplyController = require(script.Parent:WaitForChild("SettingsApplyController"))

local ParticleController = {}

local IsStarted = false

-- Emitters THIS module switched off, so turning the setting back on restores exactly those and does
-- not switch on emitters that were authored off or were off for a gameplay reason.
--
-- Weak-keyed: effects here are overwhelmingly cloned, used and handed to Debris, so without this the
-- table would hold a reference to every emitter the session ever created.
local Suppressed = setmetatable({}, { __mode = "k" })

local function ParticlesOn()
	-- Compared against false, not falsy: nil means the profile has not replicated yet, and that must
	-- behave as it did before this setting existed.
	return SettingsApplyController.GetSetting("Particles") ~= false
end

local function Suppress(Emitter)
	if ParticlesOn() or not Emitter.Enabled then
		return
	end

	Suppressed[Emitter] = true
	Emitter.Enabled = false
end

-- Hooked once per emitter, and kept for its lifetime.
--
-- The property watcher is the half that actually does the work: almost every effect in this game is
-- cloned with its emitters already off and switched ON by the controller that spawned it, a frame or
-- more after it was parented. Catching only DescendantAdded would look at the emitter before that
-- write and leave it alone.
local Watched = setmetatable({}, { __mode = "k" })

local function Watch(Emitter)
	if Watched[Emitter] then
		return
	end
	Watched[Emitter] = true

	-- ONLY THE OFF -> ON TRANSITION IS ACTED ON, and that is what makes this safe without a
	-- re-entrancy flag.
	--
	-- The first version guarded with an IsWriting boolean set around our own write. It did not work,
	-- and could not: Roblox fires property-changed signals DEFERRED, so the handler ran a resumption
	-- point later with the flag already cleared. It then saw Enabled == false, concluded the emitter's
	-- own system had turned it off, and dropped it from Suppressed - so turning the setting back on
	-- restored NOTHING. Measured: 116 emitters off, 0 back on.
	--
	-- Our own write is an ON -> OFF transition, which this ignores, so it cannot re-enter. An emitter
	-- that its own system disables is simply never added to Suppressed and so is never wrongly
	-- switched on later.
	Emitter:GetPropertyChangedSignal("Enabled"):Connect(function()
		if Emitter.Enabled then
			Suppress(Emitter)
		end
	end)

	Suppress(Emitter)
end

-- Watch AND suppress, both, every time.
--
-- Watch early-returns for an emitter it has already hooked, which is right for the hook and WRONG
-- for the suppression: the first sweep runs at Start with the setting ON, so every emitter in the
-- world is already watched by the time the player turns particles off - and the sweep that flip runs
-- then did nothing at all. Measured: 116 emitters enabled before, 116 after.
local function Sweep()
	for _, Descendant in ipairs(workspace:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Watch(Descendant)
			Suppress(Descendant)
		end
	end
end

local function Restore()
	for Emitter in pairs(Suppressed) do
		-- Still parented and still off, so we are putting back exactly what we took away. One that has
		-- been destroyed, or that something else has already switched on, is left alone.
		if Emitter.Parent and not Emitter.Enabled then
			Emitter.Enabled = true
		end
		Suppressed[Emitter] = nil
	end
end

function ParticleController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	workspace.DescendantAdded:Connect(function(Descendant)
		if Descendant:IsA("ParticleEmitter") then
			Watch(Descendant)
		end
	end)

	-- Existing emitters. Cheap enough to do once at start, and it is the only non-reactive pass here.
	Sweep()

	SettingsApplyController.BindToUpdate("Particles"):Connect(function(Value)
		if Value == false then
			Sweep()
		else
			Restore()
		end
	end)

	-- A profile that arrived BEFORE this module loaded fires no event - PlayerSettings only reports
	-- keys that CHANGE - so the current value is applied once directly.
	if not ParticlesOn() then
		Sweep()
	end
end

return ParticleController
