-- DecorationUtils.luau
-- The placement rules for decorations, shared by the server (which enforces them) and the client
-- (which colours the ghost with them), so the two can never disagree about whether a spot is valid.
-- Config and the design notes: Shared.CONFIG.World.DecorationConfig.
--
-- POSITIONS ARE IN THE ISLAND'S FRAME. A placement is (LX, LZ, Rot): a point in the island Origin's
-- horizontal frame plus a rotation step. Island slots are rotated, so the grid has to be the island's,
-- and the same numbers then mean the same spot whichever slot the island lands on next session.
--
-- HEIGHT COMES FROM THE CURSOR (v3.9.462). FindSurface walks the camera ray to the first ground (or, for
-- a stackable item, the first stackable top) and Resolve probes down from just above that height - so
-- the decoration stands on the ground the cursor is on, not on whatever ground is highest at that spot.
--
-- API:
--   DecorationUtils.GetTemplate(Id) -> Template, Size   the PLACED model (a fence's post), pivot = bottom centre
--   DecorationUtils.GetShowcase(Id) -> Model, Size      what menus draw (a fence: post, segment, post)
--   DecorationUtils.GetSegmentTemplate(Id) -> Model     a fence's segment, length along local X
--   DecorationUtils.FindPlot(Player) -> Plot folder | nil
--   DecorationUtils.GetIslandFrame(Plot) -> CFrame      Origin position, yaw only
--   DecorationUtils.Snap(Plot, Id, WorldPoint, Rot, Fine?) -> LX, LZ   Fine: DecorationConfig.FineGridSize
--   DecorationUtils.SnapOnBase(Plot, Id, Base, WorldPoint, Rot, Fine?) -> LX, LZ   on a surface: its own grid
--   DecorationUtils.ToWorld(Plot, LX, LY, LZ, Rot) -> CFrame
--   DecorationUtils.FindSurface(Plot, Id, RayOrigin, RayDirection) -> { Position, Base? } | nil
--   DecorationUtils.Resolve(Plot, Id, LX, LZ, Rot, Options) -> Ok, Reason | CFrame, ClearUnits, Clipped
--       Options: HintY (cursor ground height), Base (surface model to stand on), IgnoreModel,
--       Clip (v3.9.486: the overlap test may fail - Clipped says it did)
--   DecorationUtils.IsSurface(Model) -> boolean            holds other decorations (PlaceSurface part)
--   DecorationUtils.CanStandOnSurface(Id) -> boolean       anything but a path or a fence post
--   DecorationUtils.Overlap(Plot, Id, CFrame, IgnoreModel, Lenient) -> Ok, Reason, ClearUnits
--       What is IN THE WAY is judged by real shapes on both sides (v3.9.499); boxes only find the candidates.
--   DecorationUtils.TopOf(Model) -> Y of a placed decoration's top
--   DecorationUtils.FenceLinks(Folder, Id, Position, IgnoreModel) -> { { Model, Good } }
--   DecorationUtils.SegmentCFrame(BaseA, BaseB) -> CFrame
--   DecorationUtils.FenceMagnet(Plot, Id, CursorPoint, Prefer) -> WorldPoint | nil
--   DecorationUtils.SegmentCheck(Plot, Id, SegmentCFrame, PostA, PostB) -> Ok, ClearUnits
--   DecorationUtils.FitSegment(Segment, Id, Distance)   stretch a fresh segment clone to the real post gap
--   DecorationUtils.Classify(Part, LandFolder) -> "Ground" | "Clear" | "Block" | "Ignore", Unit

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DecorationConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DecorationConfig"))
local ResourceNodeUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))

local DecorationUtils = {}

DecorationUtils.Reasons = {
	-- Worded for a helper on a friend's island as much as for the owner (v3.9.486).
	NotYourLand = "That isn't on the island you're decorating",
	TooSteep = "The ground is too uneven here",
	Blocked = "Something is in the way",
	Unknown = "Unknown decoration",
	NotSupported = "It has to sit fully on top",
	TooHigh = "Too high!",
}

local Templates = {}
local Showcases = {}

local function GetAssetFolder(Name)
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Game = Assets and Assets:FindFirstChild("GAME")
	return Game and Game:FindFirstChild(Name)
end

-- A model re-pivoted ONCE to the bottom centre of its bounding box, facing the box, so a placement can
-- simply PivotTo a point on the ground. Authored pivots are all over the place (off-centre, at the top).
local function Prepare(Source)
	local Model = Source:Clone()
	Model.PrimaryPart = nil
	local BoxCFrame, Size = Model:GetBoundingBox()
	local _, Yaw = BoxCFrame:ToEulerAnglesYXZ()
	Model.WorldPivot = CFrame.new(BoxCFrame.Position - Vector3.new(0, Size.Y / 2, 0)) * CFrame.Angles(0, Yaw, 0)
	Model:PivotTo(CFrame.new())
	for _, Part in ipairs(Model:GetDescendants()) do
		if Part:IsA("BasePart") then
			Part.Anchored = true
		end
	end
	return Model, Size
end

function DecorationUtils.GetTemplate(Id)
	local Cached = Templates[Id]
	if Cached then
		return Cached.Model, Cached.Size
	end
	local Entry = DecorationConfig.Items[Id]
	if not Entry then
		return nil
	end

	local Source
	if Entry.Fence then
		local Parts = GetAssetFolder(DecorationConfig.PartsFolder)
		Source = Parts and Parts:FindFirstChild(Id .. "_Post")
	else
		local Folder = GetAssetFolder(DecorationConfig.ModelFolder)
		Source = Folder and Folder:FindFirstChild(Id)
	end
	if not Source or not Source:IsA("Model") then
		return nil
	end

	local Model, Size = Prepare(Source)
	Templates[Id] = { Model = Model, Size = Size }
	return Model, Size
end

-- Authored with its pivot already at the run's ground line, half way between the posts.
function DecorationUtils.GetSegmentTemplate(Id)
	local Parts = GetAssetFolder(DecorationConfig.PartsFolder)
	return Parts and Parts:FindFirstChild(Id .. "_Segment")
end

function DecorationUtils.GetShowcase(Id)
	local Cached = Showcases[Id]
	if Cached then
		return Cached.Model, Cached.Size
	end
	local Entry = DecorationConfig.Items[Id]
	if not Entry then
		return nil
	end
	if not Entry.Fence then
		return DecorationUtils.GetTemplate(Id)
	end

	local Post = DecorationUtils.GetTemplate(Id)
	local Segment = DecorationUtils.GetSegmentTemplate(Id)
	if not Post or not Segment then
		return DecorationUtils.GetTemplate(Id)
	end
	local Run = Instance.new("Model")
	local Half = Entry.Fence.Length / 2
	for _, X in ipairs({ -Half, Half }) do
		local Copy = Post:Clone()
		Copy:PivotTo(CFrame.new(X, 0, 0))
		Copy.Parent = Run
	end
	local Copy = Segment:Clone()
	Copy:PivotTo(CFrame.new())
	Copy.Parent = Run
	local Model, Size = Prepare(Run)
	Showcases[Id] = { Model = Model, Size = Size }
	return Model, Size
end

function DecorationUtils.FindPlot(Player)
	local GameFolder = workspace:FindFirstChild("GAME")
	local Plots = GameFolder and GameFolder:FindFirstChild("Plots")
	if not Plots then
		return nil
	end
	for _, Plot in ipairs(Plots:GetChildren()) do
		local Owner = Plot:FindFirstChild("Owner")
		if Owner and Owner:IsA("ObjectValue") and Owner.Value == Player then
			return Plot
		end
	end
	return nil
end

function DecorationUtils.GetIslandFrame(Plot)
	local Origin = Plot and Plot:FindFirstChild("Origin")
	if not Origin then
		return nil
	end
	local _, Yaw = Origin.CFrame:ToEulerAnglesYXZ()
	return CFrame.new(Origin.Position) * CFrame.Angles(0, Yaw, 0)
end

local function RotationOf(Rot)
	return CFrame.Angles(0, math.rad((tonumber(Rot) or 0) * DecorationConfig.RotationStep), 0)
end

function DecorationUtils.ToWorld(Plot, LX, LY, LZ, Rot)
	local Frame = DecorationUtils.GetIslandFrame(Plot)
	if not Frame then
		return nil
	end
	return Frame * CFrame.new(LX, LY, LZ) * RotationOf(Rot)
end

-- Grid snap. An axis with an ODD number of cells centres on a cell, an even one on a grid line, so a
-- piece's edges land on grid lines either way. FINE (v3.9.486, Master Builder's grid off) uses the tenth
-- grid; the server snaps with it only for an owner of the pass.
local function SnapAxis(Value, Length, Grid)
	local Cells = math.max(1, math.floor(Length / Grid + 0.5))
	if Cells % 2 == 1 then
		return (math.floor(Value / Grid) + 0.5) * Grid
	end
	return math.floor(Value / Grid + 0.5) * Grid
end

function DecorationUtils.Snap(Plot, Id, WorldPoint, Rot, Fine)
	local Frame = DecorationUtils.GetIslandFrame(Plot)
	local _, Size = DecorationUtils.GetTemplate(Id)
	if not Frame or not Size then
		return nil
	end
	local Local = Frame:PointToObjectSpace(WorldPoint)
	local SizeX, SizeZ = Size.X, Size.Z
	local Step = (tonumber(Rot) or 0) % 8
	if Step == 2 or Step == 6 then
		SizeX, SizeZ = SizeZ, SizeX
	end
	local Grid = (Fine == true and tonumber(DecorationConfig.FineGridSize)) or DecorationConfig.GridSize
	return SnapAxis(Local.X, SizeX, Grid), SnapAxis(Local.Z, SizeZ, Grid)
end

local SnapOnBase -- defined below the surface helpers it needs

-- WHAT IS IN THE WAY IS JUDGED BY REAL SHAPES. The cheap box queries below (GetPartBoundsInBox, each part's own
-- box) only pick the CANDIDATES; a candidate is in the way only if its real collision shape meets the piece's.
--
-- v3.9.498 [Marc: "why does this happen" - a chair tucked in at a round table's diagonal refused "Something is in
-- the way"]: a round table's box has corners where the table has nothing (measured: the chair's nearest point was
-- 0.33 studs clear of the real table), so a decoration the box query found was confirmed with GetPartsInPart - its
-- real shape - against the piece's BOX. v3.9.499 makes it two-sided (ShapeTouches, below the surface helpers). The
-- box queries all use this one reused part, never parented (measured: GetPartsInPart works with it unparented).
local QueryPart = Instance.new("Part")
QueryPart.Anchored = true
QueryPart.CanCollide = false
QueryPart.CanTouch = false
QueryPart.CanQuery = false

local SURFACE_NAME = DecorationConfig.SurfacePartName or "PlaceSurface"

-- Whether a box meets the real shape of any of Targets (decoration models, island parts), and the part it met. A
-- surface part is the flat top things stand on, never in the way.
local function BoxTouches(BoxCFrame, BoxSize, Targets)
	QueryPart.Size = BoxSize
	QueryPart.CFrame = BoxCFrame
	local Params = OverlapParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = Targets
	for _, Part in ipairs(workspace:GetPartsInPart(QueryPart, Params)) do
		if Part.Name ~= SURFACE_NAME then
			return true, Part
		end
	end
	return false
end
local AddClearUnits -- defined above Overlap
local ShapeTouches -- defined below the surface helpers it needs

local function NameMatchesPrefix(Name, Prefixes)
	for _, Prefix in ipairs(Prefixes) do
		if Name:sub(1, #Prefix) == Prefix then
			return true
		end
	end
	return false
end

local function IsGroundPart(Part)
	local Ground = DecorationConfig.Ground
	return Ground.Names[Part.Name] == true or NameMatchesPrefix(Part.Name, Ground.Prefixes)
end

-- Nothing anyone can see: fully transparent and carrying no decal or texture.
local function IsUnseen(Part)
	if Part.Transparency < 0.99 then
		return false
	end
	for _, Child in ipairs(Part:GetChildren()) do
		if Child:IsA("Decal") and Child.Transparency < 0.99 then
			return false
		end
	end
	return true
end

local function HasNodeTag(Instance)
	local Prefix = ResourceNodeUtils.GetTagPrefix()
	for _, Tag in ipairs(CollectionService:GetTags(Instance)) do
		if Tag:sub(1, #Prefix) == Prefix then
			return true
		end
	end
	return false
end

-- What one part of an island tile is, as far as a decoration is concerned:
--   "Ground"          stand on it, ignore it in the overlap
--   "Clear", Unit     hide Unit while the decoration stands there (a node, a scenery model or part)
--   "Block"           anything else - machines, signs, cliffs, hitboxes
--
-- OUTERMOST WINS for nodes: some node models carry tagged visuals inside them, and hiding only the
-- inner one would leave the tree standing.
function DecorationUtils.Classify(Part, LandFolder)
	local Tile = Part
	while Tile and Tile.Parent ~= LandFolder do
		Tile = Tile.Parent
	end
	if not Tile then
		return "Block"
	end
	-- Invisible, non-solid helpers (a worker DangerZone) are not obstacles at all - DecorationConfig
	-- .IgnoreNames, on the part or anything it sits in below the tile (a BuyPrompts folder's pillars).
	-- "Ignore" neither blocks nor is hidden, and the ground probe steps through it.
	local Ignore = DecorationConfig.IgnoreNames
	if Ignore then
		local Current = Part
		while Current and Current ~= Tile do
			if Ignore[Current.Name] then
				return "Ignore"
			end
			Current = Current.Parent
		end
	end

	local Node = nil
	local Named = nil
	local Current = Part.Parent
	while Current and Current ~= Tile do
		if Current:IsA("Model") then
			if HasNodeTag(Current) then
				Node = Current
			end
			if Current.Name ~= "Model" then
				Named = Current
			end
		end
		Current = Current.Parent
	end

	if Node then
		return "Clear", Node
	end
	if Named then
		if DecorationConfig.Clearable.ModelNames[Named.Name] then
			return "Clear", Named
		end
		return "Block"
	end
	if IsGroundPart(Part) then
		-- GROUND YOU CAN NEITHER SEE NOR STAND ON is not ground (v3.9.479). Some tiles' Land slab is
		-- invisible and non-solid, and on a beach it sits up to 6 studs above the sand people walk on - the
		-- cursor stopped on it and decorations would have floated over the sand.
		if not Part.CanCollide and IsUnseen(Part) then
			return "Ignore"
		end
		return "Ground"
	end
	if NameMatchesPrefix(Part.Name, DecorationConfig.Clearable.PartPrefixes) then
		return "Clear", Part
	end
	-- Exact names too (v3.9.554), for scenery named too generically to match by prefix.
	if (DecorationConfig.Clearable.PartNames or {})[Part.Name] then
		return "Clear", Part
	end
	return "Block"
end

local function DecorModelOf(Part, DecorFolder)
	local Model = Part
	while Model and Model.Parent ~= DecorFolder do
		Model = Model.Parent
	end
	return Model
end

-- SURFACES (v3.9.486) [Marc: "Build on furniture"] - Timber 2's PlaceSurface. The invisible part lying on a
-- piece's top face that other decorations stand on, or nil. See DecorationConfig.SurfacePartName.
local function SurfacePartOf(Model)
	local Part = Model and Model:FindFirstChild(DecorationConfig.SurfacePartName or "PlaceSurface")
	return (Part and Part:IsA("BasePart")) and Part or nil
end
DecorationUtils.SurfacePartOf = SurfacePartOf

-- TWO-SIDED (v3.9.499) [Marc: "be sure there isn't any collision related issues with placing like had it with the
-- chair and the table"]. v3.9.498 judged what already stood there by its real shape, but the piece being placed
-- still by its box - so the same round table put down AFTER the chairs refused again: the chairs stood in the empty
-- corners of the table's box. The second set is full of round, hollow and open pieces where a box is wrong every
-- time (the gazebos, the fountain, the tents, the archway, the campfire).
--
-- THE RULE, the same whichever went down first: two pieces are in each other's way only if EACH one's CORE - its
-- box pulled in by OverlapInset on its level sides, the allowance that lets neighbours sit flush - meets the OTHER
-- one's real shape, AND their real shapes really meet. A chair at the round table's diagonal is clear of its core
-- both ways; a bush under the archway is inside the archway's box, but the bush's core meets no part of the
-- archway; a chair tucked under the table's overhang has the cores crossing, but nothing of the one touches the
-- other; a chair pushed into the table fails all three. Island parts that block are judged the same way.
--
-- CHEAP FIRST: the first two are a box against real shapes (~0.1 ms); the last, mesh against mesh, costs about ten
-- times that and runs only for something both cores already meet. Each query asks about one target and stops at
-- the second part it finds. Tried and measured first: shrinking the piece's copy is wrong (a hollow piece's insides
-- shrink with it - an archway over a bush it cleared was refused); nudging the copy to see if it comes free is
-- right but cost 5-30 ms a check in a crowd.
--
-- The piece's real shape is a copy standing in a WorldModel of its own - in ServerStorage on the server, under
-- ReplicatedStorage on a client (a client's additions never leave it) - so the world never sees it. Measured: the
-- queries need the WorldModel inside the game, and answer at once after the copy moves. One copy per decoration.
local Shapes = {}
local ShapeWorld = nil

-- { Model, Parts } - the copy, and its parts but the surface.
local function GetShape(Id)
	if not (ShapeWorld and ShapeWorld.Parent) then
		ShapeWorld = Instance.new("WorldModel")
		ShapeWorld.Name = "DecorationShapes"
		ShapeWorld.Archivable = false
		ShapeWorld.Parent = RunService:IsServer() and game:GetService("ServerStorage") or ReplicatedStorage
		-- Copies made into a world that went away are made again.
		table.clear(Shapes)
	end
	local Cached = Shapes[Id]
	if Cached then
		return Cached
	end
	local Template = DecorationUtils.GetTemplate(Id)
	if not Template then
		return nil
	end
	local Model = Template:Clone()
	local Parts = {}
	for _, Part in ipairs(Model:GetDescendants()) do
		if Part:IsA("BasePart") and Part.Name ~= SURFACE_NAME then
			table.insert(Parts, Part)
		end
	end
	Model.Parent = ShapeWorld
	Cached = { Model = Model, Parts = Parts }
	Shapes[Id] = Cached
	return Cached
end

-- The first part of a query's answer that is not a surface part.
local function RealHit(Parts)
	for _, Part in ipairs(Parts) do
		if Part.Name ~= SURFACE_NAME then
			return Part
		end
	end
	return nil
end

-- A box's size pulled in by OverlapInset on its two level axes - the axis standing most upright keeps its length -
-- never below a tenth of a stud.
local function CoreOf(At, Size)
	local Inset = DecorationConfig.OverlapInset
	local X, Y, Z = math.abs(At.RightVector.Y), math.abs(At.UpVector.Y), math.abs(At.LookVector.Y)
	local function In(Length)
		return math.max(0.1, Length - Inset * 2)
	end
	return Vector3.new(
		(X >= Y and X >= Z) and Size.X or In(Size.X),
		(Y > X and Y >= Z) and Size.Y or In(Size.Y),
		(Z > X and Z > Y) and Size.Z or In(Size.Z))
end

-- Whether the piece - pivoted to Final, with its core the box CoreCFrame / CoreSize - is in the way of any of
-- Targets (decoration models, island parts) by the rule above, and the part it met. nil when it has no shape to
-- ask with; the caller then keeps the one-sided test (its core against their real shapes).
function ShapeTouches(Id, Final, CoreCFrame, CoreSize, Targets)
	local Shape = GetShape(Id)
	if not Shape then
		return nil
	end
	local Posed = false
	local Params = OverlapParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	-- Two, so a surface part answering first cannot hide a real one.
	Params.MaxParts = 2
	for _, Target in ipairs(Targets) do
		-- 1. The piece's core against the target's real shape.
		Params.FilterDescendantsInstances = { Target }
		QueryPart.Size = CoreSize
		QueryPart.CFrame = CoreCFrame
		local Hit = RealHit(workspace:GetPartsInPart(QueryPart, Params))
		if Hit then
			if not Posed then
				Shape.Model:PivotTo(Final)
				Posed = true
			end
			-- 2. The target's core against the piece's real shape.
			local At, Size
			if Target:IsA("BasePart") then
				At, Size = Target.CFrame, Target.Size
			else
				At, Size = Target:GetBoundingBox()
			end
			QueryPart.Size = CoreOf(At, Size)
			QueryPart.CFrame = At
			Params.FilterDescendantsInstances = { Shape.Model }
			if RealHit(ShapeWorld:GetPartsInPart(QueryPart, Params)) then
				-- 3. The two real shapes, really meeting.
				Params.FilterDescendantsInstances = { Target }
				for _, Part in ipairs(Shape.Parts) do
					if RealHit(workspace:GetPartsInPart(Part, Params)) then
						return true, Hit
					end
				end
			end
		end
	end
	return false
end

-- The top of a placed decoration: its surface part's top face when it has one (a bench's seat, not its
-- backrest), otherwise the top of its box.
function DecorationUtils.TopOf(Model)
	local Surface = SurfacePartOf(Model)
	if Surface then
		return Surface.Position.Y + Surface.Size.Y / 2
	end
	local _, Size = DecorationUtils.GetTemplate(Model:GetAttribute("DecorId"))
	return Model:GetPivot().Position.Y + (Size and Size.Y or 0)
end

local function IsStackable(Model)
	local Entry = Model and DecorationConfig.Items[Model:GetAttribute("DecorId")]
	return Entry ~= nil and Entry.Stackable == true
end

-- What holds other decorations: a piece with a surface part, or - the v3.9.462 rule, for anything Stackable
-- that was never given one - a Stackable piece's own top.
function DecorationUtils.IsSurface(Model)
	return SurfacePartOf(Model) ~= nil or IsStackable(Model)
end

-- What may stand on a surface: anything but a path (it lies on the ground) or a fence post (its panels
-- join posts on the ground).
function DecorationUtils.CanStandOnSurface(Id)
	local Entry = DecorationConfig.Items[Id]
	return Entry ~= nil and not Entry.IsGround and not Entry.Fence
end

-- ON A SURFACE THE GRID IS THE SURFACE'S (v3.9.486) - Timber 2 shifts its grid to the PlaceSurface the same way.
-- The island's grid knows nothing about where a table landed, so a one-cell lamp could only ever sit half a
-- cell off a box's middle and hang over its edge. Here the steps run from the surface's own centre along its
-- own axes, in HALF cells (a tenth of that on Master Builder's fine grid), so a piece can be centred on
-- anything it fits on. Returns island-frame LX, LZ like Snap. A stackable with no surface part keeps the
-- island grid, as before.
function SnapOnBase(Plot, Id, Base, WorldPoint, Rot, Fine)
	local Frame = DecorationUtils.GetIslandFrame(Plot)
	local Surface = SurfacePartOf(Base)
	if not Frame or not Surface then
		return DecorationUtils.Snap(Plot, Id, WorldPoint, Rot, Fine)
	end
	local Step = ((Fine == true and tonumber(DecorationConfig.FineGridSize)) or DecorationConfig.GridSize) / 2
	local Local = Surface.CFrame:PointToObjectSpace(WorldPoint)
	local Snapped = Surface.CFrame * Vector3.new(math.floor(Local.X / Step + 0.5) * Step, 0,
		math.floor(Local.Z / Step + 0.5) * Step)
	local OnIsland = Frame:PointToObjectSpace(Snapped)
	return OnIsland.X, OnIsland.Z
end
DecorationUtils.SnapOnBase = SnapOnBase

local ProbeGround -- defined below; FindSurface needs it

-- Where the cursor's ray lands for this item: the ground UNDER the first thing it hits, or - for an item
-- that can stand on a surface - the top of the first surface it meets (v3.9.486; it was stackables only).
--
-- UNDER WHAT IT HITS, not past it (v3.9.468) [Marc: "i can't place fences inside of the little decor
-- rocks"]. The ray used to pass through anything that wasn't ground and land on the ground BEHIND it, so
-- pointing at a rock, a bush or a tree put the ghost several studs beyond it and you could never aim
-- into one. Now a hit on anything else drops straight down to the ground at that spot - which is what
-- you are pointing at, and what building over it hides.
--
-- THROUGH WHAT CAN'T BE SEEN (v3.9.479) [Marc: "is the mouse for placement kinda inaccurate ... not always it
-- shows the decorations where im holding the mouse at"]. The ray stopped on invisible things too - above all
-- the 20-stud BuyPrompts pillars at every tile edge, also machine hitboxes and DangerZones - and dropped the
-- ghost under THEM: 300 of 528 aims at visible ground across 8 camera angles put it over 2 studs from the
-- cursor. Ignored parts and unseen non-ground parts now let the ray carry on.
function DecorationUtils.FindSurface(Plot, Id, RayOrigin, RayDirection)
	local LandFolder = Plot and Plot:FindFirstChild("Land")
	if not LandFolder then
		return nil
	end
	local DecorFolder = Plot:FindFirstChild(DecorationConfig.PlotFolderName)
	local Stands = DecorationUtils.CanStandOnSurface(Id)

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = DecorFolder and { LandFolder, DecorFolder } or { LandFolder }

	local Unit = RayDirection.Unit
	local Remaining = RayDirection.Magnitude
	local From = RayOrigin
	for _ = 1, 32 do
		local Hit = workspace:Raycast(From, Unit * Remaining, Params)
		if not Hit then
			return nil
		end
		local IsDecor = DecorFolder and Hit.Instance:IsDescendantOf(DecorFolder)
		local Kind = not IsDecor and DecorationUtils.Classify(Hit.Instance, LandFolder) or nil
		local PassThrough = Kind == "Ignore" or (Kind ~= nil and Kind ~= "Ground" and IsUnseen(Hit.Instance))
		if IsDecor then
			local Model = DecorModelOf(Hit.Instance, DecorFolder)
			-- Only the TOP face counts: aiming at the side of a box, or at a bench's backrest, means the ground
			-- at its foot.
			if Stands and Model and DecorationUtils.IsSurface(Model) then
				local Top = DecorationUtils.TopOf(Model)
				if math.abs(Hit.Position.Y - Top) <= 0.3 then
					return { Position = Vector3.new(Hit.Position.X, Top, Hit.Position.Z), Base = Model }
				end
			end
		elseif Kind == "Ground" then
			return { Position = Hit.Position }
		end
		if not PassThrough then
			-- Anything else: the ground straight below the hit. Only if there is some (a canopy hanging out
			-- over the water has none), else the ray carries on.
			local GroundY = ProbeGround(LandFolder, Hit.Position, Hit.Position.Y + 0.1, 80)
			if GroundY then
				return { Position = Vector3.new(Hit.Position.X, GroundY, Hit.Position.Z) }
			end
		end
		local Travelled = (Hit.Position - From).Magnitude + 0.05
		Remaining -= Travelled
		if Remaining <= 0 then
			return nil
		end
		From = Hit.Position + Unit * 0.05
	end
	return nil
end

-- The ground height under one point, or nil when the first ground below is not this island's.
-- Steps THROUGH anything that is not ground (a canopy, a lamp) by restarting the ray just below it.
function ProbeGround(LandFolder, Point, TopY, Depth)
	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = { LandFolder }

	local From = Vector3.new(Point.X, TopY, Point.Z)
	local Remaining = Depth
	for _ = 1, 24 do
		local Hit = workspace:Raycast(From, Vector3.new(0, -Remaining, 0), Params)
		if not Hit then
			return nil
		end
		if DecorationUtils.Classify(Hit.Instance, LandFolder) == "Ground" then
			return Hit.Position.Y
		end
		Remaining -= From.Y - Hit.Position.Y + 0.05
		if Remaining <= 0 then
			return nil
		end
		From = Vector3.new(Point.X, Hit.Position.Y - 0.05, Point.Z)
	end
	return nil
end

-- The five points a piece is probed at - the level check on the ground, the support check on a surface: its
-- centre and its corners, 0.2 in from its box. A piece that stands on less than its box is probed that share of
-- the way out instead (DecorationConfig.Items[Id].ContactScale, v3.9.499): a barrel stands on its bottom hoop, well
-- inside its widest bulge, and its box corners are in the air - so it could never sit fully on another barrel.
local function Footprint(Size, Scale)
	Scale = tonumber(Scale) or 1
	local HalfX = math.max(0.1, (Size.X / 2 - 0.2) * Scale)
	local HalfZ = math.max(0.1, (Size.Z / 2 - 0.2) * Scale)
	return { Vector3.zero, Vector3.new(HalfX, 0, HalfZ), Vector3.new(-HalfX, 0, HalfZ),
		Vector3.new(HalfX, 0, -HalfZ), Vector3.new(-HalfX, 0, -HalfZ) }
end

-- ON A SURFACE (v3.9.486; on a stackable before). Every probe point has to land on a surface at the base's
-- height, so nothing hangs half off the table or box under it - and on a piece with a surface part it has
-- to land ON that part, or a probe that met a bench's backrest or a barrel's rim would count as support
-- (Timber 2's rule: every corner on the PlaceSurface). Nothing is hidden by a piece on a surface, and
-- anything of the island's in the way (a canopy over the table) blocks rather than being cleared.
--
-- CLIP (Master Builder) lets the overlap fail; Clipped (the 4th return) says it did. Support is still needed.
local function ResolveStack(Plot, Id, Centre, Rotation, Size, Base, IgnoreModel, Clip)
	local DecorFolder = Plot:FindFirstChild(DecorationConfig.PlotFolderName)
	local LandFolder = Plot:FindFirstChild("Land")
	if not DecorationUtils.CanStandOnSurface(Id) or not DecorFolder or not Base or Base.Parent ~= DecorFolder
		or Base == IgnoreModel or not DecorationUtils.IsSurface(Base) then
		return false, DecorationUtils.Reasons.NotSupported
	end
	local TopY = DecorationUtils.TopOf(Base)
	local Tolerance = DecorationConfig.StackTolerance

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = { DecorFolder }
	for _, Offset in ipairs(Footprint(Size, DecorationConfig.Items[Id].ContactScale)) do
		local Point = Centre + Rotation:VectorToWorldSpace(Offset)
		local Hit = workspace:Raycast(Vector3.new(Point.X, TopY + 1, Point.Z), Vector3.new(0, -2, 0), Params)
		local Model = Hit and DecorModelOf(Hit.Instance, DecorFolder)
		if not Model or Model == IgnoreModel or not DecorationUtils.IsSurface(Model)
			or math.abs(DecorationUtils.TopOf(Model) - TopY) > Tolerance then
			return false, DecorationUtils.Reasons.NotSupported
		end
		local SurfacePart = SurfacePartOf(Model)
		if SurfacePart and Hit.Instance ~= SurfacePart and math.abs(Hit.Position.Y - TopY) > Tolerance then
			return false, DecorationUtils.Reasons.NotSupported
		end
	end

	local Final = CFrame.new(Centre.X, TopY, Centre.Z) * Rotation
	local Inset = DecorationConfig.OverlapInset
	local Height = math.max(0.1, Size.Y - 0.1)
	local BoxSize = Vector3.new(math.max(0.1, Size.X - Inset * 2), Height, math.max(0.1, Size.Z - Inset * 2))
	local Overlap = OverlapParams.new()
	Overlap.FilterType = Enum.RaycastFilterType.Include
	Overlap.FilterDescendantsInstances = { LandFolder, DecorFolder }
	-- The box starts just above the surface, so what everything stands on is never in it. The piece itself is
	-- not an obstacle on its own top, nor is any surface part; any OTHER decoration reaching up into the box is.
	-- Judged two-sided as on the ground (ShapeTouches, v3.9.499), the piece's shape lifted the same 0.05, so a
	-- neighbour whose top is level with the base's never counts.
	local BoxCFrame = Final * CFrame.new(0, 0.05 + Height / 2, 0)
	local Targets, Listed = {}, {}
	for _, Part in ipairs(workspace:GetPartBoundsInBox(BoxCFrame, BoxSize, Overlap)) do
		if Part:IsDescendantOf(DecorFolder) then
			local Other = DecorModelOf(Part, DecorFolder)
			if Other ~= IgnoreModel and Other ~= Base and not Listed[Other] and Part ~= SurfacePartOf(Other) then
				Listed[Other] = true
				table.insert(Targets, Other)
			end
		else
			local Kind = DecorationUtils.Classify(Part, LandFolder)
			if Kind ~= "Ground" and Kind ~= "Ignore" then
				table.insert(Targets, Part)
			end
		end
	end
	local Blocked = false
	if #Targets > 0 then
		local Touches = ShapeTouches(Id, Final * CFrame.new(0, 0.05, 0), BoxCFrame, BoxSize, Targets)
		if Touches == nil then
			Touches = BoxTouches(BoxCFrame, BoxSize, Targets)
		end
		Blocked = Touches == true
	end
	if Blocked and not Clip then
		return false, DecorationUtils.Reasons.Blocked
	end
	return true, Final, {}, Blocked
end

-- Everything a placement must satisfy. On success returns the world CFrame to pivot the model to and
-- the list of things it would hide.
function DecorationUtils.Resolve(Plot, Id, LX, LZ, Rot, Options)
	Options = Options or {}
	local Entry = DecorationConfig.Items[Id]
	local _, Size = DecorationUtils.GetTemplate(Id)
	if not Entry or not Size then
		return false, DecorationUtils.Reasons.Unknown
	end
	local LandFolder = Plot and Plot:FindFirstChild("Land")
	local Frame = DecorationUtils.GetIslandFrame(Plot)
	if not LandFolder or not Frame then
		return false, DecorationUtils.Reasons.NotYourLand
	end

	local Rotation = Frame.Rotation * RotationOf(Rot)
	local Centre = Frame * Vector3.new(LX, 0, LZ)

	-- TIMBER 2'S HEIGHT LIMIT (v3.9.500): the piece's centre no more than MaxHeight over the island's Origin.
	local MaxHeight = tonumber(DecorationConfig.MaxHeight)
	local function TooHigh(Final)
		return MaxHeight ~= nil and Final.Position.Y + Size.Y / 2 - Frame.Position.Y > MaxHeight
	end

	if Options.Base then
		local Ok, Result, Units, Clipped = ResolveStack(Plot, Id, Centre, Rotation, Size, Options.Base, Options.IgnoreModel,
			Options.Clip == true)
		if Ok and TooHigh(Result) then
			return false, DecorationUtils.Reasons.TooHigh
		end
		return Ok, Result, Units, Clipped
	end

	-- From just above the ground the cursor is on, when we know it; from high over the island otherwise.
	local TopY, Depth
	local HintY = tonumber(Options.HintY)
	if HintY and HintY == HintY then
		TopY = HintY + DecorationConfig.ProbeAbove
		Depth = DecorationConfig.ProbeAbove * 2 + DecorationConfig.MaxSlope + 1
	else
		TopY = Frame.Position.Y + DecorationConfig.ProbeHeight
		Depth = DecorationConfig.ProbeDepth
	end

	local Heights = {}
	for Index, Offset in ipairs(Footprint(Size, Entry.ContactScale)) do
		local Y = ProbeGround(LandFolder, Centre + Rotation:VectorToWorldSpace(Offset), TopY, Depth)
		if not Y then
			return false, DecorationUtils.Reasons.NotYourLand
		end
		Heights[Index] = Y
	end
	if math.max(table.unpack(Heights)) - math.min(table.unpack(Heights)) > DecorationConfig.MaxSlope then
		return false, DecorationUtils.Reasons.TooSteep
	end

	local Final = CFrame.new(Centre.X, Heights[1], Centre.Z) * Rotation
	if TooHigh(Final) then
		return false, DecorationUtils.Reasons.TooHigh
	end
	local Ok, Reason, Units = DecorationUtils.Overlap(Plot, Id, Final, Options.IgnoreModel, false)
	if not Ok then
		-- CLIPPING (v3.9.486, Master Builder): in the way is allowed. What it stands over is still hidden - the
		-- lenient pass is the same one a rejoin uses, and collects exactly that.
		if Options.Clip == true and Reason == DecorationUtils.Reasons.Blocked then
			local _, _, Hidden = DecorationUtils.Overlap(Plot, Id, Final, Options.IgnoreModel, true)
			return true, Final, Hidden or {}, true
		end
		return false, Reason, Units
	end
	return true, Final, Units, false
end

-- Clearables in a footprint grown by DecorationConfig.ClearMargin on every side (see Overlap).
function AddClearUnits(LandFolder, BoxCFrame, Footprint, Units, Seen)
	local Margin = tonumber(DecorationConfig.ClearMargin) or 0
	if Margin <= 0 then
		return
	end
	local Params = OverlapParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = { LandFolder }
	local Grown = Vector3.new(Footprint.X + Margin * 2, Footprint.Y, Footprint.Z + Margin * 2)
	for _, Part in ipairs(workspace:GetPartBoundsInBox(BoxCFrame, Grown, Params)) do
		local Kind, Unit = DecorationUtils.Classify(Part, LandFolder)
		if Kind == "Clear" and not Seen[Unit] then
			Seen[Unit] = true
			table.insert(Units, Unit)
		end
	end
end

-- THE OVERLAP at a known spot: whether anything blocks it, and what it would hide. A ground piece is
-- given a box at least a stud tall so it still catches the grass it is laid over.
--
-- LENIENT skips every block and the other decorations, and only collects what to hide. That is the
-- rejoin path: a placement was judged when it was made, and the island being rebuilt from its
-- templates must not make a decoration someone already owns refuse to come back.
function DecorationUtils.Overlap(Plot, Id, Final, IgnoreModel, Lenient)
	local Entry = DecorationConfig.Items[Id]
	local _, Size = DecorationUtils.GetTemplate(Id)
	local LandFolder = Plot and Plot:FindFirstChild("Land")
	if not Entry or not Size or not LandFolder then
		return false, DecorationUtils.Reasons.Unknown
	end

	local Inset = DecorationConfig.OverlapInset
	local IsGround = Entry.IsGround == true
	local Height = math.max(Size.Y, IsGround and 1 or 0.1)
	local BoxSize = Vector3.new(math.max(0.1, Size.X - Inset * 2), Height, math.max(0.1, Size.Z - Inset * 2))
	local BoxCFrame = Final * CFrame.new(0, Height / 2, 0)

	local DecorFolder = not Lenient and Plot:FindFirstChild(DecorationConfig.PlotFolderName) or nil
	local Params = OverlapParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = DecorFolder and { LandFolder, DecorFolder } or { LandFolder }

	local Units = {}
	local Seen = {}
	-- What might be in the way - other decorations (their models) and the island's blocking parts - judged after the
	-- loop, two-sided for a standing piece (ShapeTouches, v3.9.499; island parts by their own box until then). A path
	-- keeps the one-sided test: a path IS its box, here a stud tall to catch the grass it is laid over.
	local Targets, Listed = {}, {}
	for _, Part in ipairs(workspace:GetPartBoundsInBox(BoxCFrame, BoxSize, Params)) do
		if DecorFolder and Part:IsDescendantOf(DecorFolder) then
			local Other = DecorModelOf(Part, DecorFolder)
			-- A path under a bench is fine; two benches, or two paths, are not - if their real shapes meet.
			if Other ~= IgnoreModel and not Listed[Other] and (Other:GetAttribute("DecorGround") == true) == IsGround then
				Listed[Other] = true
				table.insert(Targets, Other)
			end
		else
			local Kind, Unit = DecorationUtils.Classify(Part, LandFolder)
			if Kind == "Block" then
				if not Lenient then
					table.insert(Targets, Part)
				end
			elseif Kind == "Clear" and not Seen[Unit] then
				Seen[Unit] = true
				table.insert(Units, Unit)
			end
		end
	end

	if #Targets > 0 then
		local Touches, Hit = nil, nil
		if not IsGround then
			Touches, Hit = ShapeTouches(Id, Final, BoxCFrame, BoxSize, Targets)
		end
		if Touches == nil then
			Touches, Hit = BoxTouches(BoxCFrame, BoxSize, Targets)
		end
		if Touches then
			return false, DecorationUtils.Reasons.Blocked, Hit
		end
	end

	-- CLEARING REACHES FURTHER THAN BLOCKING (v3.9.495) [Marc: "hitbox for some of these items should be a bit
	-- bigger ... this is clipping the tree should get deleted"]. The box above is the footprint SHRUNK by
	-- OverlapInset so neighbours sit flush - for a 0.81-thick garland that is a 0.11 hairline, and a tree whose
	-- canopy the string ran through stayed standing (measured: canopy reaching 3.9 studs, line at 3.8, kept).
	-- What to HIDE is taken from the footprint GROWN by ClearMargin instead, so anything a piece visibly
	-- touches goes. Only clearables are read from this box - it never blocks anything.
	AddClearUnits(LandFolder, BoxCFrame, Vector3.new(Size.X, Height, Size.Z), Units, Seen)

	return true, nil, Units
end

-- TIMBER 2'S FENCE RULE. The posts of the same fence near Position: Good ones are a fence length away
-- (within FenceTolerance) and level enough to join; the rest are within FenceBeamRange of it, for the
-- ghost's red beams. Horizontal distance, so a post on a gentle slope still joins.
function DecorationUtils.FenceLinks(Folder, Id, Position, IgnoreModel)
	local Entry = DecorationConfig.Items[Id]
	local Links = {}
	if not Folder or not Entry or not Entry.Fence then
		return Links
	end
	for _, Other in ipairs(Folder:GetChildren()) do
		if Other ~= IgnoreModel and Other:GetAttribute("DecorId") == Id then
			local OtherPosition = Other:GetPivot().Position
			local Flat = Vector3.new(OtherPosition.X - Position.X, 0, OtherPosition.Z - Position.Z).Magnitude
			local Off = math.abs(Flat - Entry.Fence.Length)
			local Rise = math.abs(OtherPosition.Y - Position.Y)
			if Flat > 0.1 and Off <= DecorationConfig.FenceBeamRange and Rise <= DecorationConfig.FenceMaxRise then
				table.insert(Links, { Model = Other, Good = Off <= DecorationConfig.FenceTolerance })
			end
		end
	end
	return Links
end

-- THE FENCE MAGNET (v3.9.464) [Marc: "fences are weird to place like how do they connect"]. Guessing a
-- spot one fence length from the last post was the whole difficulty. When the cursor is roughly a fence
-- length from a post of the same fence, the next post is pulled to EXACTLY one length from it, in the
-- nearest of eight directions in the island's frame (so runs are straight or a clean 45), then put on
-- the grid. Grid rounding moves it under a stud, inside FenceTolerance, so it always joins.
--
-- Prefer (the post placed last) wins when it is in range, so clicking along keeps extending the same
-- run; otherwise the NEAREST post - the end you are aiming beside is the one you mean to extend (picking
-- by "distance closest to a fence length" joined a post further down the run instead). A cursor right next to a post (under
-- MagnetMin lengths) is left free, to start a separate fence beside an existing one.
function DecorationUtils.FenceMagnet(Plot, Id, CursorPoint, Prefer)
	local Entry = DecorationConfig.Items[Id]
	local Folder = Plot and Plot:FindFirstChild(DecorationConfig.PlotFolderName)
	local Frame = DecorationUtils.GetIslandFrame(Plot)
	if not Entry or not Entry.Fence or not Folder or not Frame then
		return nil
	end
	local Length = Entry.Fence.Length
	local Min = Length * (DecorationConfig.FenceMagnetMin or 0.5)
	local Max = Length * (DecorationConfig.FenceMagnetMax or 1.6)

	local Best, BestOff = nil, math.huge
	for _, Post in ipairs(Folder:GetChildren()) do
		if Post:GetAttribute("DecorId") == Id then
			local Position = Post:GetPivot().Position
			local Flat = Vector3.new(CursorPoint.X - Position.X, 0, CursorPoint.Z - Position.Z).Magnitude
			if Flat >= Min and Flat <= Max then
				local Off = Post == Prefer and -1 or Flat
				if Off < BestOff then
					Best, BestOff = Post, Off
				end
			end
		end
	end
	if not Best then
		return nil
	end

	local From = Frame:PointToObjectSpace(Best:GetPivot().Position)
	local To = Frame:PointToObjectSpace(CursorPoint)
	local Angle = math.atan2(To.Z - From.Z, To.X - From.X)
	Angle = math.floor(Angle / (math.pi / 4) + 0.5) * (math.pi / 4)
	local Target = From + Vector3.new(math.cos(Angle), 0, math.sin(Angle)) * Length
	-- AT THE ANCHOR POST'S HEIGHT, not the cursor's (v3.9.469): posts only join within FenceMaxRise anyway,
	-- and the cursor's ground can be a different terrace from a spot eight studs away - its height sent the
	-- level probe into the hill or off the edge, and the post was refused for "not your land".
	return Frame * Vector3.new(Target.X, From.Y, Target.Z)
end

-- WHETHER A SEGMENT MAY BE BUILT THERE, and what it would hide. Shared so the ghost's panel preview and
-- the server's build are the same test - the preview promised panels the server then refused (v3.9.464).
--
-- Blocked by: island things that block placement (machines), and STANDING decorations of anything other
-- than this same fence. The same fence never blocks itself - a picket rail is 9.73 long on posts 7.875
-- apart, so every panel's rail reaches past its posts into the next panel, and counting that as "in the
-- way" stopped runs joining after the first panel. Shortened by a stud so the posts' own ground at either
-- end does not decide it either.
function DecorationUtils.SegmentCheck(Plot, Id, SegmentCFrame, PostA, PostB)
	local Template = DecorationUtils.GetSegmentTemplate(Id)
	local LandFolder = Plot and Plot:FindFirstChild("Land")
	local Folder = Plot and Plot:FindFirstChild(DecorationConfig.PlotFolderName)
	if not Template or not LandFolder then
		return false, {}
	end
	local LocalBox, Size = Template:GetBoundingBox()
	-- The template sits at the origin, so its box offset carries straight over to the placed segment.
	local BoxCFrame = SegmentCFrame * (Template:GetPivot():Inverse() * LocalBox)
	local BoxSize = Vector3.new(math.max(0.1, Size.X - 1), Size.Y, Size.Z)

	local Params = OverlapParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = Folder and { LandFolder, Folder } or { LandFolder }
	local Units, Seen = {}, {}
	-- Candidates by their boxes, then the panel's box against their REAL shapes (v3.9.499): a round table beside the
	-- fence line no longer stops a panel with the empty corner of its box. A panel is a box itself.
	local Targets, Listed = {}, {}
	for _, Part in ipairs(workspace:GetPartBoundsInBox(BoxCFrame, BoxSize, Params)) do
		if Folder and Part:IsDescendantOf(Folder) then
			local Other = DecorModelOf(Part, Folder)
			if Other ~= PostA and Other ~= PostB and not Listed[Other] and Other:GetAttribute("DecorId") ~= Id
				and Other:GetAttribute("DecorGround") ~= true then
				Listed[Other] = true
				table.insert(Targets, Other)
			end
		else
			local Kind, Unit = DecorationUtils.Classify(Part, LandFolder)
			if Kind == "Block" then
				table.insert(Targets, Part)
			elseif Kind == "Clear" and not Seen[Unit] then
				Seen[Unit] = true
				table.insert(Units, Unit)
			end
		end
	end
	if #Targets > 0 and BoxTouches(BoxCFrame, BoxSize, Targets) then
		return false, {}
	end
	-- A panel clears what it visibly touches too (v3.9.495, see Overlap).
	AddClearUnits(LandFolder, BoxCFrame, Size, Units, Seen)
	return true, Units
end

-- FIT A SEGMENT TO ITS GAP (v3.9.468) [Marc: "the end part of it sticks out when you try to make a loop"].
-- A segment was authored for exactly one fence length, but the grid puts posts a little nearer or further
-- (7.5 or 8.75 for a 7.875 picket), and the picket rail is 9.73 long - a stud past each post - which at a
-- corner or where a loop closes stuck out beyond the post. Now, on a FRESH clone still at the origin:
--   every part's position along the run is scaled to the real gap, so the pickets spread evenly;
--   a part spanning the run (rail, lattice panel, brick wall) is scaled the same, but never longer than
--   the gap plus EndInset each side - so a rail ends just inside the posts and never pokes out.
local END_INSET = 0.15
function DecorationUtils.FitSegment(Segment, Id, Distance)
	local Entry = DecorationConfig.Items[Id]
	local Length = Entry and Entry.Fence and Entry.Fence.Length
	if not Length or not Distance or Distance <= 0 then
		return
	end
	local Scale = Distance / Length
	local Pivot = Segment:GetPivot()
	for _, Part in ipairs(Segment:GetDescendants()) do
		if Part:IsA("BasePart") then
			local Local = Pivot:ToObjectSpace(Part.CFrame)
			if math.abs(Local.RightVector.X) > 0.9 and Part.Size.X >= Length * 0.7 then
				local Width = math.min(Part.Size.X * Scale, Distance + END_INSET * 2)
				Part.Size = Vector3.new(Width, Part.Size.Y, Part.Size.Z)
			end
			Part.CFrame = Pivot * (CFrame.new(Local.X * Scale, Local.Y, Local.Z) * Local.Rotation)
		end
	end
end

-- Half way between two post bases, length along local X from A to B, standing on the LOWER base so it
-- never floats.
function DecorationUtils.SegmentCFrame(BaseA, BaseB)
	local Y = math.min(BaseA.Y, BaseB.Y)
	local Mid = Vector3.new((BaseA.X + BaseB.X) / 2, Y, (BaseA.Z + BaseB.Z) / 2)
	local Along = Vector3.new(BaseB.X - BaseA.X, 0, BaseB.Z - BaseA.Z).Unit
	return CFrame.fromMatrix(Mid, Along, Vector3.yAxis)
end

return DecorationUtils
