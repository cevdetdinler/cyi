-- OceanConfig.luau
-- The ocean surface: a static grid of plane tiles, plus drifting textures.
--
-- WHY THIS IS NO LONGER A FOLLOWING PLANE  (v3.9.59)
--   Until v3.9.58 this was ONE plane, resized to 1600 and recentred on the player whenever they got
--   more than RecentreDistance (400) from its middle. That is Timber 2's design, but Timber 2 pairs it
--   with FogEnd 1000 against a 2048 plane, so its edge sits permanently BEYOND total fog and is not
--   renderable. Here the numbers were inverted: half of 1600 is 800, minus 400 of allowed drift, so
--   the water could END 400 STUDS FROM THE PLAYER - while Lighting.FogStart is 1000, meaning that seam
--   got no fog at all. Worse, workspace.OceanFloor spans 4096 x 4096, twice the sea's width, so there
--   was guaranteed bare seabed on show past the edge in every direction. Marc reported exactly this.
--
--   Copying Timber 2's fog was not an option: the islands ring a centre at radius 500, so the far side
--   of the lagoon is 790-1200 studs away and FogEnd 1000 would have erased the other islands.
--
--   So the seam is removed rather than hidden. Tiles are laid down once, never moved, and reach far
--   past anything anyone can see. Lighting is untouched and there is no per-frame position work left.
--
-- WHY 2000-STUD TILES AND NOT 2048
--   The textures repeat every 40 and every 25 studs. 2000 divides both exactly (50 and 80 whole
--   repeats), so the pattern reaches each tile's edge precisely where its neighbour's pattern starts
--   and the joins are invisible. 2048 divides neither (51.2 and 81.92) and would put a visible break
--   at every internal seam - which is the one thing a grid must not do.
--
-- Used by: Client.GAME.World.OceanController

local OceanConfig = {}

OceanConfig.Enabled = true
OceanConfig.PartName = "OceanTop"

-- TILING
-- Tiles are cloned from the authored part on the client and never move again.
-- There is deliberately no Enabled flag here: OceanConfig.Enabled above already turns the whole ocean
-- off, and a second switch that nothing reads is worse than no switch. Count = 1 is the degenerate
-- "one plane" case if it is ever wanted.
OceanConfig.Tiling = {
	-- Must divide EVERY texture's StudsPerTile exactly or the seams show. Texture1 tiles at 40 and
	-- Texture2 at 25; 2000 is 50 and 80 whole repeats. Do not "round up" to the 2048 Part cap.
	TileStuds = 2000,
	-- Count x Count tiles. 5 x 2000 = 10,000 studs of water, so the edge is 5000 studs from the middle
	-- of the ring in every direction. For scale: the six islands reach 1205 studs out and the boat sits
	-- at 1617, so nothing in normal play gets within 3000 studs of a seam.
	--
	-- NOTE: nothing bounds the boats - there is no leash, clamp or recall anywhere in BoatConfig - so a
	-- player who sails in one direction long enough WILL eventually reach the edge. No finite grid
	-- fixes that; bounding the boat is the real fix if it ever matters. 5 was chosen so that reaching
	-- it takes a deliberate several-minute sail rather than a wander off the beach.
	Count = 5,
	-- The middle of the six-island ring, not the authored part's own position. Slot markers sit at
	-- radius 500 about this point (v3.9.58).
	CentreX = -519.7,
	CentreZ = 63.2,
	FolderName = "_OceanGrid",
}

-- DRIFT
-- Each layer circles its offset. Opposite Direction values make the two drift against each other,
-- which is what stops it reading as one sheet sliding.
OceanConfig.Layers = {
	{
		TextureName = "Texture1",
		RadiusStuds = 6,
		SecondsPerLoop = 34,
		Direction = 1,
	},
	{
		TextureName = "Texture2",
		RadiusStuds = 4,
		SecondsPerLoop = 22,
		Direction = -1,
	},
}

-- SEEING INTO THE WATER  (v3.8.95, set back to opaque on Marc's call v3.9.4)
--
-- The authored plane is Transparency 0 - a solid lid. v3.8.95 opened it to 0.3 on the argument that an
-- opaque surface hides the seabed from above and is a painted ceiling from below, now that there is
-- something under there worth looking at.
--
-- MARC ASKED FOR 0 BACK. So the sea reads as a surface again rather than as a window: the seabed, the
-- fish and the underwater fog are things you find by GOING IN, not things visible from the shore. The
-- underwater look is unaffected - UnderwaterController keys off the CAMERA's Y, not off what can be
-- seen through the plane.
--
-- Applied to the client's copy, not to the authored part, so the part in Studio keeps its own settings
-- and this stays one number to change.
OceanConfig.SurfaceTransparency = 0

-- THE SECOND PLANE  (added v3.8.95, TURNED OFF v3.8.97 - read this before switching it back on)
--
-- The idea: an INVISIBLE plane a little under the surface carrying VISIBLE textures that drift slower,
-- so the two patterns slide against each other and the gap between them reads as thickness. It is what
-- sells depth in Timber 2, and it costs one Part.
--
-- IT DOES NOT TRANSFER TO THIS PLACE AT THESE VALUES, and Marc spotted it immediately: "there are 2
-- duplicate sea textures". He was exactly right. Counted at runtime, every sea texture asset was being
-- drawn TWICE - 5722422984 and 14498797971 each on both planes - and the copy was MORE opaque than the
-- original, 0.60 against 0.65. That is not parallax, it is a doubled image louder than the real one.
--
-- THE RATIO WAS PORTED WITHOUT RE-BASING IT. Timber 2's surface textures sit at 0.95 and its under
-- ones at 0.90: both nearly invisible, so its second layer is a faint shimmer under a mostly-clear
-- surface. This place authors its textures at 0.65 - thirty points more opaque - so the same "slightly
-- more visible than the top" rule produces a second sea rather than a hint of one.
--
-- IF IT IS EVER WANTED BACK, the fix is not the depth or the drift, both of which measured correctly
-- (exactly 1.5 studs apart, exactly half amplitude on both axes). It is TextureTransparency: it has to
-- be far FAINTER than the surface's 0.65, not sharper - somewhere around 0.90 - so it reads as
-- something seen THROUGH the water rather than as a second copy of it.
OceanConfig.UnderLayer = {
	Enabled = false,
	-- How far below the surface it sits. Far enough to part from it, near enough that a swimmer at the
	-- surface is not looking at it edge-on.
	DepthStuds = 1.5,
	-- The PART is invisible; only its textures are ever seen. A second visible surface would just be a
	-- second lid, and two translucent lids stack into something murkier than either.
	--
	-- 0.6 is the value that caused the duplicate above - KEPT AS THE RECORD OF WHAT NOT TO USE. Anything
	-- at or below the surface's own 0.65 draws a second sea. See the note above the table.
	TextureTransparency = 0.6,
	-- Its drift as a fraction of the top plane's. Below 1 or the two move as one and the parallax - the
	-- entire point - disappears.
	DriftScale = 0.5,
}

return OceanConfig
