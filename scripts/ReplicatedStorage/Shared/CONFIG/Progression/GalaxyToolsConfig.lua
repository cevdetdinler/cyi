-- GalaxyToolsConfig.luau
--
-- The Galaxy Tools gamepass: a permanent upgrade that reskins the axe and pickaxe and makes every
-- swing fell several nodes at once.
--
-- Used by: Server.GAME.Resources.ResourceNodeService, Client.GAME.Powers.GalaxyToolsController

local GalaxyToolsConfig = {}

GalaxyToolsConfig.Enabled = true

-- The MarketInfo.Passes key. Ownership is asked of PurchaseManager, never trusted from a client.
GalaxyToolsConfig.PassName = "GalaxyTools"

-- The galaxy models live in the SAME Tools folder as the plain ones, under this suffix - so the whole
-- grip, scale and animation path keeps working on the base tool name and only the template changes.
-- Sharing the folder is what makes the swap one lookup rather than a second equip system.
GalaxyToolsConfig.ModelSuffix = "_Galaxy"

-- HOW MANY EXTRA NODES A SWING TAKES, on top of the one actually hit.
GalaxyToolsConfig.ExtraTargets = 2

-- How far those extras may be from the node that was struck. Generous, because the point of the pass
-- is clearing ground fast - but not so wide that a swing reaches across the island.
GalaxyToolsConfig.ChainRadiusStuds = 40

-- Everything a galaxy swing touches dies outright rather than losing one state. That is the whole
-- promise of the pass, and it is also why the extras are capped: instant-felling six nodes a swing
-- would empty a plot faster than it can regrow.
GalaxyToolsConfig.InstantFell = true

-- ONLY THE SAME KIND. A swing at a tree chains to trees, not to the rock behind it: the tool in hand
-- matches the node it hit, and chaining across categories would fell stone with an axe.
GalaxyToolsConfig.SameCategoryOnly = true

-- FX, all from Assets.GAME.GalaxyFX.
GalaxyToolsConfig.FxFolder = "GalaxyFX"
GalaxyToolsConfig.BeamName = "GalaxyBeam"
GalaxyToolsConfig.ExplosionName = "GalaxyExplosion"
GalaxyToolsConfig.SoundName = "MagicHit"

-- The beam is a flash between the tool and each extra node, not a lingering tether.
--
-- 0.18 was too short to be reliable. A galaxy swing is the busiest frame in the game - three models
-- destroyed, three explosions spawned, drops created, the tool possibly re-equipped - and on a hitch
-- that window can pass in one or two RENDERED frames, or none. Which is why the beams appeared
-- sometimes and not others rather than never.
GalaxyToolsConfig.BeamSeconds = 0.35

-- HOW HIGH UP THE NODE THE BEAM LANDS.
--
-- The server sends a node's PIVOT, which for a tree is down at the roots. A beam drawn to that point
-- from an axe held at chest height is short, nearly vertical and buried inside the trunk - so at close
-- range it was there and simply not visible, which is why it read as appearing only sometimes.
--
-- Aiming a few studs up puts it across the canopy where there is nothing to hide it.
GalaxyToolsConfig.BeamTargetHeightStuds = 5

-- Below this the beam is not drawn at all. A one stud beam between an axe and the tree it is already
-- touching is a smear, not an effect - and the explosion on that node already says what happened.
GalaxyToolsConfig.BeamMinLengthStuds = 3
GalaxyToolsConfig.BeamThicknessStuds = 0.6

-- How long the explosion emits before it is cleaned up. The particles' own lifetimes are added on top,
-- so a tail is never cut mid-flight.
GalaxyToolsConfig.ExplosionSeconds = 0.35

GalaxyToolsConfig.SoundVolume = 0.25
GalaxyToolsConfig.SoundMinDistance = 10
GalaxyToolsConfig.SoundMaxDistance = 90

return GalaxyToolsConfig
