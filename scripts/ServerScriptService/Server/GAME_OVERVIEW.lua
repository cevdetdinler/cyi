-- Timberlike (working title) - GAME OVERVIEW   (Server.GAME_OVERVIEW)
--
-- PURPOSE OF THIS FILE
--   Single source of truth for the GAME concept, systems, terminology, economy, and content.
--   Comment-only doc Script (does not run). Companion changelog lives at
--   Server.GAME_OVERVIEW.GAME_CHANGELOG. Read this before planning or changing game code.
--   For framework knowledge read Server.RIVET_OVERVIEW. Keep reads/writes efficient.
--
-- STATUS TAGS (used throughout this file)
--   [CONFIRMED] - locked-in design; build against it.
--   [PROPOSED]  - from the design philosophy doc but not yet scoped/locked for a milestone.
--   [TBD]       - explicitly undecided; do NOT lock content or build hard dependencies on it.
--   Baseline policy: everything is [PROPOSED] except the Core Gameplay Loop, which is
--   [CONFIRMED]. MVP / first-playable scope per system is [TBD] and will be decided later
--   (see Open Questions). When a collaborator locks a system, flip its tag and changelog it.

--[=[ ============================================================================================

  1. WHAT THIS GAME IS  [CONFIRMED concept / working title]
  ------------------------------------------------------------------------------------------------
    Working title: "Timberlike" (placeholder; final name TBD).
    Platform: Roblox, built on the RIVET framework.
    Lineage: successor to Timber 2; blends the guided progression of "Build an Island" (BAI)
    with the resource gathering + side activities of Timber 2, plus ideas from "Chop Trees" (CT).

    Pitch: a satisfying gather/process/sell/upgrade loop on a personal island that expands
    through biomes, each gated by a Mega Tree boss, with optional side plots and world events
    that feed the core loop instead of distracting from it.

  ------------------------------------------------------------------------------------------------
  2. DESIGN PHILOSOPHY  [CONFIRMED]
  ------------------------------------------------------------------------------------------------
    The game should always feel simple to understand. One-line loop:

        Gather -> Process -> Sell -> Upgrade -> Expand -> Defeat the Mega Tree -> Next Biome

    Everything else (farming, fishing, bees, villagers, buffs, events) SUPPORTS this loop rather
    than distracting from it. Keep the audience focused but give enough optional content to enjoy.
    Guiding rule for all design work: does this feature reinforce the core loop, or pull players
    away from it? If it pulls away, reconsider or cut.

  ------------------------------------------------------------------------------------------------
  3. CORE GAMEPLAY LOOP  [CONFIRMED]
  ------------------------------------------------------------------------------------------------
    1. Gather resources.
    2. Process resources into better materials (e.g. Logs -> Planks, Iron Ore -> Iron Ingot).
    3. Sell items/products to the Merchant for currency.
    4. Spend currency to improve your island and unlock new content.
    5. Expand into new plots and biomes (materials unlock new plots).
    6. Defeat the biome's Mega Tree to unlock the next area.
    7. Repeat with new resources, mechanics, and rewards.
    Progression should guide players naturally without overwhelming them.

  ------------------------------------------------------------------------------------------------
  4. WORLD STRUCTURE  [Private islands + shared Center = CONFIRMED; details TBD]
  ------------------------------------------------------------------------------------------------
    - Each player owns a PRIVATE ISLAND (their own progression/save).
    - The island is divided into BIOMES. Plots are PRE-PLACED to keep progression clear; players
      unlock them as they expand using materials.
    - Each biome introduces new resources and mechanics. The final plot of a biome holds a
      MEGA TREE.
    - CENTER ISLAND = a shared social hub for all players (separate from private islands).
    - Biome themes/names: [TBD]. Refer to them generically (Biome 1, Biome 2, ...) until locked.

  ------------------------------------------------------------------------------------------------
  5. TERMINOLOGY  (canonical names - keep these exact across code, UI, and docs)
  ------------------------------------------------------------------------------------------------
    - "Mega Tree"        -> the per-biome BOSS tree on a biome's final plot. Destroying it unlocks
                            the NEXT biome. Regenerates over time; grants unique rewards / temporary
                            buffs on defeat. [PROPOSED]
    - "SUPER Mega Tree"   -> a SERVER-WIDE WORLD EVENT boss (Center Island), distinct from the
                            per-biome Mega Tree. Do not conflate the two. [PROPOSED]
    - "Merchant"          -> central economy NPC (sell/buy hub). [PROPOSED]
    - "Crafting Station"  -> world station that converts resources into higher-value products.
    - "Axe Upgrade Station" -> world-placed station that upgrades the player's axe.
    - "Plot"              -> a pre-placed, unlockable area/building on the island.
    - "Currency"          -> primary soft currency earned from the Merchant. Name + any secondary/
                            premium currency are [TBD] (kept loose for now).

  ------------------------------------------------------------------------------------------------
  6. ECONOMY  [PROPOSED; currency specifics TBD]
  ------------------------------------------------------------------------------------------------
    - Backend currency keys locked v0.2.0: Wallet.Cash and Wallet.Gems (plus existing RIVET
      RollCurrency). Player-facing display names are still TBD, so keep APIs on technical keys.
    - Value chain: raw resources < processed materials < crafted products. Processing and crafting
      exist to raise resource value and deepen progression/profit.
    - Merchant services (sell resources, sell crafted goods, buy seeds, buy fuel for processing,
      buy potions, buy consumables) are [PROPOSED].

  ------------------------------------------------------------------------------------------------
  7. RESOURCE PROCESSING  [PROPOSED]
  ------------------------------------------------------------------------------------------------
    Many resources refine into more valuable items. Examples from the doc:
      Logs -> Planks | Honey -> Honey products | Crops -> Processed foods | Iron Ore -> Iron Ingot
    Processing stations may consume FUEL (bought from the Merchant). Exact recipes/economy: [TBD].

  ------------------------------------------------------------------------------------------------
  8. AXE PROGRESSION  [PROPOSED]
  ------------------------------------------------------------------------------------------------
    No buy-axes-from-a-menu. Axe Upgrade Stations are scattered through the island and reached
    naturally as players progress/expand. Unlocking new areas leads to better upgrades; this
    rewards "exploration." A separate Upgrading Menu is referenced in the doc but [TBD].

  ------------------------------------------------------------------------------------------------
  9. ISLAND PLOTS  (all [PROPOSED]; MVP inclusion per plot = [TBD])
  ------------------------------------------------------------------------------------------------
    - Worker Hut    : hire workers that automate basic tasks (chop/mine), BAI-style; upgradeable;
                      certain worker types cost more. BACKEND IMPLEMENTED v1.2.0 - see 14h. Chopping
                      workers only; mining workers wait on the Stone interaction (14d).
    - Merchant      : the central economy (see section 6).
    - Bee Hive      : a bar on the hive FILLS while you play; claiming it pays 5-10 Honey and
                      NOTHING ELSE. Honey is an Item - a Kitchen ingredient (Honey Cake) that also
                      sells to the Merchant.
                      A HONEY POTION carrying a crop boost is [PROPOSED] and NOT built. The boost
                      is deliberately something you choose to spend, not something that fires on
                      collection whether or not you have crops in the ground.
                      BACKEND + PANEL IMPLEMENTED v3.7.0 [CONFIRMED] - see 14l.
                      Fill is ONLINE ONLY, unlike crops. The bee's FLIGHT VISUAL is separate and
                      still purely cosmetic (v3.6.13): a bee circles the Beehive on tile 2,6,
                      client-side, no server, no remotes.
                      See Server.GAME.World.BeeHiveService, Client.GAME.World.BeeHiveController,
                      Client.GAME.World.BeeController and Shared.CONFIG.World.BeeConfig.
                      SUPERSEDED: this plot was previously specced as honey TREES generating over
                      time and honey BOTTLES being harvested (golden-farmer-like). None of it was
                      built, it was [PROPOSED], and the design above replaces it.
    - Fishing Dock  : manual fishing + Fisherman NPC passive catches; rare fish, treasure, potions,
                      special rewards.
    - Farming Plot  : plant crops, harvest over time, sell produce; crops can MUTATE into rare
                      variants for extra profit (BAI + Timber blend).
    - Gem Mine      : simplified BAI mine - physical entrance for visual appeal, resources via
                      gameplay systems, NO physical mine interior (unlike Timber 2).
    - Golden Well   : the Golden Farmer uses it to turn trees/rocks gold within a radius of the plot
                      (Timber-style).
    - Mystery Shop  : limited rotating shop (~3 items, varied stock), inspired by Pet Sim 99's
                      mystery merchant (potions + other items).

  ------------------------------------------------------------------------------------------------
  10. DYNAMIC ISLAND EVENTS  [PROPOSED]  (inspired by Chop Trees)
  ------------------------------------------------------------------------------------------------
    Random objects spawn on the island to chop/interact with; they help destroy trees or affect the
    environment. No inventory management required. Examples:
      - Pirate flags (CT-style).
      - Explosive barrels / bombs (Timber 2 behavior).
      - Rare resource mutations (e.g. dark matter tree).
      - Lucky Block (CT-style): grants ~3 random items, e.g. a sprinkler that instant-regrows plants
        in a range, or a temporary axe-spinner that clears a radius for ~15s.
    These create satisfying moments during normal play.

  ------------------------------------------------------------------------------------------------
  11. WORLD EVENTS  [PROPOSED]
  ------------------------------------------------------------------------------------------------
    - SUPER Mega Tree : giant tree on the Center Island; players cooperate to destroy it;
                        time-limited; participants earn rewards + badges.
    - Obby Rush       : temporary obstacle course up into the sky (Boulder-Run-like, T2); reach the
                        final chest for exclusive rewards.
    - Golden Rain     : server-wide; gold rains onto everyone's islands creating gold resources
                        (gold trees, rocks, etc.).
    - Shooting Stars  : rare; stars fall across every island; collect before time expires for rare
                        resources + exclusive buffs (e.g. a shooting-star enchant, T2-style).

  ------------------------------------------------------------------------------------------------
  12. CENTER ISLAND  [PROPOSED]
  ------------------------------------------------------------------------------------------------
    Shared social space: community events, future decoration shop, leaderboards, limited-time
    activities, event NPCs. Players use a Boat Dock to spawn a boat (and buy faster boats) and
    explore the ocean, which is detailed with small points of interest (T2-style).

  ------------------------------------------------------------------------------------------------
  13. FUTURE / POST-BASELINE IDEAS  [TBD - not scoped]
  ------------------------------------------------------------------------------------------------
    - Villagers: arrive naturally, ask permission to move in, grant passive bonuses, generate
      resources, raise production efficiency, possibly tie into decorations (T2-style).
    - Loose brainstorm: powers (Sword Clashers?), decor, island minigames with unique rewards
      (e.g. minecart ride), additional biomes.

  ------------------------------------------------------------------------------------------------
  14. CURRENT IMPLEMENTATION STATE  [CONFIRMED]
  ------------------------------------------------------------------------------------------------
    - Implemented systems, each with its own section below: Plot Expansion (14b), Backend Inventory +
      Timers (14c), Resource Nodes (14d), Material Pops + Material HUD (14e), Processing (14f),
      Merchant (14g), Worker Hut backend (14h), Device Layout / mobile (14i). The core loop now runs
      Gather -> Process -> Sell;
      Upgrade and Expand-to-boss are still design baseline.
    - RIVET framework code exists under Client.RIVET, Server.RIVET, Shared.RIVET and may be reused.
      Audit RIVET (via Server.RIVET_OVERVIEW) before building anything to avoid duplicating it.
    - Shared.CONFIG game entries so far: World.PlotExpansionConfig, World.ProcessingConfig,
      World.MerchantConfig, World.WorkerConfig, Inventory.GameInventoryConfig, Content.ItemCatalog
      (materials, potions, gifts), Content.ResourceNodeCatalog (nodes, tools, pops, hit sound/VFX),
      PlotsUnlocked + GameInventoryState + MaterialsUnlocked + WorkerData in
      Data.PlayerDataTemplate, and MasterConfig.Systems.Inventory = true.
    - MasterConfig.Systems.RollAndUpgradeUI is disabled for this game; the RIVET roll/upgrade UI is
      not part of Timberlike's current player experience. MasterConfig.Systems.Drops is also off and
      RIVET's Drops system is unused (see 14e).
    - GAME folder scaffolding (locked v0.1.0): Server.GAME.<Category>.<Module> with a
      Server.GAME.GameBootstrap entry Script; Client.GAME mirrors it with GameBootstrap.client;
      shared game logic in Shared.GAME.<Category>. Categories so far: World, Inventory, Resources,
      Processing, Merchant, ItemSpawns, Workers, UX.
    - NOTE: Communication.GAME also holds OreNodes/RollStats/Sync entries created outside this doc's
      history; OreNodes suggests prototype work not yet documented here.
    - Duplicate EMPTY Server.GAME and Shared.GAME folders (a sync artifact that shadowed the real
      ones for every dot-path lookup) were removed in v0.6.1.

  ------------------------------------------------------------------------------------------------
  14b. PLOT EXPANSION SYSTEM  [CONFIRMED - implemented v0.1.0, ported from Timber 2]
  ------------------------------------------------------------------------------------------------
    Loop: stand on an owned chunk -> buy pads fade in toward locked in-bounds neighbors showing
    MATERIAL costs -> walk onto a pad -> server validates (bounds, adjacency, materials) -> pays
    with inventory materials -> plot model spawns and rises out of the ground. No confirmation UI.
    - Grid: 30x30-stud chunks named "X,Y"; asset-backed bounds currently allow X +-5 / Y +-9,
      and players start with "0,0".
    - COSTS ARE REAL AND ALL 125 BUYABLE COORDS ARE AUTHORED (v3.8.47). FreePlotUnlocks is false and
      FreeUnauthoredPlots is false, so nothing reaches the distance-formula fallback - a coord added
      to Assets.GAME.Plot without a cost here shows up as a wrong price, never as free land.

      A COST IS A FLAT MAP - { [Name] = Amount } - and Name may be a MATERIAL or a CURRENCY.
      Do NOT write the { Items = {...}, Currencies = { Cash = n } } shape InventoryService
      understands: every consumer here iterates the table it is given, so that shape builds a cost row
      literally named "Currencies" with a blank icon over a NaN total. Tried and reverted in v3.8.47.

      CASH IS A RESERVED KEY instead. Any key listed in PlotExpansionConfig.CurrencyIcons is paid out
      of the WALLET rather than the bag, and inherits the whole deposit mechanic unchanged - the same
      fill, the same banked partial progress, the same refund on settle. The pieces:
        * PlotExpansionUtils.IsCurrency is defined BY the icon table, so a currency can never be added
          to a cost without artwork for it - which is exactly how the first attempt drew a blank.
        * PlotExpansionUtils.SplitCost is the adapter for the one place that DOES need the other
          shape: CanAffordCost / PayCost on the final purchase. The deposit path deliberately does not
          use it, because PayCost is all-or-nothing and a fill has to take what it can of one line
          while the player is still short on another.
        * PlotService reads the balance through Wallet.GetCurrency and spends/refunds through
          InventoryService.SpendCurrency / GrantCurrency.
        * A currency line fills in CHUNKS, not one unit a tick (CurrencyFillTicks = 30). A plank cost
          of 40 and a cash cost of 400 are the same size of ask; at one-a-tick the cash line would
          still be counting pennies long after the materials were in.

      WHAT ORDERS THE PRICES. Material access is gated on the NODE, not here
      (ResourceNodeCatalog.Nodes.<n>.RequiredToolLevel), so ToolUpgradeConfig's four numbers decide
      WHEN a tier opens and this table only decides how much has to be carried back. Counted off the
      tagged nodes, each material lives in exactly one place: Stone west, Bamboo east, Iron on the
      west plateau, and in the Forest Mushroom east / Sandstone centre / Cactus west.

      THE THREE RULES THE TABLE KEEPS:
        1. CHOKEPOINTS ARE PLANKS AND CASH ONLY. Every climb inside Grasslands is one of three ramps
           ("-1,2", "3,2", and "0,5" which is the ONLY way onto the top plateau). A material cost on a
           chokepoint can strand a player who took the other branch.
        2. A BRANCH MAY CHARGE WHAT IT PRODUCES, because off a chokepoint the route is known.
        3. MYSTICAL FOREST IS UNCONSTRAINED BY GRASSLANDS - "3,7" cannot be bought until every other
           Grasslands plot is owned, so a player standing in the Forest owns every Grasslands machine
           by construction. Its OWN chains still need care: MushroomStew needs the Cauldron on "1,9"
           so it appears from y=11, Glass needs the Furnace on "1,11" so it appears only at y=12.

      SCALE. Splitting each plot across cash and one or two materials is what keeps both halves small.
      An earlier pass priced plots in materials alone and needed 430 planks for a single low-strip
      tile; total plank demand across the WHOLE island is now 3,262, and the opening ring is ~380
      planks, ~540 logs and ~4,000 Cash. Raw LOGS alternate with planks in the early costs so the
      first twenty minutes are not one loop through the sawmill.
    - Save: "PlotsUnlocked" profile key (array of coord strings), seeded from StartingPlots.
    - Code: Server.GAME.World.PlotService / Client.GAME.World.PlotExpansionController /
      Shared.GAME.World.PlotExpansionUtils / Shared.CONFIG.World.PlotExpansionConfig.
      Remote: Communication.GAME.Plots.BuyPlot (RemoteEvent).
    - Per-plot server behavior: optional ModuleScripts under Server.GAME.World.PlotMods named by
      coord; receive (Player, Land), return connections cleaned up on plot destroy.
    - World placement v0.2.8: workspace.GAME.Plots is the authored island slot folder. It holds
      numbered transparent slot parts ("1", "2", ...), and PlotService also parents each runtime
      player plot folder under the same folder. Slot part X/Z and horizontal rotation determine
      island placement. Each spawned tile is treated as static world geometry: every BasePart is
      anchored and velocity-zeroed before the clone enters workspace, then the tile receives one
      rigid model PivotTo transform, preserving every internal offset and every exact authored Y
      position from ReplicatedStorage.Assets.GAME.Plot. Newly purchased tiles rise client-side: the
      server tags JustBought tiles with ExpectedParts + RisePivot attributes; the client keeps the
      real replicated tile invisible/frozen at its server-final frame, waits for full replication
      (ExpectedParts, 3s timeout), animates a stripped local visual clone from below to RisePivot,
      then destroys the clone and reveals the real tile (v0.3.7). The real tile is never pivoted or
      sunk client-side, and tile parts are forced anchored + locally visible again when revealed
      (v0.3.10), avoiding physics/streaming split transforms or stuck-hidden tiles. The client never
      writes CanCollide on the real tile and no stand-in floor collider is used (v0.3.14): the tile
      holds its authored collision at its final pivot for the whole rise. Players always
      spawn at the SpawnLocation descendant of their cloned "0,0" tile; the tile PrimaryPart is only
      a fallback if that named spawn part is missing.
    - GATE GUIDANCE (v3.8.14): a pad refused by a biome gate points somewhere instead of only printing
      a sentence. Client.GAME.World.PlotGuideController + Shared.CONFIG.World.PlotGuideConfig, drawing
      the authored Assets.RIVET.FX.Beams.GuideArrowBeam between the player and the target.
        * The controller draws and times; PlotExpansionController decides what to point at, since it
          holds the Origin, the owned-plot list and the pads. The rig lives in a client-made Workspace
          folder, so it never replicates and no other player sees it.
        * A BEAM, NOT A FLOATING ARROW. An arrow model has to be rotated to point, so its facing
          depends on how the mesh was modelled - the first version pointed backwards for that reason
          even though the direction vector was right. A beam spans two points: direction is geometry.
          A cloned Beam keeps its attachments BY REFERENCE and draws nothing until both are rewired;
          Attachment0 goes at the TARGET so the chevrons run away from the player.
        * HEIGHT COMES FROM THE SLAB TOP, NOT ITS CENTRE - a Land part is ~120 studs deep and its
          centre is underground. For unowned plots, which is most targets, there is no live tile at
          all: read the AUTHORED template in Assets.GAME.Plot, whose slab top matches what the placed
          tile will have, because PlotService preserves authored Y.
        * Which gate is decided by BiomeUtils.IsMegaTreePlot - the same test BiomeUtils branches on -
          NEVER by matching LockedMessages text, which is display copy.
          MegaTreeUnbeaten -> the previous biome's tree (live tree if streamed in, else the tile
          centre, because the player may not own that tile and so have no tree at all).
          BiomeIncomplete  -> the nearest BUY PAD that would unlock something in the biome.
        * IT LEADS TO THE PAD, NOT THE LAND. Unowned land is not somewhere the player can go; the pad
          is what they walk onto. A plot can be offered by up to four pads - same purchase, so the
          shortest walk wins, by world distance. Only pads that would actually be OFFERED count
          (PlotLevelUtils.AreConnected), or the trail ends at a pad that never appears. Live pad
          position wins over the computed edge midpoint, since pads are raycast onto their ground.
        * THE COORD LATCH OUTLIVES THE ARROW. Pads only draw on the tile the player stands on, so the
          pad that unlocks the missing plot does not exist when the player is told about it. The arrow
          ends on arrival; the coord is remembered and ShowPad lights that pad when it finally draws.
        * A HIGHLIGHT INSTANCE RENDERS NOTHING ON A PAD. Visual is Transparency 1 and the ring is a
          Decal; a Highlight there draws neither fill nor outline. Tint the Decal instead, and restore
          it to the CONSTANT in config - capturing the current colour repeats the 3.8.12 mistake.
        * Markers are gold, not green: the island is grass, and green-on-green was less visible than
          the plain white pad.
        * StartDepositing carries the gate check, because the touch handler AND the standing poll both
          start feeds. A gated pad now fires the deposit remote 0 times instead of ~7 a second.
    - ISLAND LIFECYCLE IS PUBLIC (v1.8.8): PlotService.UnloadPlayer(Player, KeepIsland) and
      PlotService.LoadPlayer(Player). Used by /reset-data (§14i) and by the normal PlayerRemoving path,
      which passes no KeepIsland and so destroys the lot.
        * KeepIsland removes only the TILES inside Land; the Plot folder, its Origin and the Land
          folder itself survive, and the island slot stays claimed. That is not tidiness. The client
          resolves LandFolder EXACTLY ONCE (PlotExpansionController, `LandFolder = Plot:WaitForChild
          ("Land")`) and never looks again, so replacing the folder leaves every client-side reader
          holding a dead instance. Found the hard way: the first version of /reset-data destroyed the
          Plot folder, and buy pads never came back after a reset. The deposit poll and the
          standing-tile lookup read the same variable and would have gone the same way.
        * LoadPlayerIsland REUSES an existing Plot folder rather than always building one, which is the
          half that honours the above.
        * LoadPlayer deliberately is NOT OnPlayerAdded. OnPlayerAdded also connects
          Player.CharacterAdded, and a reset does not tear that connection down - calling it again
          would leave two handlers teleporting the same character on every future spawn.
    - JOIN SPAWN (v1.8.7): MoveCharacterToIsland anchors the character, teleports it, then holds it
      until a ground probe finds a surface, and only then releases it. Two things that rule needs and
      did not have:
        * ANCHORING FREEZES A VELOCITY, IT DOES NOT CLEAR ONE. The character is unanchored from the
          moment it spawns at the default Roblox spawn, so by the time the island teleport lands it
          has been falling for a second and carries about -100 studs/s. That number survived the whole
          hold, so on release the character moved roughly two studs per frame downward and tunnelled
          straight through the tile it had been placed on. The solver then pushed it back out and it
          ended up jammed inside the terrain mesh, in Freefall, jittering for two to three seconds -
          the "lodged in the map and glitching on spawn" report. Velocity is now zeroed at the anchor
          AND again at the release. Measured on a real join: arrival velocity -98.9 -> 0.0 studs/s,
          time to Landed 2.9s -> 0.19s, frames spent overlapping solid parts 30+ -> 0.
        * A RAYCAST HITS NON-COLLIDABLE PARTS. The probe is cast from above the SPAWN POINT (not from
          the root, which is the thing that may already have sunk) and now sets RespectCanCollide, so
          it returns a floor the character can actually stand on. Without it the probe caught a decal
          or hitbox, seated the character three studs over a surface that does not exist, and it
          popped up and dropped again. The character is then seated at HipHeight + root half-height
          above whatever was hit, rather than left at the authored pad height to settle.
    - DEPOSIT FILL: plots are FILLED, not bought outright - standing on a pad feeds materials a chunk
      at a time and whatever goes in is saved (PlotDeposits), so a part-filled plot survives a relog.
      The acceleration has TWO halves, and only one of them lives on the client:
        * INTERVAL RAMP (client, PlotExpansionController): shortens the gap between ticks as the fill
          builds. Bounded by DepositMinIntervalSeconds and, below that, by the frame rate.
        * CHUNK RAMP (server, PlotService.OnDepositPlot, v1.8.7): past DepositChunkRampAfterUnits each
          tick carries MORE. This is the half with no ceiling - the interval ramp alone tops out at one
          unit per frame, roughly 28 a second, so a big plot stayed a fixed grind however long you
          stood there. Scaled from what is already banked on that plot, SERVER-SIDE, so the client only
          ever chooses how often to ask and never how much it gets.
    - Asset contract v0.2.2: ReplicatedStorage.Assets.GAME.Plot is the authored island model
      containing unique tile models named by coord (e.g. "0,0", "1,0"); there is no generic land
      chunk fallback. ReplicatedStorage.Assets.GAME.BuyPrompts is the shared prompt model.
      BUY PAD PLACEMENT was rebuilt in v1.8.9 and no longer uses part-name lists of any kind.
      BuyPromptMaxGroundRise and the per-coord BuyPromptGroundNames allowlist are GONE - do not
      reintroduce them. They could not be made to work, because the names that mattered were Roblox
      defaults ("Part", "Union") carried by the ground and by half the props alike.
      The pad ring still takes its POSITION from the tile and its ROTATION from the island Origin, so
      pads stay grid-aligned on tiles authored at a non-180 yaw (v0.3.14). Everything else changed.
        * THE BIGGEST CAUSE WAS A REPLICATION RACE, not the surface rule. Placement is driven from
          LandFolder.ChildAdded, which fires when the tile MODEL is parented - and a Model replicates
          before its BaseParts. Every measurement was being taken against a tile that was still
          arriving, so results depended on which parts happened to have landed that frame. That is why
          pads were wrong most of the time and wrong DIFFERENTLY on each reload. WaitForTileSettled now
          waits for ExpectedParts, or for the part count to stop changing, before anything is measured.
        * COLLIDABILITY REPLACED THE IGNORE LIST. The ray never set RespectCanCollide, and all 246
          grass/foliage parts on the island are already CanCollide = false - the placement ray was the
          only thing still treating them as ground. Same root cause as the v1.8.7 player-spawn and
          worker-spawn fixes; third appearance.
        * PADS SAMPLE THEIR FOOTPRINT, NOT A POINT. The visible ground is a mesh sitting about a stud
          above the Land slab; where it did not quite reach a pad, one ray fell through to the slab and
          the pad rendered under the lip. A 3x3 grid over the pad finds the lip. The MEDIAN of the
          agreeing cluster is used, not its top - the top perched pads up to 2 studs in the air on
          sloped plateau edges, and the bottom sank them back under the lip.
        * THE CEILING IS MEASURED, NOT GUESSED. Rise above the Land slab is BIMODAL across the island:
          78 tiles at <=3 studs, NOTHING between 3 and 8, then 8 tiles at 11-13 (plateau ramps) and the
          MegaTree alone at 47. BuyPromptWalkableCeiling (14) sits in that empty band. Rays are cast
          FROM the ceiling rather than filtered afterwards, so a canopy above it is never hit and the
          ground underneath it is still found.
        * CONTINUITY does what the name lists were trying to. Every genuine plateau surface is 14 studs
          across and covers a pad; the palm trunk on "-3,1" is 3.1 and cannot. Only the Mystery Shop
          roof (9.3) could fool it.
        * THE SLAB IS ONE ANSWER FOR BOTH HALVES. ResolveLandSlab prefers the part named "Land" (87 of
          88 tiles) and falls back to largest-by-volume, which resolves "-4,6" - its slab is a correct
          30x101x30 block that was simply never renamed. The ring centre AND the ceiling reference both
          come from it; they used to be derived differently and disagreed on six tiles.
        * RING REACH COMES FROM THE SLAB'S OWN FOOTPRINT (half-extent minus BuyPromptEdgeInset), not a
          hardcoded 12. Identical on a standard 30-stud tile; it is the odd ones it fixes - "2,0"
          authors its slab 10.9 studs off the tile centre, which is the "pads not at the land edges"
          case.
          Measured ALONG THE RING'S AXES (SlabExtentAlong), never read off Slab.Size. The ring takes
          its rotation from the island Origin while tiles are authored at their own yaw, and on a
          square slab the difference is invisible - which is why mixing the two survived a full sweep.
          "-3,3" has a 30x20 slab turned 90 degrees to the ring: Size.X claimed 15 studs where the land
          stops at 10, and its +X pad was placed two studs past the shoreline, over open water.
        * A PAD IS WALKED INWARD until there is ground under it, in BuyPromptInwardStep studs, ending
          at the ring centre if nothing else worked. The slab is a bounding BOX and the visible land
          can stop well short of it. Stopping one step short of the centre is not good enough: "0,-1"
          authors its slab CanCollide = false, so its edge has no solid ground at all and the search
          has to be able to run all the way in to the dock at the middle.
        * THE PAD'S OWN CENTRE MUST BE OVER SOMETHING. The cluster test decides whether a surface is
          broad enough to stand on; this decides whether the pad is actually ON it. Without it a pad
          half-on a surface still qualified, because enough outer samples caught the edge - which put
          both "0,-1" side pads at dock height with their middles hanging over the sea. It costs the
          terrain-lip case nothing: there the centre still hits, just lower, and the median wins.
        * ESCAPE HATCH: an optional BuyPadAnchors folder inside an authored tile holding parts named
          +X/-X/+Y/-Y. Where one exists that pad uses it verbatim and no detection runs. This is the
          supported way to fix a tile the rule gets wrong - drag a part, do not add a name to a config
          table. No tile currently needs one.
        * A pad is ALWAYS placed. With no confident surface it falls back to the slab top rather than
          returning early and leaving the pad at its template position, which is how pads used to end
          up floating in mid-air or far under the map. A slightly low pad is recoverable; an unbuyable
          plot is not.
      MEASURED, all 352 pads across all 88 tiles: out of tolerance 40.1% -> 0, pads with no solid
      ground under them 0, resting on decoration 0, climbed above the ceiling 0.
      SFX.GAME "Expand" sound is still expected for expansion audio.
    - NOT ported from Timber 2 (by decision): debris plots, plot customization/rotation
      (Dock/Fisherman edge logic), theme system, vegetation auto-spawn, plot visiting,
      confirmation menu, achievements/badge hooks (add once catalogs are filled).

  ------------------------------------------------------------------------------------------------
  14c. BACKEND INVENTORY + TIMER SYSTEM  [CONFIRMED - implemented v0.2.0]
  ------------------------------------------------------------------------------------------------
    GAME-layer backend on top of RIVET data primitives; RIVET code was not modified.
    - Saved data: existing Inventory.Generic/Metas and Wallet remain canonical; new replicated
      GameInventoryState holds ActiveEffects and Producers.
    - Item model: hybrid stacks + meta items. Starter catalog entries: Logs, Planks, Stone,
      IronOre, IronIngot, CashPotion, LuckPotion, MutationPotion, StarterGift, ResourceGift.
      Legacy Materials is kept only so old prototype references do not break.
    - TIMESTAMPS ARE SERVER TIME, AND THE CLIENT MUST READ THEM ON THE SERVER'S CLOCK (v3.8.67).
      Everything timed here stores a server stamp - PlantedAt, StartedAt, RespawnAt, RestockAt - and
      derives progress from (now - then), which is what makes it survive a rejoin and cost no
      replication. The client's `now` must come from Shared.GAME.Time.ServerClock.Now(), NEVER from
      os.time(): on a live server that is the player's own machine clock, is routinely seconds out,
      and made a crop or a dish read Ready before the server would allow the claim. ServerClock floors
      workspace:GetServerTimeNow() so both sides do identical integer arithmetic. Any new timed system
      that stamps on the server and counts down on the client belongs on this helper.
    - Potions apply online-only timed effects through Server.GAME.Inventory.TimedEffectService.
      RIVET Boosts remains disabled for this game.
      TWO SYSTEMS, NOT ONE. Cash/Luck/Mutation/Honey are Use.Type "Effect" and run through
      TimedEffectService, which already stacks correctly (durations add, multipliers multiply). The
      Strength and Resource potions are Use.Type "Power" and run through Server.GAME.Powers
      .PowerService alongside the lucky-block powers and the merchant consumables.
    - POWER EFFECT FAMILIES (v3.8.66). Powers publish their effects as PLAYER ATTRIBUTES that other
      services read on hot paths - FrenzyUntil, BonusResourceUntil/Amount/Every, WorkerSpeedMultiplier,
      MerchantDiscount, WalkSpeedMultiplier, PowerSpeedBonus. Five powers grant one-hit chop and three
      grant the resource boost, so those attributes have several owners. Every one of them is now
      recomputed from EVERYTHING running (PowerService.RefreshShared) at change points only, never
      written or nil'd by one power's own flags - that is what used to let a 60s Strength I clip four
      minutes off a Strength III and then kill it outright on expiry.
      Potions in a FAMILY (PowerConfig.Families) pool their time instead of holding separate timers:
      seconds are banked per TIER, the strongest tier holding time is the one running, weaker tiers
      freeze and resume after it, and the same tier drunk twice simply adds. One HUD cell per family,
      showing the whole pool and wearing the running tier's icon. Frenzy and the Grasslands Seed are
      deliberately NOT in a family: they carry an aura and a speed change with their own lifetime, so
      they keep their own timer and cell and merely stop fighting the potions for the attribute.
    - Gifts can be stacked catalog gifts or unique meta gifts. Server.GAME.Inventory.InventoryService
      opens gifts from config or meta payloads and grants only server-defined rewards.
    - Generic producers are config-driven and online-only. Server.GAME.Inventory.ProducerService
      supports Manual claim producers and Auto deposit producers. Unclaimed Manual output saves;
      no offline catch-up is performed.
    - Backend remotes under Communication.GAME.Inventory: UseItem, OpenGift, ClaimProducer
      (RemoteFunctions) plus existing ForceEquip (RemoteEvent for RIVET inventory compatibility).
      Backend write calls return DataNotReady if RIVET player data is not loaded yet.
    - Plot expansion now pays costs through InventoryService.PayCost. Fallback plot costs use Logs
      instead of the old Materials placeholder. Plot server/client code resolves the populated
      Shared.GAME folder to tolerate duplicate empty Studio folders created by sync/prototype state.
    - WHAT THE INVENTORY PANEL SHOWS is decided by catalog CLASS, not ItemType (v3.2.3).
      Client.GAME.Inventory.InventoryController maps each section to a SET of classes; Items asks for
      { Item, Consumable } and Materials for { Material } (v3.5.0). Tools and Powers are authored
      buttons with no class set yet, so they read "Coming soon".
      ItemType cannot draw this line: an apple and a log are both ItemType "Material". Class does -
      "Material" for bulk stock, "Item" for crafted goods and fruit, "Consumable" for potions and the
      timed boosts. So bulk
      materials stay in the WalletBar where they belong (14e) and discrete things the player collects
      appear in the panel, and a new catalog entry lands in the right place with no code change.
      Fruit is why this moved: it was always IN the inventory data and always sellable, but the panel
      filtered on ItemType == "Good" and so never displayed it.
      MATERIALS GOT THEIR OWN SECTION IN v3.5.0. Keeping them out of Items was right, but "not in the
      Items grid" had quietly become "nowhere in the panel at all" - the WalletBar shows a running
      total and nothing else, so everything the processors make (Planks, Brick, Iron Bars) had no page
      in the book the player opens to see what they own. Adding the section was one line in
      SectionClasses plus an authored button; the four rail buttons had to shrink from 0.24 to 0.20
      (padding 0.05 -> 0.045) because a fourth at the authored size came to 1.11 of the rail.

  ------------------------------------------------------------------------------------------------
  14d. RESOURCE NODE SYSTEM  [CONFIRMED - implemented v0.3.0]
  ------------------------------------------------------------------------------------------------
    Gatherable nodes on plots (trees, rocks, etc.). Server-authoritative state; client renders feel.
    - Tagging: each node Model is CollectionService-tagged "ResourceNode_<Name>" (e.g.
      "ResourceNode_Tree", "_Palm", "_Rock"). The <Name> must be a key in ResourceNodeCatalog.Nodes.
      Tag the Model (not a part) and give it a PrimaryPart for a good pivot. Tag ONLY the outermost
      Model of a node: a tagged Model nested inside another tagged Model is rejected by
      ResourceNodeUtils.IsNestedNode on both server and client (v0.3.15).
    - Categories decide the tool: Wood -> Axe (Tree, Palm, Mushroom), Stone -> Pickaxe (Rock, Iron,
      Diamond). The correct tool auto-equips within Settings.ToolEquipRange (13). If both a Wood and
      Stone node are in range, the CLOSEST node's tool wins. Keep ChopRange at or just under
      ToolEquipRange: a gap between them is a dead zone where the tool is equipped but swinging does
      nothing, which players read as the input being ignored (v0.3.18).
    - Materials per hit (editable): Tree/Palm->Logs, Mushroom->Mushroom, Rock->Stone, Iron->IronOre,
      Diamond->Diamond. "Mushroom" and "Diamond" item entries were added to ItemCatalog.
    - PromptTriggered IS SERVICE-WIDE AND HAS NO ADDRESSEE (v3.8.52) - the same trap the tool-tier
      refusal hit with node attributes in v3.8.x. ProximityPromptService.PromptTriggered fires for
      EVERY prompt of a given name in the server, so GardenController's and FairyMenuController's
      `if Prompt.Name == "GardenPrompt"` opened the LOCAL player's menu from another player's garden or
      fairy hut. Nothing was stolen - both services write to the caller's own profile by slot index -
      but everything planted or deposited landed in your own plot across the map while you stood over
      theirs. Both now require the prompt to be a descendant of the local player's plot.
      COOKING IS SAFE BY CONSTRUCTION and was checked: the kitchen opens from a PAD whose distance is
      measured against GetStation(), which only ever resolves the LOCAL plot's station.
      TESTING TRAP: a ProximityPrompt created by a script does not fire PromptTriggered from
      InputHoldBegin. A probe prompt therefore "passes" a gate test whether or not the gate works. Test
      by RE-PARENTING a prompt that already exists in the world.
    - A VISITOR GETS A READ-ONLY PAD RING (v3.8.53). Pads are built per TILE and were only ever built
      on the local player's Land, so another island showed nothing. RefreshForeignPads draws the
      nearest foreign tile within 60 studs - one at a time, as your own island only shows the chunk you
      stand on - found by DISTANCE, because the chunk maths is measured against the LOCAL Origin.
      OWNERSHIP IS DERIVED FROM THE INSTANCE rather than threaded through: GetPlotFolderOf walks up to
      the child of the Plots container, which is the folder named after the owner. RefreshPads asks
      Land.Parent whether a neighbour is owned and BuildBuyPrompts takes its rotation from
      GetOriginFor(Land) - both identical for a local tile, both required for a foreign one.
      A VISITOR CANNOT CONTRIBUTE, at four independent layers: their ring gets no Touched handler,
      PollDepositPads only walks the local LandFolder, StartDepositing refuses a foreign pad, and the
      server has refused since v3.8.49.
      SHOWN: the price. NOT SHOWN: their fill progress (not replicated - ours must not be drawn in its
      place) and the biome gate (that is OUR progression; running it would make their pads read
      "Defeat the Grasslands Mega Tree first" because WE have not).
    - THE CLIENT RE-TRIES REGISTRATION FOREVER, AND HAS TO (v3.8.51). CollectionService announces a
      node when it is TAGGED, which under StreamingEnabled is not when its PARTS arrive - so the
      startup GetTagged pass and the added signal both hand RegisterNode an empty model, it declines,
      and nothing ever asks again. A node missed that way is invisible to this controller for the whole
      session: no ResourceState connection, so it never animates a hit or a regrow, and TryChop cannot
      see it, so swinging at it does nothing.
      MEASURED: 100% registered inside 350 studs, 0 of 11 beyond 600 - and standing next to a far one
      for ten seconds streamed its parts in with the node still unregistered. That is the whole of
      another player's island from a visitor's point of view, which is how it was found.
      ResourceNodeController.Start sweeps every Settings.RegisterSweepSeconds (2) for tagged nodes with
      no runtime. Cheap by construction: RegisterNode returns on a table lookup for anything already
      registered, mid-registration or still partless.
    - YOU CAN ONLY GATHER ON YOUR OWN ISLAND (v3.8.49). ResolveChop refuses any node whose plot has an
      Owner that is not the chopper, and FellNodesInRadius applies the same rule per node so a bomb or
      a drill is not a way around it. Until then NOTHING on the chop path had ever asked whose land the
      node stood on: every client discovers nodes through CollectionService, which returns every tagged
      node in the server, so a visitor could walk onto somebody else's plot, keep the yield, and leave
      the owner a felled island regrowing on the owner's clock.
      A nil OWNER IS ALLOWED ON PURPOSE - a node outside any plot belongs to nobody, so there is nobody
      to take from. That is the line the shared Center island (12) will arrive through, and it is the
      same relaxation the client's IsLocalPlayerNode note describes for node feedback.
      Workers pass straight through: WorkerService credits the chop to the plot's owner, so the chopper
      IS the owner on that path.
      THE CLIENT REFUSES FIRST and says why - a throttled toast, the same shape as the tool-tier
      refusal - because a swing that silently does nothing reads as a broken axe.
      AND IT SAYS WHAT TO DO ABOUT IT (v3.9.152): "Ask <Owner> To Let You Help Here", naming the
      owner, rather than the old "Not Your Island". The plot folder is named after its owner, so the
      client already knows who to name without asking the server. The wording tracks the permissions
      menu, which labels a granted player "Can help on your island" - keep the two in step.
    - A HIT PAYS FOR THE STATES IT TAKES, NOT FOR BEING A HIT (v3.5.0). Normally those are the same
      thing - one swing, one state. Frenzy breaks the equivalence by jumping straight to MaxState, and
      the yield was rolled before that jump, so felling a three state tree outright paid a third of what
      chopping it down by hand does: the boost made the tree fall faster and the player poorer.
      ResolveChop now works out NextState and StatesTaken BEFORE rolling, and rolls once per state -
      per state rather than multiplied, so the spread of a frenzied fell matches a hand-chopped one and
      not just the average.
      THE SAME MISTAKE COST THE DROPS. Fruit and BonusDrop fire only on the FELLING blow, which was
      tested as CurrentState + 1 >= MaxState - true only while the node steps one state at a time. A
      frenzied fell skipped both. Both now key off a single Fells flag. Anything else that should
      happen "when it comes down" belongs on that flag too.
    - A CLIENT-SIDE VISUAL DOES NOT SURVIVE STREAMING, and this game runs with
      workspace.StreamingEnabled = true (v3.8.9). Anything a client changes on a replicated instance -
      transparency, an attribute, an emitter - is gone the moment that instance streams out and comes
      back, because stream-in delivers a FRESH copy from the server.
        It bit the felled Mega Tree. Hiding it is a client job (MegaTreeController.SetTreeShown) and
        has to stay one: the swap must land on the exact white frame of the kill flash, the only
        moment it cannot be seen, and only the client knows when that is. But the cutscene moves the
        player 6000 studs up, so the island streamed out and back and the player returned to a whole,
        visible tree the server still considered dead and refused every hit on.
        THE RULE: the SERVER owns durable state, the CLIENT owns the transition. MegaTreeService now
        stamps MegaTreeConfig.DownAttribute (the respawn timestamp) on the tree model - a server-set
        attribute IS replicated and rides back in with the model - and the client re-applies the stump
        from it. Hook per INSTANCE, not per biome: a stream-in is a new instance. Re-run on
        DescendantAdded, because parts arrive over several frames. Only ever HIDE; showing belongs to
        the regrow animation.
        Both sides also poll (server 2s, client 0.5s) because the model may not exist when the state
        changes - joining before the island builds, or reaching the plot later via /expand-island.
        Any other per-player visual applied client-side to a plot instance has the same hole.

    - THE MEGA TREE CUTSCENE IS FIRST-KILL-PER-BIOME and that is not a bug (confirmed v3.8.9). It
      gates on PlotService.MarkMegaTreeDefeated returning true. Once MegaTreesDefeated holds the
      biome, every later kill takes the plain flash - so on any profile that has beaten the tree, the
      cutscene will never appear again short of /reset-data. Use /cutscene to test it.
      /expand-island does not and cannot consume it: GrantPlot writes only PlotsUnlocked.

    - TOOL TIER IS ONE FUNCTION, ResourceNodeUtils.CanPlayerBreak (v3.5.0). The server's chop gate is
      still the one that matters, but the client's rocket targeting asks the same function rather than
      keeping its own copy - see 14d's note on the pcall'd require for what a second, quietly wrong copy
      of this rule costs. It reads the Player attribute ToolUpgradeService publishes, and RequiredTool
      names WHICH tool, or a pickaxe node would be checked against the axe.
      THE REFUSAL GOES OUT ON A REMOTE, NOT ON THE NODE (v3.8.6). It used to be three attributes
      stamped on the node - LastChopBlocked{Level,Tool,At} - and that was a broadcast: a node is a
      replicated Workspace instance, so every client got them and every client toasted "Axe Level 2
      Required". One player without the axe told the entire server. It is now
      ChopBlocked:FireClient(Player, Tool, Level) and one OnClientEvent connection on the client.
      GENERAL RULE: AN INSTANCE ATTRIBUTE HAS NO ADDRESSEE. Anything meant for ONE player - a refusal,
      a receipt, a personal total - goes on a remote fired at that player. Attributes are for state
      that is genuinely shared, like ResourceState. Filtering on the client does not make an attribute
      private; it only hides what was already sent to everyone.
      Only the tool name and the level cross the wire. The sentence, the Error1 sound and the throttle
      stay in Client.GAME.UX.Notify with the rest of the player messaging.
    - BONUS DROPS are per node, rolled ONCE when the node is fully depleted, and read generically from
      Entry.BonusDrop { Item, Chance, Amount } - so a new one is a config line and no code. Unlike fruit
      there is no model: the client just flies the catalog icon off the node, keyed on the
      LastChopBonusDrop attribute the server stamps.
      Rock -> Coal at 1-in-10, and Iron -> Coal at the same 1-in-10 (v3.2.3). Iron matches rather than
      beats Rock on purpose: the furnace burns a coal per bar, so iron needed its own coal supply, but
      making the pickaxe-gated node the BETTER source would turn Rock into a dead tile.
      CAVEAT: no Iron node is placed on any tile, so its drop is dormant. The asset is under
      ResourceNodeAssets.Stone and the catalog entry is complete - only the placement is missing, and
      2.8.2's "STILL TO DO" on that is still open.
    - Wood interaction (only Wood is interactive now): HOLD click/tap anywhere on screen to swing
      continuously (v0.3.17). The click target is never read. The swing itself is driven by the input
      alone, so the axe swings whenever a tool is held, in range or not (v0.3.18); hits resolve
      separately against the closest Wood node within Category.ChopRange (10, kept under
      ToolEquipRange 13), rolling onto the next tree once one depletes. Destroyed-state
      templates are ContentProvider-preloaded at Start and each node's state clones are prebuilt one
      per frame after it registers, so the first chop never clones a mesh model mid-swing. Each hit: server grants materials, advances "ResourceState" 0->1->2->3
      and sets "LastChopDir"; client renders the exact authoritative ResourceState directly (v0.3.13),
      pulses a white Highlight, and swaps to that destroyed-state model once. At state 3
      (= #DestroyStates) the node is depleted. 30s after the last hit the server steps ResourceState
      back down (1s/state) and the client size-pulses each step, restoring the authored full model
      at state 0.
      GROWING BACK IS PROTECTED (v3.8.64): from the first step back until it reaches state 0 the node
      carries "ResourceRegrowing" and cannot be chopped by anyone - player, worker or drill. The 30s
      DELAY is not protected; a stump is a fair target for all of it. Before this, a swing at a sapling
      knocked it back to a stump and restarted the whole delay, so a stand being farmed never got past
      its first growth tier and the other two stages were never seen. The client filters a protected
      node out of its swing targets, so the axe rolls onto the next tree rather than landing on
      nothing. Area blasts (bomb/quake) deliberately still fell one: they are paid for and already
      bypass the per-hit rules, and a bomb skipping the ~9% of a stand that happens to be growing
      would read as the bomb misfiring.
      STONE mining (different animation/interaction) is TBD; Stone nodes only auto-equip the pickaxe.
    - Server owns state/materials/regrow/tool-equip and never tweens. Clients watch the ResourceState
      attribute and own all visuals (spring, highlight, model swap, regrow pulse).
    - Client visual ownership (v0.3.9): ResourceNodeController creates exactly one local
      "_ResourceVisual" folder per live node, but only destroyed-state clones live there. State 0
      remains the real authored tree under the plot tile; it is revealed/hidden locally with
      LocalTransparencyModifier instead of being reparented into "_ResourceVisual/_Full". Destroyed
      state clones are marked ResourceNodeVisual, stripped of ResourceNode_* tags, aligned before
      being parented/visible, and force their alignment reference to the authored node PrimaryPart
      name, then "Holder"; if neither anchor exists, they fall back to the model pivot instead of a
      potentially bad saved destroyed-asset PrimaryPart. Client and server chop debounces are also
      matched to the visual settle window so one input burst cannot advance through multiple
      destroyed states. Server state is canonicalized on the node Instance via ResourceState,
      ResourceHitLockUntil, ResourceRegrowToken and ResourceRegrowing attributes, so duplicate input, simultaneous
      players, or duplicate server runtime state cannot advance/regrow one tree through stale local
      service state. Only real workspace node Models register; ReplicatedStorage templates and
      visual clones are ignored, preventing duplicate "second tree" behavior and repeated state
      animations.
    - Collision follows the visuals (v1.1.5): because state 0 is hidden IN PLACE rather than
      reparented, hiding it also drops CanCollide/CanQuery/CanTouch on its authored parts, and
      restores the CAPTURED authored values when it comes back (so parts authored non-colliding,
      like foliage, stay that way). Destroyed-state clones keep their template's authored collision
      instead of being forced inert, so the visible stump is solid. The clone's "Holder" alignment
      marker is always made inert - it is a reference frame, not geometry. Net effect: the player
      collides with exactly what is drawn, with no invisible full tree left standing to hover on.
    - Spawn/streaming guard (v0.3.7): PlotService stamps each spawned resource node with
      ExpectedResourceParts before parenting the tile. ResourceNodeController waits for those parts
      before registering the node visual state, and late-arriving authored BaseParts are tracked as
      real state-0 parts instead of being moved into the visual folder. This prevents trees whose
      Holder arrives before the mesh children from becoming split or visually empty.
    - Coordination with plot rise (v0.3.3): nodes on a freshly bought tile defer registration until
      the tile's buy-rise finishes (ResourceNodeUtils.WaitForOwningTileSettled, via the tile's
      JustBought + Tweening attributes), so the node system never fights the rise tween or captures a
      mid-rise pivot. During the rise, node parts ride along as ordinary anchored tile geometry.
    - Code: Server.GAME.Resources.ResourceNodeService / Client.GAME.Resources.ResourceNodeController
      + ToolEquipController + ToolAnimator / Shared.GAME.Resources.ResourceNodeUtils /
      Shared.CONFIG.Content.ResourceNodeCatalog.
      Remotes: Communication.GAME.Resources.RequestChop + EquipTool (client->server) and ChopBlocked
      (server->client, v3.8.6) - all RemoteEvents.
    - Tool animations (v0.3.1): ResourceNodeCatalog.ToolAnimations keys Idle+Swing anim ids per tool.
      Client.GAME.Resources.ToolAnimator plays the Idle (looping, Action priority) while a tool is
      held and the Swing (Action2, one-shot) on each chop, on the LOCAL character so it replicates.
      Axe ids point at the animations authored on Workspace.Rig (v0.3.16); Pickaxe Idle/Swing are
      still "" placeholders to fill in. PlaySwing rewinds the cached track before replaying, since
      AnimationTrackCache returns one shared track and :Play() on a playing track is a no-op (v0.3.15).
    - Model-style tools (v0.3.16): tools authored as a Model rather than a Tool are welded with their
      Handle at RightHand.CFrame * RightGripAttachment.CFrame * ResourceNodeCatalog.ToolGrips[Tool],
      which is the frame Roblox uses for real Tools. Tune a tool's pose in ToolGrips, not in equip code.
      Size comes from ResourceNodeCatalog.ToolScales[Tool] (Axe 0.85), applied about the Handle at
      equip so the grip point never moves and the source asset stays at its authored size (v0.3.19).
    - STUDIO SETUP REQUIRED: ReplicatedStorage.Assets.GAME.Tools.{Axe,Pickaxe} (Tool or Model);
      ReplicatedStorage.Assets.GAME.ResourceNodeAssets.<Wood|Stone>.<Node>.DestroyedStates.{First,
      Second,Third} models; nodes tagged on plots. State 0 = the authored model in the plot (client
      caches + restores it; no "Full" asset needed). Give each node Model a PrimaryPart at its base,
      and give each destroyed-state model a PrimaryPart at the SAME reference spot; the controller
      now aligns state swaps by that PrimaryPart instead of model pivot. Tool models/Tools should sit
      near the base with a Handle (Tool) for right-hand grip. That Handle is an INVISIBLE grip anchor
      (Transparency = 1, CastShadow off) - only the mesh renders (v0.3.20).

    - NODE FEEDBACK IS THE LOCAL PLAYER'S ISLAND ONLY (v3.6.92 sounds, v3.6.93 the rest). Nodes are
      discovered with CollectionService:GetTagged, which returns EVERY tagged node in the world, so
      this client runs the whole hit reaction for every tree any player or worker touches anywhere on
      the server. FIVE things are now gated on IsLocalPlayerNode, resolved once per hit as IsMine:
      PlayHitSound, PlayDestroySound, MaterialPopEffect, FruitDropEffect and PulseHighlight.

      THE THREE THAT MATTER MOST PLAY ON THE LISTENER, NOT AT THE NODE, so rolloff and island spacing
      could never have hidden them and every "can a sound carry that far" check missed them:
        * MaterialPopEffect flies icons INTO the local character and parents its sound - named "Pop" -
          to the local HumanoidRootPart. Anyone chopping anything popped on your head.
        * FruitDropEffect is the same shape (Upgrade_2 on the local root), fires when a tree is FELLED,
          and is NOT covered by MaterialPop.ShowForWorkers - so another island's WORKERS triggered it.
        * PulseHighlight lit up trees on islands you do not own.
      If you add another effect to the hit path, ask which END it plays at before deciding whether it
      needs the gate.

      ShowState and the tilt/spring-back are DELIBERATELY NOT GATED - they describe the TREE, and a
      foreign tree must still render at the right state if this client can see it at all.
      Rolloff was hiding this rather than fixing it: islands are 786-1573 studs apart and a fall
      carries 90, so it was inaudible but the work was still being done every swing.
      No server script plays a node sound - the only server-side Sound players in the game are
      GoldFarmerService (splash) and PlaceableService (drill). Do not go looking for one.
      If a shared area with its own nodes ever ships (section 12's Center island), IsLocalPlayerNode is
      the line to relax and the rolloff is what will keep it sane.

    - NODE SOUND, AND THE TWO WAYS TO MAKE IT CLICK (both were live, both fixed v3.6.91).
      Hit and destroy sounds are CLONED from SoundService.SFX onto the node and given explicit rolloff
      (hits 10-70 studs, falls 12-90). The imported clips sit on Roblox's default 10000 studs, so a
      clone without that is heard across the whole server - which is how every tree felled anywhere
      used to be audible to everybody.

      NEVER SET TimePosition AFTER Play(). Settings.DestroySoundStartSeconds trims 0.03s of near
      silence off the head of the fall, and it used to Play() first and seek after. The engine renders
      the head of the clip and then jumps the read head, and that discontinuity is an audible click -
      once per tree felled. Seeking BEFORE Play works on a loaded sound, despite an old comment here
      claiming it is discarded; measured frame by frame, "seek then Play" begins at the offset and
      runs on, while "Play then seek" starts at zero and jumps.

      TimeLength READS 0 UNTIL THE CLIP HAS STREAMED, and both the seek and the Debris cleanup window
      are derived from it. A window of math.max(TimeLength - Start, 2) therefore collapsed to 2s on the
      first fall of a session while Tree_Fall is 2.884s, cutting the sound mid-waveform - the same
      click from the other end. Any cleanup window computed from TimeLength needs a fallback that
      clears the longest clip it can be handed, and the seek needs skipping entirely when the length is
      unknown.

  ------------------------------------------------------------------------------------------------
  14e. MATERIAL POPS + MATERIAL HUD  [CONFIRMED - implemented v0.4.0]
  ------------------------------------------------------------------------------------------------
    - Material pops: on each resource hit, Client.GAME.Resources.MaterialPopEffect bursts material
      icons out of the node, arcs them up, then homes them into the player and fades them out.
      PURELY COSMETIC - the server already granted the material on that hit, so pops use no remote,
      grant nothing, and carry no authority. Config in ResourceNodeCatalog.MaterialPop (per-material
      images, count, size, timings, spread, sound name). A material with no image pops nothing, so
      new materials opt in by adding one entry.
    - Material HUD: Client.GAME.Inventory.MaterialBarController fills a "<Item>Hold" row in
      RivetUI.GameBars.WalletBar.ClampingFrame from the replicated inventory via RIVET's
      InventoryClient. Logs ships as the first row, cloned from CashHold so it matches the currency
      rows. RIVET's TopBarController only reads the Wallet profile key and cannot display inventory
      materials; it is unmodified and still owns the Cash row and the bar's visibility.
    - UNLOCK GATING: a TrackedItems entry with RequiresUnlock stays hidden until its material appears
      in the replicated "MaterialsUnlocked" key (14f). Logs is ungated because chopping is the first
      thing a player does; Planks and Stone are gated because neither is reachable at spawn - every
      rock node in the world sits on an unbought plot tile. A gated row still COUNTS while hidden, so
      a broken unlock looks exactly like a missing row (see next bullet).
    - The row is only as good as the unlock that reveals it. Until v1.8.3 nothing gathered from a
      resource node was ever recorded in MaterialsUnlocked - ResourceNodeService.GetMarkUnlocked
      resolved ProcessingService through a `GameFolder` that is not declared in that file, and the
      pcall around it turned the nil-index into a silent no-op - so the Stone row could never appear
      no matter how much Stone was mined. If a material row is missing, check MaterialsUnlocked before
      touching the bar.
    - COLLAPSE (v3.6.19, ALL DEVICES - not a mobile-only behaviour, so it is NOT in LayoutConfig): the
      bar shows CollapsedMaterialCount (4) materials followed by an ExpandToggle; tapping it reveals
      the rest and rotates its plus glyph 45 degrees into a close. It hides entirely while the player
      owns four materials or fewer.
      THE TOGGLE IS DOCKED TO ClampingFrame, NOT PARENTED INTO THE SCROLLER (v3.6.32). It used to be
      a grid cell at LayoutOrder 999, which laid it out for free but meant an overflowing list could
      carry it off screen - and it is the control that gets the player back OUT of the expanded
      state. It now sits in its own row directly under MaterialScroll, sized and columned from the
      SAME UIGridLayout numbers the materials use (ApplyTogglePlacement), with the scroller MOVED up
      one row to leave the slot free. ZIndex 5, so the list scrolls behind it.
      It is also the ONE deliberate input sinker over the bar - it has to take a tap. Everything else
      over the collapsed bar is inert; do not "fix" the toggle. Rank is counted over OWNED rows, so a locked material never holds a slot.
      Collapse state is module-level so it survives respawn.
      ROW VISIBILITY HAS ONE OWNER AND IT IS THIS CONTROLLER. 3.6.18 tried a separate collapse
      controller and it fought Apply() - every inventory update reasserted unlock visibility and
      silently un-collapsed the bar. Do not add a second writer to Row.Visible.
      Collapse state resets to false on respawn (3.6.32), so a death cannot leave a live scroller
      parked over the thumbstick.
    - THE BAR NO LONGER EATS TOUCH (v3.6.19, refined v3.6.32). It sits over the thumbstick, and the
      fault was never the overlap - MaterialScroll is a ScrollingFrame that CONSUMED a thumb drag
      (scrolling the resource list instead of walking) and CashHold is an ImageButton that swallowed
      the tap starting it. Nothing is bound to either, so MaterialBarController makes both inert on
      every bind: ScrollingEnabled/Active/Selectable off, ScrollBarThickness 0, CashHold.Active off.
      Nothing is clipped by losing the scrollbar at today's counts - the grid is 5 rows of 2 and 8
      materials is 4 rows now that the toggle is docked outside it. These are RUNTIME writes; no RivetUI
      instance is re-authored. If you bind anything to CashHold in future, you must re-enable it and
      accept the taps it steals.
      DO NOT "FIX" THIS BAR BY SWITCHING ScrollingEnabled BACK ON. The scroller was always there;
      turning it OFF is the joystick fix. On touch the topmost GuiObject under the finger claims the
      drag, so a live scroller in the lower-left claims it before the thumbstick sees it, and no
      property gives you scroll-and-passthrough. 3.6.32 allows it back only when the bar is EXPANDED
      *and* the content genuinely overflows its frame - at 8 materials it never overflows, so in
      practice nothing scrolls and 3.6.19's guarantee is unchanged. The gate exists so a 9th material
      does not need another layout pass.
    - THE WALLET GROWS UPWARD AND CANNOT LEAVE THE SCREEN (v3.6.32, ALL DEVICES). THE BAR IS SIZED IN
      UNITS OF SCREEN WIDTH BUT BOUNDED BY SCREEN HEIGHT, and that one fact was the whole mobile bug.
      WalletBar is square by UIAspectRatioConstraint with DominantAxis = Width and Size.X = 0.0782,
      ClampingFrame is 4.2x the bar's height, and MaterialScroll was anchored at the TOP and overhung
      its parent's bottom by 22%. The list therefore stood 0.328 * ViewportX tall: 0.79 of the screen
      at 16:9, but 0.98 at 20:9 - and with LayoutConfig's phone SizeMultiply on top, the bottom row
      (the expand toggle) fell off a phone entirely. An ultrawide desktop overflows too, which is why
      this is NOT in LayoutConfig and not device-gated.
      Two fixes, both runtime overrides in MaterialBarController: ClampingFrame's height is CLAMPED
      from the live viewport (MaxListHeightScale, never above the authored 4.2, so a screen with room
      keeps RIVET's proportions), and the scroller is bottom-anchored with UIGridLayout.
      VerticalAlignment = Bottom so the BOTTOM EDGE holds still and expanding opens into the empty
      band ABOVE rather than down into the thumbstick corner. Do not write "the collapsed rows stay
      put" - measured, they move up 125.9px; it is the TOGGLE that moves +0.0px, which is the
      property that matters because it is the tap target.
      BOTTOM ALIGNMENT IS ONLY SAFE WHILE THE CONTENT FITS (v3.6.32, and this was a live bug).
      AutomaticCanvasSize measures the canvas DOWNWARD from the scroller's top edge, but Bottom
      alignment lays the block out from the bottom edge UPWARD - so once the content is taller than
      the frame, the first rows land at NEGATIVE canvas coordinates, get clipped, and CANNOT be
      scrolled to, because CanvasPosition clamps at zero. Expanding therefore made the rows the
      player could already see disappear. The alignment is now CHOSEN from the content height
      (ApplyListAlignment): Bottom while it fits, Top the moment it overflows - at which point the
      block fills the frame anyway, so no upward growth is lost - and CanvasPosition resets to 0 so
      the first rows are what you land on. If you ever pin VerticalAlignment back to Bottom, you
      re-introduce exactly this.
      ONE OWNER PER INSTANCE: LayoutController owns WalletBar.Size, MaterialBarController owns
      everything inside ClampingFrame. The clamp reads WalletBar.AbsoluteSize LIVE, so it already
      carries whatever LayoutController applied and the two never have to agree on a number.
      The scroller is pinned, never RESIZED - UIGridLayout CellSize is in scale against the
      container's AbsoluteSize, so shrinking the scroller would shrink the cells with it.
      THE CASH CHIP RIDES ON TOP OF THE LIST rather than sitting at its authored fixed height.
      CashHold is authored top-anchored at clamp scale 0.02 -> 0.19, which was fine while the list
      grew downward; growing upward drove the content top to -0.176 and straight through the money.
      It is now placed relative to the TOP OF THE LAID-OUT CONTENT, driven off
      UIGridLayout.AbsoluteContentSize - one signal that fires for every cause of the list changing
      size, so no per-cause hook is needed. Anchored to its own bottom, so the GAP is what stays
      constant; at the collapsed row count it lands back at roughly its authored height.
      IF YOU ADD ANYTHING ELSE TO ClampingFrame, it needs the same treatment. Anything positioned at
      a fixed height above the scroller will be run through by the list the moment it expands.
    - NOT used: Shared.RIVET.World.Drops. It is Wallet-currency-only, disabled, client-authoritative,
      and all of its assets/remotes are missing. Reusing it for inventory materials would require
      editing RIVET framework code - ask before going down that path.
    - The WalletBar still carries Strength and Punch rows left over from a previous game; they are not
      Timberlike concepts and should be removed or repurposed when the HUD is designed properly.
    - ANYTHING BOUND INSIDE RivetUI MUST REBIND ON RESPAWN. RivetUI has ResetOnSpawn = true, so
      PlayerGui destroys and re-clones that whole ScreenGui every time the player dies; GameUI has
      ResetOnSpawn = false and survives. A controller whose Start runs once behind an IsStarted guard
      therefore keeps a connection to a DESTROYED instance from the first death onward, and client
      scripts do not re-run on respawn to fix it.
      The cure, and the pattern to copy: put the RivetUI-touching setup in a re-runnable function and
      re-run it from PlayerGui.ChildAdded when a child named "RivetUI" appears - the way RIVET's own
      TopBarController rebinds its wallet bar. Drop the previous connections first, or every respawn
      stacks another set. RivetUI's ResetOnSpawn is deliberately LEFT ALONE.
      Four controllers have hit this: MaterialBarController and MerchantController (both documented in
      their own headers), and InventoryController, whose bottom-bar button was dead after the first
      death for the whole session (v3.2.1). That one was hard to spot precisely BECAUSE the split works
      against you - the panel lives in GameUI and survived, so its Close button kept working and only
      re-OPENING was impossible.
      And MerchantTeleportController (v3.9.127), which had the additional twist of a `Buttonized`
      BOOLEAN: it meant "done" when it needed to mean "bound to THIS instance", so it blocked the rebind
      and stopped the retry loop on one flag. HOLD THE INSTANCE, NOT A FLAG - then a fresh copy is a
      different instance and rebinds, while the same one twice returns early and connects nothing twice.
      A SWEEP IS WORTH RUNNING when a bar button is reported dead: grep the client for GameBars and check
      each hit for ChildAdded. Ten of the eleven were already correct, which is why the odd one out is
      easy to find and easy to miss.
      Prefer GameUI for new game UI. The merchant, workers, tool-upgrade and inventory PANELS all live
      there for exactly this reason; only the bars and the inventory button are in RivetUI.

  ------------------------------------------------------------------------------------------------
  14f. PROCESSING SYSTEM  [CONFIRMED - implemented v0.4.8, sawmill visuals v0.4.9]
  ------------------------------------------------------------------------------------------------
    - Standing on a station converts an input material into its output. Server-authoritative: the
      input is spent and the output granted in one step, so a failed spend never produces output.
    - Station contract: a part named ProcessingConfig.StationPartName ("VisualProcess") inside a plot
      tile, with a StationHitboxName ("Hitbox") child that is the part actually tested. Stations are
      resolved under workspace.GAME.Plots.<Player>, so a station can only ever process its owner's
      inventory. Polled rather than Touched, which fires unreliably for a character standing still.
    - Recipe: Logs -> Planks 1:1. MaxPerTick 0 means UNLIMITED (v0.5.0), so one tick converts the
      player's entire stack - walk on with 400 logs, walk off with 400 planks.
    - First-time material discoveries are recorded in the replicated "MaterialsUnlocked" profile key
      and announced by the top banner (StarterGui.GameUI.MaterialUnlockBanner). The banner fades as a
      single CanvasGroup and shows the material's ItemCatalog icon (v0.5.3).
    - ProcessingService.MarkUnlocked is the ONLY writer, but it is not called only from here:
      ResourceNodeService.Award calls it on every yield so gathered materials register too, not just
      processed ones. That call was broken from the day it was added until v1.8.3, which is worth
      knowing before trusting the key's history - see 14e.
      ProcessingConfig.UnlockBannerExclude decides which ones actually show a banner; the key is
      written either way.
    - Sawmill visuals are client-only: a Log prop from Assets.GAME.FX_Assets rides Sawmill_Base, the
      SAWBLADE spins about its thin axis, and its ParticleEmitters pulse per tick. Exactly one log
      prop rides at a time. Plank pops burst from the blade via MaterialPopEffect (14e).
    - HOW BIG ONE PRESS IS: ClickFraction (0.5) of what is held, rounded DOWN to whole outputs, then
      capped by fuel, then capped by the panel's own optional MaxInputPerClick. Absent means uncapped,
      which is every machine except the Mine.
      MaxInputPerClick IS WRITTEN IN INPUTS AND APPLIED TO OUTPUTS, floored at one output, so a machine
      whose recipe needs more input than its own cap still moves rather than refusing every press. It
      can only ever reduce a batch, so the tail is unaffected.
      The Mine (-2,4) caps at 25 coal (v3.6.94). It is the only machine that needed it: SecondsPerItem
      is 10 there, so half of a large stack was over an hour of cart trips the player could not cancel.
      ENFORCED SERVER-SIDE and MIRRORED IN THE PANEL. Those two recompute the batch independently - the
      panel must, or it advertises a trade the server refuses - so a cap in only one makes the readout
      lie. Any future batch rule has to be added in both places.
      Pressing again ADDS another batch to the queue; the cap is per press, not per queue.

    - THE QUEUE IS A DEBT AND IT LIVES IN THE PROFILE (v3.8.54). Pressing PROCESS spends the input
      immediately and owes the output over time; that debt used to exist only in ProcessingService's
      Queues table, so a restart, a crash or leaving mid-batch destroyed it with the materials already
      spent. The ProcessingQueues profile key now carries { [Coords] = OutputsRemaining }, written when
      a batch is queued, when a press stacks onto one, on every conversion, and when a queue empties;
      ProcessingService.LoadPlayer restores each queue and restarts its RunQueue on the next join.
      RESUMED, NOT PAID OUT - granting the outstanding output at load would be a free instant-finish,
      which is what the queue exists to leave room for selling.
      NEVER SAVED FROM THE UNLOAD PATH: UnloadPlayer clears Queues on the way out, so a save from there
      would write an empty map over a debt that is still owed.
      A refund at shutdown was the other option and is worse - it has to beat the profile save and be
      right in three separate exits. The profile is the thing that survives.
    - A VISITOR SEES THE MACHINE, NOT THE CONTROLS (v3.8.52, button restored v3.8.54 - it is INERT, not
      absent, and the Progress row stays hidden because it is the owner's queue).
      (Originally the hide-it-outright of v3.8.49.) The panel stays up on another player's island but loses its Process button, its
      Progress row and its ClickDetector, leaving title plus the conversion for ONE output read from
      CONFIG - the loom reads "50 -> 1". Nothing about the owner's queue or backpack is replicated to
      draw it, which is exactly why the Progress row has to go: it is the owner's batch, and the
      authored template's "310 left" is what a visitor saw in its place.
      A PROMPT-STYLE RULE APPLIES ACROSS THE GAME: a control surface reachable on somebody else's
      island is a bug even when the server refuses it, because the player cannot tell a refusal from a
      broken button. See 14d for the garden and fairy prompts, which had the same shape.
    - A MACHINE PANEL IS ONLY EVER RENDERED BY ITS OWNER, and that is why the above is needed
      (v3.8.49). Render runs only for panels in ProcessorPanelController's own table, and that table is
      only ever filled from the local player's plot - and one client's writes to a replicated instance
      are local, so nothing an owner draws on their sawmill reaches anybody else. What a visitor saw
      instead was the authored template on every machine on every island in the server: "310 left", a
      bar frozen at 38%, "0" converting into "0", and a lit PROCESS button.
      RefreshPanelVisibility disables the BillboardGui and zeroes the ClickDetector on every plot that
      is not the local player's. Hidden rather than filled in: the panel is a control surface for YOUR
      materials, so there is nothing on it for a visitor to read, and filling it in would mean
      replicating another player's queue and inventory to them.
      IT ASSERTS BOTH STATES EVERY PASS rather than only turning panels off. A one-way sweep is a trap:
      anything that makes the local plot read as foreign for a single tick blacks out the player's own
      machines with no way back short of a rejoin. The authored activation distance is remembered in an
      ATTRIBUTE ON THE DETECTOR, not a weak-keyed table - an Instance held only by a weak table is
      collectable however firmly it is parented, and the entry was measurably gone by the next sweep.
    - PROCESSING A MACHINE REQUIRES OWNING ITS TILE (v3.8.49). RequestProcess carries a Coords STRING,
      and OnRequestProcess used to look it up in config and nowhere else - any coord, from anywhere,
      owned or not. It now requires the tile to exist under the player's own Land folder, which IS the
      ownership test, since PlotService only ever builds tiles a player owns.
      No distance check on purpose: a queue keeps running while the player walks away, so requiring
      them to stand at the machine would refuse presses the panel's own ClickDetector has already ranged.
    - THE PANEL'S RANGE IS DERIVED FROM THE BUTTON'S, NOT AUTHORED BESIDE IT (v3.8.56). BillboardGui
      .MaxDistance was authored 45 while ClickDetector.MaxActivationDistance was authored 24, so the
      panel was readable for more than TWICE the distance the button worked - measured still up at 49
      studs. ApplyPanelVisibility now sets the billboard's range from the detector's authored distance
      every sweep, so there is one source and it cannot drift again.
      READ OFF THE _AuthoredActivationDistance ATTRIBUTE rather than the live property, because the live
      one is ZEROED on a foreign machine - using it would have collapsed every visitor's panel to
      nothing, and a visitor must see someone else's panel at the same distance its owner does.
      THE TWO NUMBERS ARE NOT EQUAL AND MUST NOT BE. MaxDistance is measured from the CAMERA, activation
      from the CHARACTER, so the billboard gets the detector's distance minus
      ProcessingConfig.PanelCameraAllowance (4; measured gap was 3.2 at the boundary). Subtracted rather
      than added so the panel stays INSIDE the pressable range at every zoom level - hiding a stud early
      is a panel you could have pressed, the other way is the bug.
      ProcessingConfig.PanelRange was DEAD CONFIG throughout - a third copy of 24 that nothing read. It
      is now only the fallback for a tile whose button has no detector.
    - PANEL CONVERSION FIGURES (ProcessorPanelController.Render) show what THIS PRESS would trade,
      computed from what is still in the backpack - never from what is already queued, since queued
      items have left the inventory and are counted on the bar instead.
      When there is no real batch to show - nothing held, too little for one output, or no fuel - it
      falls back to ONE output rather than reading "0 -> 0" (v3.1.9). That turns an idle machine into a
      recipe card: the loom reads 50 -> 1 before the player has ever picked up bamboo. One output is by
      definition the smallest batch a machine will make, so this needs no separate minimum figure kept
      in step with the recipe. The fuel row follows the same number.
      DISPLAY ONLY - the press is still refused by the panel's own check and again by the server, so
      the fallback cannot advertise a batch into existence.
    - THE PROCESS BUTTON GREYS when a press would produce nothing (v3.2.3), and the Progress label
      agrees with it: "Ready" when a batch is possible, "Not enough" when the player holds some input
      but not a whole recipe's worth, "No <material>" when they hold none. All three come off the same
      Outputs figure, so the button and the label cannot drift apart.
      Greying reads the REAL batch, never the recipe fallback above - the fallback says what the machine
      WANTS and must not make an unpressable button look ready. Button colours are captured from the
      authored frame on bind and restored from that capture, so re-styling the panel in Studio is not
      overridden by a hardcoded value; only the background and its gradient move, since greying the
      PROCESS label too makes it unreadable.
    - Code: Server.GAME.Processing.ProcessingService / Client.GAME.Processing.ProcessingController /
      Client.GAME.Processing.ProcessorPanelController / Shared.CONFIG.World.ProcessingConfig.
      Remotes: Communication.GAME.Processing.Processed + MaterialUnlocked + RequestProcess +
      ProcessState (RemoteEvents).

  ------------------------------------------------------------------------------------------------
  14g. MERCHANT  [CONFIRMED - sell v0.6.0; buy v3.4.9; feedback + icons v3.5.0]
  ------------------------------------------------------------------------------------------------
    - Closes the core loop's third step. Selling is the only source of Cash in the game so far.
    - Station contract matches processing: a part named MerchantConfig.StationPartName ("Visual")
      with a StationHitboxName ("HITBOX") child, authored in a plot tile (currently "0,-1"). Standing
      on it opens the menu; walking off closes it.
      THE STALL STANDS ON A LEFTOVER BUY PAD. That same "Visual" part carries an Expand/Price
      billboard baked into the tile template, and it used to show "Expand $200" over a plot the player
      already owned. PlotService.AddPlot now disables those billboards on every tile it builds
      (HideAuthoredBuyPads, v3.8.46) - the BILLBOARD only, since the HITBOX hangs off the same part and
      the Decal is the floor graphic. Four tiles have one: "1,2", "1,7", "2,0" and "0,-1".
      A LOCKED PLOT HAS NO STATION AT ALL. Tiles are only spawned once unlocked, so on a fresh save
      there is no 0,-1 hitbox to stand in and the menu cannot open there.
    - MerchantConfig.SellPrices is the ONLY source of truth for what is sellable and for how much.
      Planks = 3 Cash. The client sends only WHICH items it wants to sell; prices, held amounts and
      whether the player is at their own merchant are all decided server-side and re-checked on every
      sell rather than trusted from a menu-open flag. Spend happens before payout.
    - UI: RivetUI.Menus.MerchantMenu, cloned from GridMenuExample. Each sellable material is ONE
      stack slot (catalog icon, count top-right, stack value below). Clicking toggles a check overlay;
      selection is multi-select. SELL sells every selected stack in full, SELL ALL sells everything
      sellable with the item list resolved server-side. Slots exist only for materials actually held.
    - BUY (v3.4.9). MerchantConfig.BuyStock is the only source of truth for what is buyable, at what
      price, and how many. TEN ITEMS: two seeds, the pumpkin seed, and seven powers and placeables.
      Hotdog, the original test item this tab was built against, was removed in v3.9.127 - its
      ItemCatalog entry is deliberately kept, because a profile may still hold one and the inventory
      panel reads the catalogue to draw what it holds. The whole path is table-driven, so growing the
      catalogue is an edit to that table and nothing else.
      STOCK HAS THREE PARTS, SCOPED DIFFERENTLY, and confusing them is the easy mistake:
        WHICH ITEMS are carried is GLOBAL (v3.9.126) - MerchantConfig.GetStockedItems derives it from
        the cycle index alone, so every player on every server sees the same shelf and it rotates for
        all of them at once. Nothing about the selection is stored or replicated.
        the AMOUNT is GLOBAL   - one number in BuyStock, the same for every player.
        what is REMAINING is PER PLAYER - profile key MerchantStock, with an absolute RestockAt (the end
        of the current global rotation) so the countdown survives a rejoin. One player selling out
        affects nobody else, which is what the Robux restock refills.
      THE POOL IS SORTED BY NAME BEFORE THE DRAW, and that line is load-bearing: BuyStock is a
      dictionary, pairs() has no defined order, and an identical seed fed candidates in a different
      order gives a different shelf. It would look universal on one server and diverge in production.
      A PAID RESTOCK REFILLS ONLY WHAT IS ON THE SHELF, and does not touch RestockAt. It used to refill
      every item in BuyStock, which handed the payer the whole catalogue and voided the rotation.
      MerchantStock is REPLICATED, so the client reads it via PlayerDataClient/BindToUpdate and no
      state-push remote exists. Only Buy is a remote.
      REFILLING NEEDS A SWEEP, NOT A LAZY READ. Refilling only when something reads the stock looks
      sufficient and is not: nothing reads it while a player just stands there, and the one thing that
      would - OnBuy - is unreachable once an item sells out, because BUY is hidden behind the SOLD!
      cover. The countdown hits 0:00 and the shelf stays empty for ever. MerchantService sweeps every
      5s calling EnsureStock, which early-returns unless the CYCLE INDEX has changed. Still needed with
      a global rotation: the shared clock moving does not rebuild anyone's Remaining by itself.
      MIGRATION IS THE Cycle STAMP. A profile saved before it existed has no Cycle, so it cannot match
      and rebuilds on first read - no version check, nothing to run.
      EnsureStock clears Remaining before refilling, so an item dropped from BuyStock does not live on
      in every profile that ever saw it.
      ARBITRAGE GUARD at startup: a buy price at or below the same item's SellPrices entry is an
      infinite money loop and errors rather than shipping.
    - CARD LOOK comes from RarityConfig (card gradient + stroke, rarity-word gradient + stroke), which
      was authored by reading these cards. Do not hardcode a colour here.
    - CARD ICONS NEED THE IMAGE ID, NOT THE DECAL ID (v3.5.0), and this is worth knowing before adding
      any icon anywhere. A Creator Store "decal" is a wrapper around an image; only the image inside it
      can go in ImageLabel.Image. Hand a label the decal's own id and it reports itself LOADED and
      renders blank - far harder to spot than a flat failure, and it is why the Hotdog drew nothing on
      the card AND in the inventory cell. search_asset with assetType="Image" returns the usable id;
      every entry in Assets."Icon URLS" is an image id for the same reason.
    - EVERY BUTTON IN THE MENU SPARKLES (v3.5.0), through one SparkleButton helper rather than a call
      per site. The Robux buy, the SOLD! restock and RESTOCK ALL went straight to a Roblox prompt with
      no local reaction, so a press that had clearly registered felt like nothing happened. They sparkle
      on the PRESS, not on a completed purchase: the prompt is a separate window the player may cancel
      and the receipt arrives server-side, so there is nothing here to wait for. MerchantConfig
      .SellSparkleCount is now the count for all of them despite the name.
    - ROBUX (live for BUYING since v3.8.15; both restock paths still dormant). Prompted via RIVET
      PurchaseController, granted in ProductRewardHandler. Three product shapes are routed there -
      Merchant_Buy_<Item>, Merchant_Restock_<Item>, Merchant_RestockAll - but only the BUY path has
      ids behind it, and not in that shape. See below.
      FIVE PRODUCTS, TWENTY-ONE THINGS TO SELL. Ten items in BuyStock means 21 per-item names; five
      dev products exist. THE OBVIOUS FIX IS THE BROKEN ONE: several names sharing one id makes
      PurchaseManager.ResolveProductNameById ambiguous - it returns the FIRST name whose id matches
      and pairs() has no order, so the dearest purchase could grant the cheapest item, differently on
      each server. IDS MUST STAY UNIQUE PER NAME in MarketInfo.
      SO BUYING IS PRICED BY RARITY TIER. Five products, Merchant_Tier1..5, indexed by the item's
      RarityConfig rank - Common..Mythic are already ranked 1..5, so the rank IS the tier and there is
      no second table to keep in step. Re-tier an item by changing its ItemCatalog rarity, nothing
      else. Rarity, NOT cash price: a 300-cash StrawberrySeed and a 10,000-cash Megaphone cost
      the same Robux. Tiers 4 and 5 are registered and unreachable until something buyable is
      Legendary or Mythic.
      EVERY ROBUX BUTTON USES THESE FIVE PRODUCTS - buy, restock one, restock all. Buy and Restock
      price off the ITEM's rarity, so an item's two buttons cost the same; restocking is the better
      deal by design (a whole shelf against one unit), which is what keeps it worth pressing once
      something sells out. RESTOCK ALL has no item to price off and takes the TOP of the ladder - it
      refills everything at once, so priced level with a single restock nobody would press one again.
      A RECEIPT CANNOT SAY WHAT IT WAS FOR - it carries a product id, and a tier is shared by every
      item of that rarity AND by that item's restock button. The button latches { Action, Item }
      through SetPurchaseIntent BEFORE opening the prompt; the receipt spends the latch. Held in the
      PROFILE (MerchantBuyIntent, not replicated) because ProcessReceipt RETRIES: buy and disconnect,
      and the receipt is handled later. Keyed by tier, one slot each, last write wins - Roblox shows
      one prompt at a time. GrantTierPurchase still reads the older bare-string shape as a buy.
      TAKING ANY OF THAT FROM THE CLIENT IS SAFE ONLY BECAUSE THE TIER IS RE-DERIVED from the action
      AND the item, on the way in and again on the receipt. A forged intent can only be honoured at
      the price point actually paid - a RestockAll claimed at tier 1 is refused.
      IF A ROBUX BUTTON DOES NOTHING, IT IS ALMOST ALWAYS AN UNREGISTERED PRODUCT, not a dead button.
      PurchaseController.PromptProduct returns silently when the name has no id in MarketInfo, so the
      button still sparkles and no prompt opens. Check MarketInfo.Products first.
      A missing intent falls back to the dearest item at that tier rather than granting nothing:
      HandleReceipt has already returned PurchaseGranted, so the money is gone either way.
      NAMED Merchant_Tier<N> ON PURPOSE. Merchant_Buy_Tier1 would be swallowed by the Merchant_Buy_
      prefix branch, call GrantPurchasedItem("Tier1"), miss BuyStock and return in silence.
      A ROBUX BUY MOVES THE SHELF (v3.8.15, Marc's rule). It used to bypass stock to survive under the
      SOLD! cover, but that button is on the FACE of the card and only reachable in stock; the cover
      has its own restock button. Grants FIRST then decrements, floored at 0 - a receipt can land on
      an emptied shelf and a negative Remaining renders "-1x" and reads sold out for ever.
      PRICES STILL GO THROUGH ResolveProductCost, still load-bearing: the restock products have no ids
      and FormatProductCost returns the literal string "Error" for an unregistered one, which put the
      word "Error" on a button where a price belongs. Checking MarketInfo first tells "not configured"
      apart from a real price and lets the authored placeholder stand.
      THE LABEL SHOWS ROBLOX'S NUMBER, NOT THE DASHBOARD'S, and they differ: dashboard 39/79/149/289/
      449, GetProductInfo 32/64/120/232/360 (exactly ceil(0.8x)). Roblox's is the one the prompt
      charges, so label and charge cannot disagree. Nothing hardcodes either figure.
      AND IT IS THE NUMBER ONLY - every Robux button is authored with its own Icon ImageLabel beside
      the Price label, while PurchaseController.FormatProductCost returns " <glyph> 64", which drew
      the coin twice. ResolveProductCost reads PurchaseController.ProductCosts and formats it locally;
      it still CALLS FormatProductCost first because that is what runs WaitForPrices and fills that
      table. Do not write FormatProductCost's string to one of these labels.
      NONE OF IT GRANTS ANYTHING UNLESS COMMERCE IS ON (v3.8.15). MarketplaceService.ProcessReceipt is
      assigned by PurchaseManager.Start, which RivetBootstrap runs only when
      MasterConfig.Systems.Purchases is true - it was FALSE here until v3.8.15, so the Robux buttons
      had no receipt path behind them at all and the missing ids were only the visible half. If a
      Robux purchase ever appears to do nothing, check that flag before suspecting the merchant.
      YOU CANNOT TEST BUYING IN STUDIO. PromptProductPurchase does nothing there - no prompt, no
      error - so there is no receipt and no stock movement. Test the grant half by calling
      ProductRewardHandler.Apply("Merchant_Tier<N>", Player) on the server, which is exactly what
      Roblox calls once a real receipt validates.
    - Code: Server.GAME.Merchant.MerchantService / Client.GAME.Merchant.MerchantController /
      Shared.CONFIG.World.MerchantConfig / Shared.CONFIG.Content.ItemCatalog (Hotdog) /
      Shared.CONFIG.Commerce.MarketInfo (the five tier ids) /
      Shared.CONFIG.Data.PlayerDataTemplate (MerchantStock, MerchantBuyIntent).
      Remotes: Communication.GAME.Merchant.Sell and .Buy (RemoteFunctions) + .SetBuyIntent
      (RemoteEvent).

  ------------------------------------------------------------------------------------------------
  14h. WORKERS  [CONFIRMED - backend v1.2.0, roster UI v1.5.x, types v1.7.0, hut removed v1.8.0]
  ------------------------------------------------------------------------------------------------
    Hired NPC workers that walk the owner's island and harvest the resource they are pointed at,
    straight into the owner's inventory. Ported in spirit from Timber 2's worker module, not in code.
    - GATE: owning the WorkerConfig.HutCoords tile ("1,2", the authored coolhouse hut). No hut, no
      workers - checked on every sync, not just at hire time, so losing the tile despawns the rigs.
    - WHERE A RIG SPAWNS (WorkerUtils.ResolveSpawnCFrame, fixed v1.8.7): the authored WorkerSpawn pad,
      fanned sideways by index so rigs do not spawn inside each other and shove one another off.
        * THE FAN MUST ALTERNATE AND MUST BE CHECKED. It used to march one way - (Index-1) * spacing -
          which put worker 5 sixteen studs out, off the far edge of the 30-stud hut tile and over the
          gap to 0,2. Measured: indices 1-4 landed on "1,2", index 5 landed on "0,2", so a player who
          owns the hut but not its neighbour had a fifth worker spawn over nothing and fall. It now
          alternates (0, +1, -1, +2, -2), which halves the worst-case reach to 8 studs, and every
          candidate is raycast for ground before it is used - full offset, then half, then the pad
          itself. A crowded hut gives up SPACING before it gives up a floor.
        * AND IT WRAPS INTO ROWS (v2.5.1, SpawnRowSlots = 5). One line still runs out of tile at eight
          workers: slot 8 wanted to sit 16 studs out, found no floor, and the ladder above dropped it
          onto 8 - slot 4's ground. With a full crew of ten (5 per type, two types live) slots 8 and 10
          both landed on ground another worker already had, closest pair 1.8 studs. It never showed
          before because the fan was only used at SPAWN, where rigs walk off at once; parking IDLE
          workers on their slots is what made it visible. Rows keep the widest column 8 studs out
          instead of 20. Minimum gap between any two of the ten slots: 0.0 -> 4.0.
        * ROWS GO IN FRONT OF THE PAD, and that was measured rather than assumed. In front is open
          terrain at every offset out to 10 studs either side. FOUR STUDS BEHIND THE PAD CENTRE IS THE
          COOLHOUSE DOORWAY - the probe there lands on the ROOF, 17.2 studs up, is correctly rejected
          by OpenGroundRise, and the slot then falls all the way back to the pad, on top of worker 1.
          Eight studs behind is roof across almost the whole width. Alternate rows are staggered half a
          slot sideways so a row-1 slot never lines up with its row-0 neighbour.
        * The winning candidate is SEATED on the surface found, not held at the pad's authored height,
          and the probe sets RespectCanCollide - the WorkerSpawn pad is itself non-collidable, so
          without that the fan seats rigs on decoration. Same OpenGroundRise rule as the ring search
          and the buy pads, so a fan position over the hut roof is rejected rather than spawned on.
        * The ring-search fallback applies and re-checks the fan INSIDE the loop. The old version
          multiplied the offset onto a candidate it had already proved was ground, which slid the rig
          straight back off the point it had just validated.
      Buying that tile also GRANTS the first worker free (WorkerConfig.HutFreeType), so the hut is
      what puts a worker on your island rather than a menu visit. Granted in SyncWorkers rather than at
      the buy pad, so it also lands for a player who owned the tile before v1.7.0 shipped, and
      WorkerData.HutGranted makes it once-only.
    - WORKERS ARE THE AUTOMATION CURVE, NOT A FLAT HELPER  (v3.8.47, Marc's brief). A fresh worker is
      meant to be visibly poor value - it trickles, and the player still does the chopping. By
      Mystical Forest a levelled crew should be gathering most of the raw material on its own, so the
      second biome plays as management rather than as more swinging.
        * THE LEVEL CURVE WAS NEARLY FLAT and that was the whole problem: 8 -> 13 studs/s and 2.4s ->
          1.35s a swing, about 1.6x across four levels, so a level 1 worker was already most of a
          level 5 one. A crew of five out of the box ran 229 Logs/min - more than a player chopping by
          hand - which meant the FREE hut worker was doing the game for you before you had paid for
          anything. Now roughly 4x bottom to top: level 1 is 6 studs/s and 4.0s a swing, level 3 (10 /
          2.2) sits about where the old level 1 did, level 5 (16 / 1.0) out-chops the player.
        * BOTH KNOBS MOVE TOGETHER because a top-level crew is TRAVEL-bound - 60% of its time is
          walking - so speeding the swing alone barely touches the end that matters.
        * HIRING IS CHEAP, LEVELLING IS THE LONG TAIL. Both crews full is ~72k, inside Grasslands. All
          ten at level 3 is ~91k all in, which is where "mostly automated" lands. All ten at level 5 is
          ~351k - the Mystical Forest goal, not the requirement.
        * A TYPE CAN BE GATED ON A MATERIAL (WorkerConfig.Types[n].RequiresMaterial). The same rule
          RequiresUnlock applies to a single target, raised to the whole section - but unlike
          Available, which is a static "this type is not finished yet", it is PER PLAYER and opens on
          its own as they play. MINERS REQUIRE STONE: every rock on the island is on the west strip
          from "-3,4" outward, a good twenty minutes past the hut on "1,2", so a miner hired on the
          first visit to the roster was a paid worker with nothing on the island to mine. Enforced in
          WorkerService.Hire; WorkerMenuController greys the section and binds to MaterialsUnlocked so
          it opens live rather than waiting for an unrelated roster change to rebuild the menu.
        * AND THE TWO LOCKS READ DIFFERENTLY ON THE CARD, because they mean opposite things. Available
          = false says SOON - nothing the player can act on. A RequiresMaterial lock says "Unlock the
          Stone" over the STONE ICON, with the "+" removed, because the card has stopped saying "press
          to hire" and started saying "bring me this". Name and artwork both come from ItemCatalog, so
          a locked worker card and a buy pad's material row cannot call the same stuff different
          things; the string is WorkerConfig.Menu.MaterialLockedLabel. The icon is an ImageLabel
          AUTHORED onto StarterGui...WorkersMenu.Inner.Templates.HireCardTemplate and hidden by
          default - not built at runtime - and it takes HALF the dim the rest of the tile takes, since
          it is the one piece of information on a locked card.
    - WHICH NODE A WORKER TAKES (WorkerService.AcquireTarget). Nearest available node that yields the
      worker's own TargetItem, within WorkRadius, skipping the starting plots - AND SPACED AWAY FROM
      THE REST OF ITS CREW (v2.5.1).
        * ClaimedNodes already made it impossible for two workers to share a trunk, and the Workers
          collision group already stopped them shoving each other. What was left was purely spatial:
          nearest-node picking put two workers in the same thicket, because the island authors trees
          11.0 studs apart (median; p25 9.1, p75 13.5, near-identical for Bamboo and Stone).
        * TIERS, NOT A RULE: full WorkerSeparationStuds, then half, then none, taking the nearest node
          that clears the current tier and stopping at the first tier that matches. The last tier is
          the pre-2.5.1 rule exactly, so separation can NEVER be what leaves a worker with nothing to
          walk to - it only decides which free node is taken when there is a choice. Same shape as the
          spawn fan's ladder above, for the same reason.
        * 16 studs, off the measurement: it clears a node's neighbours and the pair beyond them, and
          room is not the constraint - at 16 the island seats 29 Logs workers, 16 Stone and 12 Bamboo
          pairwise apart, against a cap of 5 per type. Bigger is not better; every extra stud is walked.
        * Keyed on TargetItem, so a Lumberjack on Logs and one on Bamboo never push each other around -
          they work disjoint node sets already. A worker holding a claim counts at its StandPoint, not
          its live position: one halfway through a walk is not where it is going to end up.
        * MEASURED A/B, identical world, settled samples only. OFF: closest pair median 0.7 studs, 6.5%
          of pairs within 6 studs. ON: median 18.7, 0.0% within 6. Starvation check, 3 trees against 4
          workers: zero samples with a free node and an idle worker. WorkerSeparationEnabled = false
          restores the old behaviour exactly.
    - WHERE A WORKER WAITS with nothing to do: the spot it last swung at (LastWorkPoint), because the
      node it just cleared is the one most likely to regrow first. Falling back, from v2.5.1, to ITS
      OWN spawn slot rather than the shared Runtime.HutPoint - that is index 1's frame, so every worker
      that had not chopped yet walked to the same point and stood inside the others, and a type pointed
      at a resource the island has none of (a Miner on Iron or Diamond) parked its whole crew on one
      square metre. HutPoint keeps its other two jobs, fall recovery and WalkHome, which are correctly
      shared and must not be fanned.
    - HOW FAST A WORKER WORKS, and why it was cut in v2.5.3. A worker's swing is the PLAYER'S swing -
      same 1-3 roll, same 1-in-25 lucky double, same fruit on the felling hit - because ChopNode is one
      implementation and the worker passes no Sink (see PAYOUT below). Every hire is therefore a second
      player who never stops, and a crew of five measured 321 Logs/min at level 1 and 518 at level 5,
      the latter being 1,554 Cash/min passive and 82 trees felled a minute off an island holding 57.
        * BOTH KNOBS MOVE, because the bottleneck changes with level: a level 1 crew splits its time
          evenly between swinging and walking, but a level 5 crew is TRAVEL-bound at 60% walking. Slowing
          only the swing would have left the top end - the end that needed it - almost untouched.
        * WALKING SLOWER PARTLY PAYS FOR ITSELF, which is the counter-intuitive part and the reason the
          first attempt missed. Scaling WalkSpeed down and ChopInterval up by the same 1.5 should stretch
          the cycle by 1.5 and cut a third; measured, it cut 18% at level 1 and 14% at level 5. The island
          is a BUFFER - a slower crew strips fewer trees, so more are left standing nearby, so the walk
          gets SHORTER. Walking's share of the cycle FELL from 47% to 38% even though the rigs moved
          slower. Travel is self-correcting; swing time is not, so the weight went onto ChopInterval.
        * LANDED AT -28.7% (level 1, 321 -> 229 Logs/min) and -27.8% (level 5, 518 -> 374), even across
          the curve because the top levels are stretched slightly harder. Idle time FELL rather than rose
          (6.4% -> 4.2%): a crew that is not outrunning the regrow spends less time hunting.
        * Config-only - WorkerConfig.Levels plus the TargetTimeoutSeconds note above. No logic changed.
    - PAYOUT (v1.8.0): a worker's yield goes STRAIGHT INTO THE PLAYER'S INVENTORY, on the swing that
      earned it. No carrying, no walk back, no storage, no cap, nothing to collect.
        * THE MECHANISM IS A DELETION. ChopNode's Award already granted to the chopper's inventory
          unless it was handed a Sink, and the worker was the only caller that passed one. Removing the
          Sink is the entire payout change - the roll, the lucky double, the fruit-on-fell roll, the
          first-time unlock banner, the state advance and the regrow were always shared code. No
          granting logic was written to replace it.
        * WHAT WENT WITH IT (v1.3.0 - v1.4.3, all removed): CarryCapacity and the carry counter, the
          Returning / Depositing / Full states, StorageCapacity and the full-hut leash, the Collect pad
          and its poll, WorkerService.Collect, the 27-log pile that revealed as the hut filled, the hut's
          storage billboard, and WorkerHutController in its entirety. Roughly 500 lines net.
        * CONSEQUENCE, STATED PLAINLY: nothing caps accumulation and nothing asks the player to come
          back. The full hut was the only thing that ever did. Whatever replaces that pull - a sell
          trip, an upkeep, a stockpile - is not in the game right now.
        * A pre-v1.8.0 profile can still hold a Stored table. WorkerService.DrainLegacyStorage grants it
          out ONCE on load and then clears it; NormalizeWorkerData drops the key on the way past, so the
          payout cannot repeat. Deleting it outright would have destroyed materials the player had
          already earned, which the deposit code always went out of its way not to do.
    - THE OVERHEAD BADGE (v1.8.0): the rig's authored Head.CountBBG billboard, which shipped as Timber
      2's carry counter reading "0 / 6". With nothing left to carry it became the worker's ID badge:
      its LEVEL in the TextLabel, and the RESOURCE it collects in the Icon. Both elements were already
      in the asset, so this drives what was authored rather than building anything.
        * ONLY THE LUMBERJACK RIG SHIPS ONE. The other rigs came from elsewhere and carry unrelated
          billboards - the miner has an "Overhead" name tag reading "OnlyTwentyCharacter's Miner",
          others have quest-style "Objective" bubbles. EnsureBadge clones the badge from
          Overhead.SourceRigAsset onto any rig without one and DISABLES the rig's other billboards, so
          every type wears the same badge. Clone lands on the runtime rig; the asset is untouched.
        * The icon comes from WorkerUtils.GetTargetIcon: a target's own Icon as an override, else
          ItemCatalog.Items[<item>].Image. That is where every material's art already lives, so a miner
          shows the Stone image with nothing copied into WorkerConfig. Iron and Diamond have no catalog
          image and correctly resolve to "".
        * Written SERVER-side - the rig is server-owned, so it replicates by itself and there is no
          client code. Unlike the hut counter it replaced, which was a client write and therefore always
          read as its authored placeholder from the Server VM.
    - LIFECYCLE IS PUBLIC (v1.8.8): WorkerService.UnloadPlayer / LoadPlayer, mirroring PlotService.
      UnloadPlayer despawns every rig and drops the runtime; LoadPlayer re-runs WatchPlayer, which is
      safe to call again because every connection the service owns for a player lives in
      Runtime.Connections and is disconnected by the teardown. LoadPlayer can be called before the
      island has finished rebuilding - WatchPlayer waits on PlotLoaded by itself.
    - CHOPPING: workers never implement chopping. They call ResourceNodeService.ChopNode, the same
      path the RequestChop remote takes (v1.2.0 refactor: the old local TryChop body became
      ResolveChop(Player, Node, FromPosition, Options), the remote handler passes the character root,
      workers pass their own). So material rolls, the lucky double, the fruit-on-fell roll, the
      LastChop* stamps, state advance and regrow are all one implementation. The per-chopper debounce
      is keyed by Options.DebounceKey (the Player for a swing, the worker Model for a worker) so a
      player and their own worker on one tree do not eat each other's cooldown; the per-NODE
      ResourceHitLockUntil still serializes everyone.
    - CLIENT: ResourceNodeController animates whatever ResourceState says and never checks WHO chopped,
      so worker hits produce the tilt, hit sound, hit VFX, destroyed-state swap and destroy VFX for
      free. ResourceNodeService stamps LastChopAgent on every hit, and the controller reads it for one
      thing only now: the material pop.
        * Until v1.8.0 both the pop and the fruit pickup were suppressed for a worker's hit, because
          that yield went into hut storage and flying icons into the player would have claimed materials
          they did not receive. That was a correctness rule. It is not one any more - the player IS paid.
        * FRUIT NOW PLAYS for a worker's hit. At 5% per tree felled it is a moment, not noise, and it is
          a real item that really did just arrive.
        * THE MATERIAL POP STAYS OFF, by config rather than by rule: MaterialPop.ShowForWorkers. Five
          level-5 workers swing about eight times a second and each hit can throw three icons, which
          buries the screen. The material HUD bar reports that income instead. One word to flip.
    - WorkerHutController is GONE (v1.8.0) along with everything it drove. Two authored instances it
      used to animate are still sitting in Assets.GAME.Plot."1,2" and are now inert: the Logs pyramid,
      whose 27 parts all ship at Transparency 1 so it is simply invisible, and the Collect column -
      whose Visual child still shows a ring decal and a "Collect Logs" billboard with nothing behind it.
      That one wants removing or hiding in Studio.
      The rest of this block is kept as the record of what that system was:
        * LOG PILE REVEAL (v1.4.0): the hut tile AUTHORS a Logs model - a 27-log pyramid whose parts all
          ship at Transparency 1 - and the controller fades them in bottom-up as the hut fills. One log
          per (StorageCapacity / log count) stored, so the pile IS the gauge. Every StorageCapacity is a
          multiple of 27 (270 / 540 / 810 / 1080 / 1350 by level, ~5x the v1.3.1 numbers) so a step is
          always a whole number of items: 10 / 20 / 30 / 40 / 50. Verified live at 26 -> 3 logs,
          32 -> 4, 43 -> 5, 61 -> 7, 73 -> 8, 101 -> 11.
        * ORDERED BY NAME (v1.4.1). WorkerUtils.GetPileLogsOrdered sorts on the numbered part names, so
          the authored 1..27 numbering IS the fill order: renumber two logs in Studio and they swap
          places in the reveal, no code change. Height (bucketed 0.35 studs, then Z) is only the
          tiebreak for two logs sharing a number, and the whole fallback for a pile whose parts are not
          numbered - numbered logs always fill before unnumbered ones, so an unnumbered log lands last
          instead of breaking the sort.
          v1.4.0 shipped this sorted by height instead, because the pile then had NO 24 and TWO 27s,
          making name order neither complete nor unique. Marc renumbered it to a clean 1..27, which
          removed the reason - and height order revealed the bottom row back-to-front (7,6,5,4,3,2,1),
          which reads as random to whoever numbered the parts. Honouring the numbering is both what an
          author expects and, with this pile, still bottom-up: every row ascends with no step backwards.
        * THE CASTSHADOW TRAP: hidden means Transparency 1 AND CastShadow false. Transparency alone
          leaves an invisible log casting a real shadow inside the hut, which reads as a lighting bug
          rather than as an empty hut. Each log's authored CastShadow is recorded and put back on reveal.
        * The controller also forces every pile log non-colliding / non-query / non-touch, because two
          of the authored logs ship CanCollide true and an invisible collidable log is a wall.
        * Only the DELTA between shown and wanted is touched, so a deposit fades exactly one log. The
          first pass for a pile snaps rather than fades, so joining a part-full hut does not play a
          27-log animation at you.
        * The reveal is CLIENT-LOCAL - a client-side Transparency write does not replicate - so each
          player sees their own hut's stock. Same locality the spawned pile had before it.
        * STORAGE COUNTER (v1.4.3): the hut model authors a CountBBG billboard - a log icon plus a
          "stored / capacity" label - which shipped reading "15.36K / 783.36K" and never moved. Now
          written from the same two attributes the pile reads. Formatted with plain commas below
          StorageLabel.CompactThreshold and RIVET's ValueFormatUtils.FormatCompactNumber above it,
          because FormatCompactNumber renders 270 as "270.00" and an empty hut would read
          "0.00 / 270.00". Unlike the pile it is written even at zero: "0 / 270" is the answer to
          "is it worth walking over".
          The counter is searched for inside the TILE only - every worker rig carries a CountBBG of its
          own (the carry counter) but those live in the Workers folder, never in a Land tile.
          GOTCHA when testing: this is a CLIENT-side write, so reading the label from the Server
          datamodel shows the authored placeholder forever. Check it from the Client VM.
        * The collect burst, via MaterialPopEffect, still fired from WorkerHutPoint.
      WorkerUtils.ResolveLogPile keys off the REAL HutCoords rather than going through GetHutTile, which
      honours DebugHutFallbackCoords: the pile is authored geometry that exists only on tile "1,2", so a
      fallback tile has nothing to reveal. TESTING CONSEQUENCE: with the debug fallback on you get
      workers at "0,0" and NO pile - buy the route to "1,2" (via "1,0", 5 Logs, then "1,1" and "1,2"
      free) before expecting to see any of this.
    - AI: one think loop per worker. Since v1.8.0 the whole loop is Idle -> Walking -> Chopping -> Idle;
      a worker only ever works a node or waits for one. Targets are the nearest live, interactive,
      not-depleted node under the owner's Land THAT YIELDS ITS TARGET ITEM, claimed so two workers never
      walk to the same tree, and released with a cooldown when a worker gives up.
    - WHERE AN IDLE WORKER WAITS (v1.8.2): at the spot it LAST WORKED - Record.LastWorkPoint, stamped
      with its own root position on every swing. The node it just cleared is usually the first to
      regrow, so walking back to the hut spent a whole round trip to end up where it started.
        * The root position, not the node's pivot: it is where the worker STANDS to work, and standing
          inside a trunk is not a place to wait.
        * The hut is only the FALLBACK now - a fresh hire, or a worker pointed at a resource the island
          has none of. Both have nothing to do anywhere, so the hut is the right place for them.
        * Repointing a worker clears the spot: it belonged to the resource it was on.
        * An unreachable spot falls back to the hut AND forgets it, because WalkHome's last-resort
          PivotTo is a sane teleport for the hut and not for an arbitrary remembered point on ground
          that may have been replaced underneath it.
    - PATHFINDING (v1.4.2). Movement used to be straight Humanoid:MoveTo, which is what walked workers
      off the island: a plot is rarely a solid rectangle, and the usual route to the hut (0,0 + 1,0 +
      1,1 + 1,2) is an L whose direct hut-to-0,0 line cuts the corner across tiles the player does not
      own. MEASURED on that plot: 15% of the direct line has no ground under it, so a rig following it
      stepped into open air. Every move now follows PathfindingService waypoints (AgentCanJump FALSE -
      a jumping agent is allowed to path off a ledge, which is the bug). Same route measured: 20%
      longer, and 0 of its 16 waypoints are over open air.
        * An UNREACHABLE target is now distinguishable from a distant one, which is the thing straight
          lines could never express. Path failure = the node is cooled down for NodeCooldownSeconds and
          another tree is picked, instead of marching at it.
        * STUCK = NOT MOVING, NOT "NOT GETTING CLOSER" (v1.8.4). The stuck detector originally asked
          whether the worker had closed StuckProgressStuds of straight-line distance to the node since
          claiming it. That assumes routes run roughly at the goal, and RAMPS BREAK IT: the ramp on -1,2
          has its foot at the south end of the tile, so the route out of the hut on 1,2 starts by walking
          AWAY from everything on the upper terrace. Measured on the real path - first leg 29 studs, ending
          FARTHER out than it started (102.4 -> 105.2), and not beating its starting distance until 41
          studs in, ~3.5s at WalkSpeed 12, against a 3s allowance. It now measures DISPLACEMENT, so a
          worker on a legitimate detour passes and one wedged against geometry still fails.
          WHY IT LOOKED LIKE A RAMP BUG: with several ramps unlocked there is usually one near the
          straight line and the first leg closes distance, so it only ever bit on a one-ramp island.
          Every false positive also cooled the node for NodeCooldownSeconds, locking it away from EVERY
          worker, so one bad guess cost the whole crew.
          Moving but never arriving (a circling route) is now solely TargetTimeoutSeconds' job. Routes on
          this island top out at 143 studs, which was ~12s at the old WalkSpeed 12 against a 20s timeout.
          THE RECHECK THAT NOTE ASKED FOR CAME DUE IN v2.5.3, when level 1 dropped to WalkSpeed 8: the
          timeout is really a RANGE budget wearing a clock, bounding timeout x WalkSpeed studs of travel,
          so leaving it at 20 would have quietly cut reach from 240 studs to 160 and re-opened exactly the
          abandon-cool-retry loop above. Raised to 30 to hold the old 240 - holding reach STILL, not
          extending it. Confirmed after: rigs ranging 66-139 studs from the hut and idle time DOWN, not up.
        * WEDGING, and why it is a COLLISION fix and not a routing one (v1.8.5). Miners used to jam in the
          rock meshes: ChopStandOffset is 6 studs from a node's centre and a Rock1 is 6.6 studs wide, so two
          rocks close together leave a stand point in the gap between them that a rig cannot fit into.
          Confirmed by commanding a stalled worker 25 studs sideways and measuring 0.4 studs of movement in
          2s, with two Meshes/rocky parts overlapping its root. Pathfinding cannot see this at all - a
          navmesh has no notion of collision groups, and believes that gap is walkable.
          FIXED by a third collision group, WorkerPassableScenery (WorkerConfig.PassableScenery): every
          rock and tree, node and decoration, is non-collidable with WORKERS ONLY.
          Because the navmesh is unaffected, routes are still planned around trunks and boulders;
          passability only decides what happens when a rig ends up overlapping one anyway.
          MEMBERSHIP is matched three ways - any part under a ResourceNode_* tagged instance (covers every
          node, including types added later, with no hand-kept list), any part under a model named exactly
          Rock/Rock1/MossRock/DarkMossRock/MegaTree/Streetlamp, and any part whose name has one of the
          configured mesh PREFIXES (rocks, big trees, and since v1.8.6 Meshes/street_lamp and
          Meshes/stalactites3 as well).
          PREFIXES, NOT SUBSTRINGS, AND AS SPECIFIC AS THE ASSET NAMING ALLOWS. Adding a family here means
          checking what else shares the mesh name first: the lamp bulb is Meshes/cool9rr_Plane.001, and the
          obvious "Meshes/cool9rr" prefix would also have swept in Meshes/cool9rr_Plane.002, which is 22
          fence planks from an unrelated prop. Settled by distance - 15 of the 18 cool9rr_Plane.001 parts
          sit within 0.5 studs of a lamp, 3 sit 77 studs away - so the bulbs ride on the Streetlamp model
          name only, which costs nothing since a bulb sits atop a 10.8-stud post.
          APPLIED as one pass over the Land folder plus ONE DescendantAdded connection - a bought tile's
          parts replicate progressively and node models swap on regrow, so a one-shot sweep misses most of
          the scenery in practice.
          PLAYER COLLISION IS UNCHANGED and was proven so by A/B: the character walked at the same rock
          with it in the new group and forced back to Default, ending in the same place to 0.1 studs.
          Note while testing here: the player already walks OVER these rocks anyway, since Meshes/rocky at
          CollisionFidelity.Default gives a hull a humanoid steps onto - so the wedging was always workers
          being pinched BETWEEN two rocks rather than stopped by one.
        * Paths are rebuilt only when the destination has drifted DestinationMoveStuds and at most every
          RecomputeSeconds, because ComputeAsync yields and this runs per worker per 0.2s tick. MoveTo
          is re-issued the moment a waypoint is reached rather than on the RepathSeconds beat, or the
          worker stalls at every corner.
        * RecoverIfFallen catches what pathfinding cannot - a rig shoved off by physics, or one standing
          on a tile as it is replaced. More than FallRecoveryStuds below the hut point, and the worker is
          put back at the hut mid-fall (WITH ITS CARRY, when carrying was still a thing). IsRigHealthy is now the last line of defence
          rather than the first, and a fall costs a few seconds instead of a rig.
        * SMOOTHNESS (v1.4.3). The first pathfinding build stuttered badly, from three compounding
          causes, all worth knowing before touching this again:
            1. ReleaseTarget cleared the route, and the returning and full branches call ReleaseTarget on
               EVERY tick - so walking home recomputed a path 5 times a second. A route's lifetime
               belongs to its DESTINATION, so it is now cleared only where intent changes: acquiring a
               target, starting or finishing a trip home, or being recovered from a fall.
            2. The stand point was derived from the worker's live position each tick, so it ORBITED the
               trunk as the worker closed in, the destination never stopped drifting, and the route was
               rebuilt the whole way to every tree. It is now fixed once in AcquireTarget and held on
               the Record.
            3. Every waypoint is a MoveTo, and Humanoid:MoveTo DECELERATES on arrival. At the default
               4-stud spacing a 44-stud route is 12 waypoints - twelve brakes. WaypointSpacing =
               math.huge returns corner-only waypoints: same 44 studs, 3 waypoints, mean leg 22 studs.
               REVERSED IN v3.6.5, AND THE REVERSAL IS THE LESSON. This cause disappeared in v3.6.0
               when PathAgent replaced the per-waypoint follower with one that re-targets continuously
               and never waits for arrival - but the config chosen to accommodate it was left alone, so
               the game spent several versions tuned for a mechanism it no longer had. Spacing is back
               to 4 and measures better on every movement figure. A TUNING VALUE IS A PROPERTY OF THE
               MECHANISM THAT CONSUMES IT: replace the mechanism and every value chosen for it is
               suspect until re-measured.
          MEASURED after: mean speed 10.5 of a 12 WalkSpeed, and the distribution is bimodal - 88% of
          samples at full speed, the rest near zero at the ends of a leg, and ZERO samples in the 4-10
          band that constant braking would fill.
        * ONE OWNER FOR THE PLAYER'S COLLISION GROUP (v3.6.2). WorkerService tags player characters and
          nothing else may. GoldFarmerService used to tag them too, with the name spelt by hand -
          "PlayerCharacter" against WorkerConfig's "PlayerCharacters" - and since it starts second its
          tag won, so every player sat in a group the worker rule had never been written against and
          walked straight into the crew. The rule was right the whole time and pointed at an empty
          group. Any new rig type wanting an exclusion should ASK WorkerConfig for the name and leave
          the tagging alone.
        * COLLISION GROUPS (v1.4.3). Rigs walking the same route barged each other and the player off
          course. Worker parts go in the Workers group, player characters in PlayerCharacters, and both
          pairings are set non-collidable. CanCollide = false is NOT the alternative - a rig would drop
          through the island; the point of groups is staying solid against the WORLD while passing
          through other rigs and characters. Workers-vs-Default MUST stay collidable. Late-arriving
          character parts (the equipped axe) are caught by a DescendantAdded hook.
        * Set Pathfinding.Enabled = false to fall back to straight-line MoveTo.
        * ONE AGENT FOR BOTH RIG TYPES (v3.6.0): Shared.GAME.Workers.PathAgent. Workers and the golden
          farmer each had their own follower; there is now one, and it is the ONLY thing permitted to
          call Humanoid:MoveTo on a rig that has an agent. Anything else driving that humanoid fights
          the follower for it.
        * IT WEARS SimplePath's INTERFACE OVER A DIFFERENT ENGINE, and the reason is measured. The
          vendored library (Shared.GAME.Workers.SimplePath, V3N0M_Z, MIT) walks a route by issuing one
          MoveTo per waypoint and waiting on MoveToFinished - cause 3 above, in library form. Same 30s
          trace on the golden farmer, four ways:
            continuous follower                8 stops, 0.33 per walking second, trough 5.19 of 7
            SimplePath, 8-stud waypoints      18 stops, 0.71 per walking second, trough 3.43
            SimplePath, corner-only           14 stops, 0.53 per walking second, trough 2.97
            PathAgent, corner-only             8 stops, 0.30 per walking second, trough 4.27
          The 8 stops in the good rows ARE the real arrivals; the library's extra ones are the corners.
          So PathAgent keeps SimplePath's shape - Run/Stop/Status, Reached/WaypointReached/Blocked/
          Error, network ownership per route, a Visualize mode - and borrows its StatusType/ErrorType
          strings verbatim, while owning the movement. The library stays vendored and unmodified.
        * GoTo RETURNS FALSE FOR TWO UNRELATED REASONS and they must not be confused.
          ComputationError/TargetUnreachable mean no route exists; LimitReached only means it was asked
          again inside the rate-limit window, and the route already running is untouched. MoveAlongPath
          turns "unreachable" into a NodeCooldownSeconds ban on the tree, so treating a rate limit as a
          dead end would have workers abandoning trees they are standing beside. Ask
          PathAgent.IsUnreachable, never the boolean.
        * The look-ahead radius is clamped IN CODE to half the waypoint spacing and never above 6, and
          MoveTo's own 8 second give-up is defeated by re-issuing the current order every
          ReissueSeconds - a corner-to-corner leg can outlast it at walking pace.
        * A WORKER DROPS ITS ROUTE THE MOMENT IT STARTS CHOPPING. The agent walks on its own Heartbeat
          connection, so a route left running keeps issuing MoveTo, and MoveTo steers the rig's FACING -
          which would fight FaceTarget for as long as the node took to fell.
        * SET NETWORK OWNERSHIP AFTER EQUIPPING, NOT BEFORE (v3.5.0). Equipping a Tool welds its Handle
          in and re-forms the assembly, and a re-formed assembly reverts to automatic ownership - so the
          farmer's SetNetworkOwner(nil) at spawn was undone by the bucket a few lines later, and the
          nearest client simulated him while the server drove him. PathAgent re-pins on every route,
          which covers everything after the first one.
        * NEAREST-ONLY TARGET PICKING NEEDS A COOLDOWN (v3.6.0). GoldFarmerService.FindTree returns the
          nearest eligible tree and nothing else, and WalkTo retried a refused destination for its full
          25s timeout - so once the nearest non-gold tree was unreachable the farmer stood at the well
          playing the walk animation for ever. Measured in that state: 6 eligible trees, the nearest
          NoPath at STOCK pathfinding parameters, 3 of the other 5 perfectly reachable, 0 studs moved in
          50s. A refused tree is now cooled for UnreachableCooldownSeconds and WalkTo gives up after
          UnreachableAttempts refusals. Any "nearest match" search that can be refused wants this.
        * THE SHORTCUT PASS, ON SINCE v3.6.3 (added off in v3.6.1). PathAgent string-pulls redundant
          waypoints out of a route Roblox has already returned. Config default now -
          WorkerConfig.Pathfinding.Shortcut and GoldFarmerConfig.Shortcut - with the PathAgentShortcut
          workspace attribute still overriding for a mid-session flip. On the tile 1,5 route it gives
          213 -> 163 studs, 12 waypoints -> 8, against the 159 the uphill direction manages without
          ever detouring.
          IT WAS HELD BACK BECAUSE THE FIRST VERSION PUT A RIG IN THE SEA. 90s with it on: 7 samples below
          y=-40 and a rig at y=-471; the control, shortcut off, never left the island. The downward
          probe accepted ANY solid hit as ground, so a tree CANOPY read as floor - and the
          sample-to-sample step check cannot catch that, because a canopy is continuous across its own
          width. Closed by also requiring the ground to track the straight line between the two
          waypoints (a canopy reads above it, a void below) and the surface normal to be walkable.
          Re-tested clean over 120s. Cutting a corner is still exactly the failure pathfinding was
          added to prevent in 1.4.2, so if rigs ever start leaving the island again this is the first
          thing to switch off - one config line, and the route falls back to whatever Roblox returns.
        * AGENTRADIUS IS 2 AND SHOULD STAY THERE (v3.6.4). It is the single biggest lever on route
          length on this island, because a wider agent makes the navmesh refuse the gaps between tiles
          and around scenery. Over 114 fixed tile pairs: radius 2 walks 8822 studs, 2.5 walks 10053,
          3 walks 11079 - with IDENTICAL reachability, so the extra width buys nothing but distance.
          Below 2 recovers only 2% and eats the clearance that stops a rig wedging (an R15 body is
          about 2 studs across). Two matched soaks found tighter also wedges slightly LESS - 7.3% at
          radius 2 against 8.2% at 2.5 - so the usual worry does not apply here.
          It had drifted to 2.5 at some point; if route lengths ever jump again, check this first.
        * DETOURS BETWEEN LEVELS ARE PARTLY REAL (investigated
          v3.6.0). Routes run 1.9x the straight line even at radius 2, and the levels connect only
          through ramps, so a lot of that length is unavoidable. What is NOT unavoidable is the
          asymmetry - the pathfinder choosing a worse branch in one direction than the other - and that
          is what the trim in PathAgent removes. Tile 1,5 finished at 159 studs, exactly its uphill
          figure, from 213.
          THE TWO FIXES COVER DIFFERENT FAILURES. On tile 1,5 the radius change did nothing and the
          trim did everything; on the island's worst route (-1,3 to 0,2, 5.92x) the trim saves 3% and
          the radius change is what helps. Neither alone is "the" fix for detours.
      VERIFIED: 2 workers over 60s crossing the L each way - zero rigs lost (2 distinct rig instances
      for the whole run), lowest Y reached -11.8 against a fall threshold of -27.6, storage climbing
      24 -> 79 throughout.
    - STATE OWNERSHIP: everything mutable lives on the per-worker record. Timber 2's worker module
      keeps its update locks and debounces at module scope, silently shared by every player on the
      server; that is the one part of its design deliberately NOT carried over.
    - RIGS: cloned from Assets.GAME.Workers.<the type's RigAsset> into workspace.GAME.Plots.<Player>
      .Workers - never into a Land tile, which is static authored geometry that gets anchored and
      serialized. Network ownership is forced to the server. Idle/Walk come from the rig's own
      Animations folder, and the tool is welded through Shared.GAME.Resources.ToolAttachUtils - the
      Model-tool grip math lifted out of ResourceNodeService so the player and the workers grip a tool
      through one implementation.
        * A tool is attached ONLY IF the rig does not already carry one. Miner ships a Pickaxe and
          FarmWorker a Watering Can as authored children; the base Worker rig ships none. Attaching
          regardless would put two tools in one pair of hands.
        * SWINGS CAN BE A LIST. ResourceNodeCatalog.ToolAnimations declares either a single Swing or a
          list of Swings played in turn - the pickaxe arcs right, then left. Reading only .Swing left a
          miner mining in silence. BuildTracks loads every swing and PlaySwing rotates through them,
          with the index on the RECORD; ToolAnimator keeps its equivalent at module scope, which on the
          server would have every worker sharing one counter.
    - LOCOMOTION (v1.2.1): a worker counts as moving by its own HORIZONTAL SPEED, never by
      Humanoid.MoveDirection - that reads 0 for an NPC walked by MoveTo even at full WalkSpeed, which
      is what left the first build sliding around in its idle pose. Walk playback is scaled by
      Speed / WorkerConfig.WalkAnimationBaseSpeed so upgraded workers step faster, both locomotion
      tracks are forced Looped, and the whole check runs on Heartbeat rather than the think tick so a
      walk never starts with a visible slide.
    - ATTRIBUTES (client-readable channel, no remote): WorkerOwner, WorkerIndex, WorkerLevel,
      WorkerType, WorkerTarget, and WorkerState - one of "Idle" / "Walking" / "Chopping". The carry and
      storage attributes (WorkerCarried, WorkerCarryCapacity, WorkerStored, WorkerCapacity,
      WorkerHutPoint) went with the hut in v1.8.0.
    - WORKER TYPES (v1.7.0): WorkerConfig.Types is the single source - id, title, rig asset, tool,
      card icon, per-type MaxWorkers/HireCosts, and the list of resources the type may be pointed at.
      The roster's sections, the configure panel's options and the server's own validation all read it,
      so they cannot drift. Adding a type is a config entry, not a code branch.
        * TARGETS NAME AN ITEM, NOT A NODE. WorkerUtils.GetTargetNodes derives which nodes yield an
          item from ResourceNodeCatalog (Material matches AND the node is Interactive), so "Logs" means
          Tree + Palm and a third wood node would be picked up with no edit. BuildNodeList buckets the
          plot's nodes BY MATERIAL, and AcquireTarget only ever walks its own bucket - which is both
          the filter and less work than the old flat scan.
        * An empty bucket is a normal answer and reads as "nothing to do": the worker parks at the hut.
          Verified by pointing a lumberjack at a target with no nodes on the island - 27 of 28 samples
          Idle, zero Chopping - while its neighbour on Logs kept working.
        * Available = false renders the section locked and REFUSES the hire server-side. The greying
          out is the readable half; an unavailable type is rejected either way.
        * LUMBERJACK AND MINER ARE BOTH LIVE (Miner switched on v1.8.0). Everything the miner was
          waiting on landed in 1.6.2-1.6.7: Rock carries Interaction = "Mine", the rocks are tagged,
          ResourceNodeAssets.Stone.Rock has its DestroyedStates, and the Pickaxe has its idle and two
          alternating swings. Flipping Available is the LAST step of making a type real, not the first -
          the node work comes first, and here it already had.
        * A TARGET CAN BE UNLOCK GATED with RequiresUnlock, checked through the shared
          WorkerUtils.TargetRequiresUnlock against the player's MaterialsUnlocked. The panel HIDES a
          locked option rather than greying it, and the server refuses it independently - the hiding is
          only the readable half. Gated today: the Lumberjack's Bamboo and Mushroom, the Miner's Iron
          and Diamond (both miner entries as of 3.6.89; the two lists had drifted apart for no reason).
        * WHY HIDE RATHER THAN SHOW THE PROGRESSION. Iron needs a level 2 pickaxe and Diamond has no
          Interaction and nothing tagged for it at all, so a miner pointed at either parks at the hut
          doing nothing - which reads as a broken worker, not as a locked feature. Diamond also has no
          ItemCatalog image, so the option rendered as a blank square. Both reappear on their own the
          day the material is obtainable, because the gate is the player's own unlock list.
        * MUSHROOM IS A LUMBERJACK TARGET (3.6.89). Its category tool is the Axe, so the rig, the swing
          and the brain are unchanged, and GetTargetNodes resolves it to Mushroom + Mushroom2 +
          Mushroom3 the way "Logs" resolves to Tree + Palm.
        * A FORAGER type existed briefly in v1.7.0 and was removed: there is no forager in this game,
          and it was invented rather than asked for.
        * WATCH THE RIG NAMES. Assets.GAME.Workers.Minor was renamed to Miner between v1.7.0 and
          v1.8.0, which silently broke RigAsset - SpawnWorker warns and returns nil rather than
          spawning, so a renamed rig fails quietly until someone tries to hire that type.
    - DATA: "WorkerData" profile key = { Workers = { { Type, Target, Level } }, Count, Level,
      HutGranted }, replicated + force-synced. Workers is the roster in order and is the source of
      truth; Count is still WRITTEN on every normalize (always #Workers) so older readers keep working.
      The top-level Level is DERIVED - the highest level any one worker has reached - and nothing should
      write it. Rigs are rebuilt from Workers when the plot loads and nothing accrues offline (same rule
      as ProducerService). There is nothing stored: a worker's yield reaches the inventory on the swing.
      WorkerUtils.NormalizeWorkerData scrubs it defensively on every read, since it is player property
      living outside the inventory: an unknown type is dropped, an illegal target is defaulted, and a
      type over its cap is trimmed.
        * MIGRATION: a profile saved before v1.7.0 has only Count. Those workers are expanded into
          records of the default type at its default target, so an existing crew comes back as
          lumberjacks rather than vanishing.
      Caps are PER TYPE (MaxWorkers 5, MaxLevel 5), so a full set of lumberjacks does not block hiring
      a miner. LEVEL IS STILL CREW-WIDE - one level applies to ALL of a player's workers and raises
      carry and storage with it. Per-worker levels would be another WorkerData shape change.
    - NOT ProducerService: its Manual-claim producers are the same SHAPE (accumulate to a Capacity,
      claim through a remote) but they are time-cycle driven and single-reward, while this is
      event-driven and multi-material.
    - LOST RIGS (v1.3.0): a worker walks in straight lines with no pathfinding, so it can walk off the
      island. Its Humanoid then dies, the joints break and the parts fall out of the world, leaving a
      Model that still exists with no Head and no root. Such a record used to stay "Alive" forever,
      holding a worker slot and doing nothing. IsRigHealthy now retires it - checked before the parts
      are destroyed - and the reconcile pass puts a fresh rig at the hut; DestroyWorker banks its load
      first, so falling in the sea costs time, not materials.
    - TEMP: WorkerConfig.FreeHiring = true skips the Cash costs, mirroring
      PlotExpansionConfig.FreePlotUnlocks. The costs in HireCosts/UpgradeCosts stay authoritative and
      are charged the moment it is set false. The hut's free worker fills slot 1, so HireCosts[1] (250)
      is never charged for a granted type and the first hire you pay for is HireCosts[2].
      The old DebugStartingWorkers / DebugHutFallbackCoords flags are GONE (v1.7.0) - the free hut
      worker is what they were faking. Consequence for testing: Studio has no DataStore access here, so
      every play session starts owning only "0,0" and the route to "1,2" must be bought with Logs
      before any worker exists. Enabling Game Settings -> Security -> Studio Access to API Services
      removes that permanently.
    - THE ROSTER MENU (Client.GAME.Workers.WorkerMenuController), opened by standing on the hut tile's
      own Visual pad - separate from the Collect pad, so browsing never competes with collecting.
      One section per type, a card per worker owned (LABELLED with its slot in that section, 1..Max, and
      ADDRESSED by its global roster index, which is what SetWorkerTarget takes - v3.8.65; the two are
      different numbers and the card used to show the second, so a player owning two types read
      "#1 #2 #3 #4 #9" and saw their first miner called #5), a hire slot for each remaining one, and locked types rendered from
      the same authored HireCardTemplate with the "+" hidden, the label set to Menu.LockedLabel and the
      tile dimmed - no separate lock badge to author.
        * STATE COMES FROM THE PROFILE, NOT A REMOTE. WorkerData is a replicated key, so the menu reads
          PlayerDataClient.Get("WorkerData") and rebuilds on BindToUpdate. There is no "get state"
          remote and no local copy of what the player owns.
        * READ IT MERGED, NEVER REPLACED. A replicated WorkerData update does not always carry the
          whole table - a deposit can land as a payload holding only Stored - and normalizing that
          would read as "this player owns no workers" and wipe the roster on the next log banked. A
          payload that says nothing about the roster is no news about the roster. The first read is
          safe either way: the proxy's cache is empty at join, so it fetches the complete value.
        * THREE BUGS FIXED IN v1.7.0, all of which had made the menu decorative:
          BuildRoster looked up Menu.ScrollingFrame when the path is Menu.Inner.ScrollingFrame, so Hold
          resolved nil and the function returned early EVERY time - what you saw was the placeholder
          authored into StarterGui, never generated output. OpenConfigure called LayoutSections, which
          is declared below it, so the call compiled as a global read and was nil at runtime. And the
          worker count only ever moved on a successful hire, so workers you already owned were
          invisible on join.
    - STUDIO SETUP RECOMMENDED: a part named WorkerConfig.HutSpawnPartName ("WorkerSpawn") authored
      at the hut door inside Assets.GAME.Plot."1,2". Without it the fallback ring-tests points around
      the tile centre and accepts only hits within WorkerConfig.OpenGroundRise of the tile floor -
      the same "structures are not ground" rule the buy pads use, and the reason workers no longer
      spawn on the hut roof.
    - RIGS ARE PER TYPE: cloned from Assets.GAME.Workers.<type's RigAsset>. A tool is attached from
      Assets.GAME.Tools ONLY when the rig does not already carry one - Minor ships a Pickaxe and
      FarmWorker a Watering Can as authored children, while the base Worker rig ships none. Attaching
      regardless would put two tools in one pair of hands.
    - Code: Server.GAME.Workers.WorkerService / Shared.GAME.Workers.WorkerUtils /
      Shared.GAME.Resources.ToolAttachUtils / Shared.CONFIG.World.WorkerConfig /
      Client.GAME.Workers.WorkerMenuController + WorkerHutController.
      Remotes: Communication.GAME.Workers.HireWorker (TypeId?) + UpgradeWorker + SetWorkerTarget
      (RemoteFunctions) and Collected (RemoteEvent).
    - NOT built: mining and foraging workers (their NODES do not exist - see WORKER TYPES above),
      per-worker levels, firing or selling a worker, offline production, and the four unused rigs
      (Fisherman / Fireman / WellWorker / ScubaDiver).
    - CONFIGURE PANEL COMMIT MODEL (v3.2.5 - APPLY ON CLICK). Picking a resource tile writes to the
      server immediately. There is no confirmation step: the click IS the confirmation.
      DONE and BACK are NAVIGATION ONLY - neither writes. BACK is NOT an undo; by the time it is
      reachable the pick is already committed. Walking off the hut pad keeps the pick too.
      ConfigurePending is an OPTIMISTIC ECHO of what was just sent, not a pending choice: it moves the
      tick on the frame you click and is dropped once WorkerList catches up, or on a refusal so the
      tick snaps back to what the server really has. Re-clicking the current target is a no-op.
      THIS REVERSED v3.2.2, WHICH HAD REVERSED THE ORIGINAL. Do not "fix" it back without asking - the
      apply-on-click behaviour is what was asked for, twice. The history, so the trade is visible:
        original  - apply on click; DONE decorative, BACK had to write the old target BACK as an undo,
                    and walking away silently kept an unconfirmed target.
        v3.2.2    - pending until DONE; every other exit discarded identically because nothing was sent.
        v3.2.5    - apply on click again, but WITHOUT the old undo machinery: BACK and walking away
                    simply keep the pick, so there is no exit that behaves differently from the others.
      The accepted cost: with no confirm step you cannot browse the panel without changing anything, so
      a mis-tap is a real change. That was judged worth it for the picking feeling immediate.
    - WHERE EACH EXIT GOES (v3.2.4). DONE closes the WHOLE menu; BACK steps back to the roster. Both
      run through ClosePanel(ReturnToRoster) so the teardown of ConfigureIndex / ConfigurePending lives
      in ONE place and a pick cannot leak into the next open. The roster is not rebuilt on the DONE
      path because OpenMenu rebuilds it on every open.
    - THE PROXIMITY LOOP OWNS MENU VISIBILITY, AND IT WILL UNDO YOUR CLOSE. The Heartbeat check calls
      OpenMenu() every CHECK_INTERVAL for as long as the player stands on the hut pad. Any close that
      is not told apart from "you are not standing here" is therefore reopened within a tick. DONE and
      the X set SuppressReopen, which only stepping off the pad clears; walking up still opens the menu.
      This is the general trap: when a proximity check drives a UI open, a BUTTON that closes that UI
      needs state the proximity check can see, or the button silently does nothing.

  ------------------------------------------------------------------------------------------------
  14i. /reset-data DEVELOPER COMMAND  [CONFIRMED - implemented v1.8.8]
  ------------------------------------------------------------------------------------------------
    Wipes the caller's profile back to PlayerDataTemplate.Template and rebuilds their island and
    workers IN PLACE. No kick, no disconnect, no rejoin - the player never leaves the server.
      - WHY NOT A REAL REJOIN: TeleportService is blocked in Studio playtests, which is the one place
        this command is actually for. So instead the server runs the same teardown + load path a
        genuine rejoin runs, on a player who is still sitting in it.
      - SCOPE: the ENTIRE profile. The wipe loops over PlayerDataTemplate.Template rather than a
        hand-written key list, so a key added to the template later is reset by this without anyone
        remembering to come back here. That includes Settings, AchievementData, TotalPlaytime and
        RobuxSpent - which is precisely why it is gated.
      - BUT WIPING THE SAVE DOES NOT STOP ANYTHING ALREADY RUNNING (v2.5.2). This is the trap this
        command keeps falling into, and it will keep happening: any service holding per-player state in
        MODULE scope carries straight on through a reset, because none of it is in the profile. Every
        such service needs an explicit UnloadPlayer in step 2. Two were missed:
          * PROCESSORS. ProcessingService.Queues has a live RunQueue loop behind it, so the machine
            kept converting through the reset and paid the OLD queue's output into the BRAND NEW
            profile. Measured: a reset with 22 logs queued ran on for 10.3 seconds and left the player
            holding 21 Planks with every other material at zero. Its UnloadPlayer also bumps a
            generation counter, checked after RunQueue's wait and before anything is granted, so a
            loop already mid-wait retires instead of paying out once more.
          * SPAWNED ITEMS. Bombs and lucky blocks parent to the PLOT FOLDER, beside Land rather than
            inside it, so KeepIsland's "empty Land" walks straight past them. A LuckyBlock sat under
            the plot before AND after a reset while the island collapsed six tiles to one, left hanging
            over the hole where its tile had been. They are DESTROYED, not detonated: the existing
            cleanup paths are the blast and the pop and both pay a reward first, which here would land
            in the profile just wiped.
          * POWERS (v3.5.0). PowerService.Active is module-scope, so a power granted before a reset
            kept running after it. This was once left alone on the grounds that it expires by itself -
            which is true and still misses the point: a freshly reset player spent the remainder of a
            Frenzy felling their brand new island in one hit, aura on and HUD counting. Now
            PowerService.UnloadPlayer, in step 2 with the rest. It pushes 0 seconds per power, which
            is the same message a natural expiry sends, so the client tears down its own timer entry,
            blades and worn VFX off that alone rather than needing a second path.
          * ACHIEVEMENTS (v3.7.6). The same trap AGAIN, and the worst version of it: AchievementManager
            caches progress for as long as a player is in the server and drops it only on
            PlayerRemoving, which a reset is not - so the wipe cleared the saved key and the manager's
            2s batched save WROTE EVERY ACHIEVEMENT BACK. Measured: TreesFelled 507 before a reset,
            508 a minute after, with RocksMined and Playtime restored alongside it.
            The manager is RIVET and exposed only Advance(), so this needed an approved framework
            edit - RIVET v1.13.18 added AchievementManager.UnloadPlayer plus a self-heal on its save
            path. GAME calls it through the Server.GAME.Progression.Achievements shim, never the
            manager directly (the manager does remote lookups, a player loop and a timer at module
            scope, which is why that shim exists at all).
            NOTE IT IS IN STEP 5b, NOT STEP 2 - see the mirrored-state rule below.
        SWEPT for others: ResourceNodeService holds only a per-node hit debounce and EquippedTool, and
        EquippedTool is already cleared on CharacterAdded, which a reset triggers. Nothing to do there.
      - AND WIPING THE SAVE DOES NOT UPDATE ANYTHING THAT MIRRORED IT (v3.1.9). The same trap one layer
        up, and the one to check whenever a value lives in two places.
        WHICH STEP A FIX BELONGS IN IS DECIDED BY THIS SPLIT, and getting it wrong is silent:
        RUNTIME state is torn down in step 2, BEFORE the wipe. MIRRORED or CACHED state is refreshed in
        step 5, AFTER it. The achievement cache is both, and belongs in step 5b - clearing it also
        pushes fresh state to the client, which RE-READS the profile, so running it in step 2 would
        read the not-yet-wiped profile and cache the old numbers straight back. TOOL LEVELS are stored in the
        profile but PUBLISHED onto the Player as attributes, because ResourceNodeService gates a chop
        on the attribute rather than requiring ToolUpgradeService (see 14d - the pcall'd require there
        failed silently and blocked bamboo on a correct save). ToolUpgradeService.Publish was only ever
        reached on JOIN and on a successful upgrade, so a reset wiped AxeLevel to 1 in the profile while
        the attribute went on reading 2 - and a freshly reset player kept chopping bamboo with a level 1
        axe. Step 5 now calls ToolUpgradeService.PublishAll.
        The rule, stated once: RUNTIME state needs a teardown, MIRRORED state needs a re-publish.
        Player attributes written from a profile are the whole set to watch - PlotLoaded (owned by
        Plot Unload/Load) and the tool levels are currently the only ones.
      - AND A THIRD FORM (v3.7.9): state the profile is meant to CARRY, but that only a SERVICE ever
        seeds, has to be RE-SEEDED. The wipe writes the template value, and if the template's value is
        empty then the wipe is a deletion.
          * PRODUCERS. GameInventoryState's template value carries an empty Producers table, so a reset
            deletes every producer a player has. BeeHiveProducer is seeded in exactly one place -
            BeeHiveService's PlayerAdded handler - and a reset is not a join, so nothing put it back.
            ProducerService.StepPlayer then ticked an empty table forever, and the hive panel sat on
            BuildState's profile-still-loading fallback: an empty bar reading a static 3:00, never
            filling, never claimable, for the rest of the session.
            THIS WAS REPORTED AS "/expand-island breaks the honey bar" AND THE COMMAND WAS INNOCENT.
            A reset drops you to one tile, and expanding is how you reach 2,6 again - so the hive is
            always first SEEN after the command, already broken. Measured the command clean: 55 tiles
            granted at once with the hive live and the bar never missed a push. When a bug's trigger
            and its cause are two different commands, the reset is the one to suspect.
            Fixed in two places: step 5c re-seeds via BeeHiveService.LoadPlayer, and BeeHiveService
            re-seeds lazily whenever the hive is unlocked and its producer state reads nil - so a
            future wipe path, or a join-time seed that lost a race with a slow profile, heals itself.
          * A NEW PRODUCER OWNER BELONGS IN STEP 5c. DefaultUnlockedProducers is empty, so
            ProducerService seeds nothing on its own and every producer is some service's job.
      - AND A FOURTH FORM (v3.7.12): state held ONLY in session memory, on BOTH SIDES of the wire,
        has to be cleared on both. There is no profile key to wipe, so step 3 cannot help and the
        stale copy simply survives the reset.
          * THE MEGA TREE. Its hit count is deliberately session-only - a half-chopped tree is whole
            again when you rejoin - and only the KILL persists, via MegaTreeRespawnAt. The reset wiped
            that key, so IsDown said false and PlotService rebuilt a WHOLE tree, while
            Progress[Player][Biome].Dead sat untouched in server memory and OnRequestHit returned on
            the first line of every swing. The tree stood there and could not be broken.
          * FIXING ONE SIDE WOULD HAVE LOOKED LIKE NO FIX AT ALL. MegaTreeController keeps its own
            Known table and GetTreeInRange skips any tree already at full hits, so the client was not
            even sending the swing. Any "is it done yet" cache the CLIENT keeps needs the same thought.
          * MegaTreeService.ResetPlayer is the step 2 entry: forgets the count and tells the client.
            ResetPlayer rather than UnloadPlayer because a leave and a reset need the same forget, but
            only a reset has anyone left to tell. It reuses the existing Respawned remote with a Silent
            flag rather than adding one - "this biome's tree is whole again" is exactly what a reset
            means to the client, and Silent keeps the regrow animation, sound and dirt burst from
            playing over an island being torn down.
          * OnRespawned now clears Known ABOVE its `if not Tree then return end`, not below. Below was
            fine for a real regrow, where the tree always exists, but during a reset the island is
            mid-rebuild and the Mega Tree tile is not even owned, so the clear never ran.
      - ACCESS: ResetDataConfig.Enabled, then RunService:IsStudio() (when StudioAlwaysAllowed) or a
        UserId in AllowedUserIds. CHECKED SERVER-SIDE ONLY. The client controller forwards the chat
        command and decides nothing, so firing the remote by hand gets the same answer as typing it.
      - ORDER OF OPERATIONS IS THE WHOLE TRICK. Teardown BEFORE the wipe, wipe BEFORE the rebuild:
          1. character destroyed first, so nothing is left simulating over the hole where the island
             is about to be
          2. WorkerService.UnloadPlayer, PlotService.UnloadPlayer(Player, KeepIsland = true),
             ProcessingService.UnloadPlayer, ItemSpawnService.UnloadPlayer, PowerService.UnloadPlayer,
             MegaTreeService.ResetPlayer (ResetPlayer, not Unload - see the fourth form above)
          3. every template key written back through GameStore.Set
          4. GameStore.Sync per replicated key - Set alone replicates as a DIFF patch, and "every
             field deleted" is the patch worth not relying on; Sync sends the value entire
          5. ToolUpgradeService.PublishAll - re-mirrors every tool level from the freshly wiped profile
             onto the Player, since step 3 only touched the profile and nothing else tells the
             attributes a level changed
          5b. Achievements.UnloadPlayer - drops the cached progress the wipe would otherwise be
             overwritten by. After the wipe, never with the step 2 teardowns: it re-reads the profile
          5c. BeeHiveService.LoadPlayer - re-seeds the producers the wipe deleted. Required lazily
             inside the reset, like the Achievements shim, so this service's load does not wait on the
             inventory stack
          6. PlotService.LoadPlayer - GetUnlockedPlots self-heals an empty PlotsUnlocked back to
             StartingPlots, so the wiped save yields a clean "0,0" island with no special-casing
          7. WorkerService.LoadPlayer, then Player:LoadCharacter()
        Wiping FIRST does not work: PlotService caches the unlocked list in SessionUnlockedPlots and
        reads it in preference to the save, and only its teardown clears that cache - so the reset
        would clear the profile and then rebuild the old island straight back out of memory.
      - KeepIsland IS NOT OPTIONAL HERE. See 14b: the client resolves LandFolder once and holds it, so
        a reset that destroys the Plot folder leaves client-side readers pointing at a dead instance.
        The visible symptom was buy pads that never came back.
      - PlotsUnlocked reads ["0,0"] after a reset, not the template's []. That is correct and is what a
        genuine first join produces - the wipe sets [], the rebuild self-heals it.
      - KNOWN LIMITATION: RIVET's in-memory per-player caches (AchievementManager,
        DailyChallengeManager, PurchaseManager) are NOT re-initialised. Their saved keys are wiped
        correctly; the managers re-read on next interaction or next real join. Fixing it needs RIVET
        edits, which are out of bounds without approval.
      - Code: Server.GAME.Debug.ResetDataService / Client.GAME.Debug.ResetDataController /
        Shared.CONFIG.Data.ResetDataConfig.
        Remote: Communication.GAME.Debug.ResetData (RemoteEvent).
        Command instance: TextChatService.ResetDataCommand (TextChatCommand) - AUTHORED, not built at
        runtime. Aliases must be kept in step with ResetDataConfig by hand.

  ------------------------------------------------------------------------------------------------
  14j. /spawn-powerups DEVELOPER COMMAND  [CONFIRMED - implemented v2.5.4]
  ------------------------------------------------------------------------------------------------
    Puts ONE OF EVERY item in ItemSpawnConfig.Items on the caller's island immediately - today a Bomb
    and a LuckyBlock. Aliases /spawn-powerups and /powerups.
      - WHY: the natural roll is one 12% chance every 45 seconds and picks a single kind at a time, so
        testing a specific powerup meant waiting several minutes for the right coin flip or editing the
        weights and remembering to put them back.
      - OPTIONAL ARGUMENT names one item: "/powerups bomb". Matched case-insensitively against the
        catalog keys, so the player does not have to know the key is "LuckyBlock" and not "luckyblock".
        A name that matches NOTHING is refused with a toast rather than falling back to spawning
        everything - a typo should say so, not quietly hand over a bomb nobody asked for.
      - IT OWNS NO SPAWNING. Everything goes out through ItemSpawnService.SpawnNamed, so a commanded
        item IS a rolled one: same scaling, seating, hit-count roll, tag, despawn timer and ActiveItems
        bookkeeping. That last one matters - it is what lets /reset-data's teardown (14i) clean up
        commanded items too, which was confirmed rather than assumed.
      - THE ACTIVE CAP IS DELIBERATELY SKIPPED. MaxActivePerPlayer (1) exists to stop the island
        filling up on its own; a developer asking for one of everything is not that. The natural roll
        still checks it, so it simply adds nothing more while commanded items are out - the bypass is
        one-directional and self-correcting.
      - SPACING. FindSpawnPoint already holds a spawn 8-20 studs from a resource node but has no memory
        BETWEEN calls, which is fine for a roll placing one item and not for a command placing several -
        the bomb and the lucky block could seat on the same square metre. It now takes an optional list
        of points already used this run. A PREFERENCE only, with an unspaced retry behind it, so a
        crowded island still gets its item; same ladder shape as the worker separation in 14h.
      - "Nothing placed" is a real outcome, not an error: a one-tile island with no trees has no point
        satisfying "near a node but not inside one". Reported by toast so it does not read as the
        command being broken.
      - ACCESS: same shape as /reset-data - Enabled, then IsStudio (when StudioAlwaysAllowed) or a
        UserId in AllowedUserIds, CHECKED SERVER-SIDE ONLY. Its own config rather than sharing
        ResetDataConfig, so one command can be opened up or shut off without dragging the other with
        it. Gated despite being far tamer than a wipe, because a player who can conjure bombs on demand
        can farm the blast payout at will. Every accepted spawn is printed server-side.
      - Code: Server.GAME.Debug.SpawnPowerupsService / Client.GAME.Debug.SpawnPowerupsController /
        Shared.CONFIG.Data.SpawnPowerupsConfig (filed beside ResetDataConfig because what groups those
        two is that they are DEVELOPER COMMANDS, not that either is about saved data).
        Remote: Communication.GAME.Debug.SpawnPowerups (RemoteEvent).
        Command instance: TextChatService.SpawnPowerupsCommand (TextChatCommand) - AUTHORED, not built
        at runtime. Aliases must be kept in step with SpawnPowerupsConfig by hand.

    /show-paths  (alias /paths)  [CONFIRMED - v3.6.1]
      - Draws every rig's live route: waypoint balls, the legs between them, one stable colour per rig
        derived from its NAME rather than assigned in order (assignment order changes as rigs respawn),
        destination always green. Bare command toggles; "on" and "off" force a state.
      - IT FLIPS ONE WORKSPACE ATTRIBUTE, PathAgentVisualize, which PathAgent reads when it draws. No
        per-service wiring, every agent picks the change up on its next route (a second or two, no
        restart), and any future rig using PathAgent is covered for free.
      - Turning it OFF destroys the drawings folder. Without that the last route each rig happened to
        draw hangs over the island for ever.
      - Forced off on server start, and cleared in the EDIT datamodel too - an attribute set in Edit is
        SAVED into the place, and a live server coming up covered in neon would be baffling.
      - Tamest of the three commands (it changes nothing, only draws) and gated the same way anyway,
        because a few hundred neon parts is a way to make someone else's client miserable.
      - Code: Server.GAME.Debug.ShowPathsService / Client.GAME.Debug.ShowPathsController /
        Shared.CONFIG.Data.ShowPathsConfig.
        Remote: Communication.GAME.Debug.ShowPaths (RemoteEvent).
        Command instance: TextChatService.ShowPathsCommand (TextChatCommand) - AUTHORED. Aliases must
        be kept in step with ShowPathsConfig by hand.

    /danger-zone-debug  (alias /zones)  [CONFIRMED - v3.6.11]
      - Shows every danger zone in the world at 0.5 transparency, in red neon, and hides them again.
        Bare command toggles; "on" and "off" force a state. The toast carries the COUNT, because
        "found none" and "they are all invisible again" look identical without it.
      - A DANGER ZONE IS AN INVISIBLE VOLUME THE PATHFINDER AVOIDS: an anchored, non-collidable Part
        with a PathfindingModifier labelled DangerZone, authored into the plot templates under
        Assets.GAME.Plot.<coords> and cloned into the world with the tile. WorkerConfig.Pathfinding
        .Costs and GoldFarmerConfig.Costs price that label at math.huge. Eight on the authored island.
      - FOUND BY LABEL, NOT BY NAME. The part is called DangerZone and its modifier DangerModifier
        today, but the LABEL is what actually makes a volume dangerous - it is the key those Costs
        tables use. A zone renamed in Studio still shows; a part called DangerZone with no modifier
        correctly does not.
      - IT REVEALS THE REAL PARTS rather than drawing copies, which is the opposite of /show-paths and
        for the opposite reason: a route has nothing to reveal and must be drawn, while a zone already
        IS the volume the pathfinder reads. A copy would have to track its original and would drift the
        moment a tile moved.
      - WHICH MAKES PUTTING IT BACK THE WHOLE JOB. Each shown part carries its original Transparency,
        Color and Material in a DangerZoneDebugSaved attribute until it is hidden - so it is restored to
        what it was AUTHORED as rather than to a guess, and a zone shown twice cannot save the debug
        look as its own original. The attribute lives on the part rather than in a module table so it
        survives a reparent. Hiding sweeps by that attribute rather than by the modifier, so a zone
        whose modifier was removed while visible is still put back.
      - A tile bought WHILE zones are shown reveals its own, through a DescendantAdded watcher that
        only exists while the command is on. Deferred by a frame: a tile is cloned in whole and the
        modifier can arrive before its part is parented.
      - Forced off on server start, which also sweeps up anything a session left saved.
      - ACCESS: same shape and same list as the other three, checked SERVER-SIDE ONLY, own config so it
        can be opened up or shut off alone. Server-side rather than a local-only overlay so two people
        debugging the same island see the same thing.
      - Code: Server.GAME.Debug.DangerZoneDebugService / Client.GAME.Debug.DangerZoneDebugController /
        Shared.CONFIG.Data.DangerZoneDebugConfig.
        Remote: Communication.GAME.Debug.DangerZoneDebug (RemoteEvent).
        Command instance: TextChatService.DangerZoneDebugCommand (TextChatCommand) - AUTHORED. Aliases
        must be kept in step with DangerZoneDebugConfig by hand.

    /dev  (alias /devmode)  [CONFIRMED - v3.8.55]
      - PUTS THE CALLER'S PRICES BACK TO WHAT THEY WERE BEFORE v3.8.47 PRICED THE ECONOMY: every CASH
        price quotes 5, every PLOT quotes FREE. Bare command toggles; "on" and "off" force a state.
      - IT IS A PRICE OVERRIDE, NOT A CASH GRANT, and that is the whole design. Granting a million
        cash puts the wallet somewhere no real player would be, so everything downstream that reads
        it - achievements that count spend, the leaderboard, the merchant's discount arithmetic - is
        then testing a fiction. Charging 5 keeps the spend real: the purchase still runs through the
        normal service, the normal validation and the normal SpendCurrency, and only the quoted
        number moves.
      - THREE THINGS IT DELIBERATELY DOES NOT DO. It never RAISES a price (a 3 cash seed stays 3); it
        never touches ROBUX (a Robux boat carries a product NAME rather than a number in Entry.Price,
        and non-numeric prices pass straight through); and it never UNLOCKS anything - a maxed tool
        station still returns nil rather than becoming buyable for 5, and MaxWorkers is still
        MaxWorkers.
      - IT HOOKS INTO SIX FUNCTIONS, NOT SIXTEEN, because almost every price already runs through a
        SHARED accessor - the server's charge and the client's label have to be the same arithmetic
        or the shop quotes a price it then refuses. Each took one optional trailing Player:
        PlotExpansionUtils.GetPlotCost, UpgradesConfig.GetCost, WorkerUtils.GetHireCost /
        GetUpgradeCost, MerchantConfig.GetDiscountedPrice, ToolUpgradeConfig.GetCost. Plus
        MysteryShopService and BoatService, which own their price outright. NIL GETS THE AUTHORED
        PRICE, so any caller that does not care is unaffected.
        A SYSTEM ADDED LATER GETS DEV MODE BY ASKING DevModeConfig.Price FOR ITS NUMBER - there is no
        registry to add to.
      - ToolUpgradeConfig.GetCost was ADDED for this. The service and the controller both read
        Station.Costs directly, so an override would have had to be written twice and could then
        disagree, quoting a price the station would not honour.
      - THE STATE IS A PLAYER ATTRIBUTE ("DevMode") WITH EXACTLY ONE WRITER: DevModeService.SetActive,
        behind the gate. A price is quoted in two places and the two must agree, and a server-written
        attribute replicates for free. IT CANNOT BE FAKED: attributes replicate server -> client only,
        so a client setting it on itself changes nothing the server sees - the worst outcome is a
        price LABEL reading 5 while the server charges the real amount and the purchase fails.
      - A FOREIGN BUY PAD IS PRICED WITHOUT US. PlotExpansionController passes the local player only
        when the pad is ours, so dev mode does not paint FREE onto somebody else's island - same rule
        as the deposit bar in 14b.
      - ACCESS: same shape and same two UserIds as the other four, checked SERVER-SIDE ONLY, own
        config. RE-CHECKED ON EVERY PRICE rather than only at the toggle, so dropping a UserId takes
        effect on their next price rather than their next rejoin, and flipping Enabled puts every
        price in the server back at once. Rate limited at 0.5s; every accepted toggle is printed with
        name and UserId.
      - SESSION ONLY, NEVER SAVED, and asserted OFF on every JOIN rather than merely cleared on leave.
        A dev mode that survives a rejoin is one that ends up on during a live session by accident.
      - Code: Server.GAME.Debug.DevModeService / Client.GAME.Debug.DevModeController /
        Shared.CONFIG.Data.DevModeConfig.
        Remote: Communication.GAME.Debug.DevMode (RemoteEvent).
        Command instance: TextChatService.DevModeCommand (TextChatCommand) - AUTHORED. Aliases must be
        kept in step with DevModeConfig by hand.

  ------------------------------------------------------------------------------------------------
  14i. DEVICE LAYOUT / MOBILE  [CONFIRMED - implemented v3.4.6, reworked v3.6.17]
  ------------------------------------------------------------------------------------------------
    Client.GAME.UX.LayoutController + Shared.CONFIG.World.LayoutConfig. Started from
    Client.GAME.GameBootstrap. This section did not exist until v3.6.17 - the system had shipped
    three versions earlier and was documented nowhere.

    TWO PROFILES ONLY. GuiService.ViewportDisplaySize Small = Phone; Medium and Large = Desktop.
    Roblox's own classification, which accounts for DPI, so a dense phone screen is not mistaken for
    a tablet. Tablets deliberately get the desktop layout.

    DESKTOP IS UNTOUCHED BY DESIGN, and this is load-bearing. The controller returns before writing a
    single property when the profile is Desktop - not "applies the desktop profile", nothing at all.
    What is authored in Studio is exactly what a PC player sees, and no code path can drift it. Do
    not add a Desktop block to LayoutConfig.

    CONFIG IS DELTAS, NOT LAYOUTS. Only the listed properties are overridden, so a menu restyled in
    Studio inherits the change on mobile for free. Authored values are captured LAZILY, the first
    time each property is about to change, and restored before any profile switch.

    UIScale DOES SCALE UIStroke.Thickness. Measured in 3.6.17, after the opposite was assumed and
    planned around: a 16px stroke under a UIScale of 0.25 renders at 4px. Do not "correct" this back.

    BUT UIScale IS THE WRONG LEVER FOR STROKES, which is the thing worth understanding here. Every
    frame is sized in SCALE, so it already takes the same fraction of any screen and its TextScaled
    labels already follow. Using UIScale to thin a stroke therefore also shrinks text that was
    already correct, which is what the original UiScale = 0.75 on the merchant, inventory and workers
    menus was doing. Those are gone.

    FOUR THINGS IN THIS UI ARE COUNTED IN ABSOLUTE PIXELS and stay put while the frame scales around
    them. They are the whole reason the look does not hold across resolutions, and they have their
    own correction pass (v3.8.70 - it covered only the first and last before):

        UIStroke.Thickness              649    UICorner.CornerRadius (offset)  257
        UIPadding (offset)               41    UITextSizeConstraint.MinTextSize  6

    Scaled by ViewportSize.Y / PixelReferenceHeight, where the reference is 1080 - the height of the
    1920x1080 window this UI is authored in. It scales UP as well as down, capped by MaxPixelScale,
    because the frames genuinely do get bigger on a 1440p or 4K screen and a border held at its
    authored pixel width is what made those resolutions read thin.

    THE PASS RUNS ON EVERY DEVICE, INCLUDING DESKTOP. Until v3.8.70 Apply() returned on desktop
    before reaching it, so it only ever ran on phones. If you are looking at this because the UI
    looks wrong at some resolution, that was the bug - check it has not been reintroduced by an early
    return. It also follows plain window resizes via Camera.ViewportSize, not just DisplaySize
    breakpoints.

    PER-MENU SETTINGS: AspectRatio, SizeScale (forces a SQUARE - only for square menus), SizeMultiply
    (multiplies each authored axis, preserves shape - use for HUD bars), Position, UiScale, Grids,
    MinTouch. Plus Path, alongside the profiles rather than inside one.

    USE Path WHENEVER THE FRAME'S NAME IS NOT UNIQUE IN PlayerGui. The default lookup is a recursive
    FindFirstChild on the bare name, and it answers with whichever it reaches first: "Boat" is both
    the HUD frame and a card template inside BoatMenu, and "Hint" is both a toast and a label inside
    PlacementPrompt. Both are pathed for that reason.

    COVERAGE as of 3.8.70 is 40 frames. The sixteen added there had no profile at all and were
    showing the desktop layout on phones; every panel among them repeated the same authored 1.8
    aspect that 3.4.7 identified as the reason the merchant failed on mobile.
    ExclusiveShopMenu STILL HAS NO PROFILE (checked v3.9.14) - it is the menu a tester reported as not
    scaling. Its insides are corrected by its own sizer, below; its aspect and screen share on a phone
    are still whatever is authored.

    A ScrollingFrame MUST BE Active OR A FINGER CANNOT DRAG IT (v3.9.14). A mouse wheel works either
    way, so this is invisible on a desktop and total on a phone - a track the player can see and not
    move. Both rewards tracks and the merchant's buy list were shipped with Active = false. Sweep for
    it after authoring any new scroll: as of 3.9.14 exactly one is left, and it is RIVET
    (RivetUI.GameBars.WalletBar.ClampingFrame.MaterialScroll).

    INSIDE A FRAME WITH AutomaticSize ON AN AXIS, NOTHING THE LAYOUT DEPENDS ON MAY BE A SCALE ON THAT
    SAME AXIS (v3.9.15). The daily rewards grid had CellPadding.Y as a 0.022 scale inside a hold that is
    AutomaticSize = Y: the gutter was measured against a height that the gutter itself determined. That
    settles somewhere INCONSISTENT rather than looping - the hold measured 1305 while
    AutomaticCanvasSize reported 1194 - and the last row, Day 13 and Day 14, ended up outside the
    scrollable canvas entirely, on desktop as well as phone. Survives a forced relayout, so it is not a
    frame of lag. Cured by making that padding an offset. The X axis is fine as a scale because the
    hold's width comes from the scroll frame, not from the grid. The timed track had the same shape in
    two more places - CellPadding.Y and UIPadding.PaddingTop - and both were cured the same way in
    v3.9.16.

    A UILayout ON THE SCROLLING FRAME ITSELF PINS THE CANVAS (v3.9.16). AutomaticCanvasSize measures
    the frame's LAYOUT when there is one, not its children's extents, so a UIGridLayout sitting on the
    ScrollingFrame with a cell of {0.999, 0.985} caps the canvas at exactly one window no matter how
    tall the content grows. The timed rewards track had one. On desktop that is invisible and reads as
    deliberate - 12 gifts, 4 per row, 3 rows, no scrolling wanted - but on a phone LayoutConfig reflows
    it to 3 per row, the fourth row lands outside the canvas, and NO SCROLL BAR IS DRAWN because
    Roblox believes there is nothing to scroll. If a scroll frame refuses to scroll while its content
    is plainly taller than it, look for a layout on the FRAME before looking at anything else.
    Removing it is safe only if nothing else was anchoring the hold's height: check the inner cell
    height is not itself a scale of the hold, or let it settle and measure over several frames.

    A ROW HEIGHT IN PIXELS IS THE SAME BUG AS A CELL HEIGHT IN PIXELS, and LayoutConfig has no lever
    for it - Grids only reaches a UIGridLayout. ExclusiveShopMenu's canvas is a UIListLayout of rows
    authored at 212 / 340 / 34 pixels inside a panel authored at 0.62 of the viewport, which put ONE
    offer card at 97% of the visible scroll on a phone-sized panel with its art spilling out past the
    edges. StarterGui.GameUI.ExclusiveShopMenu.Inner.ScrollingFrame.Hold.RowSizer corrects it with a
    single UIScale on the canvas content (and Hold widened by 1/Scale to compensate, since a UIScale
    shrinks the frame it sits on as well as its contents). The scale is stated as HOW MANY ROWS MUST
    FIT, calibrated so it is exactly 1.0 at 1920x1080 - desktop is untouched, which is the same rule
    the rest of this section runs on. COPY THIS if another hand-authored pixel list turns up; do not
    enumerate the offsets.
    Anything that writes an OFFSET size from a MEASURED one inside that canvas has to divide by the
    scale first - ExclusiveShopController.EnsureTailSpacer is the one that did, and reads the factor
    off the step itself so it stays correct with no scale at all.

    THE HUD SLIDES AWAY INSTEAD OF THE MENUS SHRINKING (v3.8.72; PHONE ONLY again since v3.8.76).
    While a menu is open, Client.GAME.UX.HudPushController moves the eight HUD frames off their
    nearest screen edge and back on close. That is why ProfileSizeMultiplier.Phone is 1.0 rather
    than the 0.85 it briefly needed: nothing sits under the menus any more.
    NOT ON CONSOLE, deliberately - the gamepad cursor can reach the rails, so pushing them away
    would remove controls the player could still use.
    "PHONE ONLY" MEANS THE WINDOW, NOT THE DEVICE, and that is the trap (v3.9.129). The profile is
    LayoutConfig.Profiles[GuiService.ViewportDisplaySize], which maps DisplaySize.Small to Phone - so a
    DESKTOP window dragged small enough turns this controller on. It then went wrong because the profile
    gate sat above Restore as well as Push: shrink, open a menu, maximise, close, and the gate refused to
    put the rails back. They stayed at a pixel offset measured for the smaller window, which in a bigger
    one leaves them sitting mid-screen. THE GATE DECIDES WHETHER TO PUSH AND NEVER WHETHER TO RESTORE.
    IT FOLLOWS THE WINDOW LIVE. ViewportDisplaySize for the profile flip, Camera.ViewportSize for plain
    resizes that cross no breakpoint, both coalesced at 0.1s because a dragged window fires every frame.
    An already-pushed HUD is re-aimed by snapping it home and measuring a frame later - OffscreenTarget
    reads AbsolutePosition, so measuring it where it already sits pushes it another screen-width away.
    ALL POSITION WRITES GO THROUGH Glide OR Snap, both of which cancel that frame's in-flight tween. A
    push tween is 0.15s against a 0.1s resize coalesce, so a drag-resize lands mid-tween - and a playing
    tween overwrites a plain Position assignment every frame until it ends.
    WHAT FOLLOWS A RESIZE AT ALL: LayoutController (profile + pixel passes), MaterialBarController (list
    height), RIVET's TouchButtonManager, and this. Everything else that reads ViewportSize re-derives it
    when it runs rather than caching, so stale layout state lives only here.

    MENU OPEN/CLOSE COMES FROM Client.GAME.UX.MenuState. One watcher, several consumers - the HUD
    push and the gamepad cursor both read it. Use it rather than adding another Visible watcher.

    EVERY GAMEPAD BINDING IS LISTED IN CONFIG.Core.PlatformUiConfig.MenuKeys' COMMENT. Check a new
    one against that list before adding it - the activate key already had to move off ButtonA (jump)
    and then survive a clash with all 29 proximity prompts. As it stands: X activates machines and
    prompts, B closes menus AND dismisses the free cursor, A jumps and exits boats, Y opens the
    inventory, DPadUp opens the rewards/gift menu, ButtonSelect double-tapped summons the free
    cursor, R2/L2 are boat throttle and Thumbstick1 is boat steering.
    DPadUp is also RIVET's ButtonPets bind, which is inert here only because no menu lives in
    RivetUI.Menus - reconcile the two if a Pets button is ever added.

    THE POINTER ONLY EXISTED WHILE A MENU WAS OPEN until v3.8.84. Double-tapping View now summons a
    free cursor bound to nothing, so HUD buttons and banners are reachable on a pad too. A menu takes
    priority while open and the free request survives underneath it.

    THE ACTIVATE KEY IS ButtonX, WHICH IS ALSO EVERY PROXIMITY PROMPT'S KEY - all 29 of them. The
    activator therefore refuses to bind while any prompt is on screen (PromptShown/PromptHidden), or
    a machine's 24-stud range would swallow a worker's 4-stud prompt and make it unusable. Anything
    new that binds a gamepad key needs to check that list first.
    Call AttachGlyph(ButtonFrame) to put the key hint on a panel; it reads the key from config, so a
    hint can never disagree with the bind.

    CLICKDETECTOR-DRIVEN WORLD BUTTONS NEED ConsoleActivateController (v3.8.77). A ClickDetector
    requires a mouse, so the processors and the bee hive were inert on a pad, and the gamepad cursor
    does not reach them - it is a UI pointer, not a world one. Anything new that is driven by a
    ClickDetector must Register(Key, Detector, Activate) or it will be unusable on console.
    Range is read off the detector live, which is also what filters out other players' machines.

    CONSOLE NAVIGATES MENUS WITH THE VIRTUAL CURSOR (v3.8.76, GamepadCursorController). Before that
    a controller player could open the achievements menu and reach none of its 39 buttons: the only
    EnableGamepadCursor call in the place lives in MenuController.OpenUI, which this game's menus
    never call. B closes the open menu while the cursor is up.
    The cursor is why no button needs per-platform code, and why this UI has no Selectable wiring.

    IT MEASURES WHAT A FRAME PAINTS, NOT WHAT IT DECLARES. Roblox does not clip descendants by
    default and these rails overflow themselves badly - the wallet declares 60px of width and paints
    266, the right rail's rewards button sits outside its own left edge. Pushing by AbsoluteSize
    alone moved the frames out of view and left their contents on screen. Anything else that moves a
    HUD frame around needs the same treatment.

    IT WATCHES Visible, NOT MenuController. This game's menus live in GameUI and their controllers
    write Visible directly, so MenuController.OpenUI is never called and CurrentUI stays nil the
    whole time a menu is on screen - do not hang menu-reactive code off it. MenuExclusivity watches
    Visible for the same reason and exposes GetMenuNames(); use that list rather than a second copy.

    THERE ARE NO PER-MENU CONSOLE ENTRIES, AND ADDING SOME IS PROBABLY A MISTAKE. Console sizing is
    global, in Client.RIVET.UX.PlatformUiScaler; a per-menu console SizeMultiply compounds with it.
    The Console profile is resolved (via GuiService:IsTenFootInterface, because a TV reports
    DisplaySize.Large exactly like a monitor) and simply has nothing to say.

    CHANGING A GRID'S COLUMN COUNT CHANGES ITS CELL SHAPE, and for a cell whose height is authored in
    PIXELS nothing puts the shape back (3.6.89). The merchant's buy card is the worked example: 0.31
    wide as a scale, 200 tall in pixels, which MEASURES 198.7 x 200 on a 1528-wide desktop - square,
    and every child of the card is sized in scale of it, so square is what the art was drawn against.
    Two columns on a phone widens the cell while the 200px sits still: 283 x 200 on a 1136-wide phone,
    350 x 200 on a wide window, the item icon oval and the footer buttons splayed.
    A Grids entry is therefore either a bare NUMBER (columns, shape left alone - what the sell grid
    uses) or { PerRow = n, CellAspect = width/height }, where the height is recomputed in pixels from
    the measured cell width on every container resize. Measured after: 316.1 x 316, aspect 1.000.
    The sizer also RESERVES the scrollbar's width - twice it when the grid is centred, since centring
    hands half of any reserve back to the right margin - because the hold is sized {1, 0} against the
    scroller while the bar comes off the CANVAS, and the last column was sitting 8px under it. Do not
    swap that reserve for a live AbsoluteCanvasSize read: the bar only exists while the content
    overflows, so a grid near that boundary would oscillate forever.

    THE 1.8 ASPECT RATIO IS THE USUAL CULPRIT. On a phone it is a letterbox with no vertical room.
    The inventory worked on mobile from the start precisely because it has no UIAspectRatioConstraint
    at all and simply follows the screen.

    RIVET IS NOT MODIFIED. The GameBars are reached through PlayerGui and overridden at RUNTIME, with
    authored values captured and restored like everything else. No RIVET script is patched and no
    RivetUI instance is re-authored in Studio.

    RivetUI HAS ResetOnSpawn = true, so it is destroyed and re-cloned on every death with its
    authored values back. The controller reapplies on CharacterAdded for exactly this reason. Any
    pass that multiplies a property must multiply the REMEMBERED value, never the live one, or it
    compounds once per respawn.

    THE HUD BARS SIT IN THE TOUCH CONTROL ZONES. For WalletBar this is now handled, in three parts,
    and NONE of them moved the bar: the scroller and cash chip were made inert (3.6.19), the material
    list was flipped to grow UPWARD away from the thumbstick and its height clamped to the viewport
    so it can never run off a phone screen (3.6.32), and WalletBar's phone SizeMultiply came down
    from 1.35 to 1.15 - a large multiplier only makes the clamp bite harder and shrink the cells.
    All of that lives in MaterialBarController, not here; see 14e for why.
    BoostsBar STILL carries SizeMultiply = 1.35 in the bottom-right where the jump button goes, and
    is untouched. Dropping it is the remaining cheap improvement.

    A HUD BAR CAN OUTGROW THE SCREEN WITHOUT ANY MENU DOING SO, and 3.6.32 is the worked example.
    Every top-level frame is sized in SCALE, which is why the menus behave - but a frame sized in
    scale on the X axis, made square by DominantAxis = Width, and then given a child several times
    its own height is effectively measured in screen WIDTH while being bounded by screen HEIGHT. It
    fits at 16:9 and overflows at 20:9. If a bar disappears off a phone edge, check that before
    reaching for SizeMultiply - and derive the correction from ViewportSize rather than tuning a
    constant, or it will be wrong on the next aspect ratio.

    IF YOU MOVE A BAR, read 3.6.18 first. The top-left is NOT a safe destination - Roblox's own
    CoreGui topbar takes taps there, which was found by a virtual click being refused outright. The
    clear band on the left edge is roughly y 0.18 to 0.52.

    BILLBOARD STROKES ARE A SEPARATE PASS AND A SEPARATE OWNER (3.6.89).
    Client.GAME.UX.BillboardStrokeController + LayoutConfig.Billboards. A BillboardGui sized in STUDS
    renders at exactly Size.Y.Scale * ViewportSize.Y / (2 * distance * tan(FOV / 2)) pixels tall -
    MEASURED against that formula to the pixel at 10 / 20 / 40 / 80 studs - so its size is exactly
    proportional to 1 / distance while UIStroke.Thickness is fixed pixels. The buy prompt's 4.5px
    outline is 2.7% of its height at 10 studs and 10.7% at 40. Thickness is now
    authored * (15 / distance) * the same viewport correction, both terms clamped at 1 so it can only
    ever thin, floored at MinStrokeThickness. Verified flat at ~3.97% from 30 studs out.

    LayoutController's own pixel pass SKIPS strokes inside stud-sized billboards for that reason - two
    modules multiplying one authored value is the 3.6.18 fault. A billboard sized in OFFSET holds its
    pixel size at any distance, so its strokes stay with LayoutController; Size.Y.Scale > 0 is the
    whole test and there is no list to maintain.

    DO NOT REACH FOR AbsoluteSize ON A BILLBOARD. It reports 0,0 while the billboard is not being
    drawn, and a live sweep found 72px at 24 studs beside 189px at 33 studs on identical prefabs. The
    formula above needs none of it.

    IT RUNS IN TWO PASSES, AND THIS IS THE PART TO KEEP (v3.9.9). Thickness is a function of camera
    DISTANCE, so recomputing it on one 8Hz timer - which is what it did, on the reasoning that "a
    stroke landing one frame late is invisible" - gives a still camera the right answer and a MOVING
    one a stroke that steps eight times a second. Marc reported it as the plot text strokes flickering
    as the camera moves; measured over a 5s dolly on an Expand prompt, 37 discrete changes with a
    largest single step of 2.502px on a stroke a few pixels thick, across 291 prompts at once.
      RESOLVE, 8Hz    prune, and re-read each billboard's ANCHOR POSITION and reach. Instance reads.
      APPLY, per frame  distance and thickness from the cached position. Arithmetic only.
    Caching the position is what pays for the per-frame pass: over 886 tracked strokes a pass went
    from 0.668ms to 0.063ms, so running it EVERY FRAME at 60fps costs 3.75ms/s against the old 8Hz
    pass's 5.34ms/s. Seven times the rate for less work. After: largest step 0.077px.
      The 0.01px write threshold is load-bearing, not a micro-optimisation - it is what keeps the
      write count sane at frame rate. A distant stroke crosses it once in several frames and writes a
      step too small to see; one you are walking up to crosses it every frame and moves smoothly.
      Anything added here that needs an instance read per stroke belongs in Resolve, not Apply. The
      Billboard.Enabled gate was moved out for exactly that reason.

    TESTING GOTCHA, and it has cost several sessions: Studio's device emulator shows the DESKTOP
    layout in its static preview, because LocalScripts do not run in Edit mode. Emulate AND press
    play. AbsoluteSize also reports stale numbers for StarterGui outside play mode. Studio has no
    TouchGui at all without a real device, so touch control zones cannot be measured in-engine - they
    have to be checked on a phone.

  ------------------------------------------------------------------------------------------------
  14k. LIGHTHOUSE DAY/NIGHT  [CONFIRMED - per-player since v3.6.90]
  ------------------------------------------------------------------------------------------------
    Client.GAME.World.LighthouseController + Server.GAME.World.LighthouseService +
    Shared.CONFIG.World.LighthouseConfig. The lighthouse on plot -4,3 spins its Spinner continuously
    and its E prompt opens a two-button menu: Day or Night.

    THE SERVER MUST NEVER WRITE Lighting. This is the whole invariant of the system. Lighting
    replicates, so applying a preset on the server changes the sky for EVERY player - which is what it
    used to do, and what made two people testing together fight over it. Lighting written on a CLIENT
    replicates nowhere, so the preset is applied in the controller and each player gets their own sky
    with no per-player lighting containers and nothing to keep in sync.

    The service is now a bookkeeper: it validates the mode, rate limits the press (PressCooldown) and
    records what the player last chose, exposed as GetMode(Player). If you ever need to change one
    player's sky from the server, FireClient them and let their controller apply it.

    APPLIED LOCALLY FIRST, THEN REPORTED. The button changes the sky on the frame it is pressed and
    fires the remote afterwards, so there is no round trip in the feel and a dropped remote cannot
    leave the button looking dead.

    A PRESET IS SPLIT THREE WAYS, because the values were read off a live Lighting setup and not all
    of them live on Lighting: ClockTime/Brightness/Ambient/Fog/etc go on Lighting, CelestialBodiesShown
    and StarCount on the Sky instance, Saturation on Lighting's ColorCorrectionEffect. Anything in a
    preset that is not in one of those lists is ignored rather than written to the wrong instance, so
    the lists in the controller have to be kept in step with LighthouseConfig by hand.

    SKIES ARE UNPARENTED, NOT DESTROYED. Only one Sky renders, so switching means taking the current
    one out - but the day sky is an instance the SERVER replicated, and a client destroying it locally
    means it can never come back. Both skies are held in a cache (the ones already in Lighting by
    reference, the ones in Assets.GAME.Lighting as clones) and re-parented in and out.

    THE PRESS IS DEBOUNCED ON THE CLIENT TOO  [v3.7.10]. Only the server used to rate limit, and it
    dropped the extras silently - so every press still replayed the sound and the sparkles, swapped
    the Sky instance and rewrote thirteen Lighting properties. The controller now gates on the SAME
    LighthouseConfig.PressCooldown, so it never honours a press the server will drop.
      - ONE COOLDOWN SHARED BY BOTH BUTTONS, not one each. Per-button is no cooldown at all for the
        case that hurts: alternating Day/Night as fast as the mouse allows never hits one button twice.
      - A PRESS FOR THE MODE ALREADY APPLIED IS REFUSED, checked before the feedback so a no-op press
        is silent rather than a sound and sparkles for a sky that did not move. Same call the merchant
        tabs already make.
      - The two clocks are on different machines, so jitter can still cost the server one press.
        Harmless while GetMode has no readers; anything that starts reading it wants a margin.

  ------------------------------------------------------------------------------------------------
  ------------------------------------------------------------------------------------------------
  14m. PAD MENU DEBOUNCE  [CONFIRMED - implemented v3.7.10, close fixed v3.7.11]
  ------------------------------------------------------------------------------------------------
    Client.GAME.UX.MenuGate + Shared.CONFIG.Core.MenuGateConfig.

    FOUR MENUS OPEN BECAUSE YOU ARE STANDING SOMEWHERE: the Merchant (14g), the Worker Hut (14h), the
    axe/pickaxe upgrade stands, and the Cooking Station. Each polls "am I inside the hitbox" and opens
    or closes
    on the answer. With no hysteresis the boundary is a coin toss - standing on the edge, jumping, or
    the character's root bobbing flips it, and every flip replays the open/close sound, rebuilds the
    menu's contents and runs a tween. MenuExclusivity compounds it: each spurious open closes whatever
    else was on screen.

    THE GATE IS ASYMMETRIC AND THAT IS THE POINT. Opening is immediate; only the CLOSE is held back
    (ExitGraceSeconds 0.4), with a short cooldown before a reopen (ReopenCooldownSeconds 0.35). A
    debounce that made the menu slow to APPEAR would trade one annoyance for a worse one. Both values
    must comfortably exceed the 0.2s poll interval or they cannot bite.

    It wraps the raw boolean rather than owning the loop, so adopting it is one line at the call site:
      if Gate:ShouldBeOpen(IsAtMerchant()) then OpenMenu() else CloseMenu() end

    ONE GATE PER MENU - and for the tool stands, one per STATION keyed by tool name. The axe and
    pickaxe stands are separate pads with separate menus, and a shared gate would let one stand's
    grace period hold the other's menu open.

    THE GATE IS NOT THE MENU'S VISIBLE. It holds the state it has DECIDED. A menu closed by its own
    close button leaves the gate thinking it is open and the next poll reopens it.

    EVERY PAD MENU ALSO NEEDS ITS OWN SuppressReopen  [v3.7.11]. The gate and the flag answer
    DIFFERENT questions - the gate decides whether the PAD says open, SuppressReopen decides whether a
    menu the player closed by hand is allowed back - which is why the flag stays in the controllers
    and not in MenuGate. Folding them together would make a gate that has to be told about buttons.
    All four now carry it, set on the close button and cleared by walking away. (MenuGate:Suppress(),
    added speculatively in v3.7.10 and never called, was REMOVED rather than left as dead API beside
    a pattern four files already use.)

    The Cooking Station is the worst case and the one that made this visible: its pad check runs on
    EVERY Heartbeat, so CLOSE hid the menu for a single frame and it came straight back with the open
    sound. The others had the same bug 0.2s slower.

    A MENU HIDDEN BY SOMETHING ELSE IS ALSO A CLOSE  [v3.7.11]. When MenuExclusivity hides a menu
    because another opened, IsOpen stayed true and neither branch of the pad check ever ran again -
    the station sat invisible until you stepped off the pad and back on. Now POLLED and recorded as a
    close. Polled deliberately rather than hung off a Visible changed-signal: under deferred signal
    behaviour the handler runs after the writing function returns, which makes a "was that write
    mine?" guard unreliable.

    THE RECIPE PICKER IS NOT A CLOSE. OpenPicker hides the menu and shows the picker in its place with
    the station still open behind it - one flow, and MenuExclusivity lists them as one family for the
    same reason. Without that exception, browsing recipes reads as a close.

    A NEW PAD-OPENED MENU BELONGS BEHIND A GATE. FIND THEM BY BEHAVIOUR, NOT BY SHAPE: look for a
    heartbeat, a pad test and a menu in the same file. Grepping CheckAccumulator is what MISSED the
    Cooking Station in v3.7.10 - it does not use that poll shape. GardenController and
    FairyMenuController are clean: both open on an E prompt, which is an explicit press and cannot
    fight a close.

  ------------------------------------------------------------------------------------------------
  ------------------------------------------------------------------------------------------------
  14l. BEE HIVE  [CONFIRMED - implemented v3.7.0, boost removed v3.7.1]
  ------------------------------------------------------------------------------------------------
    - ANOTHER PLAYER'S HIVE IS NEUTRALISED, NOT HIDDEN (v3.8.54). Step only ever paints the hive it is
      BOUND to and Bind only resolves the local plot, so every other hive in the server showed the
      numbers its panel was authored with - a frozen countdown over a dead CLAIM button. The panel
      stays visible; the bar is EMPTIED and the countdown blanked rather than guessed (their fill is
      not replicated - only the owner receives HiveState), the button reads FILLING and is greyed with
      the authored colour, and the ClickDetector is zeroed. The panel part is found by a recursive
      search of a plot that can be 125 tiles, so it is cached per plot and swept every two seconds.
    Tile 2,6. A bar fills while you play; claiming pays 5-10 Honey and nothing else.

    NOTE ON SECTION LETTERS: 14i is used TWICE already (/reset-data at 14i and device layout at 14i),
    which is why the bee hive is 14l, pad menu debounce is 14m, island terraces are 14n and the Mega
    Tree cutscene is 14o. Check the
    whole section before adding another.

    - THE FILL IS NOT NEW CODE. It is ProducerService (14c), which always described itself as a
      generic online-only passive producer runtime for future plots and had no users until now. The
      hive is GameInventoryConfig.Producers.BeeHiveProducer: Mode Manual, Interval 180, Capacity 1.
      Manual, not Auto, because the claim IS the moment - an Auto producer would have nothing to press.

    - Server.GAME.World.BeeHiveService owns only the WORLD side: resolving the hive under
      workspace.GAME.Plots.<Player> by model name, pushing state ~1s, and the claim. It is started
      from GameBootstrap AFTER GardenService and ProducerService, because a claim calls into both.
      GardenService is required LAZILY there, for the bootstrap-cycle reason InventoryService documents.

    - ONLINE ONLY, and deliberately NOT how the garden works. A crop derives growth from a PlantedAt
      stamp on read, so it grows while you are away (14c/CropConfig). ProducerService only ticks
      players in the server, so the hive does not. The boost burns in two minutes of real time, so a
      hive that filled offline would hand a returning player a claim they immediately waste. Do not
      "fix" this into a wall-clock stamp to match CropConfig - BeeConfig says so at the seam too.

    - NO BOOST ON CLAIM (v3.7.1). A claim pays honey and nothing else.
      v3.7.0 shipped a Pollination boost that fired the moment you collected. That put the reward on
      the wrong thing: a boost that arrives unbidden is wasted unless you happen to have crops in the
      ground at that second. The boost belongs to a HONEY POTION you craft from the honey and drink
      when it suits you. That potion is [PROPOSED] and NOT built.
      Removed in the process: GameInventoryConfig.Effects.PollinationBoost, the
      TimedEffectService.Apply and GardenService.AddGrowthBoost calls in BeeHiveService, and
      BeeConfig's EffectId/BoostSeconds/BoostMultiplier.

    - WHEN THE HONEY POTION IS BUILT it needs an Effects entry in GameInventoryConfig and a Use block
      on its ItemCatalog item, exactly like CashPotion/LuckPotion/MutationPotion. The rest is
      already there: InventoryService.ApplyReward handles Type "Effect", and GardenService.Harvest
      already multiplies by TimedEffectService.GetMultiplier(Player, "CropYieldMultiplier").
      For a GROWTH-SPEED half, do NOT use a modifier - use GardenService.AddGrowthBoost, which
      credits a {StartedAt, EndsAt, Multiplier} window over the stretch it actually covered. That
      window maths exists so a running crop never jumps forward on use or backward on expiry, and a
      multiplier read at harvest time cannot express it.

    - Harvest is the ONLY place a crop's amount is decided, so it is the only place a yield boost has
      to be applied. Node, worker and fishing yields are untouched. NOTHING SETS CropYieldMultiplier
      today, so that line multiplies by 1 - it is left in as the potion's seam, and should be deleted
      if the potion is abandoned. TimedEffectService.GetMultiplier still has no live caller that
      returns anything but 1; the effect system has been built since v0.2.0 and has never run in anger.

    - PRODUCER REWARD RANGES (v3.7.0, ProducerService). A reward may declare MinAmount/MaxAmount
      instead of Amount. Rolled server-side once per cycle, so N banked cycles pay N independent
      rolls. The roll replaces Amount and strips the range keys, so nothing downstream knows ranges
      exist and InventoryService needed no change.

    - A FULL MANUAL PRODUCER STOPS ACCUMULATING (v3.7.0 fix, older than this feature). It used to
      keep counting with no room, wrapping at each whole cycle, so whatever had accumulated when a
      claim landed carried across - measured at 32 percent of the next bar, and one full interval of
      waiting would have made the next claim instant. That is the banking Capacity exists to prevent.
      Affects StarterLumberProducer the same way.

    - PANEL: Assets.GAME.Plot.2,6.BeeHivePanel, a CLONE of ProcessorPanel (14f) so it inherits that
      styling. Contract: BillboardGui.Panel holding Title, Progress.Fill, Progress.Remaining,
      Claim.TextLabel, Conversion.To.Amount. Restyling is safe while those names survive.
      THE WHOLE BOARD IS THE CLICK TARGET - a ClickDetector on the part, not an aligned sub-button.
      14f needs ProcessorButton and per-frame offset maths because a BillboardGui faces the camera
      while a Part does not; the hive has ONE action so it does not. Its part is a 6.5 x 4 x 6.5 BOX
      rather than a plate for the same reason, or it would only be clickable head-on.

    - The client interpolates the bar between pushes and CEILINGS it at the last server figure plus
      one push interval, so a stalled connection cannot draw a ready-looking bar on an unready hive.

    - THE PRODUCER IS DELETED BY /reset-data AND RE-SEEDED  [v3.7.9]. GameInventoryState's template
      value carries an empty Producers table, so the wipe removes BeeHiveProducer, and a reset is not
      a join so the PlayerAdded seed never re-ran. The bar then sat empty on a static 3:00 forever.
      BeeHiveService.LoadPlayer is public for ResetDataService step 5c, and BuildState re-seeds lazily
      whenever the hive is unlocked and the producer reads nil. See 14i for the general rule.

    - NEVER CACHE THE PANEL'S LABELS ON A BIND  [v3.7.8]. BeeHiveController's Bind owns the click
      and nothing else; Fill, Remaining and the Claim label are re-resolved in Step, once a frame,
      exactly as 14f does. A tile's part reaches the client BEFORE the GuiObjects inside its
      BillboardGui, so a bind that caches them can cache nil - and Bind will not run again for a part
      it is already bound to, so the bar freezes for the rest of the session with no way back.
      /expand-island lands seventy tiles at once and reproduced this nearly every time; one bought
      plot rarely did. Bind checks the ClickDetector is still present too, for the same reason.

    - The authored CLAIM colour is remembered in ONE strong slot, re-read only when the frame is a
      different instance. It cannot live in a weak-keyed table: Luau collects the reference to a live
      Instance, the entry vanishes, and the colour is then re-read from a button this code has
      already greyed - the button compounds 0.45 and fades to black in seconds.

    - Honey: ItemCatalog.Honey, ItemType "Good" / Class "Item" - it sits with the crops and crafted
      goods you pick and sell, NOT in the bulk-stock material row. Sells for 35, on the same footing
      as the crops, so MerchantConfig's not-sellable rule for intermediate materials does not apply.
      Sink is RecipeConfig.HoneyCake (4 Flour + 6 Honey -> 1 Honey Cake, sells 520 against 390 of
      ingredients). The planned Honey Potion is a second sink, not yet built.

    - Remotes: Communication.GAME.BeeHive.ClaimHive (RemoteFunction), HiveState (RemoteEvent).

    - TESTING NOTE: screen_capture does NOT capture world BillboardGuis. The game's own
      ProcessorPanel is invisible in a capture taken 23 studs away. Verify panels by reading
      properties off the live GUI instead of by screenshot.

    - STILL UNVERIFIED: the yield multiply has never run, and now cannot until the Honey Potion
      exists to set CropYieldMultiplier. Separately, the Merchant is not placed anywhere in the world
      in this build, so WheatSeed cannot be bought and the garden was empty at test time - worth
      knowing before planning any garden test.

  ------------------------------------------------------------------------------------------------
  14n. ISLAND TERRACES + RAMPS  [CONFIRMED - implemented v3.7.13]
  ------------------------------------------------------------------------------------------------
    A buy pad may only point at ground on the SAME level as the tile it sits on. The one exception is
    a ramp tile's own pad. Shared.GAME.World.PlotLevelUtils owns the whole rule; PlotService refuses
    the crossing and PlotExpansionController declines to draw the pad.

    - THE ISLAND IS THREE FLAT TERRACES. Measured across all 126 authored tiles, the top face of the
      land slab lands on exactly one of three values twelve studs apart - -15.6 (53 tiles), -3.6 (19)
      and +8.4 (54) - with NOTHING in between. Before this, pads knew nothing about height, so
      standing on low ground beside a cliff offered you the plot on top of it and you could buy
      straight up the side of the island.

    - LEVEL IS DERIVED, RAMPS ARE AUTHORED, and the split is not arbitrary. Level quantises so
      cleanly that writing 126 numbers down would only create 126 chances to disagree with the
      geometry; move a tile up a terrace in Studio and its level follows. Ramps are the opposite - a
      ramp reads as a Union+Part pair climbing one level, but height alone is useless as a detector,
      because a ">= 8 studs of rise" test returns 110 of 126 tiles (every tree, rock and building).
      So the twelve ramp tiles each name their destination in a RampTo attribute, the same
      one-property-per-tile shape BiomeUtils uses for Biome.

    - DO NOT USE ResolveLandSlab TO FIND THE SLAB HERE. PlotExpansionController's copy prefers a part
      actually NAMED "Land", and tile "4,12" carries that name on a small 14x11x14 mesh a whole
      terrace above its real 30x101x30 slab - which would put 4,12 on level 1 when it is on level 0.
      PlotLevelUtils uses largest-by-volume, which is unambiguous on all 126. The module says so in
      place; this is the kind of thing that gets "tidied" back into a shared helper later.

    - THE CLIENT CHECKS PER EDGE, THE SERVER PER TARGET, and they are not the same question. The
      whole point of the feature is that one plot is offered from the ramp and NOT from the tile
      beside it, which only a per-edge test can express. The server only has to know the purchase is
      reachable from somewhere, so it asks whether ANY owned neighbour connects. Both call the same
      shared AreConnected, so they cannot disagree about what "connected" means.

    - AreConnected IS SYMMETRIC. RampTo is authored on the low tile because that is where the ramp
      geometry lives, but a player who reached the top first has to be able to buy back down it. An
      unresolved level is treated as connected to anything - the same call BiomeUtils makes for a plot
      with no Biome attribute, and for the same reason: better to let one odd tile through than to
      wall off a chunk of the island.

    - PlotService.HasConnectedNeighbor is ONE helper with TWO callers, the buy and the deposit. They
      were previously two verbatim copies of the same loop. Gating the deposit matters as much as the
      buy for the reason OnDepositPlot already documents: otherwise a player fills a whole plot and is
      refused at the last unit.

    - THE "Offered" ATTRIBUTE IS THE PAD'S REAL STATE. RefreshPads is the only thing that decides
      whether a pad is live, and it now writes that decision to Pad:SetAttribute("Offered", ...).
      Anything acting on a pad must read that attribute and NOT infer from the visuals. Two readers
      used to guess and both were wrong: OnPadTouched tested Visual.Decal.Transparency == 1, but
      HidePad TWEENS that over 0.2s so a pad being hidden still read as visible for the whole tween;
      and the standing-pad poll tested nothing at all, so a player stood where a suppressed pad sits
      fed it anyway. Hiding a pad is not the same as disarming it.

    - SOFT-LOCK IS THE FAILURE MODE TO TEST FOR, not a wrong-looking pad. A rule like this can strand
      a tile, and a stranded tile permanently locks its biome's Mega Tree (14b/CanUnlock gate 1 wants
      every other plot in the biome owned) and therefore every biome behind it. Flood-fill from "0,0"
      through PlotLevelUtils after ANY change here: it must return 126/126. Four of the twelve ramps
      sit between two equally plausible targets; retargeting all four still gives 126/126, while
      removing them gives 72/126 and loses the whole of level 2 - individually redundant, collectively
      the only way up.

    - Tile 4,8 is the useful test bed: it exercises all three cases at once. +X -> 5,8 same level
      (offered), -X -> 3,8 across two levels with no ramp (suppressed), +Y -> 4,9 its ramp (offered).

  ------------------------------------------------------------------------------------------------
  14o. THE MEGA TREE WHITE VOID CUTSCENE  [CONFIRMED - implemented v3.8.0, choreography v3.8.1-3.8.2,
       real audio + total blackout + Marc's two VFX v3.8.3, Tblox Guy + bee wings v3.8.4,
       template-poisoning + rolloff sound fixes v3.8.5, Tblox fade-in v3.8.7,
       fog entrance + no-recycle-in-view v3.8.8, tools unequipped v3.8.11]
  ------------------------------------------------------------------------------------------------
    Client.GAME.Effects.MegaTreeCutscene + ScreenFade, Shared.CONFIG.World.MegaTreeCutsceneConfig,
    LighthouseConfig.Void, Client.GAME.Debug.ReplayCutsceneController (/cutscene). ~27 seconds.
    ENTIRELY CLIENT SIDE - nothing replicated, requested or saved.

    - FIRST KILL ONLY, off the FirstKill boolean MegaTree.Destroyed has always sent and the client
      always discarded. The tree regrows every 30 minutes; a locked cutscene on every kill would turn
      a farmable boss into a toll booth.

    - LIGHTING GOES THROUGH THE LIGHTHOUSE (14?/LighthouseController), never through a snapshot. The
      void is a LighthouseConfig preset applied with Apply("Void") and handed back with
      Apply(GetMode()). Snapshotting raw Lighting would fight the day/night menu and return a Night
      player to Day. This is the same invariant that makes day and night per player.

    - FOG DOES NOT TOUCH THE SKYBOX. This is the one that will catch the next person. White fog
      ending inside the debris shell still leaves DaySky's clouds and painted sea filling the frame,
      because Roblox draws the sky unfogged at infinite distance. It takes GEOMETRY, and that
      geometry is bounded at BOTH ends: too near and the wall sits inside the fog and reads as a room
      rather than as nothing; too far and Roblox CULLS IT - at 320 studs the walls were verified
      present, opaque, white and inside the frustum and still did not draw, because render distance
      falls with graphics quality. 190 has margin either side of FogEnd 140.
      And it is SIX SLABS, not one box: Roblox back-face culls, so from inside a solid part you see
      straight through it.

    - Model:ScaleTo IS ABSOLUTE AGAINST THE AUTHORED SCALE, not a multiplier on current size. The
      fairy rig is authored at GetScale() = 0.0267 and the gravestone at 0.1302, so ScaleTo(N) on
      either means N divided by that. ScaleTo(5) on the fairy produced a 174 stud fairy. NOTHING here
      may call ScaleTo with a bare ratio - use MegaTreeCutscene.ResizeTo, which measures the bounding
      box and multiplies the CURRENT scale, and is immune to whatever an asset was authored at.

    - AN OBJECT AT SCREEN CENTRE DOES NOT APPEAR TO MOVE. Aiming the camera exactly at the fairy
      pinned it to (764, 365) of a 1528x729 viewport for every frame of an eleven second approach,
      and the flight read as a static dot. Three things fix it and all three are needed: a LOW
      LookBias (~0.12 - aiming even 40% toward it swings the lens most of the way back, because the
      aim point is near the camera and a small shift near the lens is a large angle); an OFF-AXIS
      entry (on the bearing, camera/player/fairy are COLLINEAR and no aim point along that line can
      move it off centre); and a FIXED STAGE BEARING for the camera basis, because rebuilding the
      basis from the live player->fairy axis makes the camera rotate to follow the fairy and cancel
      the very motion the shot exists to show.

    - CAMERA SHOTS INTERPOLATE IN POLAR, NOT LINEARLY. Lerping the offset vector walks the camera
      along a chord, and the chord from behind the player to in front of them passes through their
      head - measured as behind at t=13.7 and in front at t=14.6 with nothing between, a jump cut
      rather than a swing. Angle and radius are interpolated separately so it arcs around them.
      CameraMoveFraction below 1 makes the camera arrive early and HOLD, which is what makes a move
      read as a move rather than as a permanent slow creep.

    - FOG IS A VISIBILITY BUDGET, and FogStart is the control that matters. At 60 the fairy was 44%
      dissolved at the distance it spawns and the whole cutscene read as murky. Full colour is held
      to 95 now - past where the fairy starts - so the subject is never competing with weather and
      only the debris field behind it dissolves. FogEnd is BOUNDED BY THE SHELL: walls at 190, camera
      up to ~20 studs off centre, so FogEnd above ~170 turns the walls from nothing into a grey box.

    - THERE WAS A Highlight OUTLINE HERE AND IT IS GONE  [v3.8.1]. Highlights are not fogged, so it
      genuinely solved visibility at any range - but it draws a hard edge that makes a living thing
      look like a selected object. If you are tempted to re-add one, that is why it was removed.
      Colour and a wake do the job instead: the body is BLENDED toward a violet (not repainted - a
      full repaint is flat neon and stops being the fairy) and the trail keeps full tint at 2.6x
      width, because a thin smear at half strength against white is invisible.

    - THE CAMERA MUST STAY OUTSIDE OrbitRadius UNTIL THE ORBIT ENDS. Geometry, not taste: the fairy
      circles the player, so a camera inside that circle gets swept through once per turn. The
      over-the-shoulder key sits exactly at SettleAt for this reason. Symptom if broken: the frame
      fills with fairy.

    - IT LANDS ON THE PLAYER'S LeftHand (R15), tracked from the hand's own CFrame every frame rather
      than resolved once - the pet animation moves the arm, and a fixed world point leaves the fairy
      hanging while the hand slides out from under it.

    - WHICH SIDE THE SHOT LIVES ON IS ONE VALUE, FairySide  [v3.8.2]. It flips the side the fairy
      enters on, the side it arcs on, and (through the sign of X in the camera offsets) the shoulder
      the camera ends over. Change one without the others and the fairy crosses the player mid-flight
      or the camera watches the wrong arm. Perp is StageDir x Up, which is the player's RIGHT.

    - IT SHRINKS AS IT COMES IN TO LAND, and does NOT grow back. The far end of the flight and the
      near end want opposite sizes - big enough to notice entering an empty frame, small enough that
      petting it reads as petting something. There was a scale-up on contact; it undid the shrink at
      exactly the moment the shrink mattered.

    - THE SHRINK IS WHAT KEEPS THE FRAME WIDE. A tighter, narrower close read well on the fairy and
      cropped the void out entirely - no gravestone, no debris, just a character against white. If
      the fairy ever needs to be bigger at the end, the frame has to widen to match or the void stops
      existing in its own cutscene.

    - THE HAND IS AN AIM, NOT A PARENT. The fairy tracks the live hand while it is closing and then
      FREEZES at TouchAt; it does not ride the arm through the pet. Following it read as welded -
      snapping with every frame of the animation is what a held object does, not what a creature
      hovering in the air does. Frozen against the ROOT rather than the world, because the player is
      still drifting and a world-pinned fairy gets left behind. Test by comparing per-frame speeds:
      the fairy should be a few studs/s (drift plus hover) while the hand is in double figures.

    - THE FAIRY'S HAND OFFSET IS IN WORLD SPACE, NOT HAND SPACE. Offsetting by Hand.CFrame * offset
      puts it that far along the HAND'S axes, and an R15 hand's local Y runs up the forearm - so
      "above the hand" lands inside the arm. It is two world amounts instead: Out (flat, from root
      toward hand, which is what makes intersection impossible for any arm pose) and Up. When
      checking this, measure SURFACE clearance against every character part, not centre distance to
      the hand - the latter looks fine while the fairy is buried in a limb.

    - THE GRAVESTONE IS PLACED IN FRONT OF THE PLAYER, CROSSES LATERALLY, AND FACES THE CAMERA. None
      of those are decoration: on a random bearing it spent many runs drifting past behind the lens,
      and on a random tumble it read "RIP TIMBER 1" mirrored. For the only prop in the void with a
      story attached, either one is the same as not shipping it. Its tumble is a wobble about a
      camera-facing heading so it stays adrift without becoming illegible.

    - DO NOT LET THE PLAYER FACE THE FAIRY WHILE THE FAIRY IS ATTACHED TO THE PLAYER. That closes a
      POSITIVE FEEDBACK LOOP and the character spins on the spot: it turns toward the hand, which
      moves the hand, which moves the fairy, which moves the target it is turning toward. It looks
      exactly like a physics problem and is not one - the root is anchored and everything in the void
      has CanCollide off. The stare belongs to the ORBIT, where the fairy's path does not depend on
      the player's facing; the heading FREEZES at SettleAt and only a clock-driven sway rides on top.
      The safe test is direction of flow: the player may move the fairy, the fairy may never move the
      player. Measure yaw PER FRAME when checking - a spin aliases away at 5Hz sampling.

    - BOUND AT RenderPriority.Character + 1, NOT TO RenderStepped. RenderStepped fires BEFORE the
      frame's animation is applied, so anything reading an animated part there reads LAST frame's
      pose. Anything in this game that has to follow an animated limb wants this binding.
      BindToRenderStep is keyed by NAME, so Stop() unbinds by the same constant.

    - SIZED BY THE NEAREST POINT OF THE FLIGHT, not the furthest. Anything sized to read at 95 studs
      is a wall across the frame when it passes between a front-on camera and the player during the
      orbit. Same rule normalises the debris: an apple is 2.8 studs and a mushroom node is 46, so a
      shared multiplier keeps them 16x apart - they are normalised to a target size instead. Debris
      is also recycled when it comes within 30 studs of the LENS, not only when it drifts too far.

    - THIS PLACE HAS NO MUSIC. SoundService.Playlists does not exist, so RIVET's PlaylistController
      returns early on Start and nothing plays anywhere in the game. Worth knowing before designing
      any quiet moment. The cutscene's ambience is three layers (a bed, sparse irregular accents, and
      a positional sound on the fairy that swells as it nears) and EVERY SOUND IN IT IS A STAND-IN -
      there is no pad or drone in SoundService.SFX, so the bed was a UI chime slowed to a third speed.
      SUPERSEDED IN v3.8.3: the bed is now SFX.CutsceneAmbience, a real 190s ambient track, and the
      pitch-stretch and the layer of random stings over it are both gone.

    - TEARDOWN IS THE ONLY PART THAT CAN HURT ANYONE. For 27 seconds the player is 6000 studs up,
      anchored, with no HUD and no controls. Stop() is idempotent and called from FIVE places: the
      normal end, a MaxSeconds ceiling, CharacterAdded, Humanoid.Died, and the pcall around the run
      body. Every step inside it is independently guarded - coming back with the wrong field of view
      is a blemish, coming back anchored is a bricked save. A LOOPED sound is the only thing that can
      outlive the run; the bed is tracked for exactly that reason.

    - The void is a folder created ON THE CLIENT and never replicates - verify from the SERVER VM
      that workspace._MegaTreeVoid is nil while it is running.

    - Humanoid:ChangeState(Physics) during the cutscene is not decoration: in any other state the
      default Animate script keeps driving Idle/Freefall and fights the hover animation for the same
      joints. There is a watchdog for a hover that never loads, because a permission-blocked
      animation does not throw and does not return nil - it hands back a track that stays at Length 0
      forever, and the rig would be left frozen with nothing driving it.

    - /cutscene is CLIENT ONLY AND HAS NO REMOTE, unlike every other debug command. Those round-trip
      because they mutate server state; this plays a local animation and changes nothing.

    - THE PLAYER GOES IN EMPTY HANDED (v3.8.11, UnequipTools). The held tool is parented to the
      character BY THE SERVER, so it replicates and follows them into the void; and ToolAnimator holds
      its idle at Action priority while the drift is Core, so the tool idle WON and the player spent
      the cutscene standing in an axe pose instead of adrift. Both halves are needed: the EquipTool
      remote with nil, and ToolAnimator.SetHeldTool(nil). Fired at the white peak like hiding the
      tree. ToolEquipController freezes on the LocalPlayer.InCutscene attribute and re-arms itself
      afterwards through its own verify pass, so nothing here restores anything.
      WHY IT DID NOT DROP ON ITS OWN, worth remembering before adding anything else range-gated to
      this shot: the Mega Tree's proximity test is FLAT (XZ only) and the cutscene lifts the player
      STRAIGHT UP, so the tree stays "in range" for the entire cutscene. Ordinary nodes use true 3D
      distance and had already dropped out.

    - THE AUDIO BLACKOUT (v3.8.3, Client.GAME.Effects.AudioBlackout). Everything the game is playing
      goes silent for the duration. Not a mixing choice: the island's sounds are DIEGETICALLY
      IMPOSSIBLE in the void, because the player is not on the island.
        THE OBVIOUS IMPLEMENTATION DOES NOTHING HERE. Muting SoundService.SFX mutes 61 templates that
        nothing ever plays - EVERY sound in this game is a clone made at the moment it is needed
        (PlotExpansionController states the convention; ~15 controllers follow it). So the sound you
        hear during a cutscene did not exist when the cutscene started. The start-of-run sweep is the
        MINOR half; the DescendantAdded hook is the load-bearing half. Scoped to Workspace,
        SoundService and Players - not `game`, which is 36.5k instances and a hook that fires for
        every instance the engine creates anywhere.
        There is ALMOST no mixing layer: as of v3.8.96 exactly one SoundGroup exists
        (SoundService.MusicSoundGroup, the thirteen playlist tracks, for the underwater muffle) and the
        other 75 sounds are ungrouped, so volume snapshotting is still the only route that covers them.
        THE RELEASE IS ASYMMETRIC: pre-existing sounds always restore; sounds created while dark
        restore only if Looped. A looped world ambience that started mid-cutscene would otherwise stay
        muted for the session; a half-finished one-shot restored on the way out is a stray chop sound
        for an event that already happened.
        It never clobbers - a snapshot is written back only if the sound is still at 0.
        Released on ONE line in Stop(), the single funnel all five teardown paths reach. A LEAKED
        BLACKOUT IS A PERMANENTLY SILENT GAME WITH NO ERROR TO POINT AT. Test it after every teardown
        route, not just the normal one.

    - IT MUST NEVER MUTE THE TEMPLATES, and this bit us for two whole versions (fixed v3.8.5). The
      sweep used to zero SoundService.SFX along with everything else, on the reasoning that it was
      harmless. It is not harmless, because CLONE() COPIES VOLUME. Every sound CloneSfx produced for
      the rest of the run was born at 0 and stayed there - the blackout never touched the clone, so
      being exempt by name did not save it. The cutscene's own pet sting and entry sting both played
      at volume 0.00, correctly, for their full length, inaudibly.
        The fairy's voice escaped only by accident: BuildFairy assigns Volume explicitly from config.
        PlayGlobalSound assigns Volume only when one is PASSED, and neither of those two calls passes
        one. If you add a sound path that clones without assigning a volume, this is the bug you will
        hit.
        AudioBlackout.IsTemplate now exempts everything under SoundService.SFX. Muting a template
        silences nothing - nothing plays a template - so there was never anything to gain.
        GENERAL LESSON: muting a source that only ever gets COPIED does not mute the copies, it
        corrupts them.

    - POSITIONAL VS FLAT IS A CHOREOGRAPHY DECISION, NOT A DEFAULT (v3.8.5). The fairy's appear sound
      is the only cutscene sound with a distance, and that was right while it was a LOOPED voice: it
      started far away and swelled as she closed, which is half the fix for "you never see it coming".
      When v3.8.4 turned it into a ONE-SHOT the same rolloff killed it - measured, the sting fires at
      109 studs from the lens against a RollOffMaxDistance of 110, i.e. at the far end of its own
      falloff curve, on every single run. A loop plays across the whole distance range; a one-shot
      plays at exactly one point on it, and here that point is the worst one. The one-shot path goes
      out FLAT through PlayGlobalSound; the looped path keeps its rolloff.

    - NOTHING HERE IS AUDIBLE TO ANYONE ELSE, and it is verified rather than assumed (v3.8.5). Every
      cutscene sound is created by a CLIENT module - the void folder, the fairy's voice, the
      SoundService clones - and client-created instances do not replicate. Checked FROM THE SERVER VM
      mid-cutscene: no _Cutscene* sound anywhere in the DataModel, no void folder, and no server
      script that even mentions the cutscene audio. If a cutscene sound ever needs to be heard by
      others it would have to be played deliberately from the server; the default here is private.
      StopAmbience also destroys any _Cutscene one-shot still in flight under SoundService, so an
      early exit cannot leave a sting playing over the real world after the white has cleared.

    - THE BLACKOUT EXEMPTION IS BY NAME, NOT BY ANCESTRY, and this is a correctness rule rather than
      a style one. ROBLOX FIRES DescendantAdded DEFERRED - the handler runs at the next resumption
      point, not at the reparent. The fairy is built into the void folder and immediately pulled back
      out (it waits unparented until its beat), so IsDescendantOf(VoidFolder) inside the handler was
      answering about a moment that had already passed and returned false. The fairy's own voice was
      muted at volume 0.000 for the entire cutscene. Everything this file plays now carries a
      _Cutscene name prefix, which cannot go stale between the event and the handler.
      GENERAL LESSON: with deferred signals, ancestry at handler time is not ancestry at event time.

    - NOTHING IS EVER REPOSITIONED IN FRONT OF THE PLAYER (v3.8.8, IsHiddenFromLens). The drift field
      recycles props at both ends rather than destroying them, but a prop teleported while it is on
      screen is indistinguishable from one that was DELETED - which is what it looked like, because
      the near recycle fired at 30 studs from the lens and the far one at a shell radius that sits
      INSIDE FogEnd. Both were happening in view.
      Recycles are now gated on being genuinely unseeable: past Lighting.FogEnd (white on white), or
      behind the lens / outside the viewport plus a 20% margin - the margin because
      WorldToViewportPoint tests a point and a prop has width. Distance decides WHETHER to recycle,
      visibility decides WHEN. A visible prop just keeps flying until it is not.
      Read FogEnd off Lighting, never from config: LighthouseController owns what the void actually
      looks like, and a second copy of that number is a copy that can drift.
      Check the field does not thin out after changing this - measured 5-9 props in frame throughout.

    - THE TWO VFX live in Assets.GAME.Cutscene beside the Timber Gravestone and resolve through the
      same ResolveAssetPath. Both go through SanitiseProp, which is what ANCHORS the ambient rig - two
      of its three parts ship unanchored, and unanchored 6000 studs up means gone.
        CutsceneVFX is STATIC AT THE ORIGIN, not pinned to the camera: its emitters run at Speed 0.01
        so particles hang where born, its box is 37 x 14 x 41, and PlayerDriftRadius is 3.2 - the shot
        never leaves it. Motes that hold still are also what tell you that YOU are moving.
        Its six Beams were first pushed outward, then dropped entirely - see AmbientVfxBeamsEnabled
        below. They were authored to be seen from OUTSIDE near a Mega Tree; at their authored 14 studs
        from the lens they smear across the character, and Marc's verdict was that they look bad
        wherever they are put.
        FairyTouch is played with Emit(n), NOT the house enable-for-BurstSeconds pattern used by
        FireworkEffect and ResourceNodeController. Its emitters run at rates of 1 to 10 per second, so
        the house 0.25s window yields under ONE particle. Counts derive from each emitter's own Rate.
        Emit AFTER parenting: Emit on an instance outside the DataModel is silently discarded.
        The ambient asset's six Beams - the pale "winter light" sheets - are STRIPPED from the clone
        (v3.8.4, AmbientVfxBeamsEnabled). The asset itself keeps them.

    - THE FAIRY IS A BEE, and its wings are not rigged (v3.8.4). Assets.GAME.Fairy.Fairy is a body
      Part plus two Cute-Bee_Plane meshes, no Motor6D and no Humanoid, so the flap is driven per frame
      rather than animated. The wings are mirrored across the body's Z axis, so the hinge is its X
      axis and the two take OPPOSITE signs. Rotate the OFFSET about the body origin, not each wing
      about its own centre - that twirls rather than flaps. Offsets must be SCALED by how far the
      model has shrunk since they were measured, because the fairy draws down from 3 studs to 1.8
      across the settle. Applied AFTER the pivot each frame, and measured once at build time rather
      than read back, which would accumulate the flap into the rest pose.

    - TBLOX GUY (v3.8.4) is an R15 rig, and rigs do NOT go through SanitiseProp. SanitiseProp anchors
      every part, and a Motor6D cannot move a part anchored in its own right - an all-anchored rig
      simply does not animate. Anchor the HumanoidRootPart only: that anchors the whole assembly
      through the joints and leaves the limbs free.
        HIS ANIMATION IDS MUST BE READ BEFORE SCRIPTS ARE STRIPPED. The Idle and Wave Animation
        objects are children of the model's own NPC Script, not of the model, so destroying the script
        takes them with it and the lookup returns nil. It failed exactly that way once: no error, no
        warning, a man flying in and standing there.
        He runs the PLAYER'S hover animation, not his own Idle, with the wave layered over it the same
        way the pet animation layers over the player's. The wave plays ONCE (v3.8.5) - looped, it stops
        reading as a greeting by the second pass and starts reading as a stuck animation.
        HE FADES IN (v3.8.7, TbloxFadeSeconds) AND HE DOES IT INSIDE THE FOG (v3.8.8). In an empty
        white room there is nothing for an arrival to come out from behind, so a prop parented at full
        opacity does not arrive, it switches on. But the fade alone was not enough: he was resolving
        at ~72 studs with FogStart at 95, i.e. in clear air, so the player watched a ghost solidify
        mid-frame. BEING INVISIBLE ON THE SPAWN FRAME IS NOT THE POINT - the whole materialise has to
        happen where it cannot be resolved. He now starts ~150 studs out (158 from the lens, 90%
        white) and the fade finishes while he is still 63% white. Anything else added to this shot
        needs both halves.
        MOVING A BEAT MOVES THE FRAMING. ShotAt puts the camera on its own timeline, so changing his
        ARRIVAL from t+12 to t+14 pulled him from 37 studs back in to 27 - undoing v3.8.5's spacing
        with none of the position numbers touched. Re-measure the framing whenever a beat moves, not
        only when a path changes.
        CAPTURE WHAT THE FADE PUTS BACK, PER OBJECT. An avatar is not uniformly opaque: the
        HumanoidRootPart is authored at transparency 1 and must stay invisible, so fading everything
        to a flat 0 ends the fade by making the rig WRONG rather than visible. Decals and Textures
        carry their own transparency and are not covered by their part's - the R15 face is a Decal,
        and omitting it fades the head away while the face hangs in the white. Clothing needs
        nothing; a Shirt draws onto the part surface and rides the part's value.
        Set the alpha BEFORE the reparent - fading from the frame after shows one opaque frame,
        which is the pop being removed.
        HOW FAR AWAY HE STOPS IS TUNED WITH DEPTH, NOT WIDTH (v3.8.5). He first pulled up at forward 4
        / side 12, which is 13 studs from the player and in their face. Width was already spent - that
        put him at x=1515 on a 1528-wide frame, against the right edge - so more of it runs him off
        screen. Forward distance buys separation AND pulls him back toward centre, because the
        off-axis angle falls as depth grows. forward 14 / side 14 / height 6 = 37.5 studs from the
        lens, x=847, and 92 px tall of 729.

    - PLACING ANYTHING IN THIS SHOT MEANS MEASURING IT IN THE STAGE BASIS, not against the player's
      live facing. The player yaws to track the fairy, so "the player's right" is not a fixed
      direction and numbers taken against it do not reproduce. The camera sits over the LEFT shoulder
      and biases its aim toward the fairy, so the player lands LEFT of centre and the RIGHT half of
      the frame is the empty half - that is where a second subject goes.
      Check the projection, not the world offset: 15 studs ahead and 7.5 to the side sounds clear and
      projects to ~90 px from the player on a 1528-wide frame, i.e. behind their head.

    - EASING IS CHOREOGRAPHY, NOT POLISH. Tblox on Quint-out reached his hover point inside the first
      second and parked, so his crossing was over before it could be seen and the only thing still
      moving was the camera - which swung him off frame and back. Sine in-out over the full approach
      is what makes a traversal read as a traversal. Same failure the fairy's approach had in v3.8.1.

    - BOATS  [CONFIRMED, v3.8.46]  (Server.GAME.Boats.BoatService, Client.GAME.Boats.BoatController,
      Client.GAME.Boats.BoatMenuController, Shared.CONFIG.World.BoatConfig)
      Ported from Timber 2 as close to 1:1 as the two codebases allow. Buy a boat at the dock, spawn
      it, sail the ocean around the island.

      FOOTSTEPS  (v3.9.13, Client.GAME.World.FootstepController, Shared.CONFIG.World.FootstepConfig)
      Per-surface footstep samples - dirt on the island, sand on the sandy tiles and the seabed.
      IT DOES NOT PLAY ANYTHING. Roblox's own RbxCharacterSounds owns WHEN a footstep loop runs
      (velocity > 0.5 and MoveDirection > 0.5), its rolloff, and its parenting to the root part, which
      is why footsteps are positional. This only swaps the sample on that loop. Safe because the stock
      script writes SoundId once at creation and never reassigns it - checked, not assumed. Runs for
      every character, since the stock script builds these sounds for everyone on every client.
      HUMANOID.FLOORMATERIAL IS USELESS HERE and this is the trap to know about: every walkable surface
      in the game - island tiles, grass edges, seabed, beach sand - is authored SmoothPlastic, so the
      humanoid reports Plastic everywhere. The obvious implementation is silently wrong on every
      surface. The part underfoot is raycast for instead, at 8Hz and only while the character is moving.
      IDENTIFIED IN ORDER: a FootstepMaterial attribute on the part or up to 4 parents above it; then
      COLOUR (0-255 keys, exact for Color3.fromRGB - 213,194,175 tan is Sand, 235,159,82 orange is
      Dirt); then part NAME (Land/GrassEdge Dirt, Sand Sand, Meshes/stonepath9wad Gravel); then NAME
      PREFIX (Meshes/epicdock2 is Wood); then Roblox material; then Dirt.
      THE STONE PATHS ARE MATCHED BY NAME, NOT COLOUR, because they are tinted per tile - white on one
      plot, sandy on another, BLUE on a locked one. Which is also the answer to why no blue is mapped:
      the blue tiles are LOCKED PLOTS, and a locked plot tints everything standing on it, paths
      included. Blue is a state, not a surface.
      THE PREFIX RULE IS FOR IMPORTED PROPS, whose parts are named after the objects in the source mesh
      - one dock is six different _Plane.NNN names, and a re-export can add more. Matched with sub(),
      not find(): these names contain dots and a dot is a Lua pattern character. NOT matched by colour,
      because every dock part is 163,162,165, Roblox's default grey - a colour rule there would claim
      every untinted part in the game.
      COLOUR OUTRANKS NAME on purpose - every island tile is named Land, so asking the name first makes
      the colour rule dead code. The cost is that retinting a tile silently changes how it sounds;
      anything that must keep its sound regardless of tint takes the attribute, which outranks both.
      Each sample states its own PlaybackSpeed: the stock loop is authored at Pitch 1.85 for Roblox's
      plastic sample, and inheriting it plays a real recording at nearly double speed.
      THE WATER IS NOT A SURFACE. While a character is swimming the footsteps are left exactly as they
      are - the swim sound already covers it. That is also what EXCLUDES THE SEABED, and it is why the
      guard is written as swimming rather than as the seabed: the seabed is one 2048-stud plane named
      Sand, so excluding it by name would take the beaches' sound with it. Read off the humanoid's
      Swimming state, not SwimController, because this runs for every character and SwimController only
      knows the local player; the state replicates, so other players' swims are visible.

      SWIMMING  (v3.8.95 rewrite, Client.GAME.World.SwimController, Shared.CONFIG.World.SwimConfig)
      THE SEA USED TO BE A HOLE IN THE FLOOR THAT KILLED YOU. Roblox swims a character automatically in
      TERRAIN water, and this ocean is a non-collidable Part, so the engine did not think there was any
      water there: measured, walking off the island crossed the surface at -16.9 and kept accelerating
      to FallenPartsDestroyHeight at -500, where the character was destroyed. Marc asked for it.
      THE MODEL IS NEUTRAL AT DEPTH AND BUOYANT NEAR THE TOP. v3.8.59 through v3.8.94 held the swimmer
      chest-deep on a spring reaching the whole column and threw a diver back out. Marc replaced it in
      v3.8.95 with Timber 2's model, because a spring that returns you to the surface is a spring that
      will not let you reach a seabed - and the seabed is the point now.
      THAT WENT ONE STEP TOO FAR, and v3.9.11 put the top of it back after measuring the real thing.
      ROBLOX'S OWN SWIMMING, tested in a 120-stud block of terrain water filled in play mode: an idle
      character rises at 4.9 studs/s, dead steady - a terminal velocity, not a spring - and settles
      0.74 studs under the surface and holds. (Same test: the ENGINE pitches the root, 0.8 degrees idle
      against 90.7 swimming, confirming v3.9.10 independently; and it swims at 15.00 studs/s against a
      WalkSpeed of 19.)
      COPYING 4.9 WOULD UNDO THE SEABED - a 30-33 stud column means a player who stops to look at the
      coral is back at the top in six seconds. So it is a SPRING ABOUT A FLOAT LINE, TAPERED OUT WITH
      DEPTH: pulled toward BuoyancyFloatDepth from EITHER side near the surface (signed, because a lift
      that only pushes up overshoots the waterline and hands the player out of the swim), tapering over
      the last 40% of BuoyancyDepthStuds, and exactly nothing below it. Folded into the WANTED velocity
      so it eases in with the steering and can always be out-swum.
      Measured after: 0.00 studs of drift in 5s at 30, 20 and 12 studs down; rises and settles on 0.75
      from 8 and from 5; pulled back DOWN to 0.75 from 0.66; 0 of 106 frames dropped out of the swim
      while floating; and a dive from the float line still reaches the seabed at 7.4 studs/s.
      ONE MOVER OWNS ALL THREE AXES at infinite force, so gravity never gets a frame. There is NO
      BodyForce here, unlike Timber 2, which needs one because its own mover spends most of its time at
      zero force. Destroyed rather than zeroed on exit: that is what hands the velocity back.
      THE STOCK SWIM STATE IS ONLY AN ANIMATION, AND THAT IS MEASURED. Timber 2 calls
      ChangeState("Swimming") every frame and looks like it gets its swim free; it does not. Held at
      Y +103 with the state re-asserted and no movers, the character fell at 91.6, 143.9 then 196.2
      studs/s - exactly Gravity x t - while the humanoid's own state machine kept overriding back to
      GettingUp, and a forward input moved it 0.3 studs where a plain freefall managed 8.8. Outside
      terrain water the state SUPPRESSES control and supplies only the pose.
      YOU DESCEND BY LOOKING DOWN. MoveDirection is flat, so the steering is tilted into the camera's
      pitch (8 degree deadzone) - Roblox's own terrain-swimming behaviour, and without it the seabed is
      scenery you can never reach. Timber 2 has no equivalent and cannot really dive.
      A JUMP IS A KICK UPWARD, and near the top it is the kick that gets you OUT - without it the water
      is a TRAP: measured on the old model, a player floating a stud from their beach could not climb
      the 1.33 stud bank. Driven off UserInputService.JumpRequest, so this file never has to know which
      controller is in front of the player. That covers touch, but not the way it reads: NOTHING in the
      PlayerModule raises JumpRequest - TouchJump writes Humanoid.Jump and the ENGINE raises JumpRequest
      off that write (measured v3.9.14: one JumpRequest per write, none while idle). Timber
      2's version of this is BROKEN and the bug is not ported - it writes the ascent into a mover whose
      force is zeroed whenever you are steering, so there you cannot rise while swimming forward.
      THERE IS A HARD DEPTH FLOOR (MaxDepthStuds). OceanFloor does not cover the whole ocean - probed at
      (-1500, -3000), inside its own footprint, there is nothing underneath - and without a limit a
      player who looks down and holds forward descends forever.
      THE HEADING GYRO SURVIVED THE REWRITE. The stock state would normally rotate a swimmer and the
      measurement above is why it cannot be trusted to; leaving facing to it reintroduces the v3.8.94
      bug, 41 studs of open sea travelled perfectly sideways.
      AND THE GYRO IS WHY THE SWIM LOOKED WRONG UNTIL v3.9.10. Marc reported the swim as "vertical and
      not swimming". THE ANIMATION WAS ALREADY THE DEFAULT ONE - measured mid-swim, Roblox's own track
      913384386 "Swim" at weight 1.00 - so swapping it would have changed nothing. In terrain water the
      ENGINE pitches the character over and the stock animation supplies the stroke on top of an
      already prone body; outside terrain water nothing does that, and the gyro was aiming at a FLAT
      heading on all three axes at infinite torque, actively holding the swimmer upright. Measured:
      root pitch -15.8 degrees against a target of 0, torso 4 degrees off the root. The crawl was being
      performed, faithfully, by a standing man.
      SO THE GYRO IS AIMED BY WHERE THE HEAD POINTS, not by yaw: along the swim direction while
      steering (which already carries the camera pitch, so a dive is head-first), and straight up when
      not, which is treading water. CFrame.fromMatrix(0, Right, Lean) with X = right and Y = head; Right
      comes off Heading:Cross(Y) because Heading is always flat and unit and that cross can never
      collapse, then Gram-Schmidt against Lean because Lean is EASED and lags out of plane mid-turn.
      Measured after: 0 degrees from vertical idle, 95.5 swimming level, 124.2 diving, 0 again on
      release, and 0 on dry land with both movers destroyed. BodyFollowsSwim = false restores yaw-only.
      THE GettingUp STATE is disabled on entry and re-enabled on exit, on death and on respawn -
      otherwise the humanoid spends the whole swim trying to stand up out of open water.
      JumpHeight AND JumpPower ARE NOT TOUCHED, AND MUST NOT BE (v3.9.14). Zeroing them was how this
      shipped, and it made the water a trap on mobile: Roblox's TouchJump only draws the jump button
      while the humanoid can actually jump (its UpdateEnabled gate reads JumpPower/JumpHeight and the
      Jumping state, and re-runs on every change to either), so the button VANISHED on entering water
      and a phone has no Space to fall back on - reset was the only way out. Measured mid-swim, that
      gate: false as it shipped, true with the jump left alone. Nothing is given up by leaving them,
      because the mover holds all three axes at infinite force and overwrites any humanoid jump impulse
      on the next step; verified that an idle swimmer is held exactly as before.
      ABOARD A BOAT IS NOT SWIMMING - the PlatformStand guard. A seated character is welded to a hull
      floating ON the waterline, so its root is in exactly the range this grabs; without it the driver
      would be dragged out of the seat they are bolted into.
      SEA LEVEL IS NOT REDEFINED. It comes from BoatConfig.GetSeaLevelY, below - a second copy is how
      the boats and the swimmer would end up disagreeing about where the water is.

      UNDERWATER  (v3.8.95, Client.GAME.World.UnderwaterController, Shared.CONFIG.World.UnderwaterConfig)
      KEYED OFF THE CAMERA, NOT THE CHARACTER, and that split is the whole trick: the body decides the
      physics, the camera decides the picture. Surface so your head is clear while the camera is still
      under and the water still looks like water, because it is still what you are looking through.
      Fog 3..250 in cyan, DepthOfField FarIntensity 0.75, a looping ambience at
      SoundService.Ambience.Underwater, and a muffle over the music (v3.8.96).
      EDGE-TRIGGERED, twice per crossing. Timber 2 rewrites Lighting and rebuilds its depth-of-field
      tween on EVERY RenderStepped - sixty tweens a second, each pausing the last.
      SURFACING RESTORES WHAT WAS AUTHORED, captured once at startup rather than hardcoded, so retuning
      the sky in Studio just works. Timber 2 hardcodes its surface values and has already drifted: it
      restores FogStart 250 over an authored 350, so the authored number is never seen again.
      THE MUFFLE NEEDED NO CODE CHANGE. There was no SoundGroup in this place at all, and every sound in
      the game is a clone - except music, which RIVET's PlaylistController plays IN PLACE. So
      SoundService.MusicSoundGroup was created and the thirteen Playlists.Music sounds assigned to it: a
      property on thirteen instances, no script touched, no RIVET edit. SFX stay dry, as in Timber 2.

      THE OCEAN SURFACE  (Client.GAME.World.OceanController, Shared.CONFIG.World.OceanConfig)
      ONE PLANE. A second one was added in v3.8.95 - an invisible plane 1.5 studs down carrying visible
      textures at half drift, which is what sells depth in Timber 2 - and TURNED OFF AGAIN in v3.8.97,
      because at this place's texture opacity it draws a visible SECOND SEA rather than a hint of one.
      Timber 2's textures sit at 0.95/0.90, nearly invisible; these are authored at 0.65, so a second
      layer at 0.60 was more opaque than the surface itself and every sea texture asset was being drawn
      twice. The geometry was right (1.5 studs apart, exactly half amplitude) - only the transparency
      was wrong. OceanConfig.UnderLayer keeps the code, the finding and the value to avoid.
      THE SURFACE IS OPAQUE (0). v3.8.95 opened it to 0.3 on the argument that an underwater world under
      an opaque lid is invisible from above; Marc's call in v3.9.4 was to close it again, so the sea
      reads as a surface and what is under it is found by going in. Applied to the client's copy, so it
      is one config number either way.
      OceanTop ITSELF IS NEVER DELETED, only hidden - Transparency 1, its textures at 1, CanCollide off.
      It is the template both client planes are cloned from AND the sea-level authority that
      BoatConfig.GetSeaLevelY measures; remove it and there is no ocean and five systems silently fall
      back to the hardcoded -16.92. It is still CanQuery true, so it is an invisible raycast-hittable
      plane at sea level - nothing is hurt by that today because the probes that matter use
      RespectCanCollide, but a new downward ray that does not will find water and call it ground.

      LIFE IN THE WATER  (Client.GAME.World.FishController + SeabedDecorController, and their configs)
      TWO CLIENT-ONLY POPULATIONS streamed around the player, both raycasting onto Workspace.OceanFloor
      and sharing nothing else. Nothing replicates, nothing is authoritative, and neither container is
      authored - they are built at runtime precisely so they can never be saved into the place.
      FISH: 45 within 250 studs, schooling without any flocking maths (one spawn in three leads, the
      rest track its position plus a fixed offset), swimming a generated stroke written to Motor6D
      .Transform rather than any animation asset. FishConfig.SpawnModels is an ALLOWLIST: a model put in
      Assets.GAME.Fishes waits until it is named before it goes in the sea.
      NO FISH MODEL SAYS WHICH END IS THE NOSE, and no two of Marc's are built the same way - Fish1 lies
      along Z, the carp and the nibble fish stand on their tails. So FishConfig.ModelAxes declares, per
      model, which local axis the MOUTH points along and which the BACK points along, read off the model
      as it sits with its rotation cleared, and the controller derives the aiming CFrame from those two.
      Anything not listed uses DefaultAxes, the Roblox-standard nose-at-+Z pose. THIS IS A SEPARATE FACT
      FROM WHAT THE MODEL LOOKS LIKE: the axes are declared in the PIVOT frame you can see, the swim
      drives the PrimaryPart, and on the carp and the nibble fish those differ by 90 degrees. The nibble
      fish's offset happened to cancel out and it was always right; the carp's did not, which left it
      nose-to-the-rear and upside down against its own Base - Marc reported it as swimming backwards
      (v3.9.7). The same two axes also decide which joint is the tail and which axis the stroke sways
      about, so a fish declared here is not then wrong again in the animation.
      v3.9.0's NoseFacesPositiveZ was one bit for the whole game and could not describe any of that.
      It is gone; ModelAxes replaces it.
      SEABED DECOR: up to 380 within 200 studs, drawn from Assets.GAME.UnderwaterAssets. Unlike the
      fish there is NO allowlist - the folder is a palette and anything dropped in it is scattered at
      once - but SeabedDecorConfig.Weights biases how often each is drawn. Each piece takes one uniform
      scale from a biased draw, a random yaw and a partial lean onto the seabed normal, and is dropped
      so its LOWEST CORNER after rotation meets the floor. All of it is CanCollide, CanQuery and
      CanTouch false, so nothing in the game can raycast into the scenery - which is also why spacing
      is kept in a grid in the controller rather than asked of the engine. Spacing is carried per piece
      and the LARGER of any two claims wins.
      Nothing is built while the player is more than 12 studs above the waterline. With an opaque
      surface it would be a few hundred parts nobody can see.
      CORAL (six meshes) is placed once and then scenery - no per-frame work at all, which is why the
      budget can be eight times the fish budget. Scale 0.55-2.3 biased toward SMALL, so the big ones
      read as landmarks.
      KELP is the exception to nearly all of that. It IS CLUMPED: one accepted draw plants a stand of
      4-9 stalks inside 8 studs, packed to 2.2 against each other, with 45 studs kept between stands or
      they merge back into the even field that clumping exists to break up. Every stalk is validated on
      its own, so a stand running off a shelf comes up short instead of hanging over it. It is also 19
      studs tall unscaled against 1.5-11.4 for the coral, so SeabedDecorConfig.Overrides restates its
      geometry: 0.7-1.4 biased toward TALL (the opposite of the coral - short kelp just looks like it
      failed), a depth floor of 18, and almost no lean, because kelp grows up toward the light. The
      seabed measures 30-33 studs deep across 93% of itself and 33.4 at its deepest, so the water
      column is about two kelp tall and the surface-clearance test does real work here.
      KELP IS A SKINNED MESH with a five-bone chain and NO Animation asset, so nothing would ever play
      it. SeabedDecorController writes Bone.Transform directly instead: small angles that COMPOUND up
      the chain, phase staggered by depth so the bend travels, two axes so the tip traces an ellipse.
      0.041 ms a frame for 130 bones in range. It is the only per-frame work in the system, it stops
      beyond 140 studs and above the waterline, and SeabedDecorConfig.Sway.Enabled turns it off.
      Model:ScaleTo IS ABSOLUTE. Multiply through GetScale(), never set outright: an imported asset
      does not arrive at 1 - the kelp sits at 0.0116 - and setting it made 2048-stud stalks (v3.9.6).
      "IS THERE SEABED BELOW THIS POINT" IS NOT AN ISLAND TEST, and believing it was is what had fish
      swimming through the land until v3.9.5. THE REEF RUNS UNDERNEATH THE ISLANDS, so a point in the
      middle of one answers yes. Measured on the shore plot: the floor probe accepted 4000 of 4000
      sampled points and 27.6% of them were inside an island. Both populations now also test for OPEN
      WATER - a sphere around the destination, because a ray that starts inside a part does not hit it
      and that is the exact case - and the fish additionally test the straight line to it, since both
      ends can be good water with a headland between them and a hop is a linear tween.

      THIS IS NOT ROBLOX'S VEHICLE SYSTEM AND THERE IS NO WATER SIMULATION. Three legacy BodyMovers
      ride the hull's Root part: a BodyPosition pinned to sea level on the Y axis ONLY - that is the
      entire flotation model - a BodyGyro owning heading and tilt, and a BodyVelocity owning
      horizontal thrust. A stationary boat rocks because of two sin(tick()) terms on the gyro, not
      because anything is simulating a sea. The ocean is a flat plane.
      THE DRIVER'S CLIENT IS THE SIMULATION. The server hands network ownership to whoever holds the
      wheel, which is why steering feels immediate rather than round-tripped. Preserve this above all
      else if any of it is rewritten - it is the whole feel of the system.
      Nothing about the movement is authoritative, and that is accepted: a driver can shove their own
      hull about. Purchases, ownership and beaching all live on the server.

      MULTIPLAYER SENDS INPUT, NEVER POSITION. The driver relays a two-axis move vector at 5 Hz and
      every other client re-runs the same maths locally for boats within 300 studs, so a late packet
      cannot make a hull judder - it keeps sailing on its last input until the sync goes stale at 2s.

      SEATS ARE NOT Seat OBJECTS. Each is a part with an Occupant ObjectValue and a Motor6D welding
      the character, plus PlatformStand. Jump exits, matching every other seat in the game. The
      beaching sweep CLEARS THE SEATS FOLDER BEFORE DESTROYING THE HULL, which is what releases a
      passenger rather than deleting them along with it.
      Because they are not Seats, NO SIT POSE HAPPENS BY ITSELF. Each seat carries its own Animation
      child and the controller plays it on the owning client; a seat without one is simply still, and
      nothing warns about it when a new hull is imported. The default Animate script is DISABLED for
      the duration and its leftover tracks stopped - out-prioritising it is not enough, it holds its
      idle at full weight and only loses the joints the seat animation keyframes.
      AND THE DEFAULT CHARACTER SOUNDS HAVE TO BE SILENCED FOR THE SAME REASON (v3.8.57). Roblox's
      RbxCharacterSounds stops every looped movement sound on the SEATED state, and PlatformStanding
      has NO ENTRY in its state table at all - so the footstep loop is never stopped, and its updater
      keeps it audible on "velocity > 0.5 AND MoveDirection > 0.5": the welded character's velocity IS
      the hull's, and the movement key is the one steering. Marc heard footsteps while driving.
      MUTED, NOT STOPPED - that updater re-Plays a stopped sound the next frame, but never writes
      Volume, so zero is a level it does not argue with. Asserted every frame beside PlatformStand and
      restored on LeaveSeat through the same BaseVolume stash the hull sounds use.
      Scope is BoatConfig.SilencedCharacterSounds (Running, Climbing, Swimming): only the LOOPED ones
      need it, since one-shots fire on state transitions that cannot happen while PlatformStanding, and
      Died still belongs to the player. FreeFalling is excluded because its own updater owns its Volume.
      THE GENERAL RULE, now that it has bitten twice: anything Roblox drives off the humanoid's STATE
      is off in this game while somebody is aboard, because the state is PlatformStanding and almost
      nothing handles it. Expect the next one to need silencing by hand too.
      SITTING DOWN DISABLES EVERY OTHER SIT PROMPT AND THE DOCK PROMPT, client-side so it stays
      per-player. The dock one is not cosmetic: opening the catalogue fires DespawnBoat, which would
      delete the hull out from under whoever is driving it.
      THE WHEEL IS THE ONE SEAT THAT IS NOT SHARED (v3.8.58). Anyone may take a PASSENGER seat on
      anyone's boat - that is what a four-seater is for and the server allows it on purpose - but the
      DRIVER seat is owner-only. SitInSeat always refused a foreign driver; what it could not do was
      stop the prompt being OFFERED, so every player saw "Drive" over every hull in the bay and got
      silence on pressing it. Marc reported it.
      HIDDEN RATHER THAN MADE INERT, which is the opposite of the processor panel's button and
      deliberately so: a panel is a display and should look whole, while a ProximityPrompt is a call to
      action and one that cannot be answered is only noise.
      Ownership is read from the Owner ObjectValue - the same value the server tests, so the button and
      the rule cannot disagree - falling back to the hull's NAME, which SpawnBoat sets and which lives
      on the model rather than in a child that may not have replicated yet.
      ASSERTED ON A SWEEP (BoatConfig.DrivePromptSweepSeconds), not when the prompt arrives:
      DescendantAdded can fire before the Owner value the answer depends on, and a wrong answer there
      would stand for the session. The sweep walks the BOATS folder only and asserts both directions,
      the same shape the processor panels use.
      THE SERVER TEST FAILS CLOSED as of the same version. It used to skip the check entirely when
      Owner was missing or unset - safe only because SpawnBoat always sets it - and now falls back to
      the hull name and refuses when neither matches.

      THE WHEEL IS THE ONE PART OF A HULL THAT IS NOT WELDED DOWN - a Motor6D ("WheelMotor" on the
      Root) holds it so it can turn, with the authored offset baked into C0. Every client sweeps its
      own copy from inside ApplyMovement, off the move vector that is already being relayed, so it
      costs no network traffic; C0/C1 are properties rather than physics, so client writes stay local.
      IF A FUTURE BOAT'S WHEEL WINDS BACKWARDS, IT IS THE SIGN. The wheel spins about its own local X
      axis, and that axis faces the bow on one of our hulls and the stern on the other - so it is
      measured per model in PrepareWheel after the yaw offset and left on the part as WheelSign.
      The driver's animation is a hand following the wheel's RIM, not an idle, and its first and last
      frames do not meet. Its clock is stopped and the FRAME IS PICKED FROM THE WHEEL ANGLE, so the
      arm sweeps exactly as far as the wheel does and never repeats. See v3.8.25.

      BEACHING IS MEASURED FROM THE SEA, NOT FROM THE BOAT (v3.8.46). A grounded hull is pushed up by
      the solver, and the deeper the hull the further it goes: the Boat's root rises 2.40 studs above
      its float height, the PirateShip's 8.03. A probe a fixed distance below the ROOT therefore got
      WEAKER the bigger the ship, and the pirate ship could sit on the middle of the island forever.
      The probe now ends at a fixed depth below sea level, which is identical for a hull floating
      normally and as long as needed for one that has ridden up. A second test covers the shape no
      downward probe from the middle can catch - a long ship wedged bow-first with its centre still
      over water: nothing but ground holds a boat above its float height, so a hull sitting high for
      two consecutive sweeps is beached. The count lives ON THE INSTANCE as a LiftedChecks attribute.

      A SHIP HAS ONE SOUNDTRACK, authored as the SoundId of the Music sound in its model. The track
      picker ported from Timber 2 in v3.8.26 - gramophone note, MusicPrompt, GalleonMusic panel and
      the ChangeBoatMusic remote - was removed whole at Marc's request in v3.8.46, and the gramophone
      prop it was built around (the MusicHold MeshPart) in v3.8.48. THE MUSIC ITSELF STAYS: the Sound
      was reparented onto the Root before the prop was destroyed, and BoatController resolves it by a
      RECURSIVE FindFirstChild on BoatConfig.MusicSoundName, so it never depended on the gramophone.
      Nothing chooses music at runtime, so every prompt on a hull is now a SitPrompt on E and the
      OnePerButton clash that forced the music prompt onto G is gone with it.

      THE DOCK IS ON PLOT 2,0 AND ADDS NO GEOMETRY. That tile already has a jetty modelled into it,
      so BoatDock is an invisible prompt anchor over the existing pier plus a SpawnPos out over the
      water and a Cam for the preview. The tile must be PERMANENTLY coastal - most of the island's
      edge is only water because the player has not expanded there yet, and a dock facing land they
      later buy would spawn boats inside their own plot. Plot +Y is world +Z, and no template exists
      at 1,-1 or 2,-1, so 2,0's southern water can never be built over.

      THE UI IS TIMBER 2'S, COPIED IN BY HAND (Marc). GameUI.BoatMenu is the card list, GameUI.Boat is
      the driving HUD, GameUI.ChooseBoat is the preview. BoatMenuController is a PORT of Timber 2's
      BoatMenuClient onto RIVET's plumbing - its field names are Timber 2's and address instances
      nobody here authored, so do not tidy them.
        ChooseBoat is a FRAME, not a ScreenGui as it is in Timber 2, and it is flattened - no Main
        wrapper. It toggles with .Visible.
        THE PREVIEW BLACKOUT HIDES RivetUI, NOT GameUI, because GameUI is where the preview panel
        itself lives. Hiding GameUI would hide the thing being shown.
        Boat.Compass drives itself off the camera from its own CompassUpdater LocalScript and needs
        nothing from GAME code.

      Card icons are PLACEHOLDERS that do not depict the actual hulls (Timber 2's River Boat and
      Galleon renders, against Marc's own imported models). Deliberate, and a two-line swap in
      BoatConfig. The pirate ship has no Robux dev product yet, so its card reads "Coming Soon" and
      the button refuses rather than opening a Roblox dialog that can only fail.

    ----------------------------------------------------------------------------------------------
    PLATFORM SUPPORT - CONSOLE AND MOBILE  (v3.8.69)
    ----------------------------------------------------------------------------------------------
      READ THIS BEFORE ADDING ANY NEW INPUT, so you do not re-audit what is already covered.

      Almost nothing in GAME code needs to know what platform it is on. Three routes carry console
      and mobile for free, and a new feature that uses one of them needs no platform work at all:

        1. MENU BUTTONS. Console drives menus with the gamepad VIRTUAL CURSOR
           (GamepadService:EnableGamepadCursor, handled by MenuController on open/close). Any button
           wired with .Activated or .MouseButton1Click therefore works on a pad and on touch with no
           extra code. This is why there is no GUI selection navigation anywhere - no Selectable, no
           NextSelectionUp - and adding some would be a step backwards.
        2. WORLD CLICKS. InputService.Clicked / .Released already fire on ButtonR2 as well as mouse
           and touch. ResourceNodeController and ItemSpawnController use them and needed nothing.
        3. JUMP. SwimController and BoatController hang off UserInputService.JumpRequest, which
           ButtonA fires.

      WHAT NEEDS DELIBERATE WORK is anything that reads raw UserInputService input. Two systems did,
      and both were unplayable on console until v3.8.69:
        - MegaTreeController accepts ButtonR2 alongside MouseButton1/Touch. Without it the biome
          boss - and therefore every biome past the first - could not be hit on a controller.
        - PlacementController places on ButtonR2 and cancels on ButtonB. Its ghost is aimed with the
          CHARACTER's facing rather than the cursor, so nothing else was needed for accuracy.

      PROMPT GLYPHS: put an ImageLabel next to the control and hand it to
      KeybindIconManager.BindImageToKeybind(Image, { Enum.KeyCode.X, ... }). It picks Xbox or
      PlayStation art automatically and hides itself on mobile. Art exists for DPad, L1/R1, X, B, Y
      and a short list of keyboard keys - there is NO art for ButtonA, the triggers or the sticks, so
      a glyph bound only to those silently stays hidden. Existing glyph:
      GameUI.PlacementPrompt.Cancel.Keybind.

      MOBILE: there is no separate mobile UI and there should not be one. Bind an action with
      CreateTouchButton = true and RIVET's TouchButtonManager styles and positions the generated
      button; set its label with ContextActionService:SetTitle. MenuController already rescales the
      shared HUD on mobile.

      CONSOLE UI SIZE: PlatformUiScaler handles TV scale and overscan globally. Do not add
      per-frame console branches. A frame authored at position scale (0,0) is treated as
      runtime-positioned and left alone, which is what keeps the cursor-following hints attached to
      what they point at.

      WORDING: never write "Click" into player-facing text. PlacementController.PlaceVerb is the
      pattern - branch on InputService.Platform for Click / Tap / Press.

      NOT VERIFIED ON HARDWARE. Studio has no gamepad and no touchscreen, so every platform switch
      in testing was forced by hand. The touch-button arc is tuned by arithmetic, not by eye.

  ------------------------------------------------------------------------------------------------
  14p. SETTINGS, UPDATE LOG AND REDEEM  [CONFIRMED - implemented v3.9.17, ported from Timber 2]
  ------------------------------------------------------------------------------------------------
    One menu, GameUI.Settings, with three tabs: the settings rows, the update log, and code redeem.
    Opened from RivetUI.GameBars.SettingsBar in the bottom-right corner.

    THE MODEL IS RIVET'S, NOT A NEW ONE. Shared.RIVET.Player.PlayerSettings already existed - it is
    an earlier port of the same Timber 2 module - and it does the whole job:
      SERVER  PlayerSettings.GetSetting(Player, Name)
      CLIENT  PlayerSettings.GetSetting(Name) ; PlayerSettings.BindToUpdate(Name):Connect(fn)

    ADDING A SETTING IS THREE THINGS, and missing any one fails quietly:
      1. a validator in PlayerSettings.ValidSettings
      2. a default in CONFIG.Data.PlayerDataTemplate.Settings
      3. a correctly-named Frame in GameUI.Settings.Inner.SettingsFrame.Hold

    STEP 1 NO LONGER MEANS EDITING RIVET (v3.9.146). ValidSettings is a plain table and the server's
    OnServerEvent indexes it at FIRE time, so Server.GAME.GameBootstrap can register a game-specific
    validator onto it at boot - which is what PotatoMode does. PlayerSettings' own header asks for
    exactly this, calling its game-specific list "a KNOWN WART" that belongs in CONFIG. Prefer this
    to editing the RIVET whitelist for anything only this game has.

    THE ROW'S NAME IS THE SETTING NAME, AND ITS SHAPE IS ITS CONTROL. SettingsMenuController walks
    the Hold and asks three questions of each Frame, first match winning:
      a child called "Bar"     -> slider, stores 0-1
      a child called "Button"  -> toggle, stores a boolean
      a child called "Button1" -> N-way,  stores the digits after "Button"
    There is no registration list. A row matching none of the three is skipped in silence, and a
    toggle that also owns a child called "Bar" is read as a slider.

    VALIDSETTINGS IS THE WHITELIST and that is the entire security model. An unknown name is dropped
    without reply; a known one can only ever store what its validator returns. Nothing downstream
    re-validates, so nothing downstream has to.

    THE EIGHT SETTINGS AND WHAT EACH ONE ACTUALLY DOES. A setting with no consumer is a lie:
      Music                SoundService.MusicSoundGroup.Volume
      SFX                  SoundService.SfxSoundGroup.Volume
      CameraShake          ItemSpawnController + PowerController (both already honoured it)
      Particles            ParticleController's emitter sweep, plus seven burst effects that ask
      UnderwaterDetail     FishController 45 fish / 250 radius -> 18 / 150 ; SeabedDecor 380 -> 150
      ReduceOrbs           ResourceNodeCatalog.MaterialPop icon cap 8 -> 2
      NPCSimulationRadius  DetailCull.NpcRadius 300 / 800 / 1400 - other islands' workers, gold trees
                           and rainbow nodes
      PotatoMode           GlobalShadows off, DepthOfField + Blur off, water flat, AND forces the four
                           above to their cheap values (v3.9.146)

    POTATO MODE FORCES FOUR SETTINGS WITHOUT WRITING THEM, and this is the one thing to know before
    touching any consumer. It overrides Particles, UnderwaterDetail, ReduceOrbs and NPCSimulationRadius
    at the point of READING, so the player's own four choices survive it being switched on and come
    back untouched when it goes off. Their rows keep showing what the player actually picked.

    SO ANYTHING READING THOSE FOUR MUST READ SettingsApplyController.GetSetting / .BindToUpdate, NOT
    PlayerSettings. The two functions are shaped identically - one word changes - and BindToUpdate
    additionally fires when potato mode flips, which every consumer that CACHES the value depends on.
    Music, SFX and CameraShake are not forced and may keep using PlayerSettings directly.
    What it switches, and why each property is safe to own, is in CONFIG.World.DetailCullConfig.Potato.

    NIL IS "NOT LOADED", NOT "OFF". Every consumer compares against false explicitly and defaults to
    the full-quality path, so the first seconds of a session before the profile replicates look the
    way they did before the setting existed.

    APPLYING IS SEPARATE FROM DRAWING. SettingsApplyController owns the two SoundGroup volumes and
    potato mode's world state; SettingsMenuController only writes the setting and draws the control. Timber 2 mixed them, and
    that is why joining its game fires four notifications at once - its load pass calls the same
    functions its click handlers use, and those both apply the value and raise a toast. There are no
    toasts here: the slider moves, the button flips, the volume changes.

    TWO SOUNDGROUPS, NEVER A TAG SWEEP. Do not port Timber 2's startup walk over five service trees
    that tags every Sound and caches its volume - it misses everything created later, which is why it
    also needs a _G.SFXVolume global. A SoundGroup covers sounds that do not exist yet and a clone
    inherits its group for free. Group volume MULTIPLIES with per-sound volume, so PlaylistController's
    ducking, AudioBlackout's mute and UnderwaterController's ambient tween all keep working under it.

    MasterConfig.Systems.PlayerSettings IS ONLY HONOURED ON THE CLIENT. RivetBootstrap has no branch
    for it, so Server.GAME.GameBootstrap requires the module itself, still gated on the same flag.
    Remove that and every setting silently stops saving. See RIVET_OVERVIEW section 5.

    UPDATE LOG: CONFIG.Progression.UpdateLogConfig.Entries is an ordered array, the index IS the
    update number, #Entries is "current", and the player's LastUpdatePlayed is one integer compared
    against it. That is the whole unread feature - one badge however many updates were missed.
    ADD ENTRIES AT THE END ONLY. Inserting one in the middle marks every player unread and renumbers
    everything after it; removing one strands players whose counter is now higher than the count.
    Set TimeAdded to os.time() on the day you ship, or the panel says "52 Weeks ago!".
    An entry MAY carry Icon = "rbxassetid://...", a large square at the left of the detail pane's head.
    THE DETAIL PANE IS NOMNOMNOM'S LAYOUT, measured off a screenshot of their panel and reproduced as
    fractions of the pane: Hold > Header > { Icon (0.50 of pane height, square, black 4px UIStroke in
    BORDER mode), TextColumn > { Title, Date } centred }, then WhatsNew centred, then ContentHold with
    its bullets centred too. So the controller finds Title, Date and Icon RECURSIVELY - they are not
    direct children of the Hold.
    BULLET ALIGNMENT LIVES ON ContentHold.Example, the template every line is cloned from. Change it
    there, once, rather than on each clone in View().
    DO NOT REDESIGN THIS INTO SOMETHING TIDIER. It was guessed at three times before the screenshot
    arrived, and Marc asked for the port each time, not an interpretation.
    THEIR Icon IS {1,0},{0.8,0} AND OURS CANNOT BE. A scale height inside this Hold is circular - the
    Hold is AutomaticSize = Y - which is the same trap as the v3.9.16 rewards track. It is 180 authored
    pixels here, which FitScroll renders at 225 against a 452px pane: their 0.50.
    A SQUARE CANNOT MATCH BOTH OF THEIR FRACTIONS. Their pane is 720x534 and ours 542x452, so 0.365 wide
    and 0.50 tall cannot both hold. Height wins - it sets the rhythm of everything below it.
    An entry without an icon hides it; the UIListLayout skips an invisible child, so the text closes the
    gap by itself and there is no second code path for that case.
    THE PANEL RENDERS IN THE EDIT VIEWPORT. StarterGui draws as an overlay with real AbsoluteSize, so a
    layout change can be SEEN without a playtest: fill in Title, Date, one bullet and one list row, run
    FitScroll's arithmetic by hand, and capture. Both layout bugs above were found that way.
    THE PANEL OPENS ITSELF ONCE PER JOIN when there is unread news (v3.9.125, ported from nomnomnom).
    Four guards, all of them load-bearing: after the GameIntro curtain, only for a profile whose
    TutorialStep is already finished (nil is "not replicated", NOT zero - see v3.9.98), and only if
    MenuState.IsAnyOpen() is false when the timer lands, so it never closes something the player
    opened themselves. It fires MarkSeen, which is what stops it repeating. UpdateLogConfig.AutoOpen
    turns it off.

    REDEEM: codes live in CONFIG.Progression.CodesConfig, NOT in a live fetch. Timber 2 pulls its
    list off a Trello card with the API key and token in the URL in plain text; besides the
    credential, a failed fetch throws inside OnServerInvoke, which surfaces as an error in the
    client's InvokeServer, which leaves the redeem button permanently debounced. CodeService records
    a code as used only AFTER the grant succeeds, and reserves a limited code's use with UpdateAsync
    rather than check-then-increment. Matching is case-insensitive; CodesUsed stores the canonical
    spelling so "timber" and "Timber" are one code. CodesUsed is deliberately NOT replicated.

    A SUCCESSFUL REDEEM RETURNS TWO VALUES (v3.9.147): the message, and the reward list. A
    RemoteFunction carries every value its handler returns, so the loot banner needed no new remote and
    cannot race the reply. Every REFUSAL path still returns a bare string, which is what keeps the
    client's type(Reply) ~= "string" guard meaningful - so a new refusal must return a string alone.
    The list is the AUTHORED Info.Rewards, correct only because GrantRewards is all-or-nothing: by the
    time it is sent the grant has already returned true, and a partial grant took the Full branch.

    ALL FOUR PAYOUTS NOW SHOW THE SAME BANNER - gifts, group chest, follow chest and codes - through
    RewardsController.ShowLoot(Rewards, Title, HoldSeconds) plus a separate PlayFireworks. Keep them
    separate: plenty of things show loot that should not set off fireworks. LootBanner is ZIndex 30
    against a menu's 3, so it reads over an open panel and no caller has to close one.

    THE SETTINGS PANEL'S CANVAS IS MEASURED, NOT AUTOMATIC AND NOT AUTHORED. AutomaticCanvasSize is
    the WRONG answer here, and this is the one place in this game where that is true: the rows are
    hand-positioned in units of the Hold's height and deliberately overflow it, and the Hold is sized
    in SCALE on the axis that would be automatic - a circular measurement that pinned the canvas to
    one window in v3.9.16.

    SettingsFrame.CanvasSizer (v3.9.31) SOLVES IT AND IS STILL THE ANSWER. It measures the lowest
    point any row reaches, divides by the frame height, and only ever GROWS the canvas - re-running on
    the frame resizing, the Hold resizing, and Hold.ChildAdded / ChildRemoved.

    SO ADDING A ROW NEEDS NO CANVAS WORK. This note used to say a seventh row meant raising
    CanvasSize.Y by hand to ~1.15; that has been untrue since v3.9.31 and was corrected in v3.9.146
    when PotatoMode became the eighth row. Author the row and CanvasSizer finds it. The authored
    CanvasSize stays {0,0},{0,0} on purpose - it is a starting value, not the answer.

    THE UPDATE LOG'S TWO SCROLLERS ARE THE NORMAL PATTERN, not that one: UIListLayout with OFFSET
    padding on a Hold with AutomaticSize = Y, AutomaticCanvasSize = Y, Active = true, and a UIScale
    fitted to the frame height so the authored pixel sizes follow the screen.

  ------------------------------------------------------------------------------------------------
  15. OPEN QUESTIONS / DECISIONS TO MAKE  [TBD]
  ------------------------------------------------------------------------------------------------
    - Final game name.
    - Player-facing currency names and Robux monetization specifics.
    - Inventory UI/UX, Merchant sell/buy flows, and exact item/economy balance.
    - MVP / first-playable scope: which plots and events ship first (per-system, decided later).
    - Biome count, themes, and names.
    - Mega Tree regen timing + reward/buff design.
    - Additional material/resource names beyond the starter backend catalog.
    - GAME folder scaffolding: RESOLVED v0.1.0 (see section 14).

============================================================================================ ]=]
