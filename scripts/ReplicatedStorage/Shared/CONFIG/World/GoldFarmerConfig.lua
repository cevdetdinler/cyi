-- GoldFarmerConfig.luau
-- The Golden Farmer: carries well water to trees and turns them gold, doubling what they drop.
--
-- Values copied from Assets.GAME.GoldTree rather than guessed, so a gilded tree matches the authored
-- reference exactly.
--
-- Used by:
--   Server.GAME.Workers.GoldFarmerService
--   Client.GAME.Workers.GoldTreeController

local GoldFarmerConfig = {}

GoldFarmerConfig.Enabled = true

-- His collision group, so players walk THROUGH him rather than being body-blocked.
--
-- Named here rather than spelt inline, because the one time a group name was written by hand in two
-- places they drifted by a single letter and every player started colliding with the workers. The
-- PLAYER group is not named here at all - it belongs to WorkerConfig.CollisionGroups and is shared,
-- and there must be exactly one spelling of it in the codebase.
GoldFarmerConfig.CollisionGroup = "GoldFarmer"

-- WHERE HE LIVES
GoldFarmerConfig.WellCoords = "0,3"
GoldFarmerConfig.WellModelName = "Well"
-- In Workers alongside the other rigs, not WorkerClothing - it is a whole worker now rather
-- than a costume.
GoldFarmerConfig.RigFolder = "Workers"
GoldFarmerConfig.RigName = "WellWorker"

-- THE LOOP
-- One tree per trip: he fills the bucket, walks to a tree, splashes it, and walks back. The return
-- journey is the point - it is what makes him feel like a farmer rather than a spawner.
-- One bucket does three trees. The overhead counts what is left in it, so the trip back to the well
-- reads as running dry rather than an arbitrary pause.
GoldFarmerConfig.TreesPerBucket = 3

-- THE FULL STATE (v3.9.403): what the overhead shows instead of the bucket count while the island is at its
-- MaxGoldTrees cap and he cannot gild anything more. A red gradient over the label's white text, so it
-- reads as "stopped", not as another count.
GoldFarmerConfig.FullText = "MAX LIMIT" -- [Marc: "you can make MAX LIMIT"]
GoldFarmerConfig.FullGradient = ColorSequence.new(Color3.fromRGB(255, 120, 110), Color3.fromRGB(220, 40, 40))

-- WHICH NODE CATEGORIES THE FARMER WILL GILD, and what share of the cap each may hold.
--
-- Shares rather than fixed counts, so ONE upgrade still drives the whole thing. MaxGoldTrees stays
-- the total and the split is derived from it - no re-pricing, no second upgrade to level.
--
-- 0.6 / 0.4 mirrors what a full plot actually holds: 62 wood nodes against 42 stone. So at the base
-- cap of 5 that is 3 wood and 2 stone, and at the maxed 20 it is 12 and 8.
--
-- Mushroom is left OUT rather than forgotten: mushrooms are their own progression and doubling them
-- through the farmer would cut across it. Add a share here if that changes.
GoldFarmerConfig.GildCategories = {
	Wood = 0.6,
	Stone = 0.4,
}

-- HOW MANY OF ONE CATEGORY IN A ROW before he prefers a different one.
--
-- Without this he works strictly nearest-first, and since the well is fixed at 0,3 among the
-- wood-heavy starting tiles, a late-game player would watch him gild the same near cluster of trees
-- forever and never once see a gold rock - the far half of a 104-node plot is structurally
-- unreachable by a nearest-first rule.
--
-- Three is enough to look purposeful rather than twitchy, and still guarantees stone shows up.
GoldFarmerConfig.SwitchAfterInARow = 3

-- Per-category caps from the total, with UNUSED ALLOWANCE SPILLING OVER.
--
-- The spill matters early: a player with no stone unlocked would otherwise be held to 3 gold trees
-- out of a cap of 5, which is a straight nerf to players who have not reached the change yet. Any
-- share that has no nodes to spend it on is handed to the categories that do.
function GoldFarmerConfig.GetCategoryCaps(Total, Available)
	Total = math.max(0, math.floor(tonumber(Total) or 0))

	local Caps, Claimed = {}, 0
	local ActiveShare = 0

	for Category, Share in pairs(GoldFarmerConfig.GildCategories) do
		if not Available or Available[Category] then
			ActiveShare += Share
		end
	end

	if ActiveShare <= 0 then
		return Caps
	end

	for Category, Share in pairs(GoldFarmerConfig.GildCategories) do
		if not Available or Available[Category] then
			-- Floored, with the remainder handed out below, so the caps always sum to exactly Total
			-- rather than losing one to rounding.
			local Value = math.floor(Total * (Share / ActiveShare))
			Caps[Category] = Value
			Claimed += Value
		end
	end

	-- Remainder to the largest share first, so a cap of 5 splits 3/2 rather than 2/2 with one lost.
	local Order = {}
	for Category in pairs(Caps) do
		table.insert(Order, Category)
	end
	table.sort(Order, function(A, B)
		return GoldFarmerConfig.GildCategories[A] > GoldFarmerConfig.GildCategories[B]
	end)

	local Index = 1
	while Claimed < Total and #Order > 0 do
		local Category = Order[((Index - 1) % #Order) + 1]
		Caps[Category] += 1
		Claimed += 1
		Index += 1
	end

	return Caps
end

-- The label and icon inside the overhead billboard.
GoldFarmerConfig.OverheadGuiName = "CountBBG"
GoldFarmerConfig.OverheadLabelName = "TextLabel"

GoldFarmerConfig.RefillSeconds = 2
-- How far into the splash the water actually lands.
--
-- The gold used to appear at the END of the animation, a full 1.4s after the sound - so the
-- two read as unrelated events. The pour happens early in the animation, so the gold should
-- too, and the rest of the animation is him straightening up.
GoldFarmerConfig.SplashGildAt = 0.55

GoldFarmerConfig.SplashSeconds = 1.4
GoldFarmerConfig.WalkSpeed = 9
GoldFarmerConfig.ReachStuds = 9
GoldFarmerConfig.SearchRadius = 200
-- HOW CLOSE COUNTS AS "AT THE WELL" (v3.9.34), where ReachStuds above is the answer for a TREE.
--
-- One number was being asked to mean two things. The well target sits on a ring of radius Standoff
-- (~7.6) around the well and always on HIS side of it, so the distance measured against it is his
-- radial distance from that ring - not from the well. Judging that with the 9-stud tree reach
-- accepted him anywhere within 7.6 + 9 = 16.6 studs of the well centre, while the stonework only
-- reaches 4.1 studs out.
--
-- MEASURED over 75 seconds of ordinary work: he never came closer than 12.4 studs to the well and
-- spent 0% of his time inside 10, because nothing ever asked him to. Every refill happened in the
-- open - 11 observed, 11 of them away from the well, which is exactly what Marc reported.
--
-- 3 IS LOOSE ON PURPOSE. He settles 7.81 studs out against a ring at 7.60, three runs out of three,
-- so this is over ten times his measured error - no risk of him failing to "arrive" and stalling,
-- which is the failure this must not reintroduce. It only has to be smaller than the gap that let him
-- refill in open ground.
GoldFarmerConfig.WellReachStuds = 3
-- Waited before looking again when there is nothing to gild, so an idle farmer is not re-scanning
-- every frame.
GoldFarmerConfig.IdleRetrySeconds = 3

-- PATHING
--
-- Route following belongs to SimplePath now, through Shared.GAME.Workers.PathAgent, so the hand-tuned
-- follower values that used to live here (WaypointAdvanceStuds, WaypointTimeoutSeconds) are gone -
-- the library owns both jobs.
--
-- 4 studs, matching WorkerConfig.Pathfinding.WaypointSpacing - see the long note there for the
-- measurements. The short version: corner-only was right for a follower that braked at every
-- waypoint, and PathAgent does not, so the only thing corner-only still buys is long uncorrected
-- legs. He runs the same follower on the same island, so he gets the same value; letting the two rig
-- types drift apart is what caused the collision-group bug in 3.6.2.
GoldFarmerConfig.WaypointSpacing = 3
-- Matches WorkerConfig.Pathfinding.AgentRadius, and for the reasons measured there: above 2 the
-- navmesh starts refusing the gaps between tiles and routes go the long way round, below 2 there is
-- nothing left to win and a rig has no clearance to spare. He was hardcoded to 2 in the service; it
-- lives here now so the two rig types cannot drift apart.
GoldFarmerConfig.AgentRadius = 2
GoldFarmerConfig.AgentHeight = 5
-- Ground that costs extra to cross, keyed by PathfindingModifier label. Same table shape and same
-- values as WorkerConfig.Pathfinding.Costs - he walks the same island, so the same ground should be
-- discouraging to him. See the long note there, including why this is not math.huge.
GoldFarmerConfig.Costs = {
	DangerZone = math.huge,
}
-- Floor on how often a new route may be asked for while walking. SimplePath rate-limits Run on its
-- own 0.07s TIME_VARIANCE and answers LimitReached, so retrying faster than this burns the call and
-- gets nothing back.
GoldFarmerConfig.RepathSeconds = 0.5
-- How many refusals in a row before a destination is written off for this trip. The navmesh gives the
-- same answer every time for a route that does not exist, so retrying it for the full 25s walk timeout
-- only delays moving on to a tree he CAN reach.
GoldFarmerConfig.UnreachableAttempts = 3
-- How long a refused tree is skipped by FindTree. Cooled rather than blacklisted: the island changes
-- shape as tiles are bought, so a tree walled off now may be walkable shortly.
--
-- Without this he stood at the well playing the walk animation indefinitely - FindTree returns the
-- NEAREST eligible tree, and once the nearest one was unreachable he retried it forever while three
-- reachable trees waited.
GoldFarmerConfig.UnreachableCooldownSeconds = 45
-- Trims redundant waypoints out of a route Roblox has already returned; see the long note in
-- WorkerConfig.Pathfinding.Shortcut and the guards in Shared.GAME.Workers.PathAgent. He walks the same
-- island as the workers, so he gets the same treatment.
GoldFarmerConfig.Shortcut = true

-- GETTING UNSTUCK (3.6.9). He had NOTHING of the kind, where the workers have had
-- WorkerConfig.Pathfinding.AgentStuckStuds/AgentStuckSeconds and their own StuckProgressStuds for
-- versions - so a farmer who ended up somewhere he could not path out of stood there for the rest of
-- the session. KeepOnPlot only ever caught the two loud cases, below the island or a long way from the
-- well; a rig wedged in a trunk twenty studs from the well is neither.
--
-- TWO detectors, because there are two ways to be stuck and each is invisible to the other's test:
--
--   1. WALKING BUT NOT MOVING. A route is running and he is being driven along it, but he covers less
--      than StuckProgressStuds in StuckSeconds. At WalkSpeed 9 even a slow, corner-heavy leg clears
--      that many times over, so this cannot fire on a rig that is merely taking the long way round.
--   2. NOT WALKING AT ALL. MEASURED: PathfindingService answers NoPath for a route computed FROM
--      inside a tree trunk - the navmesh has no walkable start point there - so every GoTo is refused
--      and WalkTo gives up on refusals long before the progress timer above could notice. Consecutive
--      failed TRIPS catch this one.
--
-- Either way the recovery is the same and deliberately blunt: put him back beside the well, which is
-- open ground he is known to be able to path from.
GoldFarmerConfig.StuckProgressStuds = 2
GoldFarmerConfig.StuckSeconds = 6
-- Trips in a row that fail before he is reset. Three, so an ordinary unreachable tree or two - which
-- FindTree already handles by cooling them down - never teleports him.
GoldFarmerConfig.FailedTripsBeforeReset = 3

-- WHERE THE RESCUE PUTS HIM (v3.9.33)
--
-- Both the spawn and the rescue used to offset from the well's PIVOT, which is its bounding-box
-- CENTRE - and the well is 10.4 studs tall, so that centre floats about 5 studs above the ground.
-- "Pivot plus 4 studs up" was measured at NINE STUDS IN THE AIR, and PathfindingService has no
-- walkable start point for a rig in mid-air: every route from there answered NoPath, every trip
-- failed, and the failure count called the rescue that had just put him there. He never landed.
--
-- GoldFarmerService.WellStandPosition now finds real ground on a ring around the well and stands him
-- on it. These two are the ring's only tuning.
--
-- Clear of the stonework, measured from the bounding box rather than assumed, so a bigger well model
-- pushes the ring out with it instead of dropping him on the roof.
GoldFarmerConfig.WellStandoffPadding = 3.5
-- Enough for a rig to settle onto the ground, not enough to be a fall. A root rides about 3 studs
-- above its own feet, so this reads as standing rather than dropping.
GoldFarmerConfig.WellStandClearance = 3.5

-- HOW FAR OFF A NODE HE STANDS TO WATER IT (v3.9.33)
--
-- He used to walk to the node's PIVOT. For a tree that is near enough the base of the trunk to be
-- walkable; FOR A ROCK IT IS INSIDE SOLID STONE, and PathfindingService will not route to a point
-- with no walkable ground under it. Measured on the authored island, over the nearest ungilded nodes:
--
--   Wood   26 of 28 reachable at the pivot
--   Stone   2 of 12 reachable at the pivot
--   Both,  60 of 60 at a standoff beside the node
--
-- Which is why this only ever showed up once stone was added to GildCategories: while he gilded wood
-- alone the pivot was good enough almost every time. With wood at its category cap every remaining
-- target is stone, every trip answers NoPath, and he stands at the well playing the walk animation.
--
-- Added to HALF THE NODE'S OWN FOOTPRINT, so a big rock pushes him out with it rather than needing a
-- per-node number.
GoldFarmerConfig.NodeStandoffPadding = 2

-- WHAT GOLD IS WORTH
GoldFarmerConfig.MaterialMultiplier = 2

-- THE LOOK, taken from the GoldTree reference
-- The turn to gold is a FLASH rather than a snap.
--
-- It brightens past the final colour and settles back, which reads as the water taking hold.
-- An instant colour swap looked like a bug the first few times.
-- A burst at the moment it turns, on top of the flash.
--
-- The tree's own chop VFX, RECOLOURED gold - so it reads as the same world rather than a
-- borrowed effect, and it needs no new asset.
GoldFarmerConfig.FlashVfxName = "Tree Cutting VFX"
-- Its actual parent, since it is not directly under FX_Assets.
GoldFarmerConfig.FlashVfxParent = "Particles"
GoldFarmerConfig.FlashVfxCount = 24

GoldFarmerConfig.FlashColor = Color3.fromRGB(255, 250, 210)
GoldFarmerConfig.FlashInSeconds = 0.12
GoldFarmerConfig.FlashOutSeconds = 0.45

GoldFarmerConfig.GoldColor = Color3.fromRGB(255, 200, 0)
GoldFarmerConfig.GoldMaterial = Enum.Material.SmoothPlastic
-- Textures are cleared: the reference has none, and a bark texture under gold paint reads as dirt.
GoldFarmerConfig.ClearTextures = true
-- A SurfaceAppearance overrides Color entirely, so a tree with one stayed bark-coloured however
-- gold it was painted. TextureID is a different property and clearing one does not clear the other.
GoldFarmerConfig.ClearSurfaceAppearance = true


-- The effects hang off the LEAVES, not the trunk - and the leaves are the part the destroyed states
-- drop, so they take the sparkle with them when the tree comes down. No cleanup needed.
--
-- Matched by name against the tree meshes; anything not listed falls back to the topmost part.
GoldFarmerConfig.LeafPartNames = { "Meshes/cedarw" }

GoldFarmerConfig.SparkleName = "Sparkles"
-- Rate scaled down from the reference: five a second on every tree at once was a lot of glitter.
GoldFarmerConfig.SparkleRateScale = 0.45

-- No point light. The glow read as a lamp rather than a gilded tree, and the sparkles carry the
-- effect on their own.

-- ANIMATIONS on the rig
GoldFarmerConfig.Animations = {
	Idle = "Idle",
	Walk = "Walk",
	-- Carried on the way OUT, so the bucket looks full going and empty coming back.
	Carry = "Hold",
	Splash = "Splash",
}

-- The bucket is a real Tool now, stored with the axe and pickaxe, so it welds to his hand.
GoldFarmerConfig.BucketToolName = "Bucket"

-- Played ON TOP of the tree's normal fall sound when a GILDED one comes down, not instead of
-- it - the tree still falls, it just paid out.
--
-- The asset carries a PitchShiftSoundEffect. Clone() brings child effects along, so nothing
-- special is needed to preserve it - but it does mean the effect must not be stripped.
GoldFarmerConfig.DestroySoundName = "ShinyPrize"
GoldFarmerConfig.DestroySoundVolume = 0.6
-- A beat behind the fall. Landing together, the payout reads as part of the tree breaking
-- rather than a reward for it - the small gap is what makes it feel earned.
GoldFarmerConfig.DestroySoundDelay = 0.25

GoldFarmerConfig.SplashSoundName = "WaterPowerUp"
-- Heard at the tree, not across the island. Parented to a PART so it has a position at all - a
-- Sound on a Model plays globally with no falloff, which is the trap the minecart hit.
GoldFarmerConfig.SplashSoundVolume = 0.5
GoldFarmerConfig.SplashSoundMinDistance = 8
GoldFarmerConfig.SplashSoundMaxDistance = 45

return GoldFarmerConfig
