-- PlotGuideController.luau
-- The arrow over the player's head, and the ring around a buy pad, shown when a biome gate refuses.
--
-- WHAT THIS IS FOR. Both biome gates (Shared.GAME.World.BiomeUtils.CanUnlock) used to answer with a
-- sentence printed on the pad and nothing else - "Defeat the Grasslands Mega Tree first" tells the
-- player what is wrong but not where to go, and the thing it names is usually not on screen.
--
-- This draws nothing on its own initiative. PlotExpansionController decides WHAT to point at, because
-- it is the one holding the island Origin, the owned-plot list and the pads; this owns only the
-- drawing and the lifetime.
--
-- THE COORD LATCH OUTLIVES THE ARROW, and that is the whole trick behind the highlight. Buy pads are
-- only drawn on the tile the player is standing on, so the pad that unlocks a missing plot is almost
-- never in the world at the moment the player is told about it. The arrow ends on arrival; the coord
-- it was sending them to is remembered, so when PlotExpansionController finally draws that pad it can
-- ask whether this is the one and light it up.
--
-- CLIENT-LOCAL. The arrow is built into a folder this script creates in Workspace, so it never
-- replicates and no other player sees anyone else's guide.
--
-- API:
--   PlotGuideController.Start()
--   PlotGuideController.GuideTo(Position, Options)  Options = { Colour, ArriveDistance, Coords, Marker, BeamPosition }
--   PlotGuideController.GetTargetCoords() -> string?
--   PlotGuideController.HighlightPad(Pad)
--   PlotGuideController.ClearHighlight()
--   PlotGuideController.ClearHighlightFor(Pad)
--   PlotGuideController.Clear()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlotGuideConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlotGuideConfig"))

local PlotGuideController = {}

local IsStarted = false
local LocalPlayer = Players.LocalPlayer

local Folder = nil
-- The beam and the two anchors it is strung between. FromPart rides the player every frame; ToPart is
-- parked at the target and never moves.
local Beam = nil
local FromPart = nil
local ToPart = nil

-- The hovering marker over the target. Separate from ToPart on purpose: ToPart is a 0.2 stud invisible
-- anchor the beam hangs off and must sit exactly at the beam's end height, while this is a visible
-- model with its own height, bob and spin.
local Marker = nil
local MarkerBase = nil

local Target = nil
local ArriveDistance = 0
local Deadline = 0

-- STAYS UP UNTIL SOMEBODY CLEARS IT [Marc, v3.9.116: "i think the arrows for the tutorials should be
-- there until you complete that part"].
--
-- The gate's arrow is a DIRECTION - it has done its job the moment you can see the place, so it ends on
-- arrival. A tutorial step's arrow is a TARGET: it marks the thing the step is about, and that thing is
-- still the answer while you stand next to it wondering what to press. Ending it there leaves the
-- player at the right spot with nothing pointing at anything.
--
-- So a persistent guide ignores BOTH self-ending rules - arrival and the MaxSeconds deadline - and
-- lives until Clear. The tutorial already calls that at the top of every step and in Stop, so its
-- lifetime is exactly the step's.
local Persist = false
-- When the CURRENT target was set. Arrival is not allowed to end the arrow before MinSeconds have
-- passed - see the note on that key in PlotGuideConfig.
local ShownAt = 0

-- See the header: this is deliberately NOT cleared when the arrow ends.
local TargetCoords = nil

-- DID THE LAST ARROW END BECAUSE THE PLAYER GOT THERE, or because something tore it down?
--
-- The two look identical from outside - no beam either way - and a caller that re-issues has to tell
-- them apart or it either never restores a lost arrow or fights an arrival forever. See IsGuiding.
local EndedByArrival = false

-- The pad currently tinted. There is no instance to own here - the tint is a property on the pad's
-- own Decal - so clearing means writing the authored colour back, never destroying anything.
local HighlightedPad = nil

local function GetRoot()
	local Character = LocalPlayer.Character
	return Character and Character:FindFirstChild("HumanoidRootPart")
end

-- The authored beam, in RIVET's shared FX. Cloned, never edited in place.
local function GetTemplate()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Rivet = Assets and Assets:FindFirstChild("RIVET")
	local Fx = Rivet and Rivet:FindFirstChild("FX")
	local Beams = Fx and Fx:FindFirstChild("Beams")
	return Beams and Beams:FindFirstChild(PlotGuideConfig.BeamAssetName or "GuideArrowBeam")
end

-- The arrow model that hovers over the target, in the game's own Hints folder.
local function GetMarkerTemplate()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Game = Assets and Assets:FindFirstChild("GAME")
	local Hints = Game and Game:FindFirstChild(PlotGuideConfig.MarkerAssetFolder or "Hints")
	return Hints and Hints:FindFirstChild(PlotGuideConfig.MarkerAssetName or "Arrow")
end

-- An invisible anchor for one end of the beam. A Beam needs Attachments, and an Attachment needs
-- something in the world to hang off.
local function MakeAnchor(Name)
	local Part = Instance.new("Part")
	Part.Name = Name
	Part.Size = Vector3.new(0.2, 0.2, 0.2)
	Part.Transparency = 1
	Part.Anchored = true
	Part.CanCollide = false
	Part.CanQuery = false
	Part.CanTouch = false
	Part.CastShadow = false
	Part.Locked = true
	Instance.new("Attachment").Parent = Part
	return Part
end

local function EnsureFolder()
	if Folder and Folder.Parent then
		return Folder
	end

	Folder = Instance.new("Folder")
	Folder.Name = PlotGuideConfig.FolderName or "_PlotGuide"
	Folder.Parent = workspace
	return Folder
end

local function DestroyArrow()
	if Beam then
		Beam:Destroy()
		Beam = nil
	end
	if FromPart then
		FromPart:Destroy()
		FromPart = nil
	end
	if ToPart then
		ToPart:Destroy()
		ToPart = nil
	end
	if Marker then
		Marker:Destroy()
		Marker = nil
		MarkerBase = nil
	end
	Target = nil
end

-- Ends the BEAM but keeps the coord latch, which is what arrival means: the player has been walked to
-- the right part of the island, and the pad still has to announce itself when it draws.
local function EndArrow()
	DestroyArrow()
end

local function GetPadDecal(Pad)
	local Visual = Pad and Pad:FindFirstChild("Visual")
	return Visual and Visual:FindFirstChildOfClass("Decal")
end

function PlotGuideController.ClearHighlight()
	local Decal = GetPadDecal(HighlightedPad)
	if Decal then
		-- The CONSTANT from config, never a value read off the decal. See PlotGuideConfig.
		Decal.Color3 = PlotGuideConfig.PadTintAuthoredColor or Color3.new(1, 1, 1)
	end
	HighlightedPad = nil
end

-- Clears only if THIS pad is the highlighted one. Pads are hidden every time the player leaves a
-- tile, and a blind clear there would drop a highlight that had just been put on a different pad.
function PlotGuideController.ClearHighlightFor(Pad)
	if Pad ~= nil and HighlightedPad == Pad then
		PlotGuideController.ClearHighlight()
	end
end

function PlotGuideController.Clear()
	DestroyArrow()
	PlotGuideController.ClearHighlight()
	TargetCoords = nil
end

function PlotGuideController.GetTargetCoords()
	return TargetCoords
end

-- IS THERE A BEAM UP RIGHT NOW? [v3.9.115]
--
-- For a caller that re-issues on a cadence and needs to know whether its last GuideTo is still
-- standing. Cheap enough to ask every poll.
function PlotGuideController.IsGuiding()
	return Beam ~= nil and Beam.Parent ~= nil
end

-- AND IF NOT, WAS THAT ON PURPOSE? [v3.9.115]
--
-- True only when the arrow ended because the player REACHED the target. Every other way it can go -
-- the character reloading, Clear, the MaxSeconds deadline - leaves this false, which is what lets a
-- caller put back an arrow that was lost without also resurrecting one that finished its job.
function PlotGuideController.HasArrived()
	return EndedByArrival
end

-- Strings the beam from the player to a world position. Options.Coords is the plot the player is being
-- sent to, if there is one - a Mega Tree has no coord worth latching, because there is no pad at it.
function PlotGuideController.GuideTo(Position, Options)
	if PlotGuideConfig.Enabled == false or typeof(Position) ~= "Vector3" then
		return false
	end

	Options = Options or {}

	local Template = GetTemplate()
	if not Template then
		warn(string.format("[PlotGuide] beam asset %q not found in Assets.RIVET.FX.Beams",
			tostring(PlotGuideConfig.BeamAssetName)))
		return false
	end

	-- Retargeting reuses the rig rather than rebuilding it, so pointing somewhere else mid-walk swings
	-- the existing beam across instead of popping a new one in.
	if not Beam or not Beam.Parent then
		DestroyArrow()

		local Root = EnsureFolder()
		FromPart = MakeAnchor("_PlotGuideFrom")
		FromPart.Parent = Root
		ToPart = MakeAnchor("_PlotGuideTo")
		ToPart.Parent = Root

		Beam = Template:Clone()
		Beam.Name = "_PlotGuideBeam"
		Beam.Enabled = true

		-- A BEAM HOLDS ITS ATTACHMENTS BY REFERENCE, so a clone arrives pointing at whatever the
		-- original pointed at - nil here - and draws nothing until both ends are wired by hand.
		--
		-- WHICH END IS WHICH DECIDES WHICH WAY THE ARROWS TRAVEL. The texture scrolls from Attachment0
		-- toward Attachment1 at -TextureSpeed, and the asset ships at -3, so 0 goes at the TARGET and 1
		-- at the player to make the arrows run away from the player. BeamReverse flips it, because which
		-- way the arrowheads are drawn in the texture is a property of the artwork, not something to
		-- derive.
		local Near = FromPart:FindFirstChildOfClass("Attachment")
		local Far = ToPart:FindFirstChildOfClass("Attachment")
		if PlotGuideConfig.BeamReverse == true then
			Beam.Attachment0, Beam.Attachment1 = Near, Far
		else
			Beam.Attachment0, Beam.Attachment1 = Far, Near
		end

		if tonumber(PlotGuideConfig.BeamWidth) then
			Beam.Width0 = PlotGuideConfig.BeamWidth
			Beam.Width1 = PlotGuideConfig.BeamWidth
		end
		if typeof(PlotGuideConfig.BeamColor) == "Color3" then
			Beam.Color = ColorSequence.new(PlotGuideConfig.BeamColor)
		end

		Beam.Parent = FromPart
	end

	-- Options.BeamPosition (v3.9.577): where the chevrons land, for a target the marker hovers over the top of. A
	-- tree's marker belongs above its canopy, but a ribbon strung up there leads the eye off the screen.
	local BeamEnd = typeof(Options.BeamPosition) == "Vector3" and Options.BeamPosition or Position
	ToPart.CFrame = CFrame.new(BeamEnd + Vector3.new(0, tonumber(PlotGuideConfig.BeamTargetHeight) or 3, 0))

	-- THE HOVERING MARKER over the target.
	--
	-- Opt-IN per call: only a caller that knows it is pointing at a plot asks for one. The Mega Tree
	-- gate does not, because the tree is the biggest thing on the island and a marker aimed at its base
	-- would sit inside the canopy.
	--
	-- Built here rather than in Step so the spin has one thing to move and nothing to decide. Its base
	-- position is remembered, because the bob is applied relative to it every frame and reading the
	-- current CFrame back would accumulate drift.
	if PlotGuideConfig.MarkerEnabled ~= false and Options.Marker == true then
		-- REUSED AND MOVED, NOT REBUILT [v3.9.110] - the same rule the beam above already follows, and
		-- for the same reason. This destroyed and re-cloned the marker on EVERY call, so a retarget
		-- mid-walk popped the arrow out of existence and back rather than sliding it across, while the
		-- beam it sits on top of swung over smoothly. Two halves of one guide behaving differently.
		if not (Marker and Marker.Parent) then
			Marker = nil
		end

		local MarkerTemplate = not Marker and GetMarkerTemplate() or nil
		if MarkerTemplate then
			Marker = MarkerTemplate:Clone()
			Marker.Name = "_PlotGuideMarker"

			-- Scenery for the eyes, not for the physics engine - the same rule 3.8.13 was written for.
			-- A SPINNING invisible collider sweeps its whole footprint, and this one hovers over a pad
			-- the player has to walk onto.
			Marker.Anchored = true
			Marker.CanCollide = false
			Marker.CanQuery = false
			Marker.CanTouch = false
			Marker.CastShadow = false
			Marker.Locked = true

			-- Scaled rather than resized, so the authored asset is left as it is.
			local Scale = tonumber(PlotGuideConfig.MarkerScale)
			if Scale and Scale > 0 and Scale ~= 1 then
				Marker.Size = MarkerTemplate.Size * Scale
			end

			if typeof(PlotGuideConfig.MarkerColor) == "Color3" then
				Marker.Color = PlotGuideConfig.MarkerColor
			end

			Marker.Parent = EnsureFolder()
		end

		-- The base moves whether the marker was just built or was already there, so a retarget relocates
		-- the existing one. Step() bobs and spins about this every frame.
		if Marker then
			MarkerBase = Position + Vector3.new(0, tonumber(PlotGuideConfig.MarkerHeight) or 20, 0)
			-- Placed already tilted, so the first frame is not a flat arrow snapping upright.
			Marker.CFrame = CFrame.new(MarkerBase)
				* CFrame.Angles(math.rad(tonumber(PlotGuideConfig.MarkerTilt) or 90), 0, 0)
		end
	end

	Target = Position
	ArriveDistance = math.max(1, tonumber(Options.ArriveDistance) or 20)
	Persist = Options.Persist == true
	-- A fresh errand has not been arrived at yet, whatever the last one did.
	EndedByArrival = false
	ShownAt = os.clock()
	Deadline = ShownAt + (tonumber(PlotGuideConfig.MaxSeconds) or 60)
	TargetCoords = Options.Coords

	-- A pad highlighted for a PREVIOUS target is stale the moment the target changes.
	if HighlightedPad then
		PlotGuideController.ClearHighlight()
	end

	return true
end

-- Marks the pad by tinting its Decal. Nothing is created and nothing is captured - see the note in
-- PlotGuideConfig on why the restore colour is a written-down constant.
function PlotGuideController.HighlightPad(Pad)
	if HighlightedPad == Pad then
		return
	end

	if not GetPadDecal(Pad) then
		return
	end

	PlotGuideController.ClearHighlight()
	HighlightedPad = Pad
end

local function Step()
	local Clock = os.clock()

	if HighlightedPad then
		local Decal = GetPadDecal(HighlightedPad)
		if not Decal or not HighlightedPad.Parent then
			-- The pad went away with its tile. Nothing to restore onto, so just forget it.
			HighlightedPad = nil
		else
			-- Driven from the frame rather than a looping tween, so there is no tween left running to
			-- fight the restore when the pad stops being the target mid-pulse.
			local Period = math.max(0.05, tonumber(PlotGuideConfig.PadTintPulseSeconds) or 0.85)
			local Wave = (math.sin(Clock * (2 * math.pi / Period)) + 1) * 0.5
			local Min = tonumber(PlotGuideConfig.PadTintMinStrength) or 0.45
			local Max = tonumber(PlotGuideConfig.PadTintMaxStrength) or 1
			local Authored = PlotGuideConfig.PadTintAuthoredColor or Color3.new(1, 1, 1)
			Decal.Color3 = Authored:Lerp(PlotGuideConfig.PadTintColor or Color3.fromRGB(64, 255, 96),
				Min + (Max - Min) * Wave)
		end
	end

	if not Beam or not Beam.Parent or not FromPart or not Target then
		return
	end

	local Root = GetRoot()
	if not Root then
		DestroyArrow()
		return
	end

	-- The deadline is a safety net against an arrow stranded over an unreachable target. A persistent
	-- guide has an owner that will clear it, so it does not need one and must not be cut off mid-step.
	if Clock >= Deadline and not Persist then
		EndArrow()
		return
	end

	-- Flat, always. The island has three terrace levels and the Mega Tree is 40 studs tall - measuring
	-- in 3D would call the player "arrived" at wildly different ground distances depending on height.
	local Flat = Vector3.new(Target.X - Root.Position.X, 0, Target.Z - Root.Position.Z)

	if Persist then
		-- THE PATH GOES, THE DESTINATION STAYS. Standing on the target, a beam strung from your waist to
		-- three studs above your feet is a crumpled ribbon around the character - so the line hides once
		-- there is no journey left to draw, while the marker keeps sitting over the spot.
		--
		-- HIDDEN, NOT DESTROYED, so wandering off brings it straight back with no rebuild and no pop.
		Beam.Enabled = Flat.Magnitude > ArriveDistance
	elseif Flat.Magnitude <= ArriveDistance and (Clock - ShownAt) >= (tonumber(PlotGuideConfig.MinSeconds) or 1.6) then
		-- THE ONE ENDING THAT IS DELIBERATE. Recorded so a caller re-issuing on a cadence knows not to
		-- put this one back - see HasArrived.
		EndedByArrival = true
		EndArrow()
		return
	end

	-- The near end rides the player; the far end was parked at the target by GuideTo and never moves.
	-- Nothing here has to work out a FACING - the beam spans the two points, so the direction is the
	-- geometry rather than a rotation that can be 180 degrees out.
	FromPart.CFrame = CFrame.new(Root.Position + Vector3.new(0, tonumber(PlotGuideConfig.BeamPlayerHeight) or 1.5, 0))

	-- Marker spins and bobs about its REMEMBERED base, never about where it currently is - reading the
	-- live CFrame back would let rounding accumulate and walk it off the target over a long errand.
	--
	-- ORDER MATTERS: yaw about the world vertical FIRST, then the tilt. Tilting first would make the
	-- spin happen about the arrow's own new axis - which, once it points down, is the vertical again,
	-- so it would rotate about its own shaft and look almost static. Yaw then tilt gives a downward
	-- arrow twirling about the point it marks.
	if Marker and Marker.Parent and MarkerBase then
		local Bob = math.sin(Clock * (tonumber(PlotGuideConfig.MarkerBobSpeed) or 1.8))
			* (tonumber(PlotGuideConfig.MarkerBobHeight) or 0.9)
		local Tilt = math.rad(tonumber(PlotGuideConfig.MarkerTilt) or 90)
		Marker.CFrame = CFrame.new(MarkerBase + Vector3.new(0, Bob, 0))
			* CFrame.Angles(0, Clock * (tonumber(PlotGuideConfig.MarkerSpinSpeed) or 1.6), 0)
			* CFrame.Angles(Tilt, 0, 0)
	end
end

function PlotGuideController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	RunService.RenderStepped:Connect(Step)

	-- Death takes the arrow with it. Respawning somewhere else with an arrow still pointing at the old
	-- errand reads as a bug, and the player can always ask again by stepping on the pad.
	LocalPlayer.CharacterRemoving:Connect(function()
		PlotGuideController.Clear()
	end)
end

return PlotGuideController
