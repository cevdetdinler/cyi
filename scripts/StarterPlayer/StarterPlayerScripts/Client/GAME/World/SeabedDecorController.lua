-- SeabedDecorController.luau
-- Coral scattered over Workspace.OceanFloor, streamed around the player.
--
-- See Shared.CONFIG.World.SeabedDecorConfig for the tuning and for where this came from (Timber 2's
-- UnderwaterRenderer, which does coral and fish in one script - split here because they share nothing
-- but the raycast).
--
-- API:
--   SeabedDecorController.Start()
--   SeabedDecorController.Count() -> number
--
-- PLACED ONCE AND THEN SCENERY. There is no per-frame work on a piece of CORAL at all: it is positioned
-- when it spawns and never touched again until it is culled for distance. That is the whole reason the
-- budget can be six times the fish budget.
--
-- THE KELP IS THE EXCEPTION, because the kelp is a skinned mesh with a five-bone chain and no Animation
-- asset to drive it. Its bones are written every frame from here - see Sway. It is also the one piece
-- that arrives in CLUMPS rather than one at a time; everything about that lives in SeabedDecorConfig.
--
-- CLIENT-ONLY AND COSMETIC. Nothing replicates, nothing is authoritative, no two players see the same
-- seabed. The container is created at runtime precisely so none of it can ever be saved into the place.
--
-- NOTHING DOWN HERE CASTS A SHADOW OR SWAYS WHILE THE CAMERA IS ABOVE THE SURFACE (v3.9.474). The
-- surface is opaque, so from above the reef was only ever paid for in the shadow map - half of every
-- frame's shadow triangles, measured. See SetReefShadows and SeabedDecorConfig.CameraUnderwater.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = Shared:WaitForChild("CONFIG"):WaitForChild("World")
local SeabedDecorConfig = require(Config:WaitForChild("SeabedDecorConfig"))
-- Read through SettingsApplyController rather than PlayerSettings, for the reason spelled out in
-- FishController: POTATO MODE forces this off without writing it, and this module caches the value.
local SettingsApplyController = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))

-- THE UNDERWATER DETAIL SETTING (GAME v3.9.17). Same shape as FishController's - see the longer note
-- there. Cached, defaults to FULL while the profile is still loading.
--
-- Lowering the cap does not remove decor that is already placed; it stops more being added until the
-- population falls under the new cap on its own. Ripping out live meshes to honour a setting change
-- would pop a hole in the seabed the player is looking at.
local HighDetail = true

local function SyncDetail()
	HighDetail = SettingsApplyController.GetSetting("UnderwaterDetail") ~= false
end

SettingsApplyController.BindToUpdate("UnderwaterDetail"):Connect(SyncDetail)
SyncDetail()

local function MaxDecor()
	if HighDetail then
		return tonumber(SeabedDecorConfig.MaxDecor) or 0
	end

	return tonumber(SeabedDecorConfig.LowDetailMaxDecor) or tonumber(SeabedDecorConfig.MaxDecor) or 0
end
-- Sea level lives with the boats because they were floating on it first. Shared rather than copied, for
-- the same reason the swimmer and the fish share it.
local BoatConfig = require(Config:WaitForChild("BoatConfig"))

local SeabedDecorController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Container = nil
local Templates = {}
local WeightTotal = 0
local Live = {}
-- The middle of every clump standing right now, so a new one can be kept away from them.
local Stands = {}
local SpawnCredit = 0
local Seabed = nil
-- Whether the camera is under the surface right now, and so whether the reef casts shadows and the kelp
-- sways. Starts false: everyone arrives on land. See UpdateCamera.
local CameraUnder = false

-- Down onto the seabed and nothing else.
local FloorParams = RaycastParams.new()
FloorParams.FilterType = Enum.RaycastFilterType.Include

-- Everything EXCEPT the seabed and the coral already placed. RespectCanCollide is what keeps the ocean
-- planes and the fish out of it without a filter list anyone has to maintain.
local LandOverlap = OverlapParams.new()
LandOverlap.FilterType = Enum.RaycastFilterType.Exclude
LandOverlap.RespectCanCollide = true
LandOverlap.MaxParts = 1

local TAU = math.pi * 2

function SeabedDecorController.Count()
	return #Live
end

local function Random(Low, High)
	return Low + math.random() * (High - Low)
end

-- One tuning value for one named piece: its own if it states one, the shared one otherwise. Kelp is not
-- coral shaped - 19.2 studs tall unscaled against 1.5 to 11.4 - so it overrides most of the geometry.
local function Setting(Name, Key)
	local Overrides = SeabedDecorConfig.Overrides
	local Piece = Overrides and Overrides[Name]
	local Value = Piece and Piece[Key]
	if Value ~= nil then
		return Value
	end
	return SeabedDecorConfig[Key]
end

-- Weighted rather than uniform, because one kelp draw plants a whole stand and an even draw would make
-- the seabed mostly kelp. Weights are resolved once into Template.Weight at startup.
local function PickTemplate()
	if WeightTotal <= 0 then
		return Templates[math.random(1, #Templates)]
	end
	local Roll = math.random() * WeightTotal
	for _, Template in ipairs(Templates) do
		Roll -= Template.Weight
		if Roll <= 0 then
			return Template
		end
	end
	return Templates[#Templates]
end

local function FocusPosition()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	return Root and Root.Position or nil
end

-- SPACING, kept in a grid here rather than asked of the engine.
--
-- The obvious implementation is an overlap query against the container, and it cannot be used: these
-- parts are CanQuery false on purpose, so that nothing else in the game can ever raycast into a piece
-- of coral, and a part that answers no queries does not answer this one either. A cell is one spacing
-- wide, so only the cells within reach of a candidate ever have to be looked at.
--
-- EVERY PIECE CARRIES ITS OWN SPACING, because a stalk inside a kelp stand keeps 2.2 studs from its
-- neighbours while coral keeps 5 from everything. When two disagree the LARGER wins, so relaxing the
-- rule inside a stand never lets anything else creep in on top of it.
local Grid = {}
-- The widest spacing any live piece claims, so the cell scan below is always wide enough to find it.
local MaxSpacing = 0

local function CellSize()
	return math.max(1, tonumber(SeabedDecorConfig.MinSpacingStuds) or 1)
end

local function Key(CX, CZ)
	return CX .. ":" .. CZ
end

local function GridAdd(Entry)
	local Cell = CellSize()
	local CX = math.floor(Entry.Position.X / Cell)
	local CZ = math.floor(Entry.Position.Z / Cell)
	Entry.Cell = Key(CX, CZ)
	local Bucket = Grid[Entry.Cell]
	if not Bucket then
		Bucket = {}
		Grid[Entry.Cell] = Bucket
	end
	table.insert(Bucket, Entry)
	MaxSpacing = math.max(MaxSpacing, Entry.Spacing or 0)
end

local function GridRemove(Entry)
	local Bucket = Entry.Cell and Grid[Entry.Cell]
	if not Bucket then
		return
	end
	for Index = #Bucket, 1, -1 do
		if Bucket[Index] == Entry then
			table.remove(Bucket, Index)
			break
		end
	end
	if #Bucket == 0 then
		Grid[Entry.Cell] = nil
	end
end

local function FarEnough(Position, Spacing)
	Spacing = Spacing or 0
	-- Scanned wide enough for the WIDEST claim out there, not just this one's, or a tightly spaced stalk
	-- would happily be planted inside the exclusion of a coral it never looked at.
	local Reach = math.max(Spacing, MaxSpacing)
	if Reach <= 0 then
		return true
	end
	local Cell = CellSize()
	local CX = math.floor(Position.X / Cell)
	local CZ = math.floor(Position.Z / Cell)
	local Rings = math.max(1, math.ceil(Reach / Cell))
	for DX = -Rings, Rings do
		for DZ = -Rings, Rings do
			local Bucket = Grid[Key(CX + DX, CZ + DZ)]
			if Bucket then
				for _, Other in ipairs(Bucket) do
					if (Other.Position - Position).Magnitude < math.max(Spacing, Other.Spacing or 0) then
						return false
					end
				end
			end
		end
	end
	return true
end

-- Stands of the same thing are kept apart, or they merge and the clumping is invisible - an even field
-- of kelp looks exactly like the even field of coral it was supposed to break up. A handful of records
-- at a time, so a straight scan is cheaper than any structure for it.
local function StandClear(Position, Name, Separation)
	if Separation <= 0 then
		return true
	end
	for _, Stand in ipairs(Stands) do
		if Stand.Name == Name and (Stand.Position - Position).Magnitude < Separation then
			return false
		end
	end
	return true
end

-- The seabed and the character are replaced as the session runs, so the ignore list is rebuilt with
-- them rather than captured once.
local function RefreshLandFilter()
	local Ignore = {}
	if Seabed then
		table.insert(Ignore, Seabed)
	end
	if Container then
		table.insert(Ignore, Container)
	end
	local Character = LocalPlayer.Character
	if Character then
		table.insert(Ignore, Character)
	end
	LandOverlap.FilterDescendantsInstances = Ignore
end

-- Every BasePart in a piece, or the piece itself when that is all there is. The folder holds both a
-- Model and five bare MeshParts, and neither shape is more correct than the other.
local function PartsOf(Object)
	if Object:IsA("BasePart") then
		return { Object }
	end
	local Found = {}
	for _, D in ipairs(Object:GetDescendants()) do
		if D:IsA("BasePart") then
			table.insert(Found, D)
		end
	end
	return Found
end

-- The world-space bottom of a piece AT ITS CURRENT ORIENTATION.
--
-- Worked out from each part's own axes rather than from Size, because a rotated part's height is not
-- its Size.Y - and these are rotated on two axes by the time this is asked. Getting it wrong is coral
-- hovering over the seabed or buried in it.
local function BottomY(List)
	local Low = math.huge
	for _, P in ipairs(List) do
		local CF, S = P.CFrame, P.Size
		local Half = 0.5 * (math.abs(CF.RightVector.Y) * S.X
			+ math.abs(CF.UpVector.Y) * S.Y
			+ math.abs(CF.LookVector.Y) * S.Z)
		Low = math.min(Low, CF.Position.Y - Half)
	end
	return Low
end

local function HeightOf(Object)
	if Object:IsA("BasePart") then
		return Object.Size.Y
	end
	local _, Size = Object:GetBoundingBox()
	return Size.Y
end

-- Every bone in a piece, each with HOW FAR UP THE CHAIN it sits.
--
-- The depth is the whole point: Bone.Transform is relative to the bone below it, so writing the same
-- angle to all five compounds into a curve rather than a hinge, and staggering the phase BY DEPTH is
-- what sends a bend travelling up the stalk instead of the whole thing leaning at once.
--
-- Written to survive a branching rig even though the kelp is a single chain of five - a rig is exactly
-- the kind of asset that gets re-exported with an extra frond on it.
local function BonesOf(Object)
	local Found = {}
	local function Walk(Instance, Depth)
		for _, Child in ipairs(Instance:GetChildren()) do
			if Child:IsA("Bone") then
				table.insert(Found, { Bone = Child, Depth = Depth })
				Walk(Child, Depth + 1)
			else
				-- The chain hangs off the MeshPart, not off the model, so non-bones are passed straight
				-- through without counting toward the depth.
				Walk(Child, Depth)
			end
		end
	end
	Walk(Object, 0)
	return Found
end

-- The rotation that stands a piece up on a slope: a random yaw, then the world up axis leaned onto the
-- seabed's normal by TiltToNormal and capped at MaxTiltDegrees.
--
-- RETURNED TO BE APPLIED ON TOP OF THE AUTHORED ROTATION, never instead of it. Pivoting to an absolute
-- frame would throw away the orientation the asset was saved at, and Coral1's pivot is already turned
-- ninety degrees - it would land on its side.
local function Rotation(Normal, Yaw, Name)
	local Follow = math.clamp(tonumber(Setting(Name, "TiltToNormal")) or 0, 0, 1)
	local Up = Vector3.yAxis:Lerp(Normal, Follow)
	Up = (Up.Magnitude > 0.001) and Up.Unit or Vector3.yAxis

	local Limit = math.rad(math.clamp(tonumber(Setting(Name, "MaxTiltDegrees")) or 0, 0, 89))
	local Angle = math.acos(math.clamp(Up.Y, -1, 1))
	local Axis = Vector3.yAxis:Cross(Up)

	local Tilt = CFrame.identity
	if Angle > 0.001 and Axis.Magnitude > 0.001 then
		Tilt = CFrame.fromAxisAngle(Axis.Unit, math.min(Angle, Limit))
	end

	return Tilt * CFrame.fromAxisAngle(Vector3.yAxis, Yaw)
end

-- ONE UNIFORM SCALE PER PIECE - the variation Marc asked for. A MeshPart renders its mesh stretched to
-- Size, so on a bare part the Size multiply IS the scale; a Model has ScaleTo for the same job.
--
-- MULTIPLIED THROUGH THE SCALE THE ASSET ALREADY HAS, never set outright. Model:ScaleTo is ABSOLUTE, and
-- an imported asset does not arrive at 1: the kelp was scaled down in Studio when it was brought in and
-- sits at 0.0116, so ScaleTo(1.35) enlarged it 116 times instead of by a third. Every stalk came out
-- past two thousand studs tall, clamped at the engine's part-size cap, standing through the sea and out
-- the other side. The bare-part branch was always relative and was never wrong.
local function Resize(Object, Amount)
	if Object:IsA("Model") then
		Object:ScaleTo(Object:GetScale() * Amount)
	elseif Object:IsA("BasePart") then
		Object.Size = Object.Size * Amount
	end
end

local function Place(Object, FloorPosition, Normal, Name)
	local Yaw = (Setting(Name, "YawRandom") ~= false) and (math.random() * TAU) or 0
	Object:PivotTo(CFrame.new(FloorPosition) * Rotation(Normal, Yaw, Name) * Object:GetPivot().Rotation)

	-- Turned first, THEN dropped, so the lowest corner of the final pose is what meets the floor.
	local List = PartsOf(Object)
	local Sink = tonumber(Setting(Name, "SinkStuds")) or 0
	Object:PivotTo(Object:GetPivot() + Vector3.new(0, (FloorPosition.Y - Sink) - BottomY(List), 0))

	-- The parts the asset was AUTHORED to cast a shadow, so the camera can hand exactly those back - a
	-- part someone switched off on purpose stays off. They start dark unless the camera is already under.
	local Casters = {}
	for _, P in ipairs(List) do
		P.Anchored = true
		P.CanCollide = false
		-- NOTHING MAY EVER RAYCAST INTO THE SCENERY - not the swimmer's floor probe, not the fish's land
		-- test, not a tool swing. This is also why spacing is kept in the grid above rather than asked
		-- of the engine.
		P.CanQuery = false
		P.CanTouch = false
		if P.CastShadow then
			table.insert(Casters, P)
			P.CastShadow = CameraUnder
		end
	end
	return Casters
end

-- EVERYTHING THAT HAS TO BE TRUE ABOUT ONE SPOT for one named piece. Returns the floor hit, or nil.
--
-- Every test in here is per-piece, which is why the piece is chosen before the spot is judged: kelp will
-- not stand in water a coral is perfectly happy in.
local function Probe(X, Z, Sea, Name, Spacing)
	local Hit = workspace:Raycast(
		Vector3.new(X, Sea, Z),
		Vector3.new(0, -(tonumber(Setting(Name, "FloorProbeStuds")) or 0), 0),
		FloorParams)
	if not Hit then
		return nil
	end

	local Depth = Sea - Hit.Position.Y
	if Depth < (tonumber(Setting(Name, "MinFloorDepth")) or 0)
		or Depth > (tonumber(Setting(Name, "MaxFloorDepth")) or math.huge) then
		return nil
	end

	if not FarEnough(Hit.Position, Spacing) then
		return nil
	end

	-- There is seabed here, which says nothing about whether an ISLAND is sitting on top of it: the reef
	-- runs underneath the land. The same trap that had fish swimming through the islands until v3.9.5.
	local Clearance = tonumber(Setting(Name, "LandClearanceStuds")) or 0
	if Clearance > 0
		and #workspace:GetPartBoundsInRadius(Hit.Position, Clearance, LandOverlap) > 0 then
		return nil
	end

	return Hit
end

-- Clone, size, seat, and register one piece on a spot Probe has already accepted. Returns the entry, or
-- nil if it would have broken the surface.
local function Build(Template, Hit, Sea, Spacing, Stand)
	local Name = Template.Name

	-- SMALL PIECES ARE THE MAJORITY, for coral. The bias exponent pulls the draw toward the low end, so
	-- large coral are landmarks; a flat distribution reads as one shrub repeated at one size. Kelp
	-- overrides the bias BELOW 1 and pulls the other way - short kelp just looks like it failed.
	local Low = tonumber(Setting(Name, "MinScale")) or 1
	local High = tonumber(Setting(Name, "MaxScale")) or 1
	local Bias = math.max(0.01, tonumber(Setting(Name, "ScaleBias")) or 1)
	local Amount = Low + (High - Low) * (math.random() ^ Bias)

	-- Would it stand out of the sea? Asked from the TEMPLATE's height before anything is cloned, so a
	-- rejected piece costs a multiply rather than a clone and a destroy. This does most of the work for
	-- the kelp, whose tallest draw is 27 studs against a water column that is 33 at its deepest.
	local Top = Hit.Position.Y + Template.Height * Amount
	if Top > Sea - (tonumber(Setting(Name, "SurfaceClearance")) or 0) then
		return nil
	end

	local Object = Template.Object:Clone()
	Resize(Object, Amount)
	local Casters = Place(Object, Hit.Position, Hit.Normal, Name)
	Object.Parent = Container

	local Entry = { Object = Object, Position = Hit.Position, Spacing = Spacing, Stand = Stand, Casters = Casters }

	-- Anything with bones sways. Nothing in the folder but the kelp has any, so nothing else pays for
	-- the lookup beyond one empty descendant walk at spawn.
	local Sway = SeabedDecorConfig.Sway
	if Sway and Sway.Enabled ~= false then
		local Bones = BonesOf(Object)
		if #Bones > 0 then
			local Spread = tonumber(Sway.Variation) or 0
			Entry.Bones = Bones
			-- Its own phase and its own amplitude, or a stand of nine moves like one object.
			Entry.Phase = math.random() * TAU
			Entry.Amount = math.rad(tonumber(Sway.DegreesPerBone) or 0) * (1 + Random(-Spread, Spread))
		end
	end

	table.insert(Live, Entry)
	GridAdd(Entry)
	return Entry
end

-- One draw. Returns HOW MANY PIECES IT PLACED, which is 0 or 1 for coral and a whole stand for kelp.
local function TrySpawn(Focus, Sea)
	if #Templates == 0 or not Container then
		return 0
	end

	-- A point on a uniform disc. Sampled in polar rather than drawn in a square and rejected, for the
	-- reason written out in FishController.PointNear.
	local Angle = math.random() * TAU
	local Distance = math.sqrt(math.random()) * (tonumber(SeabedDecorConfig.SpawnRadius) or 0)
	local X = Focus.X + math.cos(Angle) * Distance
	local Z = Focus.Z + math.sin(Angle) * Distance

	local Template = PickTemplate()
	local Name = Template.Name
	local Clump = (SeabedDecorConfig.Clumps or {})[Name]

	if not Clump then
		local Spacing = tonumber(SeabedDecorConfig.MinSpacingStuds) or 0
		local Hit = Probe(X, Z, Sea, Name, Spacing)
		if not Hit then
			return 0
		end
		return Build(Template, Hit, Sea, Spacing, nil) and 1 or 0
	end

	-- A STAND. The middle is found first and has to clear every other stand of the same thing, or the
	-- stands merge back into the even field that clumping exists to break up.
	local Spacing = tonumber(Clump.SpacingStuds) or 0
	local Middle = Probe(X, Z, Sea, Name, Spacing)
	if not Middle then
		return 0
	end
	if not StandClear(Middle.Position, Name, tonumber(Clump.SeparationStuds) or 0) then
		return 0
	end

	local Count = Clump.Count or { 1, 1 }
	local Wanted = math.random(Count[1] or 1, Count[2] or Count[1] or 1)
	local Radius = tonumber(Clump.RadiusStuds) or 0
	local Cap = MaxDecor()

	local Stand = { Name = Name, Position = Middle.Position, Count = 0 }
	local Placed = 0

	for Index = 1, Wanted do
		if #Live >= Cap then
			break
		end
		local Hit = Middle
		if Index > 1 then
			-- EVERY STALK IS VALIDATED ON ITS OWN - its own floor ray, its own depth window, its own land
			-- test. A stand that runs off the edge of a shelf comes up short rather than hanging over it.
			local StalkAngle = math.random() * TAU
			local StalkDistance = math.sqrt(math.random()) * Radius
			Hit = Probe(
				Middle.Position.X + math.cos(StalkAngle) * StalkDistance,
				Middle.Position.Z + math.sin(StalkAngle) * StalkDistance,
				Sea, Name, Spacing)
		end
		if Hit and Build(Template, Hit, Sea, Spacing, Stand) then
			Placed += 1
		end
	end

	if Placed > 0 then
		Stand.Count = Placed
		table.insert(Stands, Stand)
	end
	return Placed
end

-- THE REEF'S SHADOWS FOLLOW THE CAMERA (v3.9.474) [Marc: "when i walk when my camera is still i tend to
-- drop to like 70-80 fps"]. From above the opaque surface the reef is never SEEN - the main pass culls it
-- - but every piece still went into the shadow map. Measured in play with the camera held still: half of
-- every frame's shadow triangles (1.80M with the reef, 0.90M without) and about 0.9 ms of GPU, on an
-- island whose ground is too close to the sea for SpawnAboveSeaStuds to ever switch it off. So it is
-- still built exactly as before - there the moment anyone dives - but casts nothing until the camera goes
-- under, which leaves the underwater look as it was. Flipped only on a crossing, never per frame.
local function SetReefShadows(On)
	for _, Entry in ipairs(Live) do
		for _, P in ipairs(Entry.Casters or {}) do
			if P.Parent then
				P.CastShadow = On
			end
		end
	end
end

-- Is the camera under the surface? Two thresholds (SeabedDecorConfig.CameraUnderwater), so a camera
-- bobbing on the waterline cannot flip a few hundred parts every frame. The surface is what hides the
-- reef, so the CAMERA decides here, not the player - a swimmer at the surface still looks down at an
-- opaque sea.
local function UpdateCamera()
	local Camera = workspace.CurrentCamera
	if not Camera then
		return
	end
	local Band = SeabedDecorConfig.CameraUnderwater or {}
	local Sea = BoatConfig.GetSeaLevelY()
	local Y = Camera.CFrame.Position.Y
	local Under = CameraUnder
	if Under then
		if Y > Sea + (tonumber(Band.Off) or 1.5) then
			Under = false
		end
	elseif Y < Sea + (tonumber(Band.On) or 0.5) then
		Under = true
	end
	if Under ~= CameraUnder then
		CameraUnder = Under
		SetReefShadows(Under)
	end
end

-- THE ONLY PER-FRAME WORK IN THE WHOLE SYSTEM, and it touches bones - never parts, never CFrames on
-- anything the engine has to re-broadphase.
--
-- Bone.Transform is relative to the bone below, so five small angles compound into a curve, and the
-- phase staggered by depth sends that curve travelling up the stalk. Two axes at different rates, so
-- the tip traces a slow ellipse instead of wagging flat.
local function Sway()
	local Config = SeabedDecorConfig.Sway
	if not Config or Config.Enabled == false then
		return
	end

	local Focus = FocusPosition()
	if not Focus then
		return
	end

	-- ONLY WHILE THE CAMERA IS UNDER THE SURFACE (v3.9.474). This used to ask the spawner's question - is
	-- the PLAYER within SpawnAboveSeaStuds of the sea - and on the island the answer was always yes, so
	-- it was 275 bone writes a frame under an opaque sea nobody could see through. A stalk holds its pose
	-- meanwhile, exactly as it does beyond the reach.
	if not CameraUnder then
		return
	end

	local Reach = tonumber(Config.RadiusStuds) or 0
	local Lag = tonumber(Config.PhasePerBone) or 0
	local Cross = tonumber(Config.CrossFactor) or 0
	local CrossRate = tonumber(Config.CrossRate) or 1
	local Now = os.clock() * (tonumber(Config.Speed) or 1)

	for _, Entry in ipairs(Live) do
		-- Beyond the reach a stalk simply holds its last pose. It is not reset - the pose it froze in is
		-- a perfectly good static one, and resetting it would be a visible snap the moment it came back.
		if Entry.Bones and (Entry.Position - Focus).Magnitude <= Reach then
			for _, Link in ipairs(Entry.Bones) do
				local Phase = Entry.Phase + Link.Depth * Lag
				Link.Bone.Transform = CFrame.Angles(
					Entry.Amount * math.sin(Now + Phase),
					0,
					Entry.Amount * Cross * math.sin(Now * CrossRate + Phase))
			end
		end
	end
end

local function Cull(Focus)
	local Radius = tonumber(SeabedDecorConfig.DespawnRadius) or math.huge
	for Index = #Live, 1, -1 do
		local Entry = Live[Index]
		local Gone = not (Entry.Object and Entry.Object.Parent)
		if Gone or not Focus or (Entry.Position - Focus).Magnitude > Radius then
			if Entry.Object then
				Entry.Object:Destroy()
			end
			-- The stand record outlives its stalks by exactly one of them: counted down rather than
			-- dropped on the first cull, or the spot would reopen while most of the stand is still there.
			local Stand = Entry.Stand
			if Stand then
				Stand.Count -= 1
				if Stand.Count <= 0 then
					local At = table.find(Stands, Stand)
					if At then
						table.remove(Stands, At)
					end
				end
			end
			GridRemove(Entry)
			table.remove(Live, Index)
		end
	end
end

function SeabedDecorController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if SeabedDecorConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Floor = workspace:WaitForChild("OceanFloor", 30)
		if not Floor then
			warn("SeabedDecorController: no Workspace.OceanFloor - there is nothing to scatter coral onto")
			return
		end
		FloorParams.FilterDescendantsInstances = { Floor }
		Seabed = Floor
		RefreshLandFilter()

		local Assets = ReplicatedStorage:WaitForChild("Assets"):WaitForChild("GAME")
		local Name = SeabedDecorConfig.SourceFolder or "UnderwaterAssets"
		local Source = Assets:WaitForChild(Name, 30)
		if not Source then
			warn("SeabedDecorController: no ReplicatedStorage.Assets.GAME." .. tostring(Name))
			return
		end

		local Allowed = nil
		if type(SeabedDecorConfig.SpawnModels) == "table" and #SeabedDecorConfig.SpawnModels > 0 then
			Allowed = {}
			for _, Named in ipairs(SeabedDecorConfig.SpawnModels) do
				Allowed[Named] = true
			end
		end

		-- Models AND bare parts, because this folder holds both and the difference is how the asset was
		-- imported rather than anything about the coral.
		local Weights = SeabedDecorConfig.Weights or {}
		for _, Child in ipairs(Source:GetChildren()) do
			local Usable = Child:IsA("Model") or Child:IsA("BasePart")
			if Usable and (not Allowed or Allowed[Child.Name]) then
				-- Resolved once. Anything the table does not name is 1, so dropping a new coral in the
				-- folder still needs no config at all.
				local Weight = math.max(0, tonumber(Weights[Child.Name]) or 1)
				WeightTotal += Weight
				table.insert(Templates, {
					Object = Child,
					Name = Child.Name,
					Height = HeightOf(Child),
					Weight = Weight,
				})
			end
		end

		if #Templates == 0 then
			warn("SeabedDecorController: nothing to scatter - " .. Source:GetFullName()
				.. " holds no Models or Parts that SeabedDecorConfig.SpawnModels allows")
			return
		end

		Container = Instance.new("Folder")
		Container.Name = SeabedDecorConfig.ContainerName or "_SeabedDecor"
		Container.Parent = workspace
		RefreshLandFilter()

		LocalPlayer.CharacterAdded:Connect(function()
			-- The old character is gone from the ignore list and the new one has to go in, or a swimmer
			-- becomes an island that coral will not grow near.
			RefreshLandFilter()
		end)

		task.spawn(function()
			while true do
				task.wait(math.max(0.1, tonumber(SeabedDecorConfig.CullSeconds) or 3))
				local Ok, Err = pcall(Cull, FocusPosition())
				if not Ok then
					warn("SeabedDecorController cull: " .. tostring(Err))
				end
			end
		end)

		RunService.Heartbeat:Connect(function(DeltaTime)
			local Focus = FocusPosition()
			if not Focus then
				return
			end

			local Sea = BoatConfig.GetSeaLevelY()

			-- NOT WHILE THE PLAYER IS UP ON DRY LAND. The sea surface is opaque (v3.9.4), so a seabed
			-- built for someone standing on a hill is a few hundred parts nobody can see. The gate sits a
			-- little ABOVE the waterline so the scatter is already filling in as they go under.
			local Above = tonumber(SeabedDecorConfig.SpawnAboveSeaStuds)
			if Above and Focus.Y > Sea + Above then
				SpawnCredit = 0
				return
			end

			local Cap = MaxDecor()
			if #Live >= Cap then
				SpawnCredit = 0
				return
			end

			SpawnCredit += DeltaTime * (tonumber(SeabedDecorConfig.SpawnsPerSecond) or 0)
			-- Capped per frame, or a long stall would place the whole budget in one step and stall again.
			local Budget = math.min(math.floor(SpawnCredit), 12)
			SpawnCredit -= Budget

			-- Counted in PIECES PLACED, not in draws, because one kelp draw plants a whole stand and the
			-- twelve-a-frame cap is there to bound the work. A rejected draw still costs its raycast, so
			-- it counts as one too rather than letting a bad patch of seabed spin here.
			local Done = 0
			while Done < Budget do
				if #Live >= Cap then
					break
				end
				local Ok, Result = pcall(TrySpawn, Focus, Sea)
				if not Ok then
					warn("SeabedDecorController spawn: " .. tostring(Result))
					break
				end
				Done += math.max(1, Result)
			end
		end)

		-- RenderStepped rather than Heartbeat: this is a purely visual bend on a skinned mesh, and it
		-- should be written for the frame that is about to be drawn.
		RunService.RenderStepped:Connect(function()
			local Ok, Err = pcall(function()
				UpdateCamera()
				Sway()
			end)
			if not Ok then
				warn("SeabedDecorController sway: " .. tostring(Err))
			end
		end)
	end)
end

return SeabedDecorController
