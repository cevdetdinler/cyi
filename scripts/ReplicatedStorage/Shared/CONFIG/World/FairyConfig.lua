-- FairyConfig.luau
-- The Fairy Hut on plot 3,9: fairies that plant and harvest the garden for you.
--
-- NOT a processing panel. A processor converts one item into another on a press; this holds a stock of
-- seeds and stew and works the garden down over time, so it has its own menu rather than a billboard.
--
-- Used by:
--   Server.GAME.World.FairyService
--   Client.GAME.World.FairyController      (the orbs)
--   Client.GAME.World.FairyMenuController  (the menu)

local FairyConfig = {}

FairyConfig.Enabled = true

-- WORLD
FairyConfig.PlotCoords = "3,9"
FairyConfig.HutModelName = "FairyHut"
-- The part carrying the prompt. Named Prompt to match the Garden, which is the reference this
-- follows. The controller matches on the PROMPT name rather than the part, so this is here for
-- clarity rather than lookup.
FairyConfig.PromptPartName = "Prompt"
FairyConfig.PromptActionText = "Fairy Hut"

-- The garden they work. Read from CropConfig rather than repeated, so moving the garden moves them.
FairyConfig.GardenPlotCoords = "0,6"

-- STOCK. Capped so the hut has to be refilled rather than loaded once and forgotten.
FairyConfig.MaxSeeds = 50
FairyConfig.MaxStew = 20

-- FUEL.
--
-- One stew covers this many ACTIONS, where a plant is one and a harvest is one - so eight crops seen
-- all the way through is sixteen. Per action rather than timed: a stew costs a hundred mushrooms, and
-- a timer would burn it while the garden sat full or empty. The Gold Farmer's bucket works the same
-- way and idles free.
--
-- At 3, a bowl is ~46s of chopping for ~15s of saved clicking, so automating is deliberately a worse
-- deal in raw EFFORT. That is the intent: the Robux products sell relief from exactly this, and the
-- fairies earn their keep by running while you are elsewhere rather than by saving taps.
FairyConfig.CropsPerStew = 3
FairyConfig.ActionsPerCrop = 2 -- plant + harvest

-- PACE
FairyConfig.ActionIntervalSeconds = 3 -- how often a fairy completes a plant or a harvest
FairyConfig.SeedsPerDeposit = 1 -- one per press; the card button reads "+1"
FairyConfig.StewPerDeposit = 5

-- THE ORBS. Client-side and cosmetic: the server owns what actually gets planted.
FairyConfig.RigFolder = "Fairy"
FairyConfig.RigName = "Fairy"
FairyConfig.LocalFolderName = "_LocalFairies"
FairyConfig.Count = 5
FairyConfig.FlySpeed = 42 -- studs per second; the hut is ~129 studs from the garden
-- BOTH ARE MEASURED FROM THE HUT'S BASE - the ground it stands on - not from its centre. The hut is
-- ~11.9 studs tall on a 7.7 x 8.3 footprint, so at 5 the ring sits a little under halfway up it and at
-- 6 it clears the walls by ~2 studs. Raising HoverHeight much past 8 lifts the orbs over the roof and
-- they stop reading as living at the hut.
FairyConfig.HoverRadius = 6 -- how far they drift around the hut when idle
FairyConfig.HoverHeight = 5
FairyConfig.BobHeight = 0.6
FairyConfig.BobSpeed = 2.2
FairyConfig.SpinSpeed = 1.5 -- slow yaw, so an orb with no wings still reads as alive
FairyConfig.ArriveDistance = 3
FairyConfig.WorkSeconds = 0.8 -- pause at the crop before flying home

-- TRAIL
FairyConfig.TrailEnabled = true
FairyConfig.TrailLifetime = 0.55
FairyConfig.TrailWidth = 0.55
FairyConfig.TrailColour = ColorSequence.new(
	Color3.fromRGB(17, 255, 0),
	Color3.fromRGB(195, 255, 0)
)
FairyConfig.TrailTransparency = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.25),
	NumberSequenceKeypoint.new(1, 1),
})

-- MENU
FairyConfig.MenuName = "FairyMenu"
FairyConfig.SubtitleFormat = "Each stew feeds the fairies for %d crops, planted and harvested"
FairyConfig.SeedCardTemplateName = "SeedCard"

-- The active seed's outline pulses between these while the fairies are planting it, and goes black
-- when nothing is loaded.
FairyConfig.ActiveOutlineFrom = Color3.fromRGB(17, 255, 0)
FairyConfig.ActiveOutlineTo = Color3.fromRGB(195, 255, 0)
FairyConfig.IdleOutline = Color3.fromRGB(0, 0, 0)

-- Card button colours. A green button reading NONE still looks pressable, so the colour has to
-- move with the text.
FairyConfig.AddButtonColour = Color3.fromRGB(17, 255, 0)
FairyConfig.AddButtonDisabled = Color3.fromRGB(74, 72, 88)
FairyConfig.PulseSeconds = 0.9

-- Played when a deposit actually lands, not on the press.
FairyConfig.AddSoundName = "ShinyPrize"

-- STATUS LINES
FairyConfig.StatusPlanting = "Planting %s"
FairyConfig.StatusHarvesting = "Harvesting %s"
FairyConfig.StatusGrowing = "Crops growing"
FairyConfig.StatusNoSeeds = "Add any seeds"
FairyConfig.StatusNoStew = "The fairies need stew"
FairyConfig.StatusIdle = "Waiting"
FairyConfig.SlotsFormat = "%d/%d planted"

-- SAVED STATE. Must be in PlayerDataTemplate's Template AND ReplicatedKeys, or the menu never sees it.
FairyConfig.StoreKey = "FairyHut"

return FairyConfig
