-- DecorationConfig.luau
-- Decorations (v3.9.461) [Marc: "we will add decorations to the game ... like timber 2 we will have a grid
-- based building system"]. Bought with Gems, placed on your own island on a grid, picked back up into
-- your inventory.
--
-- THERE IS NO PLOT CUSTOMIZATION. Nobody flattens or removes land. Instead, building a decoration on
-- top of a resource node or a piece of loose scenery (grass, leaf piles, shells, moss rocks, lamps...)
-- HIDES it for as long as the decoration stands there [Marc: "it will remove that"], and picking the
-- decoration up brings it straight back [Marc: "Comes back if decor is removed"]. Machines, signs,
-- leaderboards, Mega Trees and everything else not listed under Clearable below BLOCK placement.
--
-- Grid and controls follow Timber 2's DecorPlacing: a 1.25 stud grid, R rotates 45 degrees, F undoes
-- the last placement, Q stops. The grid is snapped in the ISLAND'S OWN frame (its Origin part), because
-- island slots are rotated - a world-space grid would sit crooked on three of the four slots.
--
-- Server: Server.GAME.World.DecorationService. Shared rules: Shared.GAME.World.DecorationUtils (the
-- client draws the ghost with the exact checks the server enforces). Client: Client.GAME.World
-- .DecorationController (placement) + DecorationTempUI (THE TEMPORARY SHOP - Alex is building the
-- real one [Marc: "currently add a temp hud button and UI alex will make a real one later"]).

local DecorationConfig = {}

DecorationConfig.Enabled = true

-- Timber 2's numbers.
DecorationConfig.GridSize = 1.25
DecorationConfig.RotationStep = 45

-- MASTER BUILDER (v3.9.486) [Marc: "port over ... stuff like enable clipping and more advanced building from
-- that game" -> "Gamepass like Timber 2"]. Timber 2's two Blueprint toggles, behind the same kind of pass:
--   CLIPPING  the overlap test is skipped: a decoration may stand inside another one, a machine or the
--             scenery. The ghost turns PURPLE where it would have been red (Timber 2's colour). Still enforced:
--             your island (or one you may decorate), the level check, support on a surface, fence panels.
--   GRID OFF  snaps to FineGridSize instead of GridSize - Timber 2's tenth of the grid, for fine placement.
-- The pass is MarketInfo.Passes[MasterBuilderPass]. The server honours either toggle only for an owner of it.
DecorationConfig.MasterBuilderPass = "MasterBuilder"
DecorationConfig.FineGridSize = 0.125
DecorationConfig.ClipColour = Color3.fromRGB(147, 53, 255)

-- SURFACES (v3.9.486) [Marc: "Build on furniture"] - Timber 2's PlaceSurface. A decoration model with a part of
-- this name (invisible, CanQuery, lying on its top face) holds other decorations: anything that is not a path
-- or a fence post can stand on it, with its whole footprint on surface at that height. Picking the furniture
-- up picks up everything on it. Authored on the Garden Table, Garden Bench (its seat), Box, Stacked Boxes (the
-- top box), Wheelbarrow (its tray) and Barrel (its lid) - the kinds Timber 2 gives one to. NOT the Wagon: its
-- bed slopes by half a stud, so anything on a flat surface there would float at one end and sink at the other.
-- v3.9.499 added the Picnic Table (its top), the Wooden Bench (its seat) and the Cooler (its lid), measured flat.
-- Not the Hay Bale (its top is rounded) nor the Swing Bench (it is a swing).
DecorationConfig.SurfacePartName = "PlaceSurface"

-- BUYING (v3.9.486) [Marc: "you should not be able to buy decorations yet with the current UI ... completely
-- remove that feature"]. Off until the real shop exists: the catalog no longer buys on press, and the server's
-- Buy refuses while this is not true.
-- ON (v3.9.536): the real shop exists - the Decor Shop on "-4,5" (DecorShopController) buys through this remote,
-- for Gems, one at a time. The build catalog still never buys; it only places what you own.
DecorationConfig.BuyEnabled = true

-- ON A FRIEND'S ISLAND (v3.9.486, the Decorate permission): how often a helper may pick one up - Timber 2's
-- removal cooldown, so a grant cannot be turned into stripping an island in seconds.
DecorationConfig.HelperPickUpCooldown = 1.5

-- Requests per player per second before the server refuses (buy, place, pick up, bulldoze together).
DecorationConfig.RequestsPerSecond = 10

-- /creative hands out at least this many of every decoration (v3.9.486). Parked and restored with the rest.
-- 100 since v3.9.499 [Marc: "with "/creative" give 100 each instead of 25"].
DecorationConfig.CreativeAmount = 100

-- Per island. A soft guard against a save growing without bound, not a design limit.
-- 1000 since v3.9.576 [Marc: "change the max decoration limit from 500 to 1000 and do the same for the master builder gamepass to 2000"].
-- A full 2000-piece island saves as ~160 KB, well under the 4 MB DataStore value limit.
DecorationConfig.MaxPlaced = 1000
-- Per island (v3.9.496) [Marc: "increase the max decoration to 500 and 1000 with the master builder gamepass"].
-- The ISLAND OWNER's pass decides it, also for a friend decorating there. Published on the owner as MaxAttribute.
DecorationConfig.MaxPlacedMasterBuilder = 2000
DecorationConfig.MaxAttribute = "DecorMax"

-- What a decoration costs is in Items below; this is what it is paid in [Marc: "Gems"].
DecorationConfig.Currency = "Gems"
DecorationConfig.MaxBuyAtOnce = 10

-- LEVEL CHECK: the ground is sampled at the centre and the four corners of the footprint. The highest
-- minus the lowest may not exceed this, so nothing hangs off a cliff edge or half-buries itself.
DecorationConfig.MaxSlope = 1.25

-- Overlaps are tested with the footprint shrunk by this much on every side. Lets neighbouring pieces
-- sit flush (the paths are 3.15 studs across, a little more than the 2.5 / 3.75 grid steps) without a
-- touching edge counting as "in the way". Since v3.9.499 it is two-sided for a STANDING piece: two pieces are in
-- each other's way only if each one's footprint shrunk by this meets the other's real shape (DecorationUtils
-- .ShapeTouches), so the order they went down in no longer matters. A path keeps the one-sided test.
DecorationConfig.OverlapInset = 0.35

-- What a decoration HIDES is measured on its footprint grown by this much on every side, not the inset one
-- above (v3.9.495) [Marc: "hitbox for some of these items should be a bit bigger"] - so a thin garland
-- strung through a tree's canopy hides the tree. Blocking still uses the inset footprint.
DecorationConfig.ClearMargin = 1

-- The ground probe starts this far above the island's Origin and travels this far down.
DecorationConfig.ProbeHeight = 160
DecorationConfig.ProbeDepth = 400

-- Where things live.
DecorationConfig.ModelFolder = "Decorations"   -- ReplicatedStorage.Assets.GAME.<this>
DecorationConfig.PlotFolderName = "Decorations" -- workspace.GAME.Plots.<Player>.<this>
DecorationConfig.SaveKey = "Decorations"
-- "Id:Count,Id:Count" - the unplaced decorations the player owns, for the UI.
DecorationConfig.OwnedAttribute = "DecorOwned"
DecorationConfig.PlacedCountAttribute = "DecorPlaced"

-- What counts as GROUND - the surface a decoration stands on. Exact part names, then name prefixes.
DecorationConfig.Ground = {
	Names = { Land = true },
	Prefixes = { "Meshes/TerrainTesting", "GrassEdge", "Meshes/stonepath" },
}

-- INVISIBLE HELPERS THAT ARE NOT OBSTACLES (v3.9.469) [Marc: "check why you can't place fences on some
-- places it just refuses"]. A DangerZone is a non-solid volume carrying a PathfindingModifier that tells
-- workers where not to walk; nobody can see it, so it refused placements on what looked like open ground
-- (185 spots in an island sweep). Parts named here neither block nor get hidden - they are simply ignored.
-- A name matches the part OR any of its ancestors inside the tile (v3.9.478).
--
-- BuyPrompts (v3.9.478) [Marc: "still you can't correctly place down decorations on placable areas on the
-- island"]. Every tile carries four invisible, non-solid 3.9 x 20 pillars at the middle of its edges - the
-- land expansion's buy prompts ("+X", "-X", ...) - including on borders between tiles you own. They
-- refused 394 of the 723 blocked spots in an island sweep; a decoration under one does not get in its way.
DecorationConfig.IgnoreNames = {
	DangerZone = true,
	BuyPrompts = true,
}

-- WHAT A DECORATION MAY BUILD OVER (hidden while it stands, back when it is picked up).
--
-- Every resource node qualifies automatically (anything tagged ResourceNode_*), stump or whole.
-- Untagged scenery is listed by name: ModelNames match a named model EXACTLY, PartPrefixes match a
-- loose part's name from the start. A part inside any OTHER named model belongs to that model - a
-- machine, a sign - and blocks.
DecorationConfig.Clearable = {
	ModelNames = {
		BerryBush = true,
		Mushrooms = true,
		MossRock = true,
		DarkMossRock = true,
		Rock = true,
		Streetlamp = true,
		Barrel = true,
		-- A grass tuft grouped into its own named model (its parts are Meshes/grass32w).
		Grass2 = true,
	},
	PartPrefixes = {
		"Leaf Pile",
		"Grass2",
		"Meshes/grass32w",
		"Meshes/foliage8",
		"Meshes/bushthing9",
		"Meshes/shells4",
		"Meshes/starfish4f",
		"Meshes/fwad_Plant",
		"Meshes/lowres_boxes",
		-- The small loose stone rocks (v3.9.467) [Marc: "i can't place in the small stone rocks"]: 38 of them
		-- straight on the tiles, all 3.9 studs. The same mesh inside Rock / MossRock was already clearable.
		"Meshes/newrocks43",
		-- The stalactite spikes (v3.9.551) [Marc: "the decorations can't be placed on stalactites"]: 84 loose meshes
		-- (stalactites3_Circle, .001, .002, 5-9 studs) on the tiles' unnamed Model folders - they blocked like a cliff.
		"Meshes/stalactites3",
		-- The flat rock slabs (v3.9.554) [Marc: "in the savannah biome i think you can't put decorations inside the
		-- stones" -> "it should not block placement, you should be able to place on it" -> the stone disappears]: 39 of
		-- each, loose on the Savannah (and a few Mystical Forest) tiles - they blocked like a cliff.
		"Meshes/tunnel46_Plane.033",
		"Meshes/tunnel46_Plane.053",
	},
	-- EXACT part names (v3.9.554), for scenery whose name is too generic to use as a prefix. A loose part named
	-- "mesh" is the small grey mushroom cluster on Autumn tiles (4); as a prefix it could catch anything later.
	PartNames = {
		mesh = true,
	},
}

-- WHERE A DECORATION STANDS: on the ground UNDER THE CURSOR (v3.9.462) [Marc: "the cursor was always on
-- the ground but the item was up levitating"]. The client finds the first ground the camera ray reaches -
-- passing through canopies, props and the character - and sends that height; the level check probes
-- down from ProbeAbove studs over it. The old probe started high above the island and took the TOP
-- ground, which on a plateau edge or a GrassEdge lip is not the ground the cursor is on.
DecorationConfig.ProbeAbove = 3

-- STACKING (v3.9.462) [Marc: "only like boxes can be built on top of eachother otherwise they are always
-- on the ground"]. A Stackable item aimed at the top of another Stackable item sits on it, fully supported
-- (every probe point must land on a stackable top at that height). Picking up the one underneath picks
-- up everything stacked on it too, as Timber 2 does.
DecorationConfig.StackTolerance = 0.15
-- HEIGHT LIMIT (v3.9.500) [Marc: "is there like a height limit on building like how high can the players stack and
-- climb up" -> "yes copy timber 2"]. Timber 2 refuses a piece whose CENTRE is above world Y 65 ("Too high!"), on
-- islands whose ground is at Y ~5.5 - so 60 studs over the island. Here it is 60 over the island's Origin, the
-- island being rotated and moved per slot. CYI's ground runs -1.7 to +35.5 off the Origin (measured), so the
-- highest terrace keeps ~24 studs of it. Clipping does not lift it, as in Timber 2. 30 Boxes high from low ground.
-- 200 since v3.9.501 [Marc: "maybe make that like 200"]: ~100 Boxes from low ground, ~82 from the top terrace.
DecorationConfig.MaxHeight = 200

-- THE DECOR SHOP UNLOCKS THE CATALOG (v3.9.545) [Marc: "when you click on the decoration hud it should sparkle and
-- if you don't have the shop unlocked it should say like unlock the land plot next to the lighthouse"]. Unlocked =
-- this model is on your own island's land (the tile it stands on is bought). Building on a friend's island you may
-- decorate is not locked by your own shop. nil ShopModelName = never locked.
DecorationConfig.ShopModelName = "Decor_Shop"
DecorationConfig.LockedMessage = "Unlock the land plot next to the lighthouse to open the Decor Shop!"
-- The HUD button sparkles on press; the catalog opens this much later so the sparkle is seen (opening hides the HUD).
-- 0.15 since v3.9.547 [Marc: "make the time between the hud sparkle for building and opening the menu shorter"].
DecorationConfig.OpenDelaySeconds = 0.15

-- OTHER ISLANDS' DECORATIONS LOAD AS YOU APPROACH (v3.9.502) [Marc: "when you are right next to someone's island
-- the decorations should start loading"]. Streaming is off in this place, so every island's decorations are
-- replicated to everyone and were drawn from across the map. Each client now keeps another island's set out of
-- the world while its character is further than LoadDistance from that island's land, and puts it back within
-- it (a little further out, by LoadHysteresis, before it goes again). Your own island is always loaded.
DecorationConfig.LoadDistance = 150
DecorationConfig.LoadHysteresis = 30
DecorationConfig.LoadCheckSeconds = 0.5
-- BARRELS STACK (v3.9.499) [Marc: "also the barrel aren't stackable, they should be"]. A barrel is round, so the
-- corners of its box - where the support check probed - are in the air beside it, and no barrel ever sat "fully
-- on top" of another. An item's ContactScale moves its probe points that share of the way out from its centre: the
-- barrel's (0.55) puts them on its bottom hoop, measured at 1.1-1.2 studs out. Its lid's surface sits at the rim
-- (3.575 of 3.577), where the hoop of the barrel above rests, instead of 0.1 below it.

-- FENCES (v3.9.462) [Marc: "for fence building copy timber 2"]. A fence item places a POST. Two posts of
-- the same fence whose distance is within FenceTolerance of the fence's Length, and whose bases are
-- within FenceMaxRise of each other, are joined by a SEGMENT - Timber 2's SyncFence. The ghost draws
-- Timber 2's beams to nearby posts: green when they would join, red when close but not right.
-- Post and Segment models are Assets.GAME.DecorationParts.<Id>_Post / <Id>_Segment, cut from the
-- assembled fence runs in Assets.GAME.Decorations (Length = the post spacing in those runs).
DecorationConfig.FenceTolerance = 1.25
-- The magnet (v3.9.464): a cursor between these many fence lengths from a post pulls the next post to
-- exactly one length from it. Closer than Min stays free, for a second fence beside the first.
DecorationConfig.FenceMagnetMin = 0.5
DecorationConfig.FenceMagnetMax = 1.6
DecorationConfig.FenceBeamRange = 5
DecorationConfig.FenceMaxRise = 1
DecorationConfig.PartsFolder = "DecorationParts"

-- THE CATALOGUE. Keyed by the model's name in Assets.GAME.Decorations. IsGround marks a flat piece
-- (a path): it may share space with a standing decoration, never with another ground piece - the same
-- split Timber 2 makes.
--
-- Prices are a first pass for Marc to tune.
DecorationConfig.Items = {
	Path_Dirt = { DisplayName = "Dirt Path", Price = 5, IsGround = true, Category = "Paths" },
	Path_Rock = { DisplayName = "Stone Path", Price = 5, IsGround = true, Category = "Paths" },
	Path_MossyRock = { DisplayName = "Mossy Path", Price = 5, IsGround = true, Category = "Paths" },

	BasicFence_Brown = { DisplayName = "Brown Fence", Price = 15, Category = "Fences", Fence = { Length = 7.875 } },
	BasicFence_White = { DisplayName = "White Fence", Price = 15, Category = "Fences", Fence = { Length = 7.875 } },
	BasicFence_Pink = { DisplayName = "Pink Fence", Price = 15, Category = "Fences", Fence = { Length = 7.875 } },
	Lattice_Fence = { DisplayName = "Lattice Fence", Price = 20, Category = "Fences", Fence = { Length = 3.875 } },
	BrickWall = { DisplayName = "Brick Wall", Price = 30, Category = "Fences", Fence = { Length = 6.25 } },

	Chair_IronGarden = { DisplayName = "Garden Chair", Price = 30, Category = "Furniture" },
	Table_IronGarden = { DisplayName = "Garden Table", Price = 40, Category = "Furniture" },
	Bench_IronGarden = { DisplayName = "Garden Bench", Price = 50, Category = "Furniture" },

	Box = { DisplayName = "Box", Price = 10, Category = "Props", Stackable = true },
	Stacked_Boxes = { DisplayName = "Stacked Boxes", Price = 20, Category = "Props", Stackable = true },
	Barrel = { DisplayName = "Barrel", Price = 20, Category = "Props", Stackable = true, ContactScale = 0.55 },
	Trashcan = { DisplayName = "Trash Can", Price = 15, Category = "Props" },
	Fire_Hydrant = { DisplayName = "Fire Hydrant", Price = 25, Category = "Props" },
	Signpost = { DisplayName = "Signpost", Price = 20, Category = "Props" },
	Directional_Sign = { DisplayName = "Direction Sign", Price = 35, Category = "Props" },
	Birdhouse = { DisplayName = "Birdhouse", Price = 25, Category = "Props" },
	Wheelbarrow = { DisplayName = "Wheelbarrow", Price = 50, Category = "Props" },
	Clothesline_Empty = { DisplayName = "Clothesline", Price = 40, Category = "Props" },
	Clothesline = { DisplayName = "Laundry Line", Price = 60, Category = "Props" },
	Festive_Garland = { DisplayName = "Festive Garland", Price = 60, Category = "Props" },
	Pink_Garland = { DisplayName = "Pink Garland", Price = 60, Category = "Props" },
	Wagon = { DisplayName = "Wagon", Price = 80, Category = "Props" },
	Wagon_Flowers = { DisplayName = "Flower Wagon", Price = 120, Category = "Props" },
	Doghouse = { DisplayName = "Doghouse", Price = 100, Category = "Props" },
	Duck_Pond = { DisplayName = "Duck Pond", Price = 150, Category = "Props" },

	Metal_Streetlamp = { DisplayName = "Metal Lamp", Price = 40, Category = "Lights" },
	Streetlamp = { DisplayName = "Street Lamp", Price = 45, Category = "Lights" },

	-- THE SECOND SET (v3.9.499) [Marc: "added new decorations can you implement them to the game with 0 issues"].
	-- Flowers are walk-through like Timber 2's (and like this set's Tulips and Tall Lilies); bushes, hedges and the
	-- flowerbeds' planters stay solid, as Timber 2's do. Prices are a first pass, as above.
	Brick_Path = { DisplayName = "Brick Path", Price = 5, IsGround = true, Category = "Paths" },
	Brick_Path_Corner = { DisplayName = "Brick Path Corner", Price = 5, IsGround = true, Category = "Paths" },

	Wooden_Bench = { DisplayName = "Wooden Bench", Price = 40, Category = "Furniture" },
	Log_Picnic_Table = { DisplayName = "Picnic Table", Price = 50, Category = "Furniture" },
	Swing_Bench = { DisplayName = "Swing Bench", Price = 60, Category = "Furniture" },

	Tulips = { DisplayName = "Tulips", Price = 10, Category = "Plants" },
	Tall_Lillies = { DisplayName = "Tall Lilies", Price = 10, Category = "Plants" },
	Red_Lillies = { DisplayName = "Red Lilies", Price = 10, Category = "Plants" },
	Yellow_Lillies = { DisplayName = "Yellow Lilies", Price = 10, Category = "Plants" },
	Pink_Lillies = { DisplayName = "Pink Lilies", Price = 10, Category = "Plants" },
	Yellow_Mums = { DisplayName = "Yellow Mums", Price = 10, Category = "Plants" },
	Purple_Pansies = { DisplayName = "Purple Pansies", Price = 10, Category = "Plants" },
	Sprouting_Plant = { DisplayName = "Sprouting Plant", Price = 10, Category = "Plants" },
	Spherical_Bush = { DisplayName = "Round Bush", Price = 25, Category = "Plants" },
	Rectangular_Bush = { DisplayName = "Hedge", Price = 30, Category = "Plants" },
	Blue_Flower_Bush = { DisplayName = "Blue Flower Bush", Price = 35, Category = "Plants" },
	Purple_Flower_Bush = { DisplayName = "Purple Flower Bush", Price = 35, Category = "Plants" },
	Yellow_Flower_Bush = { DisplayName = "Yellow Flower Bush", Price = 35, Category = "Plants" },
	Flowerbed_Pink = { DisplayName = "Pink Flowerbed", Price = 45, Category = "Plants" },
	Flowerbed_Red = { DisplayName = "Red Flowerbed", Price = 45, Category = "Plants" },
	Flowerbed_Yellow = { DisplayName = "Yellow Flowerbed", Price = 45, Category = "Plants" },

	["Hay Bale"] = { DisplayName = "Hay Bale", Price = 20, Category = "Props" },
	Campsite_Sign = { DisplayName = "Campsite Sign", Price = 20, Category = "Props" },
	Cooler = { DisplayName = "Cooler", Price = 25, Category = "Props" },
	Campfire = { DisplayName = "Campfire", Price = 40, Category = "Props" },
	Popcorn_machine = { DisplayName = "Popcorn Machine", Price = 50, Category = "Props" },
	Red_Stand = { DisplayName = "Juice Stand", Price = 60, Category = "Props" },
	Blue_Stand = { DisplayName = "Fruit Stand", Price = 60, Category = "Props" },
	Wood_Archway = { DisplayName = "Wooden Archway", Price = 60, Category = "Props" },
	VendingMachine = { DisplayName = "Vending Machine", Price = 75, Category = "Props" },
	Tent_White = { DisplayName = "White Tent", Price = 80, Category = "Props" },
	Tent_Yellow = { DisplayName = "Yellow Tent", Price = 80, Category = "Props" },
	Fountain = { DisplayName = "Fountain", Price = 150, Category = "Props" },
	Gazebo = { DisplayName = "Gazebo", Price = 200, Category = "Props" },
	Gazebo_Brick = { DisplayName = "Brick Gazebo", Price = 220, Category = "Props" },

	Ground_Lamp = { DisplayName = "Ground Lamp", Price = 20, Category = "Lights" },
	Fancy_Street_Lamp = { DisplayName = "Fancy Street Lamp", Price = 50, Category = "Lights" },

	-- THE THIRD SET (v3.9.504) [Marc: "i added new decoration models in the decorations folder implement them like
	-- how you did to the previous ones"]. The Wooden Pallet holds things like a box does (a PlaceSurface on its
	-- flat top) and stacks; the Torch's leftover "ToggleCampfire" prompt was removed - nothing here handles it, and
	-- an invisible prompt still takes the E key from every real prompt near it. Rocks are solid, as island rocks are.
	Cone = { DisplayName = "Traffic Cone", Price = 10, Category = "Props" },
	Small_Rock = { DisplayName = "Small Rock", Price = 10, Category = "Props" },
	Medium_Rock = { DisplayName = "Medium Rock", Price = 15, Category = "Props" },
	Large_Rock = { DisplayName = "Large Rock", Price = 20, Category = "Props" },
	Menu = { DisplayName = "Menu Board", Price = 15, Category = "Props" },
	Wooden_Pallet = { DisplayName = "Wooden Pallet", Price = 15, Category = "Props", Stackable = true },
	Drinking_Fountain = { DisplayName = "Drinking Fountain", Price = 40, Category = "Props" },
	Barbecue = { DisplayName = "Barbecue", Price = 50, Category = "Props" },
	Little_Library = { DisplayName = "Little Library", Price = 50, Category = "Props" },
	Telescope = { DisplayName = "Telescope", Price = 60, Category = "Props" },
	Solar_Panel = { DisplayName = "Solar Panel", Price = 60, Category = "Props" },
	Torch = { DisplayName = "Torch", Price = 20, Category = "Lights" },
}

-- Shop order. Plants since v3.9.499. Six tabs is what the catalog's tab row holds with a controller's L1 / R1
-- glyphs beside it (measured at 1920 x 1080: six take 990 of its 1077 px, seven would need 1139).
DecorationConfig.Categories = { "Paths", "Fences", "Furniture", "Plants", "Props", "Lights" }

-- Ids sorted by category, then price, then name - what the shop lists.
function DecorationConfig.GetOrder()
	local Rank = {}
	for Index, Name in ipairs(DecorationConfig.Categories) do
		Rank[Name] = Index
	end
	local Ids = {}
	for Id in pairs(DecorationConfig.Items) do
		table.insert(Ids, Id)
	end
	table.sort(Ids, function(A, B)
		local EA, EB = DecorationConfig.Items[A], DecorationConfig.Items[B]
		local RA, RB = Rank[EA.Category] or 99, Rank[EB.Category] or 99
		if RA ~= RB then
			return RA < RB
		end
		if EA.Price ~= EB.Price then
			return EA.Price < EB.Price
		end
		return A < B
	end)
	return Ids
end

return DecorationConfig
