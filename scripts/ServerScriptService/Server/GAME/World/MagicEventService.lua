-- MagicEventService.luau
-- The centre-island event tree. The server owns one health pool for the whole server.
--
-- ANYONE CAN CHOP IT. No ownership check, no permission check, no plot check - this tree belongs to
-- nobody, which is the entire difference between it and every other choppable thing in the game.
--
-- Progress is SESSION state and is not saved. A server that restarts mid-fight starts the fight over,
-- which is correct: the health is a property of THIS server's population, not of any player.
--
-- API:
--   MagicEventService.Start()
--   MagicEventService.GetHealth() -> number, number       remaining, total
--   MagicEventService.GetContributions() -> { [Player] = hits }

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MagicEventConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MagicEventConfig"))
local GalaxyToolsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("GalaxyToolsConfig"))

local MagicEventService = {}

-- InventoryService, resolved LAZILY.
--
-- It reaches across the GAME folder on its payout path, and this module is required by GameBootstrap
-- early - so a load-time require risks the cycle PlotService and MegaTreeService both document.
local CachedInventoryService = nil

local function GetInventoryService()
	if CachedInventoryService == nil then
		local GameFolder = script:FindFirstAncestor("GAME")
		local Module = GameFolder and GameFolder:FindFirstChild("Inventory")
		Module = Module and Module:FindFirstChild("InventoryService")
		CachedInventoryService = Module and require(Module) or false
	end

	return CachedInventoryService or nil
end

-- NO EVENTS DURING ONBOARDING (Marc).
--
-- THE TREE ITSELF CANNOT BE HIDDEN PER PLAYER. There is one island, one model, one health pool, shared
-- by the whole server - so a tutorial player standing in the right place will still SEE it rise. What
-- they do not get is any of the event: no health bar, no timer, no sink sound, no felled banner, no
-- payout, and their swings are refused. It is scenery to them until they finish.
--
-- Resolved lazily, like InventoryService above and for the same reason.
local CachedTutorialService = nil

local function GetTutorialService()
	if CachedTutorialService == nil then
		local GameFolder = script:FindFirstAncestor("GAME")
		local Module = GameFolder and GameFolder:FindFirstChild("Progression")
		Module = Module and Module:FindFirstChild("TutorialService")
		CachedTutorialService = Module and require(Module) or false
	end
	return CachedTutorialService or nil
end

-- Defaults to FALSE when the service is missing, so a broken require means everybody gets the event
-- exactly as before rather than nobody getting it.
local function IsInTutorial(Player)
	local Service = GetTutorialService()
	return Service ~= nil and Service.IsInTutorial(Player) == true
end

-- FireAllClients, minus the players who are still being onboarded.
--
-- Every broadcast in this file goes through here. The cost is one loop over a handful of players in
-- place of a single call, on messages that fire at most ten times a second.
local function FireExceptTutorial(Remote, ...)
	if not Remote then
		return
	end
	for _, Player in ipairs(Players:GetPlayers()) do
		if not IsInTutorial(Player) then
			Remote:FireClient(Player, ...)
		end
	end
end

local IsStarted = false
local StateRemote = nil
local SinkRemote = nil
local FelledRemote = nil

local Total = math.max(1, math.floor(tonumber(MagicEventConfig.TotalHealth) or 1000))
local Health = Total
local IsDead = false

-- Player -> hits landed this fight. Kept even though nothing pays out yet: this is the number the
-- reward split will be built on, and collecting it from the start means the first fight we watch
-- already tells us how contribution actually distributes.
local Contribution = {}

-- Player -> os.clock() of their last accepted hit. Per-player, so one player's rate limit cannot
-- block another's swing - the bug you get from a single shared debounce on a shared target.
local LastHitClock = {}

-- Set by a hit, cleared by the broadcast tick. See BroadcastPerSecond.
local Dirty = false

-- THE /magic-event OVERRIDE.
--
-- Held as a flag the POLL reads rather than as a function that raises the island directly, so a
-- commanded event goes down exactly the same path a scheduled one does - same reset, same rise, same
-- broadcast. A debug command that took a shortcut would be testing the shortcut, not the event.
--
-- ForcedCycle is a counter rather than the real cycle index: the poll only opens when the cycle it
-- sees differs from ActiveCycle, so spawning twice inside one real cycle needs a number that changes.
local Forced = false
local ForcedCycle = 0

-- WHEN A COMMANDED EVENT ENDS, as an absolute os.time() stamp.
--
-- A forced event needs a real end time of its own. Without one it borrowed the SCHEDULE's end time,
-- and outside the real window that stamp is in the PAST - so the client counted down to a moment that
-- had already gone and sat at 0:00 the whole event. It also meant a commanded event never ended,
-- because nothing was watching a clock for it.
local ForcedEndsAt = nil

-- THE ISLAND'S RESTING PLACE, captured once at startup from wherever the model was authored.
--
-- Read from the place rather than written in config on purpose: the artist moves the island, and a
-- height copied into a config file is a height that silently stops matching the moment they do.
--
-- A CFrame, NOT a Vector3. It was a Vector3, and PivotTo cannot take one - so the listener that moves
-- the island threw "Unable to cast Vector3 to CoordinateFrame" on every single call. Because that
-- happens inside a property-changed connection it did not stop startup: it surfaced as one red line
-- and the island simply stayed where it was, fully visible, with the event not running.
local ShownPivot = nil
local IsShown = true

-- THE ONE VALUE THE WHOLE ISLAND HANGS OFF. 1 = fully up, 0 = fully down.
--
-- NO WELDS, NO ROOT PART, NOTHING UNANCHORED.
--
-- The welded version could not be verified: WeldConstraints do not bind in Studio's edit mode, so
-- there was no way to prove it worked before shipping - and it twice produced a half-moved island,
-- once leaving the tree hanging over open water while the ground sank without it. Model:PivotTo on
-- anchored parts CAN be tested from Edit, and it moves every part or none.
--
-- The cost is 81 CFrame writes per step instead of 1. At four rises a day that is nothing next to a
-- mechanism nobody can test.
local RiseValue = nil
local RiseTween = nil

-- The cycle the current fight belongs to, so a rollover can be told apart from a poll that simply ran
-- twice inside the same window.
local ActiveCycle = nil

local function GetTree()
	local Model = workspace:FindFirstChild(MagicEventConfig.ModelName or "MagicEvent")
	return Model and Model:FindFirstChild(MagicEventConfig.TreeName or "Magic_Tree") or nil
end

-- FLAT distance on XZ, ignoring height entirely, measured to the tree's bounding centre.
--
-- The same measurement MegaTreeUtils documents, and it matters more here: this trunk is 75 studs
-- across and the canopy is 98 wide and 56 tall, so the model pivot sits ~28 studs up inside the
-- leaves. Measuring in 3D would mean a player standing against the bark reads far further away than
-- they are, and the height of the tree would eat the range.
local function GetFlatDistance(Tree, Position)
	local Ok, Frame = pcall(function()
		return Tree:GetBoundingBox()
	end)
	if not Ok or not Frame then
		return nil
	end

	local Centre = Frame.Position
	return (Vector3.new(Centre.X, 0, Centre.Z) - Vector3.new(Position.X, 0, Position.Z)).Magnitude
end

-- WELDS THE ISLAND INTO A SINGLE ASSEMBLY, once, at startup.
--
-- The alternative was tweening all 81 anchored parts, which means 81 replicated property changes on
-- every frame of a six second rise - roughly 15,000 messages to move one island. Welded, the server
-- moves ONE part and the physics engine carries the rest, and the wire cost is a single part's CFrame.
--
-- The root stays ANCHORED and everything else is unanchored. That is what makes this safe: the parts
-- are not free bodies that could fall into the sea, they are one assembly held in place by the root,
-- and moving the root's CFrame moves all of them rigidly.
--
-- Idempotent. Re-running it finds the root already tagged and does nothing.
local function GetIsland()
	return workspace:FindFirstChild(MagicEventConfig.ModelName or "MagicEvent")
end

-- Sets up the rise WITHOUT welding anything. Every part stays exactly as authored: anchored.
--
-- One NumberValue is the single source of truth for how far up the island is, and a listener turns it
-- into a Model:PivotTo. Tweening the value therefore animates the whole island as one rigid model,
-- with no root part, no welds, and nothing unanchored that could fall or be left behind.
--
-- The position is recomputed from the REST POSE every time, never from where the island currently is,
-- so a cancelled or interrupted tween cannot let it drift lower each cycle.
local function BuildRise()
	local Island = GetIsland()
	if not Island then
		return false
	end

	-- Leftover from the welded version, if this place ever ran it. Removed so the island is not
	-- carrying an invisible part around, and any welds it owned go with it.
	local Stale = Island:FindFirstChild("RiseRoot", true)
	if Stale then
		Stale:Destroy()
	end

	-- Anything the welded version unanchored is put back. An unanchored part here would fall.
	for _, Descendant in ipairs(Island:GetDescendants()) do
		if Descendant:IsA("BasePart") and not Descendant.Anchored then
			Descendant.Anchored = true
		end
	end

	if RiseValue and RiseValue.Parent then
		RiseValue:Destroy()
	end

	RiseValue = Instance.new("NumberValue")
	RiseValue.Name = "_MagicEventRise"
	RiseValue.Value = 1
	RiseValue.Parent = Island

	RiseValue:GetPropertyChangedSignal("Value"):Connect(function()
		if typeof(ShownPivot) ~= "CFrame" or not Island.Parent then
			return
		end

		local Drop = math.max(0, tonumber(MagicEventConfig.HiddenDropStuds) or 150)
		local Down = Drop * (1 - math.clamp(RiseValue.Value, 0, 1))

		-- CFrame + Vector3 keeps the authored rotation; CFrame.new(position) would flatten it.
		Island:PivotTo(ShownPivot + Vector3.new(0, -Down, 0))
	end)

	return true
end



-- Every emitter and beam on the island, on or off together.
--
-- The AUTHORED state is off, so this only ever has to turn things on and back off again - there is no
-- "which of these was meant to be running" bookkeeping to get wrong.
local function SetEffects(On)
	local Island = GetIsland()
	if not Island then
		return
	end

	for _, Descendant in ipairs(Island:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") or Descendant:IsA("Beam") then
			Descendant.Enabled = On and true or false
		end
	end
end

-- RAISES OR SINKS THE ISLAND as one rigid model.
--
-- Position is always derived from the REST pose and the current alpha, never accumulated from where
-- the island happens to be - so a cancelled tween cannot leave it drifting lower each cycle.
--
-- Animate is false for the startup park, where there is nobody to watch it and a six second rise into
-- an empty sea is just six seconds of nothing.
local function SetShown(Shown, Animate)
	local Island = GetIsland()
	if not Island or typeof(ShownPivot) ~= "CFrame" or not RiseValue then
		return
	end

	if IsShown == Shown then
		return
	end
	IsShown = Shown

	-- Cancelled rather than layered. Two tweens on one value fight, and the loser wins at whatever
	-- frame it happens to finish on - which would leave the island parked at some arbitrary depth.
	if RiseTween then
		RiseTween:Cancel()
		RiseTween = nil
	end

	if not Animate then
		RiseValue.Value = Shown and 1 or 0
		SetEffects(Shown)
		return
	end

	-- EFFECTS ON BEFORE THE RISE, not after: the beams and particles coming up THROUGH the water is
	-- the shot. Switched off only once a sink has finished, so nothing is left emitting into the
	-- seabed.
	if Shown then
		SetEffects(true)
	end

	local Seconds = math.max(0.1, tonumber(Shown and MagicEventConfig.RiseSeconds or MagicEventConfig.SinkSeconds) or 6)

	-- THE SINK IS ANNOUNCED HERE rather than off the Active flag, because the two are not the same
	-- moment: on a kill the event goes inactive immediately and the island does not start moving until
	-- the linger has run. Firing from inside SetShown means every path that sinks the island - window
	-- close, kill linger, anything added later - gets the sound without having to remember to.
	if not Shown and SinkRemote then
		FireExceptTutorial(SinkRemote, Seconds)
	end

	-- Quad Out: fast out of the water and settling at the top, which reads as something heavy being
	-- pushed up rather than a lift arriving.
	RiseTween = TweenService:Create(
		RiseValue,
		TweenInfo.new(Seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Value = Shown and 1 or 0 }
	)
	RiseTween:Play()

	if not Shown then
		local Tween = RiseTween
		task.delay(Seconds, function()
			-- Guarded on identity: a window that reopened during the sink has already started raising
			-- it again, and switching the effects off here would kill the new event's beams.
			if RiseTween == Tween then
				SetEffects(false)
			end
		end)
	end
end

function MagicEventService.GetHealth()
	return Health, Total
end

function MagicEventService.GetContributions()
	return Contribution
end

-- ONE ANSWER TO "IS THE EVENT ON", asked by the window poll, by the hit gate, and by what clients are
-- told. v3.9.28.
--
-- THIS WAS TWO SEPARATE EXPRESSIONS AND THEY DISAGREED, which is exactly how the tree became
-- unbreakable. The poll counted three things - Forced, ForceActive, IsWindowOpen - and IsActive below
-- counted only the last two. So /magic-event set Forced, and the poll duly raised the island, reset
-- the health and showed the tree, while IsActive still said no: every hit was refused at the FIRST
-- line of OnRequestHit, and every client was told Active = false and refused its own swings locally
-- before even sending one.
--
-- A boss that rises, looks alive, plays its sky and its rumble, and cannot be touched by anybody.
--
-- Kept as one function rather than two matching expressions, because two matching expressions is what
-- this already was.
local function IsOpen()
	-- The forced event expires on its OWN clock, so /magic-event gives a real fifteen minutes rather
	-- than running until someone remembers to type /magic-event stop.
	if Forced == true then
		if ForcedEndsAt and os.time() >= ForcedEndsAt then
			Forced = false
			ForcedEndsAt = nil
		else
			return true
		end
	end

	return MagicEventConfig.ForceActive == true
		or MagicEventConfig.IsWindowOpen() == true
end

function MagicEventService.IsActive()
	if MagicEventConfig.Enabled == false or IsDead then
		return false
	end

	-- ForceActive is the tuning override and Forced is the debug command; the window is the shipping
	-- path. All three go through IsOpen so they cannot drift apart again.
	return IsOpen()
end

-- WHAT THE CLIENT IS TOLD: the health, and the window it lives in.
--
-- EndsAt is an absolute os.time() stamp rather than a remaining duration. A duration would have to be
-- re-sent every second to stay honest, and would still be wrong for anyone who joined between sends;
-- a stamp is correct the moment it arrives and stays correct without another message.
local function BuildState()
	local Active = MagicEventService.IsActive()
	local EndsAt = nil

	if Active and MagicEventConfig.ForceActive ~= true then
		-- A COMMANDED EVENT USES ITS OWN END TIME. Falling back to the schedule's stamp here is what
		-- broke the timer: outside the real window that value is already in the past.
		EndsAt = (Forced and ForcedEndsAt) or MagicEventConfig.WindowEndsAt()
	end

	return Health, Total, Active, EndsAt
end

local function Broadcast()
	FireExceptTutorial(StateRemote, BuildState())
	Dirty = false
end

-- A FRESH FIGHT. Called when a window opens, never mid-window.
local function Reset()
	Health = Total
	IsDead = false
	Contribution = {}
	table.clear(LastHitClock)
	Broadcast()
end

local function Fell(LastPlayer)
	IsDead = true
	Health = 0

	-- Sent IMMEDIATELY rather than waiting for the broadcast tick. Every other update can be a tenth
	-- of a second late without anyone noticing; "it died" cannot.
	Broadcast()

	-- The contribution table is passed by name and count rather than by Player instance, so the client
	-- can show a board without needing the instances to still exist - people leave.
	local Board = {}
	for Player, Hits in pairs(Contribution) do
		table.insert(Board, { Name = Player.Name, Hits = Hits })
	end
	table.sort(Board, function(A, B)
		return A.Hits > B.Hits
	end)

	-- THE PAYOUT, gated on contribution.
	--
	-- Fired PER PLAYER rather than to all clients, because the amount differs: everyone sees the kill,
	-- but only people who actually swung get a loot banner. A single FireAllClients would have to send
	-- everybody's reward to everybody and let each client find its own.
	local Minimum = math.max(1, math.floor(tonumber(MagicEventConfig.MinContributionHits) or 1))
	local Inventory = GetInventoryService()

	for _, Player in ipairs(Players:GetPlayers()) do
		-- Not shown the fight, not paid for it, not told it ended. Their Contribution is zero anyway
		-- because OnRequestHit refuses them, so this only suppresses the banner - but a "the tree was
		-- felled" popup for an event they were never shown is exactly the interruption Marc asked to
		-- remove.
		if IsInTutorial(Player) then
			continue
		end

		local Hits = Contribution[Player] or 0
		local Earned = nil

		-- EVENT ATTENDER achievement (v3.9.232): helped fell it - the same bar the payout uses.
		if Hits >= Minimum then
			pcall(function()
				local Module = game:GetService("ServerScriptService").Server.GAME.Progression:FindFirstChild("Achievements")
				if Module then
					require(Module).Advance(Player, "EventsBeaten", 1)
				end
			end)
		end

		if Hits >= Minimum and Inventory then
			-- THE WHOLE LIST, in config order. The Magic Processing Potion leads because it is the reason
			-- to be here; everything after it is the payout for fifteen minutes and a sail each way.
			--
			-- Granted one at a time rather than through GrantRewards, so a single entry failing a stack
			-- cap does not cost the player the rest of the payout. Only what actually landed is reported,
			-- so the banner cannot claim something the inventory refused.
			Earned = {}

			for _, Entry in ipairs(MagicEventConfig.Rewards or {}) do
				local Amount = math.max(0, math.floor(tonumber(Entry.Amount) or 0))
				if Entry.Name and Amount > 0 then
					local Ok = Inventory.GrantReward(Player, {
						Type = Entry.Type or "Item",
						Name = Entry.Name,
						Amount = Amount,
					}, "MagicEvent")

					if Ok then
						table.insert(Earned, {
							Type = Entry.Type or "Item",
							Name = Entry.Name,
							Amount = Amount,
						})
					end
				end
			end

			if #Earned == 0 then
				Earned = nil
			end
		end

		if FelledRemote then
			FelledRemote:FireClient(Player, Board, LastPlayer and LastPlayer.Name or nil, Earned)
		end
	end

	-- The island sinks after a short linger rather than waiting out the rest of the window: once the
	-- tree is down there is nothing left to do out there, and an empty island sitting in the sea for
	-- another seven minutes reads as the event still being on.
	local Linger = math.max(0, tonumber(MagicEventConfig.LingerAfterKillSeconds) or 20)
	local Cycle = ActiveCycle
	task.delay(Linger, function()
		-- Guarded on the cycle, not on IsDead: a window that rolled over during the linger has already
		-- raised a fresh island, and sinking it here would take the new event down with the old one.
		if ActiveCycle == Cycle then
			SetShown(false, true)
		end
	end)
end

-- DOES THIS PLAYER OWN GALAXY TOOLS? v3.9.28.
--
-- Asked of PurchaseManager, never trusted from a client, and resolved LAZILY so RIVET's commerce layer
-- stays off this module's load path - the same shape ResourceNodeService and ProcessingService both
-- use for their own pass checks.
--
-- CACHED, BECAUSE THIS IS ON THE HIT PATH. PlayerOwnsPass waits for the ownership load, and asking it
-- up to three times a second per player through a whole boss fight is not what it is for.
--
-- A YES IS KEPT FOREVER and a NO is re-asked at most every few seconds: ownership only ever moves in
-- one direction, so a stale yes is impossible and a stale no costs a player a couple of swings at the
-- old damage right after buying, rather than until they rejoin.
local GalaxyOwned = {}
local GalaxyAskedAt = {}
local GALAXY_RECHECK_SECONDS = 5

local function OwnsGalaxyTools(Player)
	if GalaxyToolsConfig.Enabled == false then
		return false
	end

	if GalaxyOwned[Player] then
		return true
	end

	local Now = os.clock()
	if GalaxyAskedAt[Player] and Now - GalaxyAskedAt[Player] < GALAXY_RECHECK_SECONDS then
		return false
	end
	GalaxyAskedAt[Player] = Now

	local Ok, Owned = pcall(function()
		local Server = game:GetService("ServerScriptService"):FindFirstChild("Server")
		local Rivet = Server and Server:FindFirstChild("RIVET")
		local Commerce = Rivet and Rivet:FindFirstChild("Commerce")
		local Module = Commerce and Commerce:FindFirstChild("PurchaseManager")
		if not Module then
			return false
		end

		return require(Module).PlayerOwnsPass(Player, GalaxyToolsConfig.PassName) == true
	end)

	if Ok and Owned == true then
		GalaxyOwned[Player] = true
		return true
	end

	return false
end

-- THE TRUNK, and whether a swing reaches it [v3.9.95].
--
-- KEEP IN STEP WITH THE COPY IN MagicEventController - CanHitTrunk and its GetTrunk. If the two
-- disagree the client aims at swings this refuses and they silently do nothing, which is the warning
-- the two GetFlatDistance copies already carry. (A shared module would be better; the Studio sandbox
-- refused to create one under Shared.GAME.World.)
--
-- WIDEST PART THAT IS NOT LEAVES: measured, trunk 75.1 x 74.8, canopy 98.8 x 99.5, VFX part 66 x 73.
-- The canopy is WIDER than the trunk, so "widest" alone picks the leaves - hence the name exclusion.
local function GetTrunk(Tree)
	local Best, BestWidth = nil, 0
	for _, Descendant in ipairs(Tree:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			local Width = math.min(Descendant.Size.X, Descendant.Size.Z)
			if Width > BestWidth and Descendant.Name:lower():find("leaves") == nil then
				Best, BestWidth = Descendant, Width
			end
		end
	end
	return Best
end

-- INCLUDE-FILTERED TO THE TRUNK ALONE, because the canopy and the VFX part are both CanQuery and both
-- larger than the trunk - an unfiltered ray is stopped by leaves before it reaches the bark.
local function CanHitTrunk(Tree, Root)
	local Trunk = GetTrunk(Tree)
	if not Trunk or not Root then
		return false
	end

	local Facing = Root.CFrame.LookVector
	local Flat = Vector3.new(Facing.X, 0, Facing.Z)
	if Flat.Magnitude < 0.001 then
		return false
	end

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = { Trunk }

	-- A LITTLE MORE REACH THAN THE CLIENT ASKS FOR. Same reasoning as the range's +6: the two are
	-- raycasting from positions a moment apart, and refusing a swing the player's own screen accepted
	-- reads as the game eating their input.
	local Reach = math.max(1, tonumber(MagicEventConfig.TrunkReachStuds) or 12) + 3
	return workspace:Raycast(Root.Position, Flat.Unit * Reach, Params) ~= nil
end

local function OnRequestHit(Player)
	if not MagicEventService.IsActive() then
		return
	end

	-- A tutorial player is not a participant. Without this they could chop a boss they cannot see the
	-- health of, and land on a contribution board for an event they were never shown.
	if IsInTutorial(Player) then
		return
	end

	local Tree = GetTree()
	if not Tree then
		return
	end

	-- RATE LIMITED SERVER-SIDE, per player. Without this a modified client sends a hit every frame and
	-- one player alone flattens a thousand health in a few seconds - the same guard the Mega Tree and
	-- the lucky block both need, and far more damaging here because the pool is shared.
	local Now = os.clock()
	local Last = LastHitClock[Player] or 0
	if Now - Last < (tonumber(MagicEventConfig.HitDebounceSeconds) or 0.36) then
		return
	end

	-- Proximity re-checked here rather than trusted, with the same slack the Mega Tree allows so a
	-- player at the very edge of their own client's range is not refused by a rounding difference.
	local Character = Player.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local Distance = GetFlatDistance(Tree, Root.Position)
	if not Distance or Distance > (tonumber(MagicEventConfig.ChopRange) or 55) + 6 then
		return
	end

	-- STANDING ON THE ISLAND, checked identically on the client (v3.9.94).
	--
	-- The radius above cannot express this: the island reaches 38 studs east of the trunk and 58
	-- south, so no ChopRange both keeps the land usable and keeps people out of the water. Without
	-- this you could chop the boss from a boat - see MagicEventConfig.GroundCheckStuds.
	--
	-- NO SLACK HERE, unlike the range. The +6 above is a cushion for network jitter on a DISTANCE,
	-- which drifts; "what am I stood on" does not drift, so there is nothing to be generous about.
	local Island = GetIsland()
	if Island then
		local GroundParams = RaycastParams.new()
		GroundParams.FilterType = Enum.RaycastFilterType.Exclude
		GroundParams.FilterDescendantsInstances = { Character }

		local Depth = math.max(1, tonumber(MagicEventConfig.GroundCheckStuds) or 12)
		local Ground = workspace:Raycast(Root.Position, Vector3.new(0, -Depth, 0), GroundParams)
		if not Ground or not Ground.Instance:IsDescendantOf(Island) then
			return
		end
	end

	-- AND THE SWING HAS TO REACH THE TRUNK (v3.9.95). The range above is a bounding test; this is the
	-- rule - "I want to be able to hit its trunk", not "anywhere inside a 55 stud circle".
	if not CanHitTrunk(Tree, Root) then
		return
	end

	LastHitClock[Player] = Now

	local Damage = math.max(1, math.floor(tonumber(MagicEventConfig.HitDamage) or 1))

	-- GALAXY TOOLS HIT HARDER HERE, and only here. Everything that pass buys elsewhere is about felling
	-- SEVERAL nodes at once, and this boss is one model with one shared pool - so without this the pass
	-- did literally nothing at the biggest fight in the game. See MagicEventConfig.GalaxyHitDamage.
	--
	-- Taken as the LARGER of the two rather than replacing the base, so lowering HitDamage below the
	-- galaxy number can never quietly make the pass a downgrade.
	if OwnsGalaxyTools(Player) then
		Damage = math.max(Damage, math.floor(tonumber(MagicEventConfig.GalaxyHitDamage) or Damage))
	end

	Health = math.max(0, Health - Damage)
	Contribution[Player] = (Contribution[Player] or 0) + 1

	if Health <= 0 then
		Fell(Player)
		return
	end

	-- Flagged, not sent. The tick below is what actually tells everyone.
	Dirty = true
end

-- SPAWNS THE EVENT NOW, whatever the clock says. Returns false if it is already running, since a
-- second spawn would reset a fight people are in the middle of.
function MagicEventService.DebugSpawn()
	if MagicEventConfig.Enabled == false then
		return false, "Disabled"
	end

	if ActiveCycle ~= nil and not IsDead then
		return false, "AlreadyRunning"
	end

	-- Bumped so the poll sees a cycle it has not opened yet. The poll does the rest on its next tick,
	-- within a second.
	ForcedCycle += 1
	Forced = true
	-- Given the same length as a real window, so a commanded event is the real thing rather than an
	-- approximation of it - including running out of time if nobody fells it.
	ForcedEndsAt = os.time() + math.max(1, tonumber(MagicEventConfig.OpenSeconds) or 900)
	ActiveCycle = nil
	return true
end

-- ENDS IT NOW. Runs the normal window-shut path, so a tree still standing counts as a failure exactly
-- as it would at the end of a real window.
function MagicEventService.DebugDespawn()
	if ActiveCycle == nil and not Forced then
		return false, "NotRunning"
	end

	Forced = false
	ForcedEndsAt = nil
	return true
end

function MagicEventService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	-- THE KILL SWITCH ACTUALLY KILLS IT.
	--
	-- This used to run the whole of Start regardless of Enabled, so setting it false disabled the
	-- fight but still welded the island, parked it, hooked the remotes and ran both loops. Which meant
	-- the one thing you would reach for to rule this feature out did not rule it out.
	--
	-- Checked BEFORE anything is touched, so Enabled = false leaves the world exactly as authored.
	if MagicEventConfig.Enabled == false then
		return
	end

	-- THE AUTHORED HEIGHT, captured before anything moves the island. Everything after this point is
	-- measured from it, so the artist can drag the island anywhere and the drop still lands correctly.
	local Island = GetIsland()
	if Island then
		ShownPivot = Island:GetPivot()
	end

	-- Welded into one assembly BEFORE anything tries to move it.
	-- Everything stays anchored and the island moves as one model. Nothing to weld, nothing to fall.
	if not BuildRise() then
		warn("[MagicEventService] could not set up the island rise - it will not move")
	end

	-- Parked immediately, and NOT animated: a server starting outside the window must not leave the
	-- island sitting in the open sea until the first poll, and there is nobody watching at startup.
	-- IsShown starts true, so this is what makes the initial state honest rather than assumed.
	SetEffects(false)
	if not (MagicEventConfig.ForceActive == true or MagicEventConfig.IsWindowOpen()) then
		SetShown(false, false)
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("MagicEvent")

	StateRemote = Folder:WaitForChild("State")
	SinkRemote = Folder:WaitForChild("Sink")
	FelledRemote = Folder:WaitForChild("Felled")
	Folder:WaitForChild("RequestHit").OnServerEvent:Connect(OnRequestHit)

	-- Told the current health on JOIN, so someone arriving mid-fight sees the real bar rather than a
	-- full one that jumps down on the next hit.
	local function Sync(Player)
		if StateRemote and not IsInTutorial(Player) then
			StateRemote:FireClient(Player, BuildState())
		end
	end

	-- FINISHING THE TUTORIAL MID-WINDOW lets them straight into the fight that is already running,
	-- rather than leaving them with no bar until the next hit happens to dirty the broadcast.
	local Tutorial = GetTutorialService()
	if Tutorial and Tutorial.OnFinished then
		Tutorial.OnFinished(function(Player)
			if Player.Parent then
				Sync(Player)
			end
		end)
	end

	for _, Player in ipairs(Players:GetPlayers()) do
		Sync(Player)
	end
	Players.PlayerAdded:Connect(Sync)

	-- AND ANSWERED AGAIN WHEN THE CLIENT SAYS IT IS LISTENING (v3.9.65).
	--
	-- THE PlayerAdded SYNC ABOVE IS ROUTINELY LOST, and that is what made the bar "never appear".
	-- PlayerAdded fires the instant the player joins; MagicEventController connects its State handler
	-- inside a task.spawn, behind the whole client bootstrap and four WaitForChild calls. The FireClient
	-- lands with nobody listening and Roblox drops it in silence.
	--
	-- Nothing then recovered it. The broadcast tick below only sends when Dirty, and Dirty is set by a
	-- HIT - so on a tree nobody happened to be swinging at, that client never learned the event was
	-- running at all. Health and Total stayed nil, and the health bar stayed hidden for the whole
	-- fifteen minute window.
	--
	-- Same handshake OfflineEarningsService already uses for exactly this reason: the client asks once
	-- it is actually able to hear the answer.
	local ReadyRemote = Folder:WaitForChild("Ready", 10)
	if ReadyRemote then
		ReadyRemote.OnServerEvent:Connect(Sync)
	else
		warn("[MagicEvent] Communication.GAME.MagicEvent.Ready missing - a client that misses the join "
			.. "sync will not see the bar until somebody hits the tree")
	end

	-- A leaver's rate-limit entry is dropped, but their CONTRIBUTION is kept: they did the work, and
	-- whether someone who left before the kill should be paid is a design question, not a cleanup one.
	-- Keeping it means that decision is still open.
	Players.PlayerRemoving:Connect(function(Player)
		LastHitClock[Player] = nil
		GalaxyOwned[Player] = nil
		GalaxyAskedAt[Player] = nil
	end)

	-- THE BROADCAST TICK. See BroadcastPerSecond: on a full six-player server this collapses ~80
	-- remote messages a second into ten, and the bar is no less accurate for it.
	--
	-- PLUS A KEEPALIVE, WHETHER OR NOT THE EVENT IS RUNNING.
	--
	-- It used to keep alive only while active, and that left the CLOSE as a single message with nothing
	-- behind it. Miss that one and the island still sank - it is server-side and replicates itself - but
	-- the bar, the sky and the music are all driven off this state, so they stayed on the event's until
	-- something else happened to correct them minutes later. Exactly the "never appears" bug in reverse:
	-- one dropped message with no way back.
	--
	-- Keeping alive while CLOSED too means the closed state is re-sent every second, so a dropped close
	-- self-corrects within a second instead of lasting until the next event. One remote per second per
	-- server, which is what the open case already costs.
	task.spawn(function()
		local Interval = 1 / math.max(1, tonumber(MagicEventConfig.BroadcastPerSecond) or 10)
		local Keepalive = math.max(0.5, tonumber(MagicEventConfig.KeepaliveSeconds) or 1)
		local LastSent = 0

		while true do
			task.wait(Interval)

			local Now = os.clock()
			local Stale = (Now - LastSent) >= Keepalive

			if Dirty or Stale then
				LastSent = Now
				Broadcast()
			end
		end
	end)

	-- THE WINDOW.
	--
	-- Polled against the wall clock rather than scheduled with task.delay. A scheduled task is held
	-- only in memory, so a server that restarts two minutes before the half hour would simply never
	-- run that event - and every server would drift apart from every other. Polling means the schedule
	-- is re-derived from os.time() every second and cannot be wrong for longer than that.
	--
	-- One second is fine: the window is ten minutes and the island takes a beat to rise anyway.
	task.spawn(function()
		while true do
			local Open = IsOpen()
			local Cycle = Forced and ForcedCycle or MagicEventConfig.GetCycleIndex()

			if Open and ActiveCycle ~= Cycle then
				-- A NEW WINDOW. Health is reset here and nowhere else, so a fight can never be
				-- restarted inside its own window by a stray call.
				ActiveCycle = Cycle
				Reset()
				SetShown(true, true)

			elseif not Open and ActiveCycle ~= nil then
				-- THE WINDOW SHUT. If the tree is still standing the server FAILED it, which is a real
				-- outcome and not an error: with 2000 health and ten minutes, one player alone runs out
				-- of time. Failure is what makes a kill worth anything.
				ActiveCycle = nil
				if not IsDead and FelledRemote then
					-- Told with an empty board and no killer, which is how the client tells a failure
					-- from a kill without a second remote.
					FireExceptTutorial(FelledRemote, nil, nil)
				end
				SetShown(false, true)

				-- CLEARED HERE TOO, not only when the next window opens.
				--
				-- A timeout used to leave Health at whatever the tree was chopped down to, so anyone
				-- joining between events was told a partial health for a tree that is not there. It
				-- only stayed hidden because Active was false alongside it - one flag away from being
				-- visible nonsense.
				Reset()
			end

			task.wait(1)
		end
	end)
end

return MagicEventService
