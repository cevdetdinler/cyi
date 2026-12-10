-- BeeConfig.luau
-- The Bee Hive plot: the bee that circles it, and the honey it makes.
--
-- TWO HALVES, ONE CONFIG. The FLIGHT half is cosmetic and client-side, the same deal as the
-- windmill: every client spawns and flies its own bee locally, nothing replicates, and the server
-- never simulates a bee. The GAMEPLAY half is server-authoritative - the same split
-- GoldFarmerService (writes IsGold) / GoldTreeController (paints) uses.
--
-- They share one file because they share the hive: both need HiveCoords and HiveModelName, and
-- splitting them would mean two configs that must be kept pointing at the same model.
--
-- Used by:
--   Client.GAME.World.BeeController      (flight)
--   Client.GAME.World.BeeHiveController  (panel)
--   Server.GAME.World.BeeHiveService     (honey + boost)

local BeeConfig = {}

BeeConfig.Enabled = true

-- The hive is authored into plot tile "2,6", so a bee appears when that tile unlocks. The coords are
-- recorded for humans only - the controller finds hives by MODEL NAME under workspace.GAME.Plots,
-- which means it also picks up hives on other players' islands without knowing their layout.
BeeConfig.HiveCoords = "2,6"
BeeConfig.HiveModelName = "Beehive"

-- ReplicatedStorage.Assets.GAME.Bee.Bee - a Motor6D rig with an AnimationController, NOT a Humanoid.
BeeConfig.RigFolder = "Bee"
BeeConfig.RigName = "Bee"

-- Bees are parented into their own workspace folder rather than into the hive model. Client-created
-- children of a replicated plot would be walked by every other client scan that iterates Plots.
BeeConfig.LocalFolderName = "_LocalBees"

-- Plots are built as they unlock rather than all at once, so the hive list is rebuilt periodically.
BeeConfig.RescanSeconds = 5

-- FLIGHT ------------------------------------------------------------------------------------------
-- Waypoints are drawn from a ring around the hive pivot: a random angle, a radius somewhere in the
-- band, a height somewhere in the band. The bee never plans a route - it just leans toward whichever
-- point it picked, which is what makes the path curve.
BeeConfig.OrbitRadiusMin = 6
BeeConfig.OrbitRadiusMax = 16
BeeConfig.HeightMin = 3
BeeConfig.HeightMax = 9

BeeConfig.Speed = 11

-- How fast heading catches up to the direction of the current waypoint, per second. Low values arc
-- lazily and overshoot (which reads as a bee); crank it toward 20 and it snaps like a cursor.
BeeConfig.TurnResponse = 2.2

-- Close enough to count as arrived and pick the next waypoint. Must comfortably exceed Speed times a
-- frame, or a slow frame steps the bee past the point and it circles back for it.
BeeConfig.ArriveStuds = 3

-- A small vertical wobble on top of the path, so hovering never looks like a rail.
BeeConfig.BobAmplitude = 0.5
BeeConfig.BobCyclesPerSecond = 1.6

-- Yaw correction applied after CFrame.lookAt, degrees. Zero because the rig's head is already at its
-- local -Z, which is exactly where lookAt points: MEASURED, both face meshes sit at local Z -1.58 and
-- -1.80 on a body that is 3.44 long on Z. At 90 the bee flew perfectly sideways.
BeeConfig.FacingOffsetDegrees = 0

-- WINGS -------------------------------------------------------------------------------------------
-- Driven procedurally off the two wing Motor6Ds, because no bee animation has ever been uploaded -
-- the rig's AnimSaves is empty and there is no bee KeyframeSequence in ServerStorage.RBX_ANIMSAVES.
BeeConfig.WingPartNames = { "Meshes/Cute-Bee_Plane", "Meshes/Cute-Bee_Plane.001" }

-- A real bee beats near 200Hz, which at 60fps aliases into a wing that looks frozen or crawling
-- backwards. This is a LOOKS-right number, not a true one.
BeeConfig.WingFlapsPerSecond = 12
BeeConfig.WingFlapDegrees = 32

-- Which axis a wing hinges on, in the body's frame. Z, the nose-to-tail axis: the wings sit at local
-- X -0.74 and +0.74, so they extend SIDEWAYS, and swinging them about Z is what beats them up and
-- down. About X they row forwards and backwards instead.
BeeConfig.WingAxis = "Z"

-- ESCAPE HATCH ------------------------------------------------------------------------------------
-- Author a flap on Workspace.Bee, upload it, and put the id here. The controller then loads it
-- through the rig's own Animator and leaves the Motor6Ds alone entirely - no code change needed.
BeeConfig.AnimationId = nil

-- GAMEPLAY ----------------------------------------------------------------------------------------
-- The hive fills a bar while you play. When it is full you claim it, and the claim pays honey plus
-- a short POLLINATION boost on the garden.

-- The fill runs on ProducerService (Shared.CONFIG.Inventory.GameInventoryConfig.Producers), which
-- is a generic Manual producer: it accumulates Progress, banks whole cycles into StoredCycles, and
-- Claim spends them. Nothing here re-implements that.
BeeConfig.ProducerId = "BeeHiveProducer"

-- ONLINE ONLY, DELIBERATELY - and NOT the way the garden works.
--
-- A crop stores a PlantedAt stamp and derives growth from os.time() on read, so it grows while you
-- are away (see CropConfig). The hive does the opposite: ProducerService only ticks players who are
-- in the server, so time spent offline is not credited.
--
-- That is the point. The boost is the real reward and it burns in two minutes of real time, so a
-- hive that filled offline would hand a returning player a claim they immediately waste. Filling
-- only while you play means the bar is always full at a moment you are there to use it.
--
-- Do not "fix" this into a wall-clock stamp to match the garden.
--
-- Five minutes (was three). The claim is a boost that burns in about two minutes, so this also sets how
-- much of the time it is running: three minutes meant roughly two thirds uptime, five means under a
-- half. That is the real lever here, not the cash.
BeeConfig.FillSeconds = 300

-- One claim banked, never a queue of them. Capacity is in CYCLES, and a second stored cycle would
-- just be a second claim waiting - which is the offline dump this is written to avoid.
BeeConfig.StoredClaimCap = 1

-- Rolled SERVER-side per claim, inclusive.
BeeConfig.HoneyMin = 5
BeeConfig.HoneyMax = 10

-- NO BOOST ON CLAIM. Claiming the hive pays HONEY and nothing else.
--
-- An earlier cut of this handed out a crop boost at the moment you collected, which put the reward
-- on the wrong thing: the boost is meant to be something you CHOOSE to spend, not something that
-- fires whether or not you have crops in the ground to spend it on.
--
-- The boost belongs to a HONEY POTION, crafted from this honey and drunk when it suits you. That
-- potion does not exist yet. When it is built it needs an Effects entry in GameInventoryConfig and
-- a Use block on its ItemCatalog item, exactly like CashPotion/LuckPotion/MutationPotion - the
-- timed-effect plumbing is already there and GardenService already reads CropYieldMultiplier on
-- harvest, so the potion is close to a config-only change.
--
-- Do not reintroduce a boost here.

-- PANEL -------------------------------------------------------------------------------------------
-- A part on the tile carrying the BillboardGui, CLONED from the processing machine's panel so it
-- inherits that styling. Authored into Assets.GAME.Plot.2,6.
--
-- Contract: <PanelName>.BillboardGui.Panel holding Title, Progress.Fill, Progress.Remaining,
-- Claim.TextLabel and Conversion.To.Amount - plus a ClickDetector on the PART.
--
-- The click target is the whole board, not a separate aligned hitbox. The processing panel needs
-- ProcessorButton and per-frame offset maths because a BillboardGui turns to face the camera while
-- a Part does not, so a hitbox for ONE button among several has to chase it. The hive has a single
-- action, so the board itself can be the target - and its part is a BOX rather than a plate for the
-- same camera-facing reason.
--
-- ITS ClickDetector MUST SET CursorIcon to the arrow every other detector in the game uses
-- (rbxasset://textures/Cursors/KeyboardMouse/ArrowCursor.png). Left empty, Roblox falls back to the
-- default ClickDetector hand, which is the only cursor in the whole experience that looks like that
-- and reads as a bug the moment you hover it.
BeeConfig.PanelName = "BeeHivePanel"

-- Drawn on the panel's left conversion slot: bees in, honey out.
BeeConfig.Icon = "rbxassetid://86923449835852"

-- How often the server pushes hive state. The bar is interpolated between pushes on the client, so
-- this is a correction rate rather than the frame rate of the bar.
BeeConfig.PushSeconds = 1

-- CLAIM FIREWORKS -----------------------------------------------------------------------------
-- Fired from the hive when a claim lands, through the shared Client.GAME.Effects.FireworkEffect -
-- the same rocket plot expansion, the merchant and the Mega Tree use.
--
-- ITS OWN NUMBERS rather than borrowing the merchant's. FireworkEffect takes every timing as an
-- argument specifically so one system tuning its celebration does not move everybody else's.
--
-- Tuned close to the MERCHANT's, not plot expansion's: like a sale this can fire again and again as
-- the hive refills, where a plot is bought once and deserves the bigger show. Two rockets rather
-- than the merchant's three, because a claim is a smaller moment than emptying your whole bag.
BeeConfig.FireworkVfxFolderName = "FX_Assets"
BeeConfig.FireworkVfxName = "Firework"
BeeConfig.FireworkCount = 2
BeeConfig.FireworkStartHeight = 1
BeeConfig.FireworkLaunchStuds = 7
BeeConfig.FireworkLaunchSeconds = 0.35
BeeConfig.FireworkBurstSeconds = 0.2
BeeConfig.FireworkFlySeconds = 0.35
BeeConfig.FireworkSpreadStuds = 4
BeeConfig.FireworkStaggerSeconds = 0.09
BeeConfig.FireworkHeightVariance = 0.28

return BeeConfig
