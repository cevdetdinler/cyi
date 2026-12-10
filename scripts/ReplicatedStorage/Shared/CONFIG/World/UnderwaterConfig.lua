-- UnderwaterConfig.luau
-- How the world looks and sounds once the camera is under the surface.
--
-- KEYED OFF THE CAMERA, NOT THE CHARACTER, AND THAT IS THE WHOLE TRICK
--   The swimmer's body decides the physics (see SwimConfig); the CAMERA decides the picture. They are
--   deliberately different tests. Surface so your head and shoulders are clear while the camera is still
--   under, and the water should still look like water - because it is still what you are looking
--   through. Timber 2 splits it the same way and it is the single detail that makes the effect read as
--   being in the sea rather than as a filter switching on when a number crosses a line.
--
-- THE SURFACE VALUES ARE NOT LISTED HERE ON PURPOSE
--   Leaving the water restores whatever Lighting was authored with, captured once at startup. Writing a
--   set of "normal" values into this file would mean any future change to the sky had to be made twice,
--   and would silently lose the second copy. Timber 2 hardcodes them and has already drifted: it
--   restores FogStart 250 over an authored 350, so the authored value is never seen again after the
--   first frame.
--
-- Used by: Client.GAME.World.UnderwaterController

local UnderwaterConfig = {}

UnderwaterConfig.Enabled = true

-- THE WATER YOU ARE LOOKING THROUGH
--
-- A near fog start is what makes it feel thick rather than tinted - things fade a few studs away, so
-- the seabed resolves out of the blue as you descend instead of being visible from the surface.
UnderwaterConfig.FogStart = 3
UnderwaterConfig.FogEnd = 250
UnderwaterConfig.FogColor = Color3.fromRGB(67, 208, 255)

-- Blur at distance, so the far water reads as depth of field rather than as a wall of colour. The near
-- field is left alone: blurring what is right in front of the player just looks like a smeared screen.
UnderwaterConfig.DepthOfFieldFarIntensity = 0.75

-- How long the change takes either way. Long enough not to snap, short enough that ducking under and
-- popping straight back up does not leave the picture lagging behind the player.
UnderwaterConfig.TransitionSeconds = 0.5

-- HYSTERESIS, for the same reason SwimConfig has it: a camera sitting exactly on the waterline must not
-- flip the whole look on and off every frame. Measured from sea level, and the transition already
-- smooths the edges, so this only has to cover the jitter.
UnderwaterConfig.CameraMarginStuds = 0.5

-- SOUND
--
-- One looping ambience, faded in and out. Parented at SoundService.Ambience.Underwater rather than
-- created here: instances belong in the place, not in a runtime constructor.
UnderwaterConfig.AmbientSoundPath = { "Ambience", "Underwater" }
UnderwaterConfig.AmbientVolume = 0.3
UnderwaterConfig.AmbientFadeSeconds = 2

-- THE MUFFLE ON THE MUSIC
--
-- Water eats the top of the spectrum and leaves the bottom, so the music going dull and heavy is most
-- of what sells "underwater" in the audio. Ducking the highs and lifting the lows is that in one move.
--
-- HOW THE ROUTING WORKS, because it looked like it would need a framework change and did not.
--   There was no SoundGroup anywhere in this place - AudioBlackout says so in its header, and had to
--   snapshot individual volumes for want of a mixing layer. Adding one normally means re-parenting
--   sounds, which for a game where EVERY sound is a clone would mean touching the fifteen controllers
--   that make them.
--
--   Music is the one exception: RIVET's PlaylistController plays the Sound instances THEMSELVES, in
--   place, with no clone. So SoundService.MusicSoundGroup was created and the thirteen sounds in
--   Playlists.Music assigned to it - a property on thirteen instances, no code touched, and no RIVET
--   edit needed. SFX are untouched and stay dry, exactly as in Timber 2.
-- THE MUFFLE.
--
-- EQUALISER ONLY. Real muffling is a loss of high frequencies - water absorbs treble - and that is
-- exactly what an equaliser does.
UnderwaterConfig.MuffleMusic = true
UnderwaterConfig.MusicGroupName = "MusicSoundGroup"

-- Timber 2's curve, deepened. The highs come down hard and the lows come up to fill the hole, so it
-- reads as muffled rather than as quiet - losing the top while keeping the thump is the whole
-- difference between the two.
--
-- Cut further than Timber 2 did because the pitch drop below used to do some of the work of making it
-- sound distant, and now has to come entirely from here.
UnderwaterConfig.MuffleHighGain = -22
UnderwaterConfig.MuffleMidGain = -9
UnderwaterConfig.MuffleLowGain = 6

-- SLIGHTLY FLAT, WHICH TIMBER 2 MEANT TO DO AND DIDN'T. Its PitchShiftSoundEffect is set to Octave 1,
-- and 1 is unshifted - the effect is switched on and does nothing at all, so its entire underwater
-- audio is the equaliser. A small drop is the bit it was reaching for; keep it small, because pitching
-- a whole soundtrack is very noticeable and gets old fast. Set to 1 to switch it off.
UnderwaterConfig.MuffleOctave = 1

-- UNSHIFTED, DELIBERATELY. This used to be 0.9 - the music dropped a whole tone underwater. That is
-- not what water does to sound: water absorbs TREBLE, it does not slow the source down. A pitch drop
-- on a loop with a steady beat reads as a tape running slow, which is why it came out creepy rather
-- than submerged. The whole effect is the equaliser above now.
--
-- The PitchShiftSoundEffect is left on the group so it is there to experiment with; at 1 it does
-- nothing.

-- TWEENED, NOT SWITCHED. Enabling an equaliser at full depth mid-bar is an audible click. The gains
-- ride TransitionSeconds alongside the fog, and the effects are only actually enabled while they are
-- doing something - no DSP cost sitting at the surface.

return UnderwaterConfig
