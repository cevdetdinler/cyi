-- MeteorEventService.luau
-- Drops meteors on each player's island, counts what they collect, pays out at the end.
--
-- PER PLAYER, NOT SHARED. Every player has their own count, their own five-on-the-ground, and their
-- own reward. Nothing here is pooled - that is what makes this different from the Magic Mega Tree.
--
-- MADE ON THE SERVER, not the client, because a meteor is a thing you walk up to and press a button
-- on. A client-side meteor would be collectable by nobody else's reckoning and trivially spoofable.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ProximityPromptService = game:GetService("ProximityPromptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local MeteorEventConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("MeteorEventConfig"))
-- Used to tell a resource node from ground dressing when choosing a landing spot.
local ResourceNodeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))

local MeteorEventService = {}

local IsStarted = false
local StateRemote = nil
local ImpactRemote = nil
local FinishedRemote = nil

-- Player -> { Collected = n, Ground = { [Model] = true }, Falling = n }
--
-- Falling counts meteors that are IN THE AIR. A meteor is not in Ground until it lands, so counting
-- only what is on the ground let the drop loop start another every tick during the two second fall -
-- and the cap of five became six or seven.
local Progress = {}

local ActiveCycle = nil
local Forced = false
local ForcedCycle = 0
local ForcedEndsAt = nil

-- Resolved lazily: this module is required early by GameBootstrap, and InventoryService reaches back
-- across the GAME folder on its payout path.
local CachedInventoryService = nil

-- Resolved the same lazy way as InventoryService, and for the same reason - both live across the GAME
-- folder and this module is required early by GameBootstrap.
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

-- NO EVENTS DURING ONBOARDING (Marc). A new player being walked through their first ten minutes does
-- not get meteors raining on the island they are still learning to use.
--
-- Defaults to FALSE if the service is missing, so a broken require means everyone gets events as
-- before rather than nobody getting them.
local function IsInTutorial(Player)
	local Service = GetTutorialService()
	return Service ~= nil and Service.IsInTutorial(Player) == true
end

local function GetInventoryService()
	if CachedInventoryService == nil then
		local GameFolder = script:FindFirstAncestor("GAME")
		local Module = GameFolder and GameFolder:FindFirstChild("Inventory")
		Module = Module and Module:FindFirstChild("InventoryService")
		CachedInventoryService = Module and require(Module) or false
	end
	return CachedInventoryService or nil
end

local function GetLand(Player)
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(Player.Name)
	return Plot, Plot and Plot:FindFirstChild("Land")
end

local function GetModel(Name)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(MeteorEventConfig.ModelFolderName or "FX_Assets")
	return Folder and Folder:FindFirstChild(Name) or nil
end

local function GetProgress(Player)
	if not Progress[Player] then
		Progress[Player] = { Collected = 0, Ground = {}, Falling = 0, Done = false }
	end
	return Progress[Player]
end

-- Declared here so OnPromptTriggered can end a player's event the moment they hit the target.
-- Defined further down, once the payout helpers it needs exist.
local Finish

local function CountGround(Entry)
	local Count = 0
	for Model in pairs(Entry.Ground) do
		if Model.Parent then
			Count += 1
		else
			Entry.Ground[Model] = nil
		end
	end
	return Count
end

local function IsOpen()
	if Forced then
		if ForcedEndsAt and os.time() >= ForcedEndsAt then
			Forced = false
			ForcedEndsAt = nil
		else
			return true
		end
	end

	return MeteorEventConfig.ForceActive == true or MeteorEventConfig.IsWindowOpen() == true
end

function MeteorEventService.IsActive()
	if MeteorEventConfig.Enabled == false then
		return false
	end
	return IsOpen()
end

local function EndsAt()
	if MeteorEventConfig.ForceActive == true then
		return nil
	end
	if Forced then
		return ForcedEndsAt
	end
	return MeteorEventConfig.WindowEndsAt()
end

-- FIRED TO ONE PLAYER. Their count is theirs; nobody else has any use for it.
local function PushState(Player)
	if not StateRemote then
		return
	end

	-- IN THE TUTORIAL: the event does not exist as far as they are concerned. Active false rather
	-- than simply not firing, because the client would otherwise keep whatever bar it last had.
	if IsInTutorial(Player) then
		StateRemote:FireClient(Player, 0, math.max(1, math.floor(tonumber(MeteorEventConfig.TargetCount) or 20)), false, nil)
		return
	end

	local Entry = GetProgress(Player)

	-- ACTIVE IS PER PLAYER, NOT JUST THE WINDOW.
	--
	-- IsActive() only answers "is the window open", which stays true for the rest of the ten minutes
	-- after somebody finishes. Sending that meant a player who collected all twenty got their payout
	-- and then sat looking at a full bar and a running clock for an event that was, for them, over.
	--
	-- Once they are Done the event is finished as far as they are concerned, and the bar goes.
	local Active = MeteorEventService.IsActive() and not Entry.Done

	StateRemote:FireClient(
		Player,
		Entry.Collected,
		math.max(1, math.floor(tonumber(MeteorEventConfig.TargetCount) or 20)),
		Active,
		EndsAt()
	)
end

-- A landing spot on the player's own island.
--
-- AIMED AT THE GROUND ITSELF, not at whatever the ray happens to meet. Every plot tile carries a
-- MeshPart called "Land" which is the walkable surface; trees, rocks, crops and placeables all sit on
-- top of it. Including ONLY those parts in the raycast means a meteor cannot come to rest in a tree
-- canopy or on a roof.
--
-- THE LAND IS A FOLDER, NOT A MODEL. PlotService builds it with LandFolder.Name = "Land", and Folder
-- has no GetBoundingBox - the first version of this called it inside a pcall, which failed silently
-- every single time and returned nil, so not one meteor ever spawned. Extents come from the parts.
local function FindGroundSpot(Land)
	-- The ground parts, and the extents of those alone - so the random point cannot start out over a
	-- tall tree and miss the island entirely.
	local GroundParts = {}
	local Min = Vector3.new(math.huge, math.huge, math.huge)
	local Max = Vector3.new(-math.huge, -math.huge, -math.huge)

	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("BasePart") and Descendant.Name == "Land" then
			table.insert(GroundParts, Descendant)
			local P, S = Descendant.Position, Descendant.Size
			Min = Vector3.new(math.min(Min.X, P.X - S.X / 2), math.min(Min.Y, P.Y - S.Y / 2), math.min(Min.Z, P.Z - S.Z / 2))
			Max = Vector3.new(math.max(Max.X, P.X + S.X / 2), math.max(Max.Y, P.Y + S.Y / 2), math.max(Max.Z, P.Z + S.Z / 2))
		end
	end

	if #GroundParts == 0 then
		warn("[MeteorEventService] no parts named 'Land' on the island - cannot place a meteor")
		return nil
	end

	local Centre = (Min + Max) / 2
	local Size = Max - Min

	-- What the meteor will occupy, so a spot can be rejected if a real object is already there.
	--
	-- A SHORT BOX AT GROUND LEVEL, not the meteor's full volume. A canopy ten studs overhead does not
	-- stop a meteor sitting under it, and testing the whole volume rejected almost everything: on a
	-- planted island only 2 spots in 400 came back clear.
	local Clearance = Vector3.new(6, 4, 6)

	-- AND ONLY REAL OBJECTS COUNT.
	--
	-- Testing "is anything there" rejected the tile's own floor mesh and every tuft of decorative
	-- grass, which is most of an island - 316 of 400 spots blocked, and the commonest blocker was the
	-- ground itself. Only resource nodes and placeables are things a meteor should not be inside.
	local function IsObstacle(Part)
		local Model = Part:FindFirstAncestorOfClass("Model")
		while Model do
			if ResourceNodeUtils.GetEntry(Model.Name) then
				return true
			end
			if Model.Parent and Model.Parent.Name == "Placeables" then
				return true
			end
			Model = Model:FindFirstAncestorOfClass("Model")
		end
		return false
	end

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = GroundParts

	for _ = 1, 24 do
		-- Inset from the edge so a meteor cannot land half off the island.
		local X = Centre.X + (math.random() - 0.5) * Size.X * 0.8
		local Z = Centre.Z + (math.random() - 0.5) * Size.Z * 0.8
		local From = Vector3.new(X, Max.Y + 40, Z)

		local Hit = workspace:Raycast(From, Vector3.new(0, -(Size.Y + 120), 0), Params)
		if Hit then
			local Region = CFrame.new(Hit.Position + Vector3.new(0, Clearance.Y / 2, 0))
			local Blocked = false

			for _, Part in ipairs(workspace:GetPartBoundsInBox(Region, Clearance)) do
				if IsObstacle(Part) then
					Blocked = true
					break
				end
			end

			if not Blocked then
				-- THE SLAB IS NOT THE GROUND (v3.9.90). Hit.Position is on the collision slab, and the
				-- visible terrain is a mesh sitting on top of it - so returning this seats every meteor
				-- a mesh-thickness underground. Measured at 1.00-1.01 studs on open terrain, matching
				-- the mesh height above the slab exactly. Same fault, same fix, as ItemSpawnService.
				--
				-- Probed from just above the slab rather than from overhead: the tile's own trees and
				-- rocks are inside the folder being cast against, and a probe dropped from high up
				-- would happily seat a meteor on a canopy. The spot is already known to be clear of
				-- nodes and placeables by the box test above, and a non-upward normal is refused.
				local ProbeUp = math.max(1, tonumber(MeteorEventConfig.SurfaceProbeUpStuds) or 12)
				local ProbeDown = math.max(1, tonumber(MeteorEventConfig.SurfaceProbeDownStuds) or 16)

				local SurfaceParams = RaycastParams.new()
				SurfaceParams.FilterType = Enum.RaycastFilterType.Include
				SurfaceParams.FilterDescendantsInstances = { Land }

				local SurfaceHit = workspace:Raycast(
					Vector3.new(X, Hit.Position.Y + ProbeUp, Z),
					Vector3.new(0, -(ProbeUp + ProbeDown), 0),
					SurfaceParams)

				-- Falls back to the slab hit, which is the old behaviour - late beats nothing.
				if SurfaceHit and SurfaceHit.Normal.Y >= 0.5 then
					return SurfaceHit.Position
				end

				return Hit.Position
			end
		end
	end

	return nil
end

local function FadeAndRemove(Model)
	local Seconds = math.max(0.1, tonumber(MeteorEventConfig.FadeSeconds) or 1.2)

	-- MARKED AS ON ITS WAY OUT, for SweepOrphanMeteors (v3.9.90).
	--
	-- ClearGround empties Entry.Ground IMMEDIATELY, but this leaves the model standing for the length
	-- of the fade - so for those 1.2 seconds a perfectly healthy meteor has no progress entry claiming
	-- it and looks exactly like a stray. The sweep duly destroyed five of them mid-fade the first time
	-- it ran, which is a graceful exit turned into a pop.
	Model:SetAttribute("MeteorFading", true)

	for _, Descendant in ipairs(Model:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			TweenService:Create(Descendant, TweenInfo.new(Seconds), { Transparency = 1 }):Play()
		elseif Descendant:IsA("ParticleEmitter") or Descendant:IsA("Beam") then
			-- Stopped rather than faded: an emitter at transparency 1 still emits.
			Descendant.Enabled = false
		elseif Descendant:IsA("ProximityPrompt") then
			-- Off immediately, so a fading meteor cannot still be collected.
			Descendant.Enabled = false
		end
	end

	Debris:AddItem(Model, Seconds + 0.2)
end

local function ClearGround(Player, Fade)
	local Entry = GetProgress(Player)
	for Model in pairs(Entry.Ground) do
		if Model.Parent then
			if Fade then
				FadeAndRemove(Model)
			else
				Model:Destroy()
			end
		end
	end
	Entry.Ground = {}
end

-- Drops one meteor: the falling model tweens down, is swapped for the ground model on impact.
local function DropOne(Player)
	local _, Land = GetLand(Player)
	if not Land then
		warn(string.format("[MeteorEventService] no Land folder for %s - nothing to drop onto", Player.Name))
		return false
	end

	local Spot = FindGroundSpot(Land)
	if not Spot then
		-- Loud, because a silent failure here means the entire event does nothing and there is no
		-- other symptom to chase.
		warn(string.format("[MeteorEventService] no landing spot found on %s's island", Player.Name))
		return false
	end

	local FallingTemplate = GetModel(MeteorEventConfig.FallingModelName)
	local GroundTemplate = GetModel(MeteorEventConfig.GroundModelName)
	if not FallingTemplate or not GroundTemplate then
		warn("[MeteorEventService] meteor models missing from FX_Assets")
		return false
	end

	local Height = math.max(20, tonumber(MeteorEventConfig.FallHeightStuds) or 220)
	local Seconds = math.max(0.2, tonumber(MeteorEventConfig.FallSeconds) or 1.6)

	local Falling = FallingTemplate:Clone()
	for _, Descendant in ipairs(Falling:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.Anchored = true
			Descendant.CanCollide = false
			Descendant.CanQuery = false
			Descendant.CanTouch = false
		end
	end

	-- Same correction as the ground model: the pivot is the bounding centre, so the meteor is lifted
	-- to sit ON the target rather than half through it when it arrives.
	local FallBox, FallSize = Falling:GetBoundingBox()
	local FallLift = Falling:GetPivot().Position.Y - (FallBox.Position.Y - FallSize.Y / 2)
	local Landing = Spot + Vector3.new(0, FallLift, 0)

	Falling:PivotTo(CFrame.new(Landing + Vector3.new(0, Height, 0)))
	Falling.Parent = workspace

	-- Counted as soon as it leaves, not when it lands, so the drop loop cannot start another during
	-- the fall and overshoot the cap.
	GetProgress(Player).Falling += 1

	-- Stepped rather than tweened: a Model has no CFrame property to tween, and PivotTo on a handful
	-- of parts is cheap enough at this rate.
	task.spawn(function()
		local Start = Landing + Vector3.new(0, Height, 0)
		local Elapsed = 0

		while Elapsed < Seconds and Falling.Parent do
			local Delta = task.wait()
			Elapsed += Delta
			-- Accelerating, so it reads as falling rather than descending.
			local Alpha = math.clamp(Elapsed / Seconds, 0, 1) ^ 2
			Falling:PivotTo(CFrame.new(Start:Lerp(Landing, Alpha)))
		end

		-- READ, NEVER CREATED, on both paths below (v3.9.36). GetProgress BUILDS an entry when there
		-- is none, and there is none once the player has left - so a meteor still in the air when
		-- someone quit put a fresh table back in Progress keyed by the departed Player, which nothing
		-- would ever remove again. A table that pins a Player object, created by the cleanup's own
		-- race, is exactly the shape of leak that is impossible to find later.
		if not Falling.Parent then
			local Gone = Progress[Player]
			if Gone then
				Gone.Falling -= 1
			end
			return
		end
		Falling:Destroy()

		-- Off the in-flight count whatever happens next, including the early returns below.
		local Entry = Progress[Player]
		if Entry then
			Entry.Falling -= 1
		end

		-- The event may have ended during the fall - for everyone (the window closed) or FOR THIS PLAYER
		-- (v3.9.500) [player report: "If u finish meteor shower the moment one lands on ur island itll stay
		-- there after it ended"]. Finishing clears the ground, but a meteor still in the air at that moment
		-- landed afterwards into a Done entry: nothing cleared it again (Finish pays once and returns), and
		-- the sweep counted it as claimed - so it sat there until the next window opened.
		if not MeteorEventService.IsActive() or not Player.Parent or not Entry or Entry.Done then
			return
		end

		local Ground = GroundTemplate:Clone()
		for _, Descendant in ipairs(Ground:GetDescendants()) do
			if Descendant:IsA("BasePart") then
				Descendant.Anchored = true
				Descendant.CanCollide = false
			elseif Descendant:IsA("ParticleEmitter") then
				-- FORCED ON, not trusted.
			--
				-- They are enabled in the template, so in principle a clone inherits that. It is asserted
				-- anyway because there is no cost to it and a meteor with no smoke is the single most
				-- reported problem with this event.
				Descendant.Enabled = true
			end
		end

		-- SAT EXACTLY ON THE GROUND, measured rather than calculated.
		--
		-- Working the offset out from the pivot got it wrong by a consistent 1.00 stud - every meteor
		-- sank a stud into the surface. Rather than chase why, the model is placed, its real bottom is
		-- measured, and the difference is corrected. That is exact whatever the pivot happens to be.
		Ground:PivotTo(CFrame.new(Spot))
		local PlacedBox, PlacedSize = Ground:GetBoundingBox()
		local Correction = Spot.Y - (PlacedBox.Position.Y - PlacedSize.Y / 2)
		Ground:PivotTo(Ground:GetPivot() + Vector3.new(0, Correction, 0))

		-- OWNED BY NAME. The prompt fires a service-wide signal, so the handler needs to know whose
		-- meteor this is - the same lesson GardenController documents about walking onto someone
		-- else's island and pressing their prompt.
		Ground:SetAttribute("MeteorOwner", Player.Name)

		local Anchor = Ground.PrimaryPart or Ground:FindFirstChildWhichIsA("BasePart", true)
		if Anchor then
			local Prompt = Instance.new("ProximityPrompt")
			Prompt.Name = MeteorEventConfig.PromptName or "MeteorPrompt"
			Prompt.ActionText = MeteorEventConfig.PromptActionText or "Collect"
			Prompt.ObjectText = MeteorEventConfig.PromptObjectText or "Meteor"
			-- Matched to every other prompt in the game: Custom style, no hold, PageUp, ButtonX.
			Prompt.Style = Enum.ProximityPromptStyle.Custom
			-- E, like every other prompt in this game. The PageUp this used came off the NPC "Talk"
			-- prompt, which is a different system that does not carry the Rivet attribute - the real
			-- prompts (Garden, Fairy Hut, Boats, Lighthouse, Drive) are all E, and the custom billboard
			-- draws whatever KeyboardKeyCode says, so PageUp is exactly what it showed.
			Prompt.KeyboardKeyCode = Enum.KeyCode.E
			Prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
			Prompt.HoldDuration = 0
			Prompt.RequiresLineOfSight = false
			Prompt.ClickablePrompt = true
			Prompt.MaxActivationDistance = tonumber(MeteorEventConfig.PromptDistance) or 12

			-- THE ATTRIBUTE IS WHAT MAKES IT VISIBLE.
			--
			-- Custom style means Roblox draws nothing at all; RIVET's CustomPromptController draws the
			-- billboard instead, and it only picks up prompts carrying this attribute
			-- (IsCustomPrompt checks GetAttribute("RivetCustomPrompt") == true). Without it the prompt
			-- exists and is triggerable but is completely invisible - which is exactly how it looked.
			Prompt:SetAttribute("RivetCustomPrompt", true)

			Prompt.Parent = Anchor
		end

		Ground.Parent = workspace
		GetProgress(Player).Ground[Ground] = true

		-- Re-asserted AFTER parenting. Setting Enabled on an unparented clone is normally enough, but
		-- this costs nothing and removes the last way a meteor can land without smoke.
		for _, Descendant in ipairs(Ground:GetDescendants()) do
			if Descendant:IsA("ParticleEmitter") then
				Descendant.Enabled = true
			end
		end

		if ImpactRemote then
			ImpactRemote:FireAllClients(Spot)
		end
	end)

	return true
end

local function OnPromptTriggered(Prompt, Player)
	if Prompt.Name ~= (MeteorEventConfig.PromptName or "MeteorPrompt") then
		return
	end

	if not MeteorEventService.IsActive() then
		return
	end

	local Model = Prompt:FindFirstAncestorOfClass("Model")
	if not Model or not Model.Parent then
		return
	end

	-- ONLY YOUR OWN. Walking onto someone else's island and collecting their meteors would count
	-- toward your total and rob theirs.
	if Model:GetAttribute("MeteorOwner") ~= Player.Name then
		return
	end

	local Entry = GetProgress(Player)
	if not Entry.Ground[Model] then
		return
	end

	Entry.Ground[Model] = nil
	Model:Destroy()

	-- CAPPED AT THE TARGET (v3.9.35), so the bar cannot read "23 / 20".
	--
	-- The drop loop stops topping up once the target is reached, but up to MaxOnGround meteors are
	-- still lying there and every one of them is collectable - so the count sailed past the goal and
	-- the bar showed a number bigger than the number beside it. The reward only ever asked whether the
	-- count reached the target, so nothing above it was ever worth anything; clamping makes the bar
	-- say what the reward already meant.
	local Target = math.max(1, math.floor(tonumber(MeteorEventConfig.TargetCount) or 20))
	Entry.Collected = math.min(Entry.Collected + 1, Target)
	PushState(Player)

	-- FINISHED EARLY.
	--
	-- Reaching the target ends it for THIS player straight away - paid, meteors cleared, no more drops
	-- - rather than leaving them stood on a finished island waiting out the rest of the window. The
	-- event carries on for everyone else, because the count is per player.
	if Entry.Collected >= Target and not Entry.Done then
		Finish(Player)
	end
end

-- Drops ONE meteor if the player is below MaxOnGround.
--
-- ONE PER TICK, not a batch. Filling the gap all at once meant five meteors falling in the same frame
-- on the first tick of the event and again after every collection - which reads as a dump rather than
-- a shower, and wastes the fall animation because they all land together.
--
-- Trickling at the spawn interval means they arrive one at a time, and collecting one is what brings
-- the next down.
local function TopUp(Player)
	local Entry = GetProgress(Player)

	-- Already finished this window: nothing more falls for them.
	if Entry.Done then
		return
	end

	local Max = math.max(1, math.floor(tonumber(MeteorEventConfig.MaxOnGround) or 5))

	-- IN THE AIR COUNTS TOWARD THE CAP. Without this the loop fired another every tick for the whole
	-- two second fall and six or seven arrived against a limit of five.
	if CountGround(Entry) + math.max(0, Entry.Falling or 0) >= Max then
		return
	end

	DropOne(Player)
end

function Finish(Player)
	-- A tutorial player never started, so there is nothing to settle. Without this the window closing
	-- would hand them a "0 / 20" results popup for an event they were deliberately never shown.
	if IsInTutorial(Player) then
		return
	end

	local Entry = GetProgress(Player)

	-- PAID ONCE. Finishing early sets this, so the window closing later cannot pay them a second time.
	if Entry.Done then
		return
	end
	Entry.Done = true
	local Target = math.max(1, math.floor(tonumber(MeteorEventConfig.TargetCount) or 20))
	local Collected = Entry.Collected

	ClearGround(Player, true)

	local Inventory = GetInventoryService()
	local Complete = Collected >= Target
	local Minimum = math.max(0, math.floor(tonumber(MeteorEventConfig.ConsolationMinimum) or 10))

	-- EVENT ATTENDER achievement (v3.9.232): only a COMPLETED shower counts, not the consolation.
	if Complete then
		pcall(function()
			local Module = game:GetService("ServerScriptService").Server.GAME.Progression:FindFirstChild("Achievements")
			if Module then
				require(Module).Advance(Player, "EventsBeaten", 1)
			end
		end)
	end

	local Cash = 0
	local List = nil
	if Complete then
		List = MeteorEventConfig.Rewards
	elseif Collected >= Minimum then
		List = MeteorEventConfig.ConsolationRewards
	end

	-- GRANTED ONE AT A TIME rather than as a batch, so a single entry failing a stack cap does not cost
	-- the player the rest of the payout. Only what actually landed is reported back, so the panel cannot
	-- claim something the inventory refused.
	local Paid = nil
	if List and Inventory then
		Paid = {}

		for _, Reward in ipairs(List) do
			local Amount = math.max(0, math.floor(tonumber(Reward.Amount) or 0))
			if Reward.Name and Amount > 0 then
				local Ok = Inventory.GrantReward(Player, {
					Type = Reward.Type or "Item",
					Name = Reward.Name,
					Amount = Amount,
				}, "MeteorEvent")

				if Ok then
					table.insert(Paid, {
						Type = Reward.Type or "Item",
						Name = Reward.Name,
						Amount = Amount,
					})
				end
			end
		end

		if #Paid == 0 then
			Paid = nil
		end
	end

	if FinishedRemote then
		FinishedRemote:FireClient(Player, Collected, Target, Paid, Complete)
	end

	-- The count is LEFT STANDING rather than zeroed. Someone who finished early keeps seeing 20/20 for
	-- the rest of the window instead of a bar that empties itself the instant they win; it clears when
	-- the next window opens.
	PushState(Player)
end

-- Everything this player owns in the world goes with them (v3.9.36).
--
-- DESTROYED, NOT JUST FORGOTTEN, and that distinction is the whole bug. Ground meteors are parented
-- to WORKSPACE, not to the player's plot - measured: 5 of 5 sat as direct Workspace children with 0
-- inside the plot - so PlotService takes the island down on leave and every meteor stays floating
-- exactly where it used to be. Dropping the progress entry forgot who they belonged to without
-- removing anything, which also meant nothing could ever clean them up afterwards.
--
-- NO FADE. FadeAndRemove exists so meteors do not pop out of existence in front of the player who was
-- collecting them; that player has left, and their island is being torn down in the same breath.
--
-- Cleared BEFORE the entry is dropped, because ClearGround reads it - and GetProgress would other-
-- wise helpfully build a fresh empty one and clear nothing.
function MeteorEventService.UnloadPlayer(Player)
	ClearGround(Player, false)
	Progress[Player] = nil
end

-- NOTHING SURVIVES THE END OF AN EVENT (v3.9.90).
--
-- A SAFETY NET, NOT A DIAGNOSIS, and worth labelling as such. The report was "a meteor got stuck in
-- the ground and stayed there even after the event ended", and the FIRST half is fixed above and was
-- reproduced exactly. The second half was NOT reproducible: forcing an event, letting five meteors
-- land and then ending it cleared all of them inside two seconds, every time.
--
-- So rather than guess at a leak path and pretend to have found it, this sweeps by the one property
-- that is always true of a stray: it carries a MeteorOwner attribute and no live progress entry
-- claims it. Ground meteors are parented to WORKSPACE rather than to a plot (see UnloadPlayer), so
-- there is exactly one place to look.
--
-- Cheap enough to be unconditional: it runs twice per window - once as one opens, once as one closes
-- - and walks only the direct children of workspace.
local function SweepOrphanMeteors()
	local Claimed = {}
	for _, Entry in pairs(Progress) do
		for Model in pairs(Entry.Ground) do
			Claimed[Model] = true
		end
	end

	local Removed = 0
	for _, Child in ipairs(workspace:GetChildren()) do
		-- A FADING METEOR IS NOT A STRAY. It has already been let go by its owner's entry and is just
		-- finishing its exit; Debris will take it. See FadeAndRemove.
		if Child:IsA("Model")
			and Child:GetAttribute("MeteorOwner") ~= nil
			and not Child:GetAttribute("MeteorFading")
			and not Claimed[Child]
		then
			Child:Destroy()
			Removed += 1
		end
	end

	if Removed > 0 then
		-- Loud, because reaching this means something upstream leaked and the sweep is covering for
		-- it. A silent net would hide the very bug it exists to catch.
		warn(string.format("[MeteorEventService] swept %d orphaned meteor(s) with no owning progress entry", Removed))
	end
end

function MeteorEventService.DebugSpawn()
	if MeteorEventConfig.Enabled == false then
		return false, "Disabled"
	end
	if ActiveCycle ~= nil then
		return false, "AlreadyRunning"
	end

	ForcedCycle += 1
	Forced = true
	ForcedEndsAt = os.time() + math.max(1, tonumber(MeteorEventConfig.OpenSeconds) or 600)
	ActiveCycle = nil
	return true
end

function MeteorEventService.DebugDespawn()
	if ActiveCycle == nil and not Forced then
		return false, "NotRunning"
	end
	Forced = false
	ForcedEndsAt = nil
	return true
end

function MeteorEventService.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if MeteorEventConfig.Enabled == false then
		return
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("MeteorEvent")
	StateRemote = Folder:WaitForChild("State")
	ImpactRemote = Folder:WaitForChild("Impact")
	FinishedRemote = Folder:WaitForChild("Finished")

	ProximityPromptService.PromptTriggered:Connect(OnPromptTriggered)

	-- Graduating mid-window gives them the bar straight away; the drop loop picks them up by itself.
	local Tutorial = GetTutorialService()
	if Tutorial and Tutorial.OnFinished then
		Tutorial.OnFinished(function(Player)
			if Player.Parent then
				PushState(Player)
			end
		end)
	end

	Players.PlayerAdded:Connect(function(Player)
		PushState(Player)
	end)

	Players.PlayerRemoving:Connect(MeteorEventService.UnloadPlayer)

	for _, Player in ipairs(Players:GetPlayers()) do
		PushState(Player)
	end

	-- THE WINDOW, polled against the wall clock for the same reason the Magic event's is: a scheduled
	-- task lives only in memory, so a restart would skip an event entirely and servers would drift.
	task.spawn(function()
		while true do
			local Open = IsOpen()
			local Cycle = Forced and ForcedCycle or MeteorEventConfig.GetCycleIndex()

			if Open and ActiveCycle ~= Cycle then
				ActiveCycle = Cycle
				for _, Player in ipairs(Players:GetPlayers()) do
					local Entry = GetProgress(Player)
					Entry.Collected = 0
					Entry.Falling = 0
					Entry.Done = false
					ClearGround(Player, false)
					PushState(Player)
				end
				-- Also on the way IN, so a stray from a previous window cannot sit through the next one.
				SweepOrphanMeteors()

			elseif not Open and ActiveCycle ~= nil then
				ActiveCycle = nil
				for _, Player in ipairs(Players:GetPlayers()) do
					Finish(Player)
					-- And whatever is still on the ground for one who finished early (v3.9.500): Finish returns
					-- at once for them, so the window closing never cleared their island.
					ClearGround(Player, true)
				end
				-- AFTER the Finishes, so anything they legitimately cleared is already gone and only a
				-- genuine stray is left to catch.
				SweepOrphanMeteors()
			end

			task.wait(1)
		end
	end)

	-- THE DROP LOOP. Tops every player up to MaxOnGround.
	--
	-- Runs for players whose island exists, whether or not they are standing on it - a player who is
	-- away comes home to the full five and no more, which is the whole pacing rule.
	task.spawn(function()
		while true do
			task.wait(math.max(0.5, tonumber(MeteorEventConfig.SpawnIntervalSeconds) or 3))

			if MeteorEventService.IsActive() then
				for _, Player in ipairs(Players:GetPlayers()) do
					-- CHECKED EVERY TICK, not once when the window opened. Somebody who finishes the
					-- tutorial mid-window starts receiving meteors on the very next tick, with no
					-- special case needed to let them in.
					if not IsInTutorial(Player) then
						local Entry = GetProgress(Player)
						local Target = math.max(1, math.floor(tonumber(MeteorEventConfig.TargetCount) or 20))

						-- Nothing more to drop once they have finished; the bar is full and the reward is
						-- already theirs at the end of the window.
						-- ONLY ONCE THE ISLAND EXISTS, which the comment above this loop always claimed and the
						-- code never checked. A player is in Players:GetPlayers() for a moment with no island:
						-- while PlotService is still building it on join, and while it is being torn down on
						-- leave (PlayerRemoving fires before they drop off the list). A tick landing in that
						-- window reached DropOne and logged "no Land folder for <name> - nothing to drop onto"
						-- - seen live for Aleexayy and am133prvt, once each, two minutes apart. Harmless, but
						-- it is noise that buries the warnings that matter. Skipped silently now; the first
						-- tick after the island exists drops for them as normal.
						local _, Land = GetLand(Player)
						if Land and Entry.Collected < Target then
							TopUp(Player)
						end
					end
				end
			end
		end
	end)
end

return MeteorEventService
