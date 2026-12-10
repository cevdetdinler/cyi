-- FootstepConfig.lua
-- Which footstep sample plays on which surface.
--
-- READ THIS BEFORE ADDING A SURFACE: Humanoid.FloorMaterial IS USELESS HERE. Every walkable surface
-- in this game - island tiles, grass edges, the seabed, beach sand - is authored as SmoothPlastic, so
-- the humanoid reports Plastic no matter where you stand. The surface is therefore identified from the
-- PART underfoot rather than from its Roblox material, and the three ways of doing that are listed
-- below in the order they are tried.
--
-- FootstepController does the reading. It does not play anything: Roblox's own character sound script
-- owns when a footstep loop runs, and this only decides which sample it runs.

local FootstepConfig = {}

FootstepConfig.Enabled = true

-- THE SAMPLES.
--
-- PlaybackSpeed is stated per entry rather than left alone, because the stock footstep loop is authored
-- at Pitch 1.85 - tuned for Roblox's own plastic sample - and inheriting that would play a real
-- recording at nearly double speed. Anything added here should say its own speed for the same reason.
--
-- Volume matches the 0.65 the stock script uses, so a surface with nothing to say about volume sounds
-- exactly as loud as footsteps did before this existed.
-- Volume was 0.65, matching the stock script. That is loud for a sound that plays continuously while
-- you move, under everything else in the game.
FootstepConfig.Sounds = {
	Dirt = { SoundId = "rbxassetid://178054124", Volume = 0.4, PlaybackSpeed = 1 },
	Sand = { SoundId = "rbxassetid://4777003964", Volume = 0.4, PlaybackSpeed = 1 },
	Wood = { SoundId = "rbxassetid://177940988", Volume = 0.4, PlaybackSpeed = 1 },
	Gravel = { SoundId = "rbxassetid://4776998555", Volume = 0.4, PlaybackSpeed = 1 },
}

-- THE PACE, TIED TO HOW FAST THE PLAYER IS ACTUALLY MOVING.
--
-- The PlaybackSpeed above is the rate at the reference speed. It is written once when the surface
-- changes, which left the loop running at a fixed rate no matter how fast the character went - so a
-- speed-upgraded player outran their own footsteps.
--
-- Roblox's default humanoid walk speed. The samples are authored to sound right at this pace, so it is
-- the pace everything else is measured against.
FootstepConfig.ReferenceWalkSpeed = 16

-- CAPPED AT BOTH ENDS. Below the floor a crawl turns into a drone; above the ceiling the sample
-- becomes a chirp, and past about 1.5 a real recording stops sounding like a foot at all.
FootstepConfig.MinPlaybackSpeed = 0.75
FootstepConfig.MaxPlaybackSpeed = 1.5

-- Used when nothing below matches, so an unlabelled surface still sounds like ground rather than going
-- silent or falling back to Roblox's plastic.
FootstepConfig.Default = "Dirt"

-- 1. THE PART SAYS SO. Highest priority and the way to add a one-off surface without touching code:
--    put a FootstepMaterial attribute on the part - or on the model above it - with a key from Sounds.
--
-- Searched a few parents up so a whole build can be labelled once instead of part by part. Kept
-- shallow deliberately: walking the full ancestry to Workspace would let a folder somebody labelled
-- years ago silently rename the ground under an entire island.
FootstepConfig.AttributeName = "FootstepMaterial"
FootstepConfig.AttributeSearchDepth = 4

-- 2. BY COLOUR, and it sits ABOVE the name rule on purpose.
--
-- Every tile on the island is named Land and every one of them is SmoothPlastic, so the only thing
-- separating a sandy tile from a dirt one is how it is TINTED. Below the name rule this would never be
-- reached: Land would answer "Dirt" first, every time, and the sandy half of the island would be
-- silent about it.
--
-- Keyed on 0-255 components rather than the raw floats. Every one of these is authored through
-- Color3.fromRGB, so quantising back to integers is exact - there is no tolerance to tune, and no
-- float comparison that fails on two colours that look identical in the properties panel.
--
-- IT IS A RULE ABOUT ART, WHICH IS ITS WEAKNESS. Retinting a tile silently changes how it sounds, and
-- nothing will warn about it. A surface that must keep its sound no matter how it is coloured should
-- carry the attribute above instead - that outranks this and cannot drift.
FootstepConfig.ByColor = {
	["213,194,175"] = "Sand", -- the pale tan tiles: 37 of them, the starting cluster and around it
	["235,159,82"] = "Dirt", -- the orange tiles: 30 of them, further out
}

-- 3. BY PART NAME. The broad strokes: the island is Land and GrassEdge tiles, and the seabed and
--    beaches are Sand. A tile whose colour is not listed above lands here.
FootstepConfig.ByPartName = {
	Land = "Dirt",
	GrassEdge = "Dirt",
	Sand = "Sand",

	-- The stone paths laid across the plots - 49 of them over 19 tiles, and the only surface in the
	-- game that is actually made of stone. An exact name rather than a prefix: every one of them is
	-- this single mesh, unlike the dock, which arrives as six different names.
	--
	-- They are tinted per tile - white on an orange plot, sandy on another, and BLUE on a locked one,
	-- because a locked plot tints everything standing on it - so matching them by colour would have
	-- needed four entries and would break the moment a plot is unlocked and re-tinted. The name does
	-- not move.
	["Meshes/stonepath9wad"] = "Gravel",
}

-- 4. BY NAME PREFIX, which is how imported props are covered without listing every piece.
--
-- A mesh import names each part after the object inside its source file, so the dock arrives as
-- Meshes/epicdock2_Plane.002, _Plane.014, _Plane.019 and so on - six different names for one dock, and
-- a new export could add more. One prefix covers the deck, the frame and the pilings together, and
-- keeps covering them if the model is re-exported.
--
-- NOT DONE BY COLOUR, deliberately: every dock part is 163,162,165, which is Roblox's DEFAULT part
-- grey. A colour rule on that would quietly claim any untinted part in the game - including the one
-- grey Land tile - and turn it into decking.
--
-- Longest matching prefix wins, so a specific entry can always be carved out of a broader one without
-- depending on the order pairs() happens to walk the table in.
FootstepConfig.ByNamePrefix = {
	["Meshes/epicdock2"] = "Wood",
}

-- 5. BY ROBLOX MATERIAL, last and mostly a safety net. Nothing in the game relies on it today for the
--    reason in the header, but it costs nothing and it means a part authored properly in future - or
--    real terrain, if any is ever painted - is covered without an entry above.
FootstepConfig.ByMaterial = {
	[Enum.Material.Sand] = "Sand",
	[Enum.Material.Ground] = "Dirt",
	[Enum.Material.Grass] = "Dirt",
	[Enum.Material.LeafyGrass] = "Dirt",
	[Enum.Material.Mud] = "Dirt",
}

-- THE WATER IS NOT A SURFACE. While a character is swimming the footsteps are left exactly as they
-- are: the swim sound already covers being in the water, and a footstep sample underneath it would be
-- a second thing playing under the same movement.
--
-- THIS IS ALSO WHAT KEEPS THE SEABED OUT OF IT, which is the reason it exists. The seabed is a single
-- 2048-stud plane of Sand - by far the largest sand surface in the game - and it is the one you are
-- always swimming over rather than walking on. Excluding it by name would have cost the beaches their
-- sound too; excluding it by SWIMMING costs nothing and is what was actually meant.
--
-- The loaded sample is left alone rather than cleared. The stock loop is not playing while the swim
-- sound is, and re-reading the ground on the first tick back on land is one tick - not a gap anyone
-- can hear.
FootstepConfig.SkipWhileSwimming = true

-- How often the surface underfoot is re-read, in seconds. This is a raycast per MOVING character, so
-- it is not per frame: at a walk speed of 19 studs/s an eighth of a second is under two and a half
-- studs of travel, which is finer than any tile in the game is wide.
FootstepConfig.CheckSeconds = 0.12

-- How far down to look from the root part. An R15 root sits about three studs clear of the floor, so
-- this is generous enough for a step off a ledge and short enough that it cannot find the seabed
-- through the island.
FootstepConfig.RayLength = 8

return FootstepConfig
