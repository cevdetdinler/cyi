-- PlotGuideConfig.luau
-- The arrow and the pad highlight shown when a buy pad refuses on a biome gate.
--
-- Both gates live in Shared.GAME.World.BiomeUtils.CanUnlock and each one now gets an answer that
-- points somewhere instead of only a sentence on the pad:
--   BiomeIncomplete   the biome's Mega Tree plot, while another plot in that biome is unowned
--                     -> arrow to the nearest missing plot, and its buy pad lights up on arrival
--   MegaTreeUnbeaten  a later biome, while the previous biome's Mega Tree still stands
--                     -> arrow to that tree IF the player owns the tile under it, since that is the
--                        only case where a tree exists in their world to be chopped
--                     -> otherwise arrow to the buy pad that moves them towards that tile, ranked by
--                        grid steps to it rather than by which pad is nearest
--
-- Used by:
--   Client.GAME.World.PlotGuideController      draws the arrow and the highlight
--   Client.GAME.World.PlotExpansionController  decides what to point at

local PlotGuideConfig = {}

PlotGuideConfig.Enabled = true

-- The authored beam in Assets.RIVET.FX.Beams: an orange, camera-facing ribbon of arrows that scroll
-- along it. Cloned per guide, never edited in place.
--
-- A BEAM RATHER THAN A FLOATING ARROW, and the difference is not cosmetic. A single arrow model has to
-- be ROTATED to point, which means its facing depends on how the mesh was modelled - and the first
-- version pointed the wrong way for exactly that reason. A beam is strung between two points, so the
-- direction IS the geometry and there is no rotation to get backwards.
PlotGuideConfig.BeamAssetName = "GuideArrowBeam"

-- Client-local folder the arrow lives in, mirroring the cutscene's _MegaTreeVoid. Built on the client
-- and never replicated, so nobody else on the server sees another player's guide.
PlotGuideConfig.FolderName = "_PlotGuide"

-- Where each end of the beam sits. The near end rides the player at roughly waist height; the far end
-- stands a little above the target so the ribbon clears the ground it lands on.
PlotGuideConfig.BeamPlayerHeight = 1.5
PlotGuideConfig.BeamTargetHeight = 3

-- THE MARKER: an arrow model hovering and spinning over whatever the beam points at.
--
-- The beam tells the player which WAY to go; from a distance its far end is a thin line against the
-- island and easy to lose. A solid model turning above the target is what they actually spot, and it
-- reads from angles where the beam is nearly edge-on and almost invisible.
-- PLOTS ONLY, not the Mega Tree.
--
-- Gate 1 sends the player to a BUY PAD - small, flat, and easy to miss on a busy terrace, which is
-- exactly what a hovering marker is for. Gate 2 sends them to a 48 stud tree that is the largest thing
-- on the island and needs no help being found; a marker there would float inside its canopy anyway,
-- since that gate aims at the tree's BASE.
--
-- GuideTo takes it per call rather than reading a flag, so the decision sits with the code that knows
-- WHICH gate it is answering.
PlotGuideConfig.MarkerEnabled = true
PlotGuideConfig.MarkerAssetFolder = "Hints"
PlotGuideConfig.MarkerAssetName = "Arrow"

-- 10 studs above the plot SURFACE, down from 20 [Marc, v3.9.115: "the guide arrows are showing the
-- wrong place for sawmill it was like at the sky", and the same for the worker hut].
--
-- The position handed to GuideTo is already the terrace top - 3.8.14 fixed the two height bugs
-- that made it anything else - so this is measured from the ground the player walks on, not from
-- a tile centre buried 60 studs down.
--
-- WHY 20 WAS CHOSEN, AND WHY IT STOPPED BEING RIGHT. It was tuned for the BIOME GATE, which points at
-- a plot on the far side of the island - there, height is what keeps the marker above the terrain
-- between you and it, and the comment that stood here said so: "visible from across the island rather
-- than to sit tidily on top of the ribbon".
--
-- The TUTORIAL then reused the same system for a completely different range. Every one of its steps
-- points at the plot you are standing next to, and at that distance 20 studs is not emphasis, it is
-- the sky. MEASURED on the sawmill tile, ground at about -15.5 and the player's root at -11.5:
--
--   beam end    ground + 3   = -12.5    one stud BELOW the root, reads as ON the target
--   marker      ground + 20  =   4.5    SIXTEEN studs above the player, reads as unrelated to it
--
-- 10 puts it about 6 studs over the root - clearly hovering above the spot rather than resting on it,
-- and unmistakably attached to it. Still well clear of the beam's 3 stud end, which is the part of the
-- original reasoning that still holds.
--
-- THE BEAM IS WHAT CARRIES LONG RANGE ANYWAY. It is a line from the player to the target, so direction
-- survives any distance; the marker's job is precision at the end of it, and precision wants it low.
PlotGuideConfig.MarkerHeight = 10
PlotGuideConfig.MarkerSpinSpeed = 1.6 -- radians a second
PlotGuideConfig.MarkerBobHeight = 0.9
PlotGuideConfig.MarkerBobSpeed = 1.8

-- The authored mesh is 12.5 studs long, which is enormous over a buy pad. Scaled down rather than
-- resized, so the asset is left as Marc authored it.
PlotGuideConfig.MarkerScale = 0.35

-- Nil keeps the mesh's authored colour, matching how BeamColor and BeamWidth are treated.
PlotGuideConfig.MarkerColor = nil

-- WHICH WAY THE ARROWS TRAVEL. The texture scrolls from Attachment0 toward Attachment1, and the asset
-- ships at TextureSpeed -3, so by default Attachment0 goes at the TARGET and Attachment1 at the
-- player - which sends the arrows away from the player, toward where they are being sent.
--
-- Flip this if the arrowheads read backwards. Which way they are drawn is a property of the ARTWORK
-- and can only be settled by looking at it, not derived.
PlotGuideConfig.BeamReverse = false

-- nil means keep whatever the asset was authored with, which is the default: Marc picked this beam,
-- so its own look wins unless something here deliberately overrides it.
PlotGuideConfig.BeamWidth = nil
PlotGuideConfig.BeamColor = nil

-- Flat XZ distance at which the arrow has done its job. Deliberately generous - arriving means "you
-- can see the thing now", not "you are standing on it", and an arrow that survives until the last
-- stud ends up fighting the object it was pointing at.
--
-- The tree's is larger because a Mega Tree is visible from much further away than a buy pad.
PlotGuideConfig.ArriveDistanceTree = 45
PlotGuideConfig.ArriveDistancePlot = 20

-- The arrow will not end on arrival before it has been up this long.
--
-- Without it, touching a gated pad while ALREADY inside the arrive distance created the arrow and
-- destroyed it on the same frame, so the player got no answer at all - which reads as the pad being
-- broken rather than as "you are already there". A brief pointer says both.
PlotGuideConfig.MinSeconds = 1.6

-- SAFETY ONLY. The arrow normally ends on arrival; this exists so an unreachable target - a plot
-- behind a terrace the player cannot cross yet - can never leave an arrow stuck over their head.
PlotGuideConfig.MaxSeconds = 60

PlotGuideConfig.FadeSeconds = 0.3

-- THE PAD HIGHLIGHT - a tint on the pad's DECAL, not a Highlight instance.
--
-- A Highlight was tried first and renders NOTHING here, neither fill nor outline. A pad's Visual part
-- is Transparency 1, and the ring the player actually sees is a Decal on it - a Highlight has no
-- visible geometry to attach to on a fully transparent part. Tinting the Decal colours the exact thing
-- being drawn, so it cannot miss.
-- Gold, for contrast against grass, and because BOTH ends of the pulse stay bright: white lerped
-- toward gold is legible at every point in the cycle, where white lerped toward green desaturated into
-- the ground at the top of it.
PlotGuideConfig.PadTintColor = Color3.fromRGB(255, 205, 50)

-- THE AUTHORED VALUE, WRITTEN DOWN RATHER THAN READ AT RUNTIME. Every pad ships white in
-- Assets.GAME.BuyPrompts, and the tint is always restored to this constant.
--
-- Capturing the decal's current colour instead would be the mistake that made trees invisible in
-- 3.8.12: a capture taken while a pad happened to be tinted would record the tint as that pad's
-- "authored" colour, and every restore afterwards would faithfully put the pad back to green.
PlotGuideConfig.PadTintAuthoredColor = Color3.new(1, 1, 1)

PlotGuideConfig.PadTintPulseSeconds = 0.85
-- Never all the way back to white at the bottom of the pulse - the pad should read as MARKED for the
-- whole time it is the target, with the pulse only adding life to it.
PlotGuideConfig.PadTintMinStrength = 0.45
PlotGuideConfig.PadTintMaxStrength = 1

return PlotGuideConfig
