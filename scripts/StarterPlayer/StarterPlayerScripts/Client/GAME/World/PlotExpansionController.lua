-- PlotExpansionController.luau
-- Client side of the plot expansion system, ported from Timber 2's Expanding module.
-- Tracks which chunk the local player stands on, fades buy pads toward locked in-bounds
-- neighbors with material price billboards, fires the BuyPlot remote on pad touch, and
-- plays the rise tween when a freshly bought plot spawns (Land models tagged "JustBought").
--
-- WORLD CONTRACT:
--   workspace.GAME.Plots.<LocalPlayerName> built by Server.GAME.World.PlotService.
--   Plot land models need a PrimaryPart (the Land part) for positioning and the rise tween.
--   BuyPrompts template (Assets.GAME.BuyPrompts) holds pads named +X/-X/+Y/-Y, each with a
--   Visual part containing a Decal and BillboardGui.CanvasGroup holding:
--     Price (TextLabel + UIGradient)  - used only for the FREE case
--     Costs (Frame)                  - one CostRowTemplate clone per material
--     CostRowTemplate { Amount, Icon } - amount text beside the material's catalog icon
--   The pad ring takes its POSITION from the tile and its ROTATION from the island Origin, so pads
--   stay grid-aligned regardless of the yaw an individual tile was authored at (see SetupBuyPrompts).
--   Each pad independently raycasts straight down onto the plot surface at setup, so uneven/sloped
--   tiles keep every pad flush with the ground beneath it (see PlacePadOnSurface).
--
-- API:
--   PlotExpansionController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local ContentProvider = game:GetService("ContentProvider")
local Debris = game:GetService("Debris")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local InventoryClient = require(RivetClient:WaitForChild("Inventory"):WaitForChild("InventoryClient"))
local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local BannerQueue = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("BannerQueue"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local PlotExpansionConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlotExpansionConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local FireworkEffect = require(script.Parent.Parent:WaitForChild("Effects"):WaitForChild("FireworkEffect"))
local DepositFlyEffect = require(script.Parent.Parent:WaitForChild("Effects"):WaitForChild("DepositFlyEffect"))
local PlayerDataClient = require(RivetClient:WaitForChild("Data"):WaitForChild("PlayerDataClient"))

local function ResolveSharedGameFolder()
	for _ = 1, 50 do
		for _, Child in ipairs(Shared:GetChildren()) do
			if Child.Name == "GAME" and Child:FindFirstChild("World") then
				return Child
			end
		end
		task.wait(0.1)
	end

	return Shared:WaitForChild("GAME")
end

local PlotExpansionUtils = require(ResolveSharedGameFolder():WaitForChild("World"):WaitForChild("PlotExpansionUtils"))
local BiomeUtils = require(ResolveSharedGameFolder():WaitForChild("World"):WaitForChild("BiomeUtils"))
local PlotLevelUtils = require(ResolveSharedGameFolder():WaitForChild("World"):WaitForChild("PlotLevelUtils"))
local BiomeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("BiomeConfig"))
local PlotGuideConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlotGuideConfig"))
local MegaTreeUtils = require(ResolveSharedGameFolder():WaitForChild("World"):WaitForChild("MegaTreeUtils"))
local ResourceNodeUtils = require(ResolveSharedGameFolder():WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))
local PlotGuideController = require(script.Parent:WaitForChild("PlotGuideController"))

local PlotExpansionController = {}

local IsStarted = false

local LocalPlayer = Players.LocalPlayer
local PlotSize = PlotExpansionConfig.PlotSize

local Plot = nil
local Origin = nil
local LandFolder = nil
local BuyPlotRemote = nil
local DepositRemote = nil
-- Pads currently being fed, so a standing player deposits on a repeating tick rather than once per
-- Touched event. Touched fires erratically for a character stood still, which is why the fill is
-- driven from here instead of from the touch itself.
local Depositing = {}
-- The pad the player is CURRENTLY feeding, keyed by target coord. A coord can be offered by up to
-- four pads at once - one on each owned tile beside it - and they all feed the same shared deposit.
-- Without this the reply handler had to guess which pad to animate and always picked the first one it
-- found, so icons flew to a pad on the far side of the plot.
local FeedingPad = {}
-- Units delivered during the CURRENT continuous feed, per pad. Drives the ramp. Counted from what the
-- server confirms it took, not from ticks elapsed, so standing on a pad with an empty inventory never
-- winds the speed up - the ramp should reward a big deposit, not just standing there.
local FeedDelivered = {}

local CurrentX = nil
local CurrentY = nil
local OnPlot = true
local Debounces = {}
local UnlockBannerToken = 0

-- Coords whose rise tween has already played this session, keyed by tile name. StreamingEnabled means
-- a tile can stream out and back in, which re-fires ChildAdded - and the server's JustBought attribute
-- is never cleared, so without this the tile would re-rise and re-announce every time the player
-- walked back to it.
local AnimatedPlots = {}

-- Grey/green price gradients ported from Timber 2.
local GreySequence = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(103, 103, 103)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 255, 255)),
})
local GreenSequence = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(10, 202, 0)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(157, 255, 0)),
})

local function GetCharacter()
	return LocalPlayer.Character
end

-- Cloned onto the character rather than played on the SFX template, matching every other sound in the
-- game. Playing the template directly meant a second purchase restarted the clip mid-play instead of
-- letting the first one finish, so quick back-to-back expansions cut each other off.
local function PlayExpandSound()
	local SoundName = PlotExpansionConfig.ExpandSoundName
	if not SoundName or SoundName == "" then
		return
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(SoundName, true)
	local Character = GetCharacter()
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Template or not Template:IsA("Sound") or not Root then
		return
	end

	local Sound = Template:Clone()
	Sound.Parent = Root
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
	Sound:Play()
end

local function CanAfford(Cost)
	if PlotExpansionConfig.FreePlotUnlocks == true then
		return true
	end

	for MaterialName, Amount in pairs(Cost) do
		if InventoryClient.GetAmount(MaterialName) < Amount then
			return false
		end
	end
	return true
end

local function ResolvePrimaryPart(Model)
	if Model.PrimaryPart then
		return Model.PrimaryPart
	end

	local LandPart = Model:FindFirstChild("Land", true)
	if LandPart and LandPart:IsA("BasePart") then
		Model.PrimaryPart = LandPart
		return LandPart
	end

	local FallbackPart = Model:FindFirstChildWhichIsA("BasePart", true)
	if FallbackPart then
		Model.PrimaryPart = FallbackPart
	end

	return FallbackPart
end

local function GetHorizontalRotation(CFrameValue)
	local FlatLookVector = Vector3.new(CFrameValue.LookVector.X, 0, CFrameValue.LookVector.Z)
	if FlatLookVector.Magnitude < 0.001 then
		return CFrame.new()
	end

	return CFrame.lookAt(Vector3.zero, FlatLookVector.Unit)
end

local function MovePartTree(Part, TargetCFrame)
	local Delta = TargetCFrame * Part.CFrame:Inverse()

	for _, Descendant in ipairs(Part:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.CFrame = Delta * Descendant.CFrame
		end
	end

	Part.CFrame = TargetCFrame
end

local function GetPadVisualOffset(Pad)
	local Visual = Pad:FindFirstChild("Visual")
	if Visual and Visual:IsA("BasePart") then
		return Pad.CFrame:PointToObjectSpace(Visual.Position).Y
	end

	return -(Pad.Size.Y / 2)
end

-- The tile's land slab: the reference for BOTH where the pad ring sits and how high a pad may be
-- placed. Prefers the part actually named "Land" (87 of 88 authored tiles have one) and falls back to
-- the largest part by volume, which is what resolves "-4,6" - its slab is a correctly-sized 30x101x30
-- block that was simply never renamed from Meshes/TerrainTesting4_Plane.006.
--
-- One helper, one answer. The version this replaced anchored the ring on PrimaryPart while separately
-- deriving its height cutoff from the largest part by volume, so on the six tiles where those are
-- different parts the two halves of placement disagreed about where the tile even was.
local function ResolveLandSlab(Land)
	local Named = Land:FindFirstChild("Land", true)
	if Named and Named:IsA("BasePart") then
		return Named
	end

	local Best, BestVolume = nil, 0
	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			local Volume = Descendant.Size.X * Descendant.Size.Y * Descendant.Size.Z
			if Volume > BestVolume then
				BestVolume, Best = Volume, Descendant
			end
		end
	end

	return Best
end

-- How far the slab reaches from its own centre along a given world direction.
--
-- Projected onto the axis rather than read straight off Slab.Size, because THE SLAB IS NOT ALIGNED
-- WITH THE PAD RING. The ring takes its rotation from the island Origin while tiles are authored at
-- their own yaw, and on a square 30x30 slab the difference is invisible - which is exactly why mixing
-- the two survived testing. Tile "-3,3" has a 30x20 slab authored 90 degrees to the ring, so reading
-- Size.X for the ring's right axis claimed 15 studs where the land actually stops at 10, and its +X
-- pad was placed two studs past the shoreline, hanging over open water.
local function SlabExtentAlong(Slab, Axis)
	local Frame, Size = Slab.CFrame, Slab.Size
	return math.abs(Frame.RightVector:Dot(Axis)) * (Size.X / 2)
		+ math.abs(Frame.UpVector:Dot(Axis)) * (Size.Y / 2)
		+ math.abs(Frame.LookVector:Dot(Axis)) * (Size.Z / 2)
end

-- Is this part a resource node, or inside one?
--
-- Kept SEPARATE from IsIgnoredPart even though both walk the same ancestry, because they answer two
-- different questions and only one of them existed. IsIgnoredPart asks "should this count as ground",
-- and answering no is what stops a pad riding up on top of an ore. That is a HEIGHT answer. It never
-- asked whether there was ROOM for the pad, so the pad kept the tile-edge midpoint the code gave it
-- and the ore simply grew up through it.
--
-- ASKED OF ResourceNodeUtils, NOT MATCHED AGAINST A TAG NAME - the same call PlaceableService.IsClear
-- makes, so the pad and the drill agree about what counts as a node. Its comment records why: nodes
-- are tagged PER TYPE, so hand-matching a tag is how a check ends up silently never blocking anything.
-- IsIgnoredPart above still matches the prefix by hand; left alone here, but it is the same trap.
local function IsResourceNodePart(Part, Land)
	local Ancestor = Part

	while Ancestor and Ancestor ~= Land do
		if ResourceNodeUtils.GetNodeNameFromInstance(Ancestor) then
			return true
		end

		Ancestor = Ancestor.Parent
	end

	return false
end

local function IsIgnoredPart(Part, Land)
	local IgnoreNames = PlotExpansionConfig.BuyPromptIgnoreNames or {}
	local Ancestor = Part

	while Ancestor and Ancestor ~= Land do
		if table.find(IgnoreNames, Ancestor.Name) then
			return true
		end

		for _, Tag in ipairs(CollectionService:GetTags(Ancestor)) do
			if Tag:sub(1, 13) == "ResourceNode_" then
				return true
			end
		end

		Ancestor = Ancestor.Parent
	end

	return false
end

-- Finds the surface a player standing on this pad would actually be standing on, or nil.
--
-- SAMPLES THE WHOLE FOOTPRINT, not one point. The visible ground on these tiles is a mesh sitting about
-- a stud above the Land slab, and where it does not quite reach a pad's centre a single ray drops
-- straight through to the slab and the pad renders UNDER the lip. Nine rays across the pad's own
-- footprint find the lip; taking the HIGHEST agreeing hit is what puts the pad on top of it.
--
-- RespectCanCollide is the other half, and it is the one that matters most: every grass and foliage
-- part on the island is already non-collidable, and this ray was the only thing still treating them as
-- ground. Same root cause as the v1.8.7 player-spawn and worker-spawn fixes.
local function FindPadSurfaceY(Pad, Land, SlabTop, Centre)
	-- Defaults to where the pad already is. Passed explicitly by the slide search below, which has to
	-- ask what the ground looks like at a spot the pad has not been moved to yet.
	Centre = Centre or Pad.Position

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = { Land }
	Params.IgnoreWater = true
	Params.RespectCanCollide = true

	local Height = PlotExpansionConfig.BuyPromptRaycastHeight or 500
	local Ceiling = SlabTop + (PlotExpansionConfig.BuyPromptWalkableCeiling or 14)
	local Grid = math.max(1, math.floor(tonumber(PlotExpansionConfig.BuyPromptFootprintSamples) or 3))
	local Half = Vector3.new(Pad.Size.X, 0, Pad.Size.Z) * 0.5

	local Hits = {}
	local CentreHit = false
	-- The middle sample's normal, kept apart from the rest: it is the reference every other sample's
	-- tilt is judged against below.
	local CentreNormal = nil
	for Row = 1, Grid do
		for Column = 1, Grid do
			-- Spread across the footprint, inclusive of its corners when Grid > 1.
			local U = Grid == 1 and 0 or ((Row - 1) / (Grid - 1)) * 2 - 1
			local V = Grid == 1 and 0 or ((Column - 1) / (Grid - 1)) * 2 - 1
			local Point = Centre + (Pad.CFrame.RightVector * (U * Half.X))
				+ (Pad.CFrame.LookVector * (V * Half.Z))

			-- Cast FROM the ceiling, not from high above and filtered afterwards. A roof or a canopy
			-- above the start point is then never hit at all, so what is underneath it still gets found -
			-- filtering after the fact threw the whole sample away instead, which left every pad on the
			-- MegaTree tile falling back to the bare slab, a stud under its own terrain.
			-- The ceiling itself is not a judgement call: rise above the slab is bimodal across the
			-- island with an empty band between 3 and 8 studs.
			local Result = workspace:Raycast(
				Vector3.new(Point.X, Ceiling, Point.Z),
				Vector3.new(0, -(Height + (Ceiling - SlabTop)), 0),
				Params
			)

			if Result and not IsIgnoredPart(Result.Instance, Land) then
				-- THE NORMAL RIDES ALONG WITH THE HEIGHT. It is what lets a pad lie flat ON a ramp rather
				-- than level with the world, and it is free here - the rays were already being cast.
				local IsCentre = math.abs(U) < 0.001 and math.abs(V) < 0.001
				table.insert(Hits, { Y = Result.Position.Y, Normal = Result.Normal })
				if IsCentre then
					CentreHit = true
					CentreNormal = Result.Normal
				end
			end
		end
	end

	-- THE PAD'S OWN MIDDLE HAS TO BE OVER SOMETHING. Without this a pad half-on a surface still
	-- qualifies, because enough of its outer samples catch the edge - which is how both pads on the
	-- merchant tile "0,-1" came to sit at dock height with their centres hanging over open sea. The
	-- cluster test decides whether a surface is broad enough to stand on; this decides whether the pad
	-- is actually ON it. It does not cost the terrain-lip case anything: there the centre still hits,
	-- just lower than the mesh around it, and the median puts the pad on the lip regardless.
	if #Hits == 0 or not CentreHit then
		return nil
	end

	table.sort(Hits, function(A, B)
		return A.Y > B.Y
	end)

	-- CONTINUITY. Walking down from the highest hit, the first height enough samples agree on is a
	-- surface broad enough to stand on. A 14-stud plateau clears this easily; the 3-stud palm trunk on
	-- "-3,1" cannot cover a 4-stud pad and is rejected, with no name list involved.
	local Needed = math.clamp(
		math.floor(tonumber(PlotExpansionConfig.BuyPromptMinFootprintSamples) or 6),
		1,
		#Hits
	)
	local Agree = tonumber(PlotExpansionConfig.BuyPromptSurfaceAgree) or 2

	-- WIDENED ON A SLOPE, because the tolerance above is a HEIGHT one and a ramp is not level by
	-- definition. A 4 stud pad on a 25 degree ramp reads nearly two studs of drop from its uphill corner
	-- to its downhill one - at or past the flat-ground tolerance - so the samples never cluster, the
	-- surface is rejected as too broken to stand on, and the pad falls back to the bare slab lying flat.
	-- That is why pads on ramps keep the world's rotation instead of the ramp's.
	--
	-- The extra room is exactly the drop the footprint SHOULD have at the measured tilt, so flat ground
	-- is unchanged: tilt zero adds zero, and the old behaviour is preserved to the stud.
	if CentreNormal then
		local Tilt = math.acos(math.clamp(CentreNormal.Unit:Dot(Vector3.yAxis), -1, 1))
		local Span = math.max(Pad.Size.X, Pad.Size.Z)
		Agree += Span * math.tan(math.min(Tilt, math.rad(60)))
	end

	-- HOW FAR A SAMPLE'S TILT MAY DIFFER FROM THE MIDDLE ONE'S AND STILL COUNT. See the rejection below.
	local Cos = math.cos(math.rad(tonumber(PlotExpansionConfig.BuyPromptNormalAgreeDegrees) or 180))

	for Index = 1, #Hits do
		local Cluster = {}
		local NormalSum = Vector3.zero
		for _, Hit in ipairs(Hits) do
			if math.abs(Hit.Y - Hits[Index].Y) <= Agree then
				table.insert(Cluster, Hit.Y)

				-- OUTLIERS ARE DROPPED, JUDGED AGAINST THE PAD'S OWN MIDDLE, and this is not tidiness -
				-- averaging all nine tilted pads that were standing on perfectly flat ground. Measured:
				-- the +X pad on tile "0,5" read normals of 0 0 0 0 0 0 0 0 70, eight flat samples and one
				-- corner ray catching a wall, and the mean of those leans the pad by 10 degrees.
				--
				-- The HEIGHT cluster cannot catch this on its own: a wall face beside the pad is within two
				-- studs of the ground beside it, so it passes the height test while pointing sideways.
				if not CentreNormal or Hit.Normal:Dot(CentreNormal) >= Cos then
					NormalSum += Hit.Normal
				end
			end
		end

		if #Cluster >= Needed then
			-- The MEDIAN of the cluster, not its top. The cluster's job is to decide WHETHER this is a
			-- real surface; where the pad actually sits should be the typical height under it. Taking
			-- the top perched pads up to 2 studs in the air on every sloped plateau edge, and taking
			-- the bottom would sink them back under the terrain lip that broke single-ray placement in
			-- the first place. The median is the only one of the three that survives both.
			table.sort(Cluster)
			-- Averaged over THE SAME CLUSTER that decided the height, so the tilt describes the surface the
			-- pad was judged to be standing on rather than whatever one stray ray off its edge caught.
			local Normal = (NormalSum.Magnitude > 0.001) and NormalSum.Unit
				or (CentreNormal or Vector3.yAxis)
			return Cluster[math.ceil(#Cluster / 2)], Normal
		end
	end

	return nil
end

-- The pad's rotation, tilted so it lies ON the surface rather than level with the world.
--
-- ITS FACING IS PRESERVED, and that is the whole shape of this. Each pad's yaw is meaningful - it points
-- out along the edge it marks - so only the UP axis moves. On flat ground the normal IS world up and
-- this returns the rotation untouched, which is why every pad that was already correct does not move.
--
-- STEEP HITS ARE REFUSED RATHER THAN OBEYED. A ray that catches the vertical FACE of a terrace reports a
-- sideways normal, and obeying it would stand the pad on its edge. Past the cap the pad stays flat and
-- at worst sits at a slightly wrong height - the recoverable failure of the two, same reasoning as the
-- "always place it somewhere sane" rule in PlacePadOnSurface.
--
-- LIFTED ABOVE THE FOOTPRINT CHECKS IN v3.9.32, otherwise unchanged: WorstSurfaceStep below has to know
-- which way up the pad would end up before it can ask what is standing through it, and a Lua local
-- referenced above its own declaration reads as a global, which is nil.
local function AlignToSurface(Rotation, Normal)
	if PlotExpansionConfig.BuyPromptAlignToSlope == false or typeof(Normal) ~= "Vector3" then
		return Rotation
	end
	if Normal.Magnitude < 0.001 then
		return Rotation
	end

	local Up = Normal.Unit
	local Tilt = math.deg(math.acos(math.clamp(Up:Dot(Vector3.yAxis), -1, 1)))
	local Cap = tonumber(PlotExpansionConfig.BuyPromptMaxTiltDegrees) or 0
	-- Under a degree is flat ground measured imprecisely. Rotating for that buys nothing and risks a pad
	-- that shivers between two nearly-equal answers as the samples move.
	if Tilt < 1 or Tilt > Cap then
		return Rotation
	end

	-- The existing facing, flattened into the slope's plane. Perpendicular to Up by construction, so
	-- lookAt reproduces the tilt exactly rather than approximating it.
	local Look = Rotation.LookVector
	local Flat = Look - Up * Look:Dot(Up)
	if Flat.Magnitude < 0.001 then
		Flat = Rotation.RightVector - Up * Rotation.RightVector:Dot(Up)
	end
	if Flat.Magnitude < 0.001 then
		return Rotation
	end

	return CFrame.lookAt(Vector3.zero, Flat.Unit, Up)
end

-- How far the ground strays from the plate this pad would lie on here, at its worst point.
--
-- THE THIRD TIME THE SAME TRAP HAS BEEN WALKED INTO, and it is worth naming: FindPadSurfaceY answers
-- WHERE THE SURFACE IS, and twice now that has been mistaken for WHETHER THE PAD FITS ON IT. The ore
-- case is written up on FootprintHitsNode; this is the terrace RAMPS. Beside a ramp, six of the nine
-- footprint samples land on the low ground and three on the ramp, so the height search answers "the
-- low ground" - correct as a surface - and the pad is laid flat on it with the ramp standing ELEVEN
-- studs up through a third of its own plate. That is the clipping Marc reported.
--
-- MEASURED THROUGH THE TILTED PLATE, NOT AGAINST WORLD UP, and that is what makes it safe to run on
-- every pad: a pad correctly lying ON a ramp reads zero here, because the rays are compared against
-- the very plane AlignToSurface is about to give it. Only ground the pad is NOT on can register.
--
-- SYMMETRIC, because sliding away from one failure lands on the other. Requiring only "nothing above
-- the plate" was measured first and it moves a ramp-side pad one stud sideways, at which point six
-- samples catch the ramp instead, the pad flips onto it, and it now OVERHANGS the drop by the same
-- eleven studs. An absolute difference refuses both, so the slide keeps going until the plate
-- genuinely lies on the ground under it.
local function WorstSurfaceStep(Pad, Land, SlabTop, Centre)
	local SurfaceY, Normal = FindPadSurfaceY(Pad, Land, SlabTop, Centre)
	if not SurfaceY then
		return nil
	end

	local Plate = CFrame.new(Vector3.new(Centre.X, SurfaceY, Centre.Z))
		* AlignToSurface(Pad.CFrame - Pad.Position, Normal)

	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = { Land }
	Params.IgnoreWater = true
	Params.RespectCanCollide = true

	-- The same rays, the same ceiling and the same ignore rule the height search uses, so the two can
	-- never disagree about what counts as ground beneath a pad.
	local Height = PlotExpansionConfig.BuyPromptRaycastHeight or 500
	local Ceiling = SlabTop + (PlotExpansionConfig.BuyPromptWalkableCeiling or 14)
	local Grid = math.max(1, math.floor(tonumber(PlotExpansionConfig.BuyPromptFootprintSamples) or 3))
	local Half = Vector3.new(Pad.Size.X, 0, Pad.Size.Z) * 0.5

	local Worst = 0
	for Row = 1, Grid do
		for Column = 1, Grid do
			local U = Grid == 1 and 0 or ((Row - 1) / (Grid - 1)) * 2 - 1
			local V = Grid == 1 and 0 or ((Column - 1) / (Grid - 1)) * 2 - 1
			-- Taken THROUGH the plate, so Point.Y is the height the pad's own face has at this corner.
			local Point = Plate * Vector3.new(U * Half.X, 0, V * Half.Z)

			local Result = workspace:Raycast(
				Vector3.new(Point.X, Ceiling, Point.Z),
				Vector3.new(0, -(Height + (Ceiling - SlabTop)), 0),
				Params
			)

			if Result and not IsIgnoredPart(Result.Instance, Land) then
				Worst = math.max(Worst, math.abs(Result.Position.Y - Point.Y))
			end
		end
	end

	return Worst
end

-- Would this pad lie ON the ground here, rather than through it or over it?
local function FootprintLiesFlat(Pad, Land, SlabTop, Centre)
	local Step = WorstSurfaceStep(Pad, Land, SlabTop, Centre)
	return Step ~= nil
		and Step <= (tonumber(PlotExpansionConfig.BuyPromptMaxSurfaceStep) or 1.5)
end

-- Would a pad standing here be sharing its footprint with a resource node?
--
-- A BOX rather than the downward rays used for height, on purpose. A ray reports only the topmost thing
-- it meets and only if the node is collidable, so a node that is short, non-collidable, or tucked under
-- an overhang reads as "nothing there". The pad's own footprint swept up from the slab is the actual
-- question being asked - is anything occupying the square the player has to stand on.
local function FootprintHitsNode(Pad, Land, SlabTop, Centre)
	local Params = OverlapParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = { Land }

	local Height = math.max(1, tonumber(PlotExpansionConfig.BuyPromptNodeClearHeight) or 12)
	local Size = Vector3.new(Pad.Size.X, Height, Pad.Size.Z)
	local Frame = CFrame.new(Vector3.new(Centre.X, SlabTop + Height * 0.5, Centre.Z))
		* (Pad.CFrame - Pad.Position)

	for _, Part in ipairs(workspace:GetPartBoundsInBox(Frame, Size, Params)) do
		if IsResourceNodePart(Part, Land) then
			return true
		end
	end

	return false
end

-- Slides a blocked pad ALONG its own edge until its footprint is clear.
--
-- ALONG THE EDGE AND NOWHERE ELSE. A pad marks the boundary between this tile and the neighbour it
-- buys, so moving it towards or away from that boundary would put it on the wrong tile or leave it
-- marking nothing. The edge runs perpendicular to the line from the tile's centre out to the pad, and
-- that perpendicular is the only direction with any freedom in it - taken off the geometry rather than
-- the pad's +X / -Y name, so it cannot fall out of step with however the ring is rotated.
--
-- The SMALLEST move wins: both directions are tried at each distance before the distance grows, so a
-- pad shifts just far enough to clear the ore and stays as close to the middle of its edge as it can.
--
-- Bounded by the slab, so a pad can never slide off the end of the edge it is marking, and it gives up
-- and keeps its original spot rather than inventing one - a slightly overlapped pad is still pressable,
-- a pad on the wrong tile is not.
--
-- TWO REASONS TO MOVE NOW, not one (v3.9.32): an ore in the footprint, or ground standing through the
-- pad's own plate. They are the same question - is there room here - so they share the one search
-- rather than getting a second slide of their own that could fight this one.
local function FindClearPadPosition(Pad, Land, Slab, SlabTop)
	local Base = Pad.Position
	-- Kept, because the two rules are NOT equals below. See the fallback at the bottom.
	local BaseHitsNode = FootprintHitsNode(Pad, Land, SlabTop, Base)
	if not BaseHitsNode and FootprintLiesFlat(Pad, Land, SlabTop, Base) then
		return Base
	end

	local Outward = Vector3.new(Base.X - Slab.Position.X, 0, Base.Z - Slab.Position.Z)
	if Outward.Magnitude < 0.01 then
		return Base
	end

	local Along = Vector3.new(-Outward.Unit.Z, 0, Outward.Unit.X)
	local Step = math.max(0.5, tonumber(PlotExpansionConfig.BuyPromptSlideStep) or 1)
	local Room = SlabExtentAlong(Slab, Along)
		- (math.max(Pad.Size.X, Pad.Size.Z) * 0.5)
		- (tonumber(PlotExpansionConfig.BuyPromptSlideMargin) or 1)
	local Furthest = math.min(tonumber(PlotExpansionConfig.BuyPromptMaxSlide) or 10, Room)

	-- The best spot found that clears the ore but still does not lie flat. See why it is remembered
	-- rather than skipped at the bottom.
	local NodeFree = nil

	local Offset = Step
	while Offset <= Furthest do
		for _, Direction in ipairs({ 1, -1 }) do
			local Candidate = Base + Along * (Offset * Direction)
			-- Clear of nodes AND still over real ground: sliding onto a spot with no surface under it
			-- would trade a pad on an ore for a pad over the sea.
			if not FootprintHitsNode(Pad, Land, SlabTop, Candidate)
				and FindPadSurfaceY(Pad, Land, SlabTop, Candidate) then
				if FootprintLiesFlat(Pad, Land, SlabTop, Candidate) then
					return Candidate
				end

				NodeFree = NodeFree or Candidate
			end
		end
		Offset += Step
	end

	-- THE NODE RULE OUTRANKS THE FLATNESS ONE WHEN NOTHING SATISFIES BOTH, so adding flatness can never
	-- place a pad worse than it was placed before flatness existed. A pad that was standing on an ore
	-- still takes the first ore-free spot even though it is not flat there; measured, that is exactly
	-- two pads on the island ("2,4" +Y and "4,2" +Y) and both land on the same stud they do today.
	if BaseHitsNode and NodeFree then
		return NodeFree
	end

	-- A pad whose ONLY problem was a step keeps its place on the edge. Sliding it to somewhere with no
	-- ore and no flat ground either would trade a visible clip for a worse position and still clip.
	return Base
end

-- An artist-placed override for a pad this tile wants somewhere specific. Present on a tile, it wins
-- outright and no detection runs - which is the whole point of it: a pad the automatic rule gets wrong
-- is fixed by dragging a part in Studio, not by adding a part NAME to a config table. The name-list
-- system this replaced could not be made to work, because the names that mattered were Roblox defaults
-- ("Part", "Union") carried by half the authored props as well as the ground.
local function ResolvePadAnchor(Land, PadName)
	local Folder = Land:FindFirstChild(PlotExpansionConfig.BuyPadAnchorsName or "BuyPadAnchors", true)
	if not Folder then
		return nil
	end

	local Anchor = Folder:FindFirstChild(PadName)
	if Anchor and Anchor:IsA("BasePart") then
		return Anchor
	end

	return nil
end

-- Places one pad. Anchor first, then the measured surface, then the slab as a floor.
--
-- The fallback is deliberate and it is NOT "give up": the version this replaced returned early when its
-- ray missed, leaving the pad wherever the template happened to put it - which is how pads ended up
-- floating in the air or buried far under the map. A pad slightly too low is recoverable; an unbuyable
-- plot is not, so a pad is ALWAYS placed somewhere sane and always stays touchable.
local function PlacePadOnSurface(Land, Pad, Slab)
	Slab = Slab or ResolveLandSlab(Land)
	if not Slab then
		return
	end

	local SlabTop = Slab.Position.Y + (Slab.Size.Y / 2)
	local SurfaceY = nil

	-- An anchor still wins OUTRIGHT and is never slid. Its whole contract is that the artist has said
	-- where this pad goes, so second-guessing it would make the override useless exactly where it is
	-- most likely to have been used - a pad someone dragged clear of a prop by hand.
	local Anchor = ResolvePadAnchor(Land, Pad.Name)
	local Centre
	local Normal = Vector3.yAxis
	if Anchor then
		SurfaceY = Anchor.Position.Y + (Anchor.Size.Y / 2)
		Centre = Anchor.Position
		-- THE ANCHOR'S OWN UP AXIS IS THE ARTIST'S ANSWER for the tilt, and it costs nothing to honour:
		-- an anchor left flat reports world up and behaves exactly as before, while one dragged onto a
		-- ramp and rotated to match now carries that through instead of being levelled back out.
		Normal = Anchor.CFrame.UpVector
	else
		Centre = FindClearPadPosition(Pad, Land, Slab, SlabTop)
		local Found, FoundNormal = FindPadSurfaceY(Pad, Land, SlabTop, Centre)
		SurfaceY = Found or SlabTop
		Normal = FoundNormal or Vector3.yAxis
	end

	local VisualOffsetY = GetPadVisualOffset(Pad)
	local Rotation = AlignToSurface(Pad.CFrame - Pad.Position, Normal)

	-- RAISED ALONG THE PAD'S OWN UP AXIS, not the world's, so the Visual still lands exactly on the
	-- surface once the pad is tilted. With no tilt the two are identical - a yaw commutes with a
	-- translation along Y - which is why this is not a behaviour change for flat ground.
	MovePartTree(Pad, CFrame.new(Vector3.new(Centre.X, SurfaceY, Centre.Z))
		* Rotation
		* CFrame.new(0, -VisualOffsetY + PlotExpansionConfig.BuyPromptSurfaceOffset, 0))
end

local function GetGameAssetsFolder()
	local Assets = ReplicatedStorage:WaitForChild("Assets")
	return Assets:WaitForChild("GAME")
end

local function HasPlotAsset(Coords)
	local GameAssets = GetGameAssetsFolder()
	local PlotRoot = GameAssets:FindFirstChild(PlotExpansionConfig.PlotModelName)
	return PlotRoot and PlotRoot:FindFirstChild(Coords) ~= nil
end

-- Resolves the neighbor coords a pad points at from the chunk it belongs to.
local function GetPadTarget(Pad, FromX, FromY)
	local Operator = Pad.Name:find("-") and -1 or 1

	if Pad.Name:find("X") then
		return FromX + Operator, FromY
	elseif Pad.Name:find("Y") then
		return FromX, FromY + Operator
	end

	return nil
end

local function HidePad(Pad)
	local Visual = Pad:FindFirstChild("Visual")
	if not Visual or not Visual:FindFirstChild("Decal") then
		return
	end

	-- A hidden pad cannot be the one the guide is pointing at any more.
	PlotGuideController.ClearHighlightFor(Pad)

	TweenService:Create(Visual, TweenInfo.new(0.2, Enum.EasingStyle.Quad), { Size = Vector3.new(2, 0.001, 2) }):Play()
	TweenService:Create(Visual.Decal, TweenInfo.new(0.2, Enum.EasingStyle.Quad), { Transparency = 1 }):Play()
	TweenService:Create(Visual.BillboardGui.CanvasGroup, TweenInfo.new(0.2, Enum.EasingStyle.Quad), { GroupTransparency = 1 }):Play()

	-- AND THEN TAKE IT OUT OF THE RENDER PATH ENTIRELY [v3.9.55].
	--
	-- GroupTransparency = 1 makes a pad invisible. It does NOT make it free: the BillboardGui stays
	-- Enabled with MaxDistance = inf, so the engine keeps re-projecting it every frame from anywhere
	-- on the map. On a fully expanded island that is 504 invisible billboards being processed on every
	-- camera movement - MEASURED as roughly a third of the client frame rate, and invisible in every
	-- screenshot precisely because they are transparent.
	--
	-- Deferred past the fade so the tween is still drawn; re-checked on the way in, because RefreshPads
	-- can offer this pad again inside those 200ms and disabling it then would blank a pad the player
	-- can see.
	task.delay(0.2, function()
		if Pad:GetAttribute("Offered") ~= true and Visual.Parent then
			Visual.BillboardGui.Enabled = false
		end
	end)
end

-- Instant counterpart to HidePad, used before the prompts enter the world. HidePad TWEENS, and the
-- authored template is fully visible, so cloning it and tweening it out meant all four pads flashed
-- at full opacity for the tween duration every time a tile spawned. Snapping the values instead means
-- a pad is never seen until RefreshPads deliberately fades it in.
local function SnapPadHidden(Pad)
	local Visual = Pad:FindFirstChild("Visual")
	if not Visual or not Visual:FindFirstChild("Decal") then
		return
	end

	-- Remember the authored size before shrinking, so ShowPad can grow back to whatever the artist
	-- built rather than a hardcoded number. Resizing the pad in the asset now just works.
	if Pad:GetAttribute("AuthoredVisualSize") == nil then
		Pad:SetAttribute("AuthoredVisualSize", Visual.Size)
	end

	Visual.Size = Vector3.new(2, 0.001, 2)
	Visual.Decal.Transparency = 1
	Visual.BillboardGui.CanvasGroup.GroupTransparency = 1
	-- Instant here, matching the rest of this function: a pad that has never been offered should never
	-- have entered the render path in the first place [v3.9.55].
	Visual.BillboardGui.Enabled = false

	-- Not offered until RefreshPads says so. See the Offered contract on RefreshPads below.
	Pad:SetAttribute("Offered", false)
end

-- What the player has already put toward a plot. Read from the replicated save, so the fill survives
-- leaving and coming back rather than living only in this session.
local function GetDeposited(Coords)
	local All = PlayerDataClient.Get("PlotDeposits")
	if type(All) ~= "table" then
		return {}
	end
	local Entry = All[Coords]
	return type(Entry) == "table" and Entry or {}
end

-- Which plots the player owns, read off the Land folder rather than the save.
--
-- LandFolder holds one model per owned plot and is what RefreshPads already uses to decide whether a
-- pad is needed at all, so it is the client's existing answer to "do I own this" - no second source to
-- fall out of step with.
local function OwnedPlotsIn(Folder)
	local Owned = {}
	if not Folder then
		return Owned
	end

	for _, Child in ipairs(Folder:GetChildren()) do
		if PlotExpansionUtils.ParseCoords(Child.Name) then
			table.insert(Owned, Child.Name)
		end
	end

	return Owned
end

local function GetOwnedPlots()
	return OwnedPlotsIn(LandFolder)
end

-- WHOSE ISLAND A TILE OR PAD BELONGS TO, worked out from the instance itself rather than threaded
-- down through every call.
--
-- Everything below used to be able to assume "the local player's", because pads were only ever built on
-- the local player's Land. Since v3.8.53 a visitor gets a read-only ring on the island they are
-- standing on, so the same functions now run against two different islands and have to ask.
--
-- Derived by walking up to the child of the Plots container, which is the folder named after the owner
-- - the one place the owner's identity is written into the world.
local function GetPlotFolderOf(Thing)
	local Current = Thing
	while Current and Current.Parent do
		if Current.Parent.Name == (PlotExpansionConfig.PlotsFolderName or "Plots") then
			return Current
		end
		Current = Current.Parent
	end

	return nil
end

-- Pad -> BuyPrompts -> tile -> Land.
local function GetPadLandFolder(Pad)
	local Tile = Pad.Parent and Pad.Parent.Parent
	return Tile and Tile.Parent or nil
end

local function IsForeignThing(Thing)
	local Plot = GetPlotFolderOf(Thing)
	return Plot ~= nil and Plot.Name ~= LocalPlayer.Name
end

-- The island Origin that a given tile belongs to. The pad ring takes its ROTATION from the Origin, so
-- using the local one on somebody else's island would twist their whole ring off the tile edges.
local function GetOriginFor(Thing)
	local Plot = GetPlotFolderOf(Thing)
	local Found = Plot and Plot:FindFirstChild("Origin")
	if Found and Found:IsA("BasePart") then
		return Found
	end

	return Origin
end

-- Biomes whose Mega Tree has been beaten.
--
-- CACHED, and never fetched from inside ShowPad.
--
-- PlayerDataClient.Get RETRIES ten times at two second intervals when a value is nil, and
-- "MegaTreesDefeated" is legitimately nil for anyone who has not beaten one yet - so calling it here
-- yielded for up to EIGHTEEN SECONDS per pad and made expanding look completely broken. PlayerDataProxy
-- is no better: it blocks on an InvokeServer whenever the key is not already cached.
--
-- So the value is fetched ONCE off the main path and refreshed when it changes. A miss reads as "none
-- beaten", which locks a pad the server would also refuse - the safe direction.
local DefeatedMegaTrees = {}

-- Whether the first value has landed yet. Kept because the pad refresh below wants to know the
-- difference between "nothing beaten" and "not told yet".
local DefeatedBaselineTaken = false

-- Forward declared: the watcher below needs to redraw pads, but RefreshPads is defined much further
-- down. Assigned in Start once everything exists.
local RefreshPadsSoon = function() end

local function GetDefeatedMegaTrees()
	return DefeatedMegaTrees
end

-- Where a plot SITS in the world, owned or not.
--
-- The exact inverse of the chunk maths in TrackStandingChunk: that turns a world point into coords,
-- this turns coords back into that tile's centre. It has to work for plots the player does NOT own,
-- because those are precisely the ones the guide points at - and an unowned plot has no model to read
-- a position off.
--
-- A live tile's own slab wins for HEIGHT when there is one, so the guide aims at the ground the player
-- will stand on rather than at the island Origin's Y, which is a terrace out on some tiles.
--
-- THE SLAB'S TOP, NOT ITS CENTRE. A Land part is a ~120 stud deep block whose centre sits far
-- underground - tile 3,7's is at Y -51 while its surface is at 8.4 - so using Position.Y aimed the
-- guide through the floor. Half the height back up lands on the terrace the player walks on.
local function GetPlotWorldPosition(Coords)
	if not Origin then
		return nil
	end

	local X, Y = PlotExpansionUtils.ParseCoords(Coords)
	if not X then
		return nil
	end

	local OriginFrame = CFrame.new(Origin.Position) * GetHorizontalRotation(Origin.CFrame)
	local Position = OriginFrame:PointToWorldSpace(Vector3.new(-X * PlotSize, 0, -Y * PlotSize))

	-- THE AUTHORED TEMPLATE IS THE FALLBACK, AND IT IS THE ONE THAT USUALLY RUNS. Every target here is
	-- a plot the player does not own, so there is no live tile to measure - and PlotService places tiles
	-- preserving their authored Y, so the template's slab top IS the height the tile will have. Measured
	-- on both terraces: 1,7 reads 8.42 from either source, 0,0 reads -15.58 from either.
	local Live = LandFolder and LandFolder:FindFirstChild(Coords)
	local Slab = Live and Live.PrimaryPart

	if not Slab then
		local GameAssets = GetGameAssetsFolder()
		local Root = GameAssets and GameAssets:FindFirstChild(PlotExpansionConfig.PlotModelName)
		local Template = Root and Root:FindFirstChild(Coords)
		Slab = Template and (Template.PrimaryPart or Template:FindFirstChild("Land"))
	end

	if Slab then
		Position = Vector3.new(Position.X, Slab.Position.Y + (Slab.Size.Y * 0.5), Position.Z)
	end

	return Position
end

-- Which pad on an owned tile points at a given neighbour. The pad names encode the step, so this is
-- the inverse of GetPadTarget.
local function GetPadNameBetween(FromCoords, ToCoords)
	local FromX, FromY = PlotExpansionUtils.ParseCoords(FromCoords)
	local ToX, ToY = PlotExpansionUtils.ParseCoords(ToCoords)
	if not FromX or not ToX then
		return nil
	end

	if ToY == FromY and ToX == FromX + 1 then
		return "+X"
	elseif ToY == FromY and ToX == FromX - 1 then
		return "-X"
	elseif ToX == FromX and ToY == FromY + 1 then
		return "+Y"
	elseif ToX == FromX and ToY == FromY - 1 then
		return "-Y"
	end

	return nil
end

-- Where the buy pad between an owned tile and one of its neighbours stands.
--
-- The LIVE pad wins when its tile is streamed in, because PlacePadOnSurface raycasts each pad onto the
-- ground beneath it and a sloped tile moves it off the flat midpoint. The fallback is the midpoint of
-- the two tile centres, which is the shared edge - exactly where a pad sits.
local function GetPadWorldPosition(OwnedCoords, TargetCoords)
	local Land = LandFolder and LandFolder:FindFirstChild(OwnedCoords)
	local Prompts = Land and Land:FindFirstChild(PlotExpansionConfig.BuyPromptsName)
	local PadName = GetPadNameBetween(OwnedCoords, TargetCoords)
	local Pad = PadName and Prompts and Prompts:FindFirstChild(PadName)
	local Visual = Pad and Pad:FindFirstChild("Visual")
	if Visual then
		return Visual.Position
	end

	local A = GetPlotWorldPosition(OwnedCoords)
	local B = GetPlotWorldPosition(TargetCoords)
	if A and B then
		return (A + B) * 0.5
	end

	return nil
end

-- THE NEAREST BUY PAD THAT WOULD UNLOCK SOMETHING IN THIS BIOME - not the nearest missing land.
--
-- The land itself is not somewhere the player can go: it is not theirs yet, and standing next to it
-- does nothing. The PAD is the thing they have to walk onto, so that is what the guide leads to and
-- what lights up when they arrive.
--
-- Ranked by world distance rather than coordinate distance, because the island's terraces mean two
-- tiles a step apart on the grid can be a long way apart on foot.
--
-- Only pads that would actually be OFFERED count. RefreshPads hides any pad crossing a terrace
-- (PlotLevelUtils.AreConnected), so leading the player to one would end at a pad that never appears.
local function FindNearestUnlockPad(Biome, Exclude)
	local Character = GetCharacter()
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	local From = Root and Root.Position

	local Owned = GetOwnedPlots()
	local BestCoords, BestPosition, BestDistance = nil, nil, math.huge

	for _, Coords in ipairs(BiomeUtils.GetPlotsInBiome(Biome)) do
		if Coords ~= Exclude and not table.find(Owned, Coords) then
			-- A plot can be offered by up to four pads, one on each owned tile beside it. They are all
			-- the same purchase, so take whichever is the shortest walk.
			for _, Neighbour in ipairs(PlotExpansionUtils.GetNeighborCoords(Coords)) do
				if table.find(Owned, Neighbour) and PlotLevelUtils.AreConnected(Neighbour, Coords) then
					local Position = GetPadWorldPosition(Neighbour, Coords)
					if Position then
						local Distance = From and (Position - From).Magnitude or 0
						if Distance < BestDistance then
							BestCoords, BestPosition, BestDistance = Coords, Position, Distance
						end
					end
				end
			end
		end
	end

	return BestCoords, BestPosition
end

-- THE PAD THAT MOVES THEM TOWARDS ONE PARTICULAR PLOT - used when the plot they need is not theirs.
--
-- FindNearestUnlockPad ranks by how close the PAD is to the player, which is the right answer when any
-- plot in the biome will do. Here a single tile is the destination, so candidates are ranked by how
-- close the plot they buy sits to THAT tile and the walk is only the tie-break. Ranked the other way
-- round the guide happily sends someone to the nearest pad in the opposite direction, and expanding
-- never converges on the thing they were told to go and do.
--
-- Grid steps rather than world distance for the ranking, because the island's terraces put two tiles
-- that are one step apart a long way apart on foot, while expansion still happens one tile at a time.
local function FindPadTowardPlot(Biome, Goal)
	local GoalX, GoalY = PlotExpansionUtils.ParseCoords(Goal)
	if not GoalX then
		return nil, nil
	end

	local Character = GetCharacter()
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	local From = Root and Root.Position

	local Owned = GetOwnedPlots()
	local BestCoords, BestPosition, BestSteps, BestDistance = nil, nil, math.huge, math.huge

	for _, Coords in ipairs(BiomeUtils.GetPlotsInBiome(Biome)) do
		if not table.find(Owned, Coords) then
			local X, Y = PlotExpansionUtils.ParseCoords(Coords)
			local Steps = X and (math.abs(X - GoalX) + math.abs(Y - GoalY)) or math.huge

			-- Same as FindNearestUnlockPad: only pads RefreshPads would actually draw are candidates,
			-- or the guide ends at a pad that never appears.
			for _, Neighbour in ipairs(PlotExpansionUtils.GetNeighborCoords(Coords)) do
				if table.find(Owned, Neighbour) and PlotLevelUtils.AreConnected(Neighbour, Coords) then
					local Position = GetPadWorldPosition(Neighbour, Coords)
					if Position then
						local Distance = From and (Position - From).Magnitude or 0
						if Steps < BestSteps or (Steps == BestSteps and Distance < BestDistance) then
							BestCoords, BestPosition = Coords, Position
							BestSteps, BestDistance = Steps, Distance
						end
					end
				end
			end
		end
	end

	return BestCoords, BestPosition
end

-- The answer to a pad that a biome gate has refused: point somewhere, rather than only printing a
-- sentence the player has to work out for themselves.
--
-- WHICH GATE IT IS is decided by the same test BiomeUtils branches on internally, NOT by matching the
-- message text. The strings in BiomeConfig.LockedMessages are display copy - rewording one should not
-- silently stop the guide working.
local function GuideForLockedPlot(Coords)
	if PlotGuideConfig.Enabled == false then
		return
	end

	local Biome = BiomeUtils.GetBiome(Coords)
	if not Biome then
		return
	end

	-- GATE 1 - the biome's Mega Tree plot, with the biome unfinished. Send them to the nearest BUY PAD
	-- that would unlock something in this biome, and LATCH the plot it buys: pads are only drawn on the
	-- tile the player stands on, so that pad is not on screen yet and can only be lit once they arrive.
	if BiomeUtils.IsMegaTreePlot(Coords) then
		local Missing, Position = FindNearestUnlockPad(Biome, Coords)
		if Missing and Position then
			PlotGuideController.GuideTo(Position, {
				ArriveDistance = PlotGuideConfig.ArriveDistancePlot,
				Coords = Missing,
				-- A buy pad is small and flat, so it gets the hovering arrow.
				Marker = true,
			})
		end

		return
	end

	-- GATE 2 - a later biome, with the previous one's Mega Tree still standing.
	local Previous = BiomeUtils.GetPreviousBiome(Biome)
	local TreeCoords = Previous and BiomeUtils.GetMegaTreePlot(Previous)
	if not TreeCoords then
		return
	end

	-- THE TREE IS ONLY A DESTINATION ONCE THE TILE UNDER IT IS THEIRS.
	--
	-- Nobody can chop a tree that is not in their world, and an unowned tile carries no model at all -
	-- so this fell back to the tile's coordinates and marched the player across the map to bare ground,
	-- which is the exact mistake GATE 1 exists to avoid. What they have to do FIRST is buy their way
	-- over there, so send them to the pad that moves them towards it.
	if not table.find(GetOwnedPlots(), TreeCoords) then
		local Step, PadPosition = FindPadTowardPlot(Previous, TreeCoords)
		if Step and PadPosition then
			PlotGuideController.GuideTo(PadPosition, {
				ArriveDistance = PlotGuideConfig.ArriveDistancePlot,
				Coords = Step,
				-- A buy pad is small and flat, so it gets the hovering arrow.
				Marker = true,
			})
			return
		end

		-- No pad reaches that biome yet, so there is nothing better to offer. Fall through to the tile,
		-- which is still the right direction and is no worse than what shipped before.
	end

	-- The live tree when it is streamed in - a better height, and the actual thing being pointed at.
	-- The tile fallback now only runs when the plot IS owned but the tree has not streamed in yet, or
	-- when the branch above found no pad to offer.
	local Position = nil
	local Tree = LandFolder and MegaTreeUtils.FindTree(LandFolder, Previous)
	if Tree then
		Position = MegaTreeUtils.GetBaseCentre(Tree)
	end
	Position = Position or GetPlotWorldPosition(TreeCoords)

	if Position then
		PlotGuideController.GuideTo(Position, {
			ArriveDistance = PlotGuideConfig.ArriveDistanceTree,
			-- NO marker: the tree is 48 studs of landmark, and this aims at its base, so an arrow would
			-- hover inside the canopy where nobody would see it anyway.
		})
	end
end

-- The biome unlock banner, mirroring the plot one so the two feel like the same game.
--
-- Shown when a Mega Tree kill opens the NEXT biome. Driven from the same DefeatedMegaTrees change that
-- redraws the pads, so the banner and the pads turning green happen together.
local BiomeBannerToken = 0

local function ShowBiomeUnlockBanner(Biome)
	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local GameUI = PlayerGui and PlayerGui:FindFirstChild("GameUI")
	local Banner = GameUI and GameUI:FindFirstChild(BiomeConfig.UnlockBannerGuiName or "BiomeUnlockBanner")
	local Content = Banner and Banner:FindFirstChild("Content")
	if not Banner or not Content then
		return
	end

	-- Guards a second unlock landing mid-animation and the earlier timer hiding the newer banner.
	BiomeBannerToken += 1
	local Token = BiomeBannerToken

	local Title = Content:FindFirstChild("Title", true)
	if Title then
		Title.Text = BiomeConfig.UnlockBannerTitle or "BIOME UNLOCKED"
	end

	local Name = Content:FindFirstChild("BiomeName", true)
	if Name then
		Name.Text = tostring(Biome)
	end

	local Icon = Content:FindFirstChild("Icon", true)
	if Icon then
		local Image = (BiomeConfig.UnlockIcons or {})[Biome]
		Icon.Image = Image or ""
		Icon.Visible = Image ~= nil and Image ~= ""
	end

	-- Springs up from a smaller scale with Back easing, so it overshoots and settles.
	local Scale = Banner:FindFirstChildOfClass("UIScale")
	if not Scale then
		Scale = Instance.new("UIScale")
		Scale.Parent = Banner
	end
	Scale.Scale = tonumber(BiomeConfig.UnlockPopScale) or 0.55

	Content.GroupTransparency = 1
	Banner.Visible = true

	TweenService:Create(Content, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { GroupTransparency = 0 }):Play()
	TweenService:Create(Scale, TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()

	-- Sparkles burst from the Banner ROOT, not Content. Content is a CanvasGroup, which renders its
	-- children into a canvas its own size, so stars flying outward would be clipped at its edge.
	pcall(MenuController.Sparkles, Banner, tonumber(BiomeConfig.UnlockSparkleCount) or 40)

	-- Same shape as PlayUnlockSound below, which is defined too late in the file to call from here.
	-- Cloned rather than played on the template, so a second banner cannot cut the first one short.
	local SoundName = BiomeConfig.UnlockSoundName
	if SoundName and SoundName ~= "" then
		local Sfx = SoundService:FindFirstChild("SFX")
		local Template = Sfx and Sfx:FindFirstChild(SoundName, true)
		local Character = LocalPlayer.Character
		local Root = Character and Character:FindFirstChild("HumanoidRootPart")
		if Template and Template:IsA("Sound") and Root then
			local Sound = Template:Clone()
			-- Raised on the clone only. The shared template is 0.4, which the Expand splash walks over.
			local Volume = tonumber(BiomeConfig.UnlockSoundVolume)
			if Volume then
				Sound.Volume = Volume
			end
			Sound.Parent = Root
			Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
			Sound:Play()
		end
	end

	task.delay(tonumber(BiomeConfig.UnlockBannerSeconds) or 3.2, function()
		if BiomeBannerToken ~= Token or not Content.Parent then
			return
		end

		TweenService:Create(Content, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { GroupTransparency = 1 }):Play()

		task.delay(0.45, function()
			if BiomeBannerToken == Token and Banner.Parent then
				Banner.Visible = false
			end
		end)
	end)
end

-- Warms the cache and keeps it current. Runs in its own task so nothing on the pad path ever waits.
--
-- Also REDRAWS the pads when it changes. Beating a Mega Tree only updates this table; the pads keep
-- whatever message they were built with until something rebuilds them, so the next biome stayed greyed
-- out and unbuyable until you walked away and back.
local function WatchDefeatedMegaTrees()
	task.spawn(function()
		local Ok, Value = pcall(function()
			return PlayerDataClient.Get("MegaTreesDefeated")
		end)
		if Ok and type(Value) == "table" then
			DefeatedMegaTrees = Value
			DefeatedBaselineTaken = true
			RefreshPadsSoon()
		end
	end)

	pcall(function()
		PlayerDataClient.BindToUpdate("MegaTreesDefeated"):Connect(function(Value)
			DefeatedMegaTrees = type(Value) == "table" and Value or {}
			DefeatedBaselineTaken = true

			-- Pads only. The BANNER fires when the player actually expands into the biome, from
			-- TryAnnounceBiome - beating the tree just makes the pads buyable.
			RefreshPadsSoon()
		end)
	end)
end

local function ShowPad(Pad, Coords)
	local Visual = Pad:FindFirstChild("Visual")
	if not Visual or not Visual:FindFirstChild("Decal") then
		return
	end

	-- BACK INTO THE RENDER PATH [v3.9.55]. HidePad and SnapPadHidden take it out - see the note on
	-- HidePad for what that was costing. Set before the fade so the first frame of the tween draws.
	Visual.BillboardGui.Enabled = true

	-- A VISITOR'S VIEW OF A PAD IS THE PRICE, NOT THE PROGRESS (v3.8.53).
	--
	-- Two things below are about the LOCAL player and would be wrong drawn on somebody else's pad: the
	-- deposit bar is their partial fill, which is not replicated to us and must not be filled in with
	-- OURS, and the biome gate is our progression, not theirs.
	local Foreign = IsForeignThing(Pad)

	-- /dev IS OURS AND ONLY OURS, so a foreign pad is priced WITHOUT us (v3.8.55). Passing the local
	-- player here would draw FREE on somebody else's pad while dev mode is on - our discount painted
	-- onto their island, which is the same class of mistake as filling their deposit bar from our
	-- ledger just above.
	local Cost = PlotExpansionUtils.GetPlotCost(Coords, not Foreign and LocalPlayer or nil)
	local PriceLabel = Visual.BillboardGui.CanvasGroup.Price

	-- The cost is shown as amount + material ICON rather than "15 Logs". One row per material, built
	-- from the catalog's images so a pad and the HUD can never show different artwork for the same
	-- thing.
	local Canvas = Visual.BillboardGui.CanvasGroup
	local Costs = Canvas:FindFirstChild("Costs")
	local RowTemplate = Canvas:FindFirstChild("CostRowTemplate")
	-- Empty on a foreign pad: their fill belongs to them, so it reads as a plain price rather than a
	-- progress bar that would be showing our own numbers against their plot.
	local Deposited = (not Foreign) and GetDeposited(Coords) or {}
	-- No grey state. Affordability no longer gates anything - a plot is FILLED, so being short is
	-- an ordinary mid-progress state rather than a refusal, and greying it out read as "you cannot
	-- use this" when the player can always put in whatever they have.
	local Affordable = true
	local Sequence = GreenSequence

	-- Biome gates. The SAME shared call the server refuses with, so a pad never offers something that
	-- would then be rejected - and the reason shown is the reason the server would give.
	-- THE GATE IS SKIPPED ENTIRELY ON A FOREIGN PAD, deliberately. It exists to stop the local player
	-- being offered something the server would refuse them - and a visitor is not buying anything, so
	-- there is nothing to refuse. Running it would answer with OUR progression: their pads would read
	-- "Locked" because WE have not beaten a Mega Tree, which is a statement about the wrong player. Their
	-- own defeated-boss list is not replicated to us and inventing one from the tiles they own would be a
	-- guess drawn as fact. The price is the one thing here that is true for everybody.
	local Allowed, LockedReason = true, nil
	if not Foreign then
		Allowed, LockedReason = BiomeUtils.CanUnlock(Coords, GetOwnedPlots(), GetDefeatedMegaTrees())
	end

	if not Allowed then
		-- The cost is deliberately NOT shown. Until the gate opens the price is not the thing standing
		-- in the way, and listing materials would read as "go gather these".
		if Costs then
			Costs.Visible = false
		end
		PriceLabel.Visible = true
		PriceLabel.Text = LockedReason or "Locked"
		PriceLabel.UIGradient.Color = GreySequence
	elseif Costs and RowTemplate then
		for _, Child in ipairs(Costs:GetChildren()) do
			if not Child:IsA("UIComponent") then
				Child:Destroy()
			end
		end

		-- Sorted, so a two-material cost always lists in the same order rather than whatever pairs()
		-- happens to hand back this frame.
		local MaterialNames = {}
		for MaterialName in pairs(Cost) do
			table.insert(MaterialNames, MaterialName)
		end
		table.sort(MaterialNames)

		local Count = #MaterialNames

		if Count == 0 then
			-- Nothing to pay: fall back to the plain label, which is what says FREE.
			Costs.Visible = false
			PriceLabel.Visible = true
			PriceLabel.Text = PlotExpansionUtils.FormatCostText(Cost)
			PriceLabel.UIGradient.Color = Sequence
		else
			PriceLabel.Visible = false
			Costs.Visible = true

			for Index, MaterialName in ipairs(MaterialNames) do
				local Row = RowTemplate:Clone()
				Row.Name = MaterialName
				Row.LayoutOrder = Index
				Row.Visible = true
				-- Rows share the height evenly, so one material fills the space and two split it.
				Row.Size = UDim2.fromScale(1, 1 / Count)
				Row.Parent = Costs

				local Amount = Row:FindFirstChild("Amount")
				if Amount then
					-- Shows progress, not price: 50/100 rather than 100. A partly filled plot has to
					-- read as partly filled from across the island.
					local Paid = tonumber(Deposited[MaterialName]) or 0
					local Total = Cost[MaterialName]
					Amount.Text = ValueFormatUtils.FormatCompactNumber(math.min(Paid, Total))
						.. "/" .. ValueFormatUtils.FormatCompactNumber(Total)
					local Gradient = Amount:FindFirstChildOfClass("UIGradient")
					if Gradient then
						Gradient.Color = Sequence
					end
				end

				local Icon = Row:FindFirstChild("Icon")
				if Icon then
					-- A cost line may be a CURRENCY rather than a material, and ItemCatalog has no entry for
					-- Cash - so without this the cash row on a pad drew a blank square over its amount.
					local CurrencyIcon = PlotExpansionConfig.CurrencyIcons
						and PlotExpansionConfig.CurrencyIcons[MaterialName]
					local Entry = ItemCatalog.Items[MaterialName]
					Icon.Image = CurrencyIcon or (Entry and Entry.Image) or ""
					-- Greyed to match the text when the player cannot afford it.
					Icon.ImageColor3 = Affordable and Color3.new(1, 1, 1) or Color3.fromRGB(150, 150, 150)
				end
			end
		end
	else
		PriceLabel.Text = PlotExpansionUtils.FormatCostText(Cost)
		PriceLabel.UIGradient.Color = Sequence
	end

	-- The pad the guide sent the player to announces itself the moment it is drawn. This is the other
	-- half of the coord latch in PlotGuideController: the arrow ends when the player ARRIVES, and the
	-- pad only comes into existence once they are standing on the tile beside it - so the two halves of
	-- the hint can never be shown at the same moment, and the latch is what carries one to the other.
	-- Never on somebody else's island: the guide is pointing the LOCAL player at a plot on their OWN
	-- island, and the same coords exist on every island in the server.
	if not Foreign and PlotGuideController.GetTargetCoords() == Coords then
		PlotGuideController.HighlightPad(Pad)
	end

	-- Grow to the AUTHORED size captured before the pad was first hidden, so restyling the asset is not
	-- silently overridden by a hardcoded value here.
	local TargetSize = Pad:GetAttribute("AuthoredVisualSize") or Vector3.new(4, 0.001, 4)

	TweenService:Create(Visual, TweenInfo.new(0.2, Enum.EasingStyle.Quad), { Size = TargetSize }):Play()
	TweenService:Create(Visual.Decal, TweenInfo.new(0.2, Enum.EasingStyle.Quad), { Transparency = 0 }):Play()
	TweenService:Create(Visual.BillboardGui.CanvasGroup, TweenInfo.new(0.2, Enum.EasingStyle.Quad), { GroupTransparency = 0 }):Play()
end

local function HideAllPads(Land)
	local BuyPrompts = Land:FindFirstChild("BuyPrompts")
	if not BuyPrompts then
		return
	end

	for _, Pad in pairs(BuyPrompts:GetChildren()) do
		if Pad.Name:find("X") or Pad.Name:find("Y") then
			HidePad(Pad)
		end
	end
end

-- Shows pads toward locked, in-bounds neighbors of the chunk; hides every other pad.
--
-- THE ONE PLACE THAT DECIDES WHETHER A PAD IS ON OFFER, and it records that decision in an "Offered"
-- attribute rather than leaving the rest of the file to infer it. Two other places act on pads - the
-- touch handler and the standing poll - and both used to guess:
--   * OnPadTouched read Visual.Decal.Transparency == 1, but HidePad TWEENS that over 0.2s, so a pad
--     being hidden still read as visible for the length of the tween.
--   * the standing poll checked nothing at all, so a player stood on a suppressed pad fed it anyway.
-- One decision, three readers, no race.
local function RefreshPads(Land, FromX, FromY)
	local BuyPrompts = Land:FindFirstChild("BuyPrompts")
	if not BuyPrompts then
		return
	end

	local FromCoords = PlotExpansionUtils.ToCoords(FromX, FromY)

	for _, Pad in pairs(BuyPrompts:GetChildren()) do
		if Pad.Name:find("X") or Pad.Name:find("Y") then
			local TargetX, TargetY = GetPadTarget(Pad, FromX, FromY)

			if TargetX then
				local TargetCoords = PlotExpansionUtils.ToCoords(TargetX, TargetY)
				-- Asked of the island this TILE belongs to, not of the local player's - otherwise a
				-- visitor's ring would hide every pad the VISITOR happens to have bought at home and
				-- offer the ones they have not. For the local player Land.Parent IS LandFolder, so this
				-- is the same question it always asked.
				local OwningFolder = Land.Parent or LandFolder
				local AlreadyUnlocked = OwningFolder:FindFirstChild(TargetCoords) ~= nil
				local InBounds = PlotExpansionUtils.IsWithinBounds(TargetX, TargetY)
				local HasAuthoredTile = HasPlotAsset(TargetCoords)

				-- THE TERRACE RULE. A pad may only point at ground on the same level as the tile it
				-- sits on, so the island's three levels read as levels instead of as a wall you can
				-- buy straight up the side of. The exception is a ramp tile's own pad, which is the
				-- sanctioned way up - checked here per EDGE rather than per target, because the whole
				-- point is that the same plot is offered from the ramp and not from beside it.
				-- The server refuses the same crossing; this only decides what is drawn.
				local Connected = PlotLevelUtils.AreConnected(FromCoords, TargetCoords)

				if not AlreadyUnlocked and InBounds and HasAuthoredTile and Connected then
					Pad:SetAttribute("Offered", true)
					ShowPad(Pad, TargetCoords)
				else
					Pad:SetAttribute("Offered", false)
					HidePad(Pad)
				end
			end
		end
	end
end

local function RefreshCurrentPlotPads()
	if not OnPlot or CurrentX == nil or CurrentY == nil then
		return
	end

	local Land = LandFolder:FindFirstChild(PlotExpansionUtils.ToCoords(CurrentX, CurrentY))
	if Land then
		RefreshPads(Land, CurrentX, CurrentY)
	end
end

local function StripTagsRecursive(Instance)
	for _, Tag in ipairs(CollectionService:GetTags(Instance)) do
		CollectionService:RemoveTag(Instance, Tag)
	end

	for _, Descendant in ipairs(Instance:GetDescendants()) do
		for _, Tag in ipairs(CollectionService:GetTags(Descendant)) do
			CollectionService:RemoveTag(Descendant, Tag)
		end
	end
end

local function PrepareRiseVisualClone(Land)
	local Clone = Land:Clone()
	Clone.Name = Land.Name .. "_RiseVisual"
	Clone:SetAttribute("ResourceNodeVisual", true)
	Clone:SetAttribute("PlotRiseVisual", true)
	StripTagsRecursive(Clone)

	local BuyPrompts = Clone:FindFirstChild(PlotExpansionConfig.BuyPromptsName)
	if BuyPrompts then
		BuyPrompts:Destroy()
	end

	for _, Descendant in ipairs(Clone:GetDescendants()) do
		Descendant:SetAttribute("ResourceNodeVisual", true)
		if Descendant:IsA("BasePart") then
			Descendant.Anchored = true
			Descendant.CanCollide = false
			Descendant.CanTouch = false
			Descendant.CanQuery = false
			Descendant.LocalTransparencyModifier = 0
		end
	end

	ResolvePrimaryPart(Clone)
	return Clone
end

-- Particle burst on the pad the moment a plot is bought. The asset is an Attachment, which cannot
-- live in the world on its own, so it is parented to a throwaway anchored holder part at the pad.
-- Cleanup outlives the longest particle so nothing is cut off mid-flight.
-- The pad's own particles, held open while materials are flying into it.
--
-- Deposits arrive every tick, and each batch is in the air for a moment afterwards, so a fresh burst
-- per tick would stack a new emitter every 0.14s and leave a pile of them cleaning up separately.
-- Instead one emitter per pad is kept alive and its deadline is EXTENDED by each new batch, so the
-- effect runs continuously while the player is feeding and stops shortly after the last icon lands.
local ActivePadVfx = {}

local function PlayDepositPadVfx(Key, Origin, Seconds)
	local Existing = ActivePadVfx[Key]
	if Existing then
		-- Already running: just push its end time out to cover this batch too.
		Existing.Deadline = math.max(Existing.Deadline, os.clock() + Seconds)
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(PlotExpansionConfig.ExpandVfxFolderName or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(PlotExpansionConfig.ExpandVfxName or "Expand")
	if not Template or not Template:IsA("Attachment") then
		return
	end

	local Holder = Instance.new("Part")
	Holder.Name = "_DepositPadVfx"
	Holder.Size = Vector3.new(0.2, 0.2, 0.2)
	Holder.Transparency = 1
	Holder.Anchored = true
	Holder.CanCollide = false
	Holder.CanQuery = false
	Holder.CanTouch = false
	Holder.CastShadow = false
	Holder.Locked = true
	Holder.CFrame = CFrame.new(Origin + Vector3.new(0, PlotExpansionConfig.ExpandVfxHeight or 0.5, 0))

	local Attachment = Template:Clone()
	Attachment.Parent = Holder

	local Emitters = {}
	local LongestLifetime = 0
	for _, Descendant in ipairs(Attachment:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Emitters[#Emitters + 1] = Descendant
			Descendant.Enabled = true
			LongestLifetime = math.max(LongestLifetime, Descendant.Lifetime.Max)
		end
	end

	if #Emitters == 0 then
		Holder:Destroy()
		return
	end

	Holder.Parent = workspace

	local Entry = { Holder = Holder, Deadline = os.clock() + Seconds }
	ActivePadVfx[Key] = Entry

	task.spawn(function()
		while os.clock() < Entry.Deadline and Holder.Parent do
			RunService.Heartbeat:Wait()
		end

		for _, Emitter in ipairs(Emitters) do
			if Emitter.Parent then
				Emitter.Enabled = false
			end
		end

		ActivePadVfx[Key] = nil
		-- Outlives the last particle rather than cutting it off the moment the deadline passes.
		Debris:AddItem(Holder, LongestLifetime + 0.25)
	end)
end

local function PlayExpandVfx(Origin)
	if typeof(Origin) ~= "Vector3" then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(PlotExpansionConfig.ExpandVfxFolderName or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(PlotExpansionConfig.ExpandVfxName or "Expand")
	if not Template or not Template:IsA("Attachment") then
		return
	end

	local Holder = Instance.new("Part")
	Holder.Name = "_ExpandVfx"
	Holder.Size = Vector3.new(0.2, 0.2, 0.2)
	Holder.Transparency = 1
	Holder.Anchored = true
	Holder.CanCollide = false
	Holder.CanQuery = false
	Holder.CanTouch = false
	Holder.CastShadow = false
	Holder.Locked = true
	Holder.CFrame = CFrame.new(Origin + Vector3.new(0, PlotExpansionConfig.ExpandVfxHeight or 0.5, 0))

	local Attachment = Template:Clone()
	Attachment.Parent = Holder

	local Emitters = {}
	local LongestLifetime = 0
	for _, Descendant in ipairs(Attachment:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Emitters[#Emitters + 1] = Descendant
			Descendant.Enabled = true
			LongestLifetime = math.max(LongestLifetime, Descendant.Lifetime.Max)
		end
	end

	if #Emitters == 0 then
		Holder:Destroy()
		return
	end

	Holder.Parent = workspace

	local ActiveSeconds = PlotExpansionConfig.ExpandVfxSeconds or 0.15
	task.delay(ActiveSeconds, function()
		for _, Emitter in ipairs(Emitters) do
			if Emitter.Parent then
				Emitter.Enabled = false
			end
		end
	end)

	Debris:AddItem(Holder, ActiveSeconds + LongestLifetime + 0.25)
end

-- Rise animation for a freshly bought tile. The tile's Model replicates before its parts finish
-- streaming in, so the real replicated tile is never moved by the client. It stays hidden/frozen at
-- its server-final frame while a local visual clone rises; then the clone is destroyed and the real
-- tile is revealed. That avoids every class of per-part/client pivot edits breaking nested models.
-- The point on a tile's WALKABLE SURFACE, centred horizontally.
--
-- Not the pivot. A tile's PrimaryPart is a 101 stud deep ground slab, and a Model's pivot sits at its
-- CENTRE - roughly 50 studs below the surface you stand on. Launching from the pivot put the firework
-- underground and burst it inside the slab, which is why it was never visible over a plot while the
-- merchant's, fired from a pad sitting on the surface, worked fine.
--
-- Called after the rise has finished, so every part is present and no waiting is needed.
local function ResolveSettledSurface(Land)
	local Primary = Land.PrimaryPart or ResolvePrimaryPart(Land) or Land:FindFirstChild("Land")
	if not Primary or not Primary:IsA("BasePart") then
		return nil
	end

	-- Top face of the slab: its centre plus half its own height.
	return Vector3.new(
		Primary.Position.X,
		Primary.Position.Y + (Primary.Size.Y / 2),
		Primary.Position.Z
	)
end

-- Delegates to the shared effect so the merchant can fire the same firework without a second copy
-- of the launch logic. The timings stay here, in this system's config, rather than being baked into
-- the effect - the merchant tunes its own.
local function PlayFireworkVfx(Origin)
	FireworkEffect.Play(Origin, {
		AssetFolder = PlotExpansionConfig.FireworkVfxFolderName,
		AssetName = PlotExpansionConfig.FireworkVfxName,
		StartHeight = PlotExpansionConfig.FireworkStartHeight,
		LaunchStuds = PlotExpansionConfig.FireworkLaunchStuds,
		LaunchSeconds = PlotExpansionConfig.FireworkLaunchSeconds,
		BurstSeconds = PlotExpansionConfig.FireworkBurstSeconds,
		FlySeconds = PlotExpansionConfig.FireworkFlySeconds,
		Count = PlotExpansionConfig.FireworkCount,
		SpreadStuds = PlotExpansionConfig.FireworkSpreadStuds,
		StaggerSeconds = PlotExpansionConfig.FireworkStaggerSeconds,
		HeightVariance = PlotExpansionConfig.FireworkHeightVariance,
	})
end

local function RunRiseTween(Land)
	Land:SetAttribute("Tweening", true)

	local TweenTime = PlotExpansionConfig.RiseTweenSeconds
	local Depth = PlotExpansionConfig.RiseTweenDepth

	-- Authoritative from the server; never derived from a partially-replicated model.
	local EndPivot = Land:GetAttribute("RisePivot") or Land:GetPivot()
	local StartPivot = CFrame.new(0, -Depth, 0) * EndPivot
	local ExpectedParts = tonumber(Land:GetAttribute("ExpectedParts")) or 0

	local PartStates = {}

	local function HandlePart(Part)
		if PartStates[Part] then
			return
		end

		-- Collision is deliberately left alone. The real tile already sits at its server-final pivot for
		-- the whole rise, so its authored collision is correct the entire time. Clearing it opened a
		-- window with no floor, and restoring a client-OBSERVED CanCollide could write a mid-stream
		-- `false` back permanently, leaving a hole you fall through. Same failure class as Anchored in
		-- v0.3.8 and LocalTransparencyModifier in v0.3.10: force, never restore what the client saw.
		PartStates[Part] = true
		Part.Anchored = true
		Part.LocalTransparencyModifier = 1
	end

	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			HandlePart(Descendant)
		end
	end

	local DescendantEvent = Land.DescendantAdded:Connect(function(Child)
		if Child:IsA("BasePart") then
			HandlePart(Child)
		end
	end)

	-- Wait for the whole tile to replicate (or a safety timeout) so it rises as one complete body.
	local Deadline = os.clock() + 3
	while Land.Parent do
		if ExpectedParts > 0 then
			local Count = 0
			for _, Descendant in ipairs(Land:GetDescendants()) do
				if Descendant:IsA("BasePart") then
					Count += 1
				end
			end
			if Count >= ExpectedParts then
				break
			end
		end

		if os.clock() >= Deadline then
			break
		end

		RunService.Heartbeat:Wait()
	end

	if not Land.Parent then
		DescendantEvent:Disconnect()
		return
	end

	-- Ensure PrimaryPart is set so PivotTo and EndPivot share the same reference frame.
	ResolvePrimaryPart(Land)
	local RiseVisual = PrepareRiseVisualClone(Land)
	RiseVisual:PivotTo(StartPivot)
	RiseVisual.Parent = workspace

	-- No stand-in floor collider is needed: the real tile keeps its own collision for the whole rise,
	-- which covers the complete authored footprint instead of just the PrimaryPart's.

	local PivotValue = Instance.new("CFrameValue")
	PivotValue.Value = StartPivot

	local PivotConnection = PivotValue:GetPropertyChangedSignal("Value"):Connect(function()
		if RiseVisual.Parent then
			RiseVisual:PivotTo(PivotValue.Value)
		end
	end)

	local RiseTween = TweenService:Create(
		PivotValue,
		TweenInfo.new(TweenTime, Enum.EasingStyle.Back, Enum.EasingDirection.Out),
		{ Value = EndPivot }
	)
	RiseTween:Play()
	RiseTween.Completed:Wait()

	DescendantEvent:Disconnect()
	PivotConnection:Disconnect()
	PivotValue:Destroy()

	if RiseVisual.Parent then
		RiseVisual:Destroy()
	end

	for Part in pairs(PartStates) do
		if Part.Parent then
			Part.LocalTransparencyModifier = 0
			Part.Anchored = true
		end
	end

	for _, Descendant in ipairs(Land:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			Descendant.LocalTransparencyModifier = 0
			Descendant.Anchored = true
		end
	end

	if Land.Parent then
		Land:SetAttribute("Tweening", false)

		-- Fired HERE, at the end of the rise, rather than when the tile arrived. The tile spends the
		-- whole 0.35s rise climbing into place while the firework takes 0.45s to reach its apex, so
		-- launching on arrival put the rocket over ground that had not appeared yet - which is what
		-- made it look intermittent. Waiting means the burst always happens over finished land.
		local Position = ResolveSettledSurface(Land)
		if Position then
			PlayExpandVfx(Position)
			PlayFireworkVfx(Position)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Notable plot unlock banner
-- ---------------------------------------------------------------------------------------------

-- No remote is needed: the client already sees the tile arrive with its coord as the Model name and
-- the server's JustBought attribute set, so it can announce the unlock itself. This is cosmetic only
-- and reacts to a purchase the server has already validated and committed.
local function GetUnlockBanner()
	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 15)
	local Banner = GameUI and GameUI:FindFirstChild("PlotUnlockBanner")
	local Content = Banner and Banner:FindFirstChild("Content")

	if Content and Content:FindFirstChild("Title", true) and Content:FindFirstChild("PlotName", true) then
		return Banner, Content
	end

	return nil, nil
end

local function PlayUnlockSound()
	local SoundName = PlotExpansionConfig.UnlockSoundName
	if not SoundName or SoundName == "" then
		return
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(SoundName, true)
	local Character = GetCharacter()
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Template or not Template:IsA("Sound") or not Root then
		return
	end

	-- Cloned rather than played on the template, so a second unlock cannot cut the first one short.
	local Sound = Template:Clone()
	Sound.Parent = Root
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
	Sound:Play()
end

local function ShowUnlockBanner(Entry)
	local Banner, Content = GetUnlockBanner()
	if not Banner then
		return
	end

	-- Token guards against a second unlock landing mid-animation and the earlier timer hiding the
	-- banner out from under the newer one.
	UnlockBannerToken += 1
	local Token = UnlockBannerToken

	Content:FindFirstChild("Title", true).Text = PlotExpansionConfig.UnlockBannerTitle or "UNLOCKED"
	Content:FindFirstChild("PlotName", true).Text = tostring(Entry.Name)

	local Icon = Content:FindFirstChild("Icon")
	if Icon then
		Icon.Image = Entry.Icon or ""
		Icon.Visible = (Entry.Icon ~= nil and Entry.Icon ~= "")
	end

	-- Bubbly entrance: spring up from a smaller scale with Back easing so it overshoots and settles.
	local Scale = Banner:FindFirstChildOfClass("UIScale")
	if not Scale then
		Scale = Instance.new("UIScale")
		Scale.Parent = Banner
	end
	Scale.Scale = PlotExpansionConfig.UnlockPopScale or 0.55

	Content.GroupTransparency = 1
	Banner.Visible = true

	TweenService:Create(Content, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { GroupTransparency = 0 }):Play()
	TweenService:Create(Scale, TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()

	-- Stars burst from the Banner root, not from Content: Content is a CanvasGroup, which renders its
	-- children into a canvas its own size, so sparkles flying outward would be cut off at its edge.
	MenuController.Sparkles(Banner, PlotExpansionConfig.UnlockSparkleCount or 30)
	PlayUnlockSound()

	task.delay(PlotExpansionConfig.UnlockBannerSeconds or 2.5, function()
		if UnlockBannerToken ~= Token or not Content.Parent then
			return
		end

		TweenService:Create(Content, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { GroupTransparency = 1 }):Play()

		task.delay(0.45, function()
			if UnlockBannerToken == Token and Banner.Parent then
				Banner.Visible = false
			end
		end)
	end)
end

-- Announces a biome the FIRST time the player actually expands into it.
--
-- Fired from the land arriving, not from the Mega Tree kill. Beating the tree only makes the biome
-- buyable; setting foot on it is the moment worth celebrating, and it is also when the player is
-- looking at the new ground rather than at an explosion.
--
-- "First" is counted off the Land folder, which holds one model per owned plot: if the tile that just
-- arrived is the only one of its biome, it is the way in.
local function TryAnnounceBiome(Land)
	local Biome = BiomeUtils.GetBiome(Land.Name)
	if not Biome then
		return
	end

	-- The starting biome is never announced - the player begins standing in it.
	if (BiomeConfig.Order or {})[1] == Biome then
		return
	end

	local Folder = Land.Parent
	if not Folder then
		return
	end

	local Count = 0
	for _, Child in ipairs(Folder:GetChildren()) do
		if BiomeUtils.GetBiome(Child.Name) == Biome then
			Count += 1
			if Count > 1 then
				-- Already had a foothold here, so this is just another plot.
				return
			end
		end
	end

	local FadeSeconds = 0.45
	local HoldSeconds = tonumber(BiomeConfig.UnlockBannerSeconds) or 3.2

	-- Queued rather than shown directly: a biome's first plot can easily be a notable plot too, and
	-- both banners are anchored top-centre. Biome takes the lower priority number, so it goes first.
	local function Queue()
		BannerQueue.Enqueue({
			Priority = BannerQueue.Priority.BiomeUnlock,
			Seconds = HoldSeconds + FadeSeconds,
			Show = function()
				ShowBiomeUnlockBanner(Biome)
			end,
		})
	end

	local Delay = tonumber(PlotExpansionConfig.UnlockBannerDelay) or 0
	if Delay <= 0 then
		Queue()
		return
	end

	task.delay(Delay, Queue)
end

local function TryAnnounceUnlock(Land)
	local Notable = PlotExpansionConfig.NotablePlots
	local Entry = Notable and Notable[Land.Name]
	if not Entry then
		return
	end

	-- Queued rather than shown directly, so it can never overlap the material-unlock banner - both are
	-- anchored top-centre and are fired by systems that know nothing about each other. Plot unlocks
	-- take the lower priority number, so if both are waiting the plot one goes first.
	local FadeSeconds = 0.45
	local HoldSeconds = PlotExpansionConfig.UnlockBannerSeconds or 2.5

	local function Queue()
		BannerQueue.Enqueue({
			Priority = BannerQueue.Priority.PlotUnlock,
			Seconds = HoldSeconds + FadeSeconds,
			Show = function()
				ShowUnlockBanner(Entry)
			end,
		})
	end

	-- The delay is applied BEFORE queueing, not inside the slot, so the queue is not held open during
	-- the wait for the Expand sound to finish.
	local Delay = tonumber(PlotExpansionConfig.UnlockBannerDelay) or 0
	if Delay <= 0 then
		Queue()
		return
	end

	task.delay(Delay, Queue)
end

-- Called for every tile that appears, whether freshly bought or streamed back in.
--
-- The "Tweening" attribute MUST end up set either way. ResourceNodeUtils.WaitForOwningTileSettled
-- blocks node registration while it is anything other than false, so a tile that arrives without it
-- stalls every tree on that tile for the full 5s deadline before it can be chopped. Tweening is a
-- CLIENT-only attribute, so it does not survive a stream-out, while the server's JustBought does -
-- which is exactly the combination that produced the delay on plots the player already owned.
local function HandleLandArrived(Land)
	local ShouldAnimate = Land:GetAttribute("JustBought") and not AnimatedPlots[Land.Name]

	if not ShouldAnimate then
		-- Settled as far as anything else is concerned: mark it immediately so node registration is
		-- never left waiting on an attribute that is not coming.
		Land:SetAttribute("Tweening", false)
		return
	end

	AnimatedPlots[Land.Name] = true

	-- The splash. This used to play on the pad touch, back when touching a pad WAS the purchase; now
	-- that a touch only starts a deposit it belongs here, at the moment the land actually appears,
	-- rather than firing on every tick of a fill.
	PlayExpandSound()

	-- Set synchronously, before the spawn, so there is no window where the tile has arrived and the
	-- attribute is still missing.
	Land:SetAttribute("Tweening", true)

	TryAnnounceBiome(Land)
	TryAnnounceUnlock(Land)
	task.spawn(RunRiseTween, Land)
end


-- Feeds a pad for as long as the player is stood on it.
--
-- Driven from a loop rather than from Touched, because Touched fires unreliably for a character that
-- is standing still - the fill would stall the moment the player stopped moving. Stops when they walk
-- off, when the pad goes away, or when the plot completes and the pad is removed with it.
-- The pad currently offering a given coord. The server replies with a coord, not a pad, so this maps
-- back to whichever pad is pointing at it.
local function FindPadForCoords(Coords)
	if CurrentX == nil or CurrentY == nil then
		return nil
	end

	-- Pads hang off each owned tile's BuyPrompts, so this walks the same structure RefreshPads does
	-- rather than assuming a flat list.
	for _, Land in ipairs(LandFolder:GetChildren()) do
		local BuyPrompts = Land:FindFirstChild("BuyPrompts")
		if BuyPrompts then
			for _, Pad in ipairs(BuyPrompts:GetChildren()) do
				if Pad.Name:find("X") or Pad.Name:find("Y") then
					local TargetX, TargetY = GetPadTarget(Pad, CurrentX, CurrentY)
					if TargetX and PlotExpansionUtils.ToCoords(TargetX, TargetY) == Coords then
						return Pad
					end
				end
			end
		end
	end

	return nil
end

-- Rewrites just the progress numbers on one pad.
--
-- Feeding used to call RefreshCurrentPlotPads on every reply, which re-ran ShowPad on every pad -
-- restarting its 0.2s Size tween every 0.14s. The pad's Visual.Size was therefore permanently
-- mid-tween, and since the standing check measures against that Size, the pad's effective footprint
-- was pulsing while the player stood on it. That is why feeding felt like it needed shuffling about.
local function UpdatePadAmounts(Pad, Coords)
	local Visual = Pad and Pad:FindFirstChild("Visual")
	local Canvas = Visual and Visual:FindFirstChild("BillboardGui")
	Canvas = Canvas and Canvas:FindFirstChild("CanvasGroup")
	local Costs = Canvas and Canvas:FindFirstChild("Costs")
	if not Costs then
		return
	end

	local Cost = PlotExpansionUtils.GetPlotCost(Coords, not IsForeignThing(Pad) and LocalPlayer or nil)
	local Deposited = GetDeposited(Coords)

	for _, Row in ipairs(Costs:GetChildren()) do
		local Total = Cost[Row.Name]
		local Amount = Row:IsA("Frame") and Row:FindFirstChild("Amount")
		if Total and Amount then
			local Paid = tonumber(Deposited[Row.Name]) or 0
			Amount.Text = ValueFormatUtils.FormatCompactNumber(math.min(Paid, Total))
				.. "/" .. ValueFormatUtils.FormatCompactNumber(Total)
		end
	end
end

-- Is the player stood on this pad's face? Shared by the feed loop and the poll below so the two can
-- never disagree about what counts as standing on it.
local function IsStandingOnPad(Pad)
	local Visual = Pad and Pad:FindFirstChild("Visual")
	if not Visual or not Visual:FindFirstChild("Decal") or Visual.Decal.Transparency == 1 then
		return false
	end

	local Character = GetCharacter()
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return false
	end

	local Half = Visual.Size * 0.5
	local Local = Visual.CFrame:PointToObjectSpace(Root.Position)
	local Margin = PlotExpansionConfig.DepositEdgeMargin or 1.5

	return math.abs(Local.X) <= (Half.X + Margin)
		and math.abs(Local.Z) <= (Half.Z + Margin)
		and math.abs(Local.Y) <= (PlotExpansionConfig.DepositHeightTolerance or 8)
end

local function StartDepositing(Pad, Coords)
	-- Belt and braces against contributing to another player's plot. Nothing should reach here with a
	-- foreign pad - their ring has no touch handler and PollDepositPads only ever walks the local
	-- LandFolder - but this is the single point every deposit passes through, so the rule is stated where
	-- it cannot be walked around.
	if IsForeignThing(Pad) then
		return
	end

	if Depositing[Pad] or not DepositRemote then
		return
	end

	-- The biome gate, checked HERE rather than at each caller, because BOTH the touch and the standing
	-- poll start feeds. The server drops every deposit for a gated plot (PlotService), so a feed begun
	-- from either one fired the remote every 0.14s, forever, at a wall.
	if not BiomeUtils.CanUnlock(Coords, GetOwnedPlots(), GetDefeatedMegaTrees()) then
		return
	end
	Depositing[Pad] = true
	-- Claimed by the pad actually stood on, so the reply animates this one rather than whichever
	-- pad happens to be found first.
	FeedingPad[Coords] = Pad
	-- Fresh ramp each time the player steps on. Walking off and back should restart the build-up
	-- rather than resuming at full speed.
	FeedDelivered[Pad] = 0

	task.spawn(function()
		local Base = tonumber(PlotExpansionConfig.DepositIntervalSeconds) or 0.14
		local RampAfter = tonumber(PlotExpansionConfig.DepositRampAfterUnits) or 5
		local Factor = tonumber(PlotExpansionConfig.DepositRampFactor) or 0.88
		local Floor = tonumber(PlotExpansionConfig.DepositMinIntervalSeconds) or 0.035

		while Depositing[Pad] and Pad.Parent do
			local Visual = Pad:FindFirstChild("Visual")
			local Character = GetCharacter()
			local Root = Character and Character:FindFirstChild("HumanoidRootPart")

			-- A hidden pad means the plot is no longer buyable from here.
			if not Visual or not Visual:FindFirstChild("Decal") or Visual.Decal.Transparency == 1 or not Root then
				break
			end

			if not IsStandingOnPad(Pad) then
				break
			end

			DepositRemote:FireServer(Coords)

			-- Recomputed every tick from what has actually landed, so the wait tightens as the fill
			-- builds. Compounding rather than linear, so it accelerates instead of easing off.
			local Delivered = FeedDelivered[Pad] or 0
			local Interval = Base
			if Delivered > RampAfter then
				Interval = math.max(Floor, Base * (Factor ^ (Delivered - RampAfter)))
			end

			task.wait(Interval)
		end

		Depositing[Pad] = nil
		FeedDelivered[Pad] = nil
		-- Only release the claim if it is still ours: stepping straight onto another pad for the same
		-- coord will have already claimed it, and clearing blindly would strand that one.
		if FeedingPad[Coords] == Pad then
			FeedingPad[Coords] = nil
		end
	end)
end


-- Touched fires once on arrival and never again while a character stands still, so a feed that
-- stopped for any reason - a momentary pad resize, a hidden frame during a refresh - could only be
-- restarted by stepping off and back on. This poll restarts it on its own, which is what makes
-- standing on a pad feel continuous rather than something to shuffle around on.
local function PollDepositPads()
	if CurrentX == nil or CurrentY == nil then
		return
	end

	-- THE STOOD-ON TILE'S RING ONLY (v3.9.472) [Marc: "get the client fps to 90fps+"]. Every owned tile
	-- carries a ring, but only the current tile's pads are ever shown (TrackStandingChunk hides the rest),
	-- so walking all of them - 960 pads on a 192-tile island, six times a second - was pure overhead. It
	-- also stops a pad on the tile just left, hidden but still marked Offered, from being fed.
	local CurrentLand = LandFolder:FindFirstChild(PlotExpansionUtils.ToCoords(CurrentX, CurrentY))
	for _, Land in ipairs({ CurrentLand }) do
		local BuyPrompts = Land:FindFirstChild("BuyPrompts")
		if BuyPrompts then
			for _, Pad in ipairs(BuyPrompts:GetChildren()) do
				-- Offered, not just present: a pad suppressed by the terrace rule is still a part on
				-- the ground, and without this the player could stand where it is and quietly pour
				-- materials into a plot the server will refuse.
				if (Pad.Name:find("X") or Pad.Name:find("Y")) and not Depositing[Pad] and Pad:GetAttribute("Offered") == true then
					if IsStandingOnPad(Pad) then
						local TargetX, TargetY = GetPadTarget(Pad, CurrentX, CurrentY)
						if TargetX then
							StartDepositing(Pad, PlotExpansionUtils.ToCoords(TargetX, TargetY))
						end
					end
				end
			end
		end
	end
end

local function OnPadTouched(Pad, Hit)
	local Character = GetCharacter()
	if not Character or not Hit:IsDescendantOf(Character) then
		return
	end

	-- Read off the Offered attribute rather than the decal's transparency. HidePad tweens that to 1
	-- over 0.2s, so a pad that had just been suppressed still read as visible for the whole tween and
	-- a touch landing in that window started a deposit anyway.
	if Pad:GetAttribute("Offered") ~= true then
		return
	end

	local Visual = Pad:FindFirstChild("Visual")
	if not Visual or not Visual:FindFirstChild("Decal") then
		return
	end

	if table.find(Debounces, Pad) then
		return
	end
	table.insert(Debounces, Pad)

	if CurrentX ~= nil and CurrentY ~= nil then
		local TargetX, TargetY = GetPadTarget(Pad, CurrentX, CurrentY)

		if TargetX then
			local TargetCoords = PlotExpansionUtils.ToCoords(TargetX, TargetY)

			-- A gated pad answers with DIRECTIONS instead of a deposit, from the same shared call the pad
			-- drew its message with - so what it points at and what it says can never disagree.
			--
			-- A BRANCH, not an early return: the debounce this function took on the way in is released at
			-- the bottom, and returning from here would leave the pad permanently deaf to being stepped on.
			if not BiomeUtils.CanUnlock(TargetCoords, GetOwnedPlots(), GetDefeatedMegaTrees()) then
				GuideForLockedPlot(TargetCoords)
			else
				-- Feeding rather than buying. The server takes whatever can be spared each tick and banks
				-- it, so standing here with a partial stack still makes progress; it completes the purchase
				-- itself once nothing is outstanding. No affordability check here - being short is a valid
				-- outcome now, not an error.
				StartDepositing(Pad, TargetCoords)
			end
		end
	end

	-- Short debounce only, so stepping off and back on can restart the feed.
	task.delay(0.2, function()
		local Index = table.find(Debounces, Pad)
		if Index then
			table.remove(Debounces, Index)
		end
	end)
end

-- Blocks until the tile's parts have actually arrived.
--
-- THIS IS THE ONE THAT MATTERED MOST. SetupBuyPrompts is driven from LandFolder.ChildAdded, which
-- fires the instant the tile MODEL is parented - and a Model replicates before its BaseParts do. Every
-- measurement placement makes (which part is the slab, where its edges are, what is under each pad)
-- was therefore being taken against a tile that was still arriving, so the answer depended on which
-- parts happened to have landed that frame. That is the real source of the "most of them are wrong,
-- differently each time" behaviour, and no amount of tuning the surface rule could have fixed it.
--
-- ExpectedParts is authoritative but the server only stamps it on JustBought tiles, so tiles restored
-- on join fall back to waiting for the count to stop changing.
local function WaitForTileSettled(Land)
	local Expected = tonumber(Land:GetAttribute("ExpectedParts"))
	-- WITH A KNOWN COUNT, WAIT FOR IT (v3.9.405). Every tile carries ExpectedParts now, so "stopped changing"
	-- is only the fallback for a tile without one: a pause in replication on a busy server read as settled,
	-- and pads measured half a tile stacked at its centre. A known count also earns a longer deadline,
	-- because then we KNOW the tile is still arriving.
	local Deadline = os.clock() + (Expected
		and (tonumber(PlotExpansionConfig.BuyPromptSettleSecondsKnown) or 20)
		or (tonumber(PlotExpansionConfig.BuyPromptSettleSeconds) or 5))
	local LastCount, StableTicks = -1, 0

	while os.clock() < Deadline and Land.Parent do
		local Count = 0
		for _, Descendant in ipairs(Land:GetDescendants()) do
			if Descendant:IsA("BasePart") then
				Count += 1
			end
		end

		if Expected and Count >= Expected then
			return true
		end

		if not Expected and Count > 0 and Count == LastCount then
			StableTicks += 1
			if StableTicks >= 3 then
				return true
			end
		else
			StableTicks = 0
		end

		LastCount = Count
		task.wait(0.1)
	end

	-- Timed out. Placing against whatever arrived still beats never showing a pad, and the slab
	-- fallback in PlacePadOnSurface keeps the result sane.
	return Land.Parent ~= nil
end

local function BuildBuyPrompts(Land)
	local GameAssets = GetGameAssetsFolder()
	local BuyPrompts = GameAssets:WaitForChild(PlotExpansionConfig.BuyPromptsName):Clone()

	local Slab = ResolveLandSlab(Land)
	local PromptOrigin = BuyPrompts:FindFirstChild("Origin")
	if PromptOrigin and PromptOrigin:IsA("BasePart") then
		BuyPrompts.PrimaryPart = PromptOrigin
	end

	-- The pad ring is GRID-aligned, not tile-aligned. Authored tiles are modelled at different yaws
	-- (most at 180, but corner/edge tiles at 0 or -90 to fit the island silhouette), so pivoting the
	-- ring to the tile's own CFrame carried that authoring rotation through and put the +X/-X/+Y/-Y
	-- pads on the wrong edges. Take POSITION from the tile and ROTATION from the island Origin: for a
	-- 180-authored tile this is identical to the old behaviour, and it corrects every other tile.
	local AnchorPosition = Slab and Slab.Position or Land:GetPivot().Position
	-- The Origin of the island THIS TILE belongs to. Identical to the module's own Origin for the local
	-- player; on a visitor's read-only ring it is what keeps the pads square to their island instead of
	-- twisted by the difference between two islands' headings.
	BuyPrompts:PivotTo(CFrame.new(AnchorPosition) * GetHorizontalRotation(GetOriginFor(Land).CFrame))

	-- Pads are re-seated from the SLAB'S OWN footprint rather than left at the template's hardcoded
	-- 12 studs. For a standard 30-stud tile the two agree exactly, so nothing moves; it is the tiles
	-- that are not standard that this fixes - "2,0" authors its slab 10.9 studs off the tile centre, so
	-- the fixed offset put its pads well inside one edge and hanging off the other. That is the "pads
	-- not at the land edges" case.
	-- Captured ONCE, before anything moves. Model:GetPivot() falls back to the bounding-box centre when
	-- PrimaryPart is unset, so reading it inside the loop would let each pad we move shift the frame the
	-- next pad is measured against - the pads would walk away from the tile one at a time.
	local RingFrame = BuyPrompts:GetPivot()

	local Inset = tonumber(PlotExpansionConfig.BuyPromptEdgeInset) or 3
	local Reach = Slab
		and Vector3.new(
			math.max(1, SlabExtentAlong(Slab, RingFrame.RightVector) - Inset),
			0,
			math.max(1, SlabExtentAlong(Slab, RingFrame.LookVector) - Inset)
		)
		or nil

	local SlabTop = Slab and (Slab.Position.Y + (Slab.Size.Y / 2)) or nil
	local InwardStep = math.max(0.5, tonumber(PlotExpansionConfig.BuyPromptInwardStep) or 2)

	for _, Pad in pairs(BuyPrompts:GetChildren()) do
		if Pad.Name:find("X") or Pad.Name:find("Y") then
			if Pad:IsA("BasePart") then
				if Reach then
					-- Keep the pad's authored direction from the ring centre, but push it out to the
					-- slab's real edge. Measured in the ring's own frame so tile yaw is already handled.
					local Local = RingFrame:PointToObjectSpace(Pad.Position)
					local DirectionX = math.abs(Local.X) > 0.001 and math.sign(Local.X) or 0
					local DirectionZ = math.abs(Local.Z) > 0.001 and math.sign(Local.Z) or 0

					-- WALKED INWARD until there is ground under the pad, rather than trusted at full
					-- reach. The slab is a bounding BOX and the visible land can stop well short of it -
					-- coastal tiles are cut back to the shoreline - so the outermost point is not always
					-- on the island. Without this a pad over the sea still gets placed, at slab height,
					-- and reads as floating on the water.
					-- The walk ALWAYS ends at the ring centre if nothing else worked, never wherever the
					-- last step happened to land. Stopping one step short left the pads on "0,-1" hanging
					-- over the sea: that tile's slab is authored CanCollide = false, so there is no solid
					-- ground anywhere along its edge and the search ran out mid-air. The centre of the tile
					-- is the one place a pad can always fall back to.
					local Distance = math.max(Reach.X, Reach.Z)
					while true do
						local Target = RingFrame * CFrame.new(
							DirectionX * math.min(Reach.X, Distance),
							Local.Y,
							DirectionZ * math.min(Reach.Z, Distance)
						)
						MovePartTree(Pad, CFrame.new(Target.Position) * (Pad.CFrame - Pad.Position))

						if not SlabTop or Distance <= 0 or FindPadSurfaceY(Pad, Land, SlabTop) then
							break
						end

						Distance = math.max(0, Distance - InwardStep)
					end
				end

				PlacePadOnSurface(Land, Pad, Slab)
				-- Hidden BEFORE parenting, so a pad never renders in its authored visible state.
				SnapPadHidden(Pad)
			end
		end
	end

	BuyPrompts.Parent = Land

	-- NO TOUCH HANDLER ON SOMEBODY ELSE'S RING. Touching is what starts a deposit, and a visitor does not
	-- contribute - so the wire is never connected rather than connected and then refused. StartDepositing
	-- refuses foreign pads as well; this is the half that means the refusal never has to run.
	if IsForeignThing(Land) then
		return
	end

	for _, Pad in pairs(BuyPrompts:GetChildren()) do
		if Pad.Name:find("X") or Pad.Name:find("Y") then
			Pad.Touched:Connect(function(Hit)
				OnPadTouched(Pad, Hit)
			end)
		end
	end
end

-- Deferred so the tile can finish replicating first. Pads ship hidden, so arriving a fraction of a
-- second later costs nothing visually - and it is the difference between measuring the tile and
-- guessing at it.
local function SetupBuyPrompts(Land)
	task.spawn(function()
		if not WaitForTileSettled(Land) then
			return
		end

		if Land:FindFirstChild(PlotExpansionConfig.BuyPromptsName) then
			return
		end

		BuildBuyPrompts(Land)
		RefreshCurrentPlotPads()
	end)
end

-- A READ-ONLY RING ON THE ISLAND YOU ARE VISITING (v3.8.53).
--
-- Pads are built per TILE, and only ever on the local player's Land, so another player's island showed
-- nothing at all - no sign of what they were saving toward or where their island was going next. Marc
-- asked for them to be visible, without a visitor being able to put anything in.
--
-- ONE TILE AT A TIME, THE NEAREST ONE, which is what your own island does: TrackStandingChunk draws the
-- ring for the chunk you are standing on and nothing else. Lighting up a whole foreign perimeter at
-- once would be a different feature, and a noisier one.
--
-- FOUND BY DISTANCE rather than by the chunk maths, because that maths derives a coordinate from the
-- character's offset to the LOCAL island's Origin - a number that means nothing while you are standing
-- on somebody else's island.
local ForeignPadRange = 60 -- studs from the character to a foreign tile before its ring is drawn
local ForeignTileShown = nil

local function RefreshForeignPads()
	local Character = GetCharacter()
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	local PlotsContainer = Plot and Plot.Parent

	local Nearest, NearestDistance = nil, nil

	if Root and PlotsContainer then
		for _, OtherPlot in ipairs(PlotsContainer:GetChildren()) do
			if OtherPlot.Name ~= LocalPlayer.Name then
				local Folder = OtherPlot:FindFirstChild("Land")
				for _, Tile in ipairs(Folder and Folder:GetChildren() or {}) do
					if PlotExpansionUtils.ParseCoords(Tile.Name) then
						local Ok, Pivot = pcall(function()
							return Tile:GetPivot().Position
						end)
						if Ok then
							local Distance = (Pivot - Root.Position).Magnitude
							if Distance <= ForeignPadRange and (NearestDistance == nil or Distance < NearestDistance) then
								Nearest, NearestDistance = Tile, Distance
							end
						end
					end
				end
			end
		end
	end

	-- Walked away, or moved to a different tile: put the last one away first, or its pads stay lit
	-- behind you.
	if ForeignTileShown and ForeignTileShown ~= Nearest and ForeignTileShown.Parent then
		HideAllPads(ForeignTileShown)
	end

	ForeignTileShown = Nearest
	if not Nearest then
		return
	end

	if not Nearest:FindFirstChild(PlotExpansionConfig.BuyPromptsName) then
		-- Built asynchronously - SetupBuyPrompts waits for the tile's parts to settle before measuring
		-- anything - so the ring is drawn by a later pass rather than this one.
		SetupBuyPrompts(Nearest)
		return
	end

	local X, Y = PlotExpansionUtils.ParseCoords(Nearest.Name)
	if X then
		RefreshPads(Nearest, X, Y)
	end
end

-- Chunk tracking ported from Timber 2: derives the stood-on chunk from the character's
-- offset to the island Origin and refreshes pads whenever the chunk changes.
local function TrackStandingChunk()
	local Character = GetCharacter()
	if not Character or not Character.PrimaryPart then
		return
	end

	local OriginFrame = CFrame.new(Origin.Position) * GetHorizontalRotation(Origin.CFrame)
	local RelativePosition = OriginFrame:PointToObjectSpace(Character.PrimaryPart.Position)
	local CoordX = math.floor((-RelativePosition.X + (PlotSize / 2)) / PlotSize)
	local CoordY = math.floor((-RelativePosition.Z + (PlotSize / 2)) / PlotSize)

	if tostring(CoordX) == "-0" then
		CoordX = 0
	end
	if tostring(CoordY) == "-0" then
		CoordY = 0
	end

	local StandingLand = LandFolder:FindFirstChild(PlotExpansionUtils.ToCoords(CoordX, CoordY))

	if StandingLand and (CurrentX ~= CoordX or CurrentY ~= CoordY) then
		OnPlot = true

		local LastLand = (CurrentX ~= nil and CurrentY ~= nil)
			and LandFolder:FindFirstChild(PlotExpansionUtils.ToCoords(CurrentX, CurrentY))
		if LastLand then
			HideAllPads(LastLand)
		end

		CurrentX = CoordX
		CurrentY = CoordY

		RefreshPads(StandingLand, CurrentX, CurrentY)
	elseif not StandingLand and OnPlot then
		OnPlot = false

		local LastLand = (CurrentX ~= nil and CurrentY ~= nil)
			and LandFolder:FindFirstChild(PlotExpansionUtils.ToCoords(CurrentX, CurrentY))
		if LastLand then
			HideAllPads(LastLand)
		end

		CurrentX = CoordX
		CurrentY = CoordY
	end
end

-- Forces every notable-plot icon resident before any of them is ever needed.
--
-- Without this the icon is only ever asked for at the instant the banner appears, so the FIRST unlock
-- of a session shows the text with an empty icon slot that fills in a beat later - which is exactly
-- the moment it most wants to look finished.
--
-- Preloaded through a real ImageLabel rather than by passing the id string: PreloadAsync resolves the
-- content properties of INSTANCES reliably, and a throwaway label costs nothing. The labels are
-- parented to the banner's own ScreenGui so they share its rendering context, and destroyed after.
local function PreloadUnlockIcons()
	local Notable = PlotExpansionConfig.NotablePlots
	if not Notable then
		return
	end

	local Banner = GetUnlockBanner()
	local Parent = Banner and Banner.Parent
	if not Parent then
		return
	end

	local Holders = {}
	local Seen = {}

	for _, Entry in pairs(Notable) do
		local Icon = Entry and Entry.Icon
		if typeof(Icon) == "string" and Icon ~= "" and not Seen[Icon] then
			Seen[Icon] = true

			local Holder = Instance.new("ImageLabel")
			Holder.Name = "_IconPreload"
			Holder.Image = Icon
			-- Invisible and zero-sized: it must not draw, only load.
			Holder.Visible = false
			Holder.Size = UDim2.fromOffset(1, 1)
			Holder.BackgroundTransparency = 1
			Holder.Parent = Parent
			Holders[#Holders + 1] = Holder
		end
	end

	if #Holders == 0 then
		return
	end

	pcall(function()
		ContentProvider:PreloadAsync(Holders)
	end)

	for _, Holder in ipairs(Holders) do
		Holder:Destroy()
	end
end

function PlotExpansionController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	-- Warmed here rather than lazily inside ShowPad, which is on the pad path and must never yield.
	--
	-- Wired to RefreshPads first, so a biome unlocking mid-session redraws its pads immediately instead
	-- of leaving them greyed out.
	RefreshPadsSoon = function()
		task.defer(function()
			pcall(RefreshPads)
		end)
	end
	WatchDefeatedMegaTrees()

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		BuyPlotRemote = Communication:WaitForChild("GAME"):WaitForChild("Plots"):WaitForChild("BuyPlot")
		DepositRemote = Communication:WaitForChild("GAME"):WaitForChild("Plots"):WaitForChild("DepositPlot")

		-- The server reports exactly what it took, so the icons that fly in match what was actually
		-- spent rather than what the client hoped to spend.
		DepositRemote.OnClientEvent:Connect(function(Coords, Taken)
			if type(Taken) ~= "table" then
				return
			end

			-- The pad being fed, not merely a pad offering this coord. Falls back to the lookup only
			-- if the claim has gone, so a deposit still animates somewhere sensible.
			local Pad = FeedingPad[Coords]
			if not Pad or not Pad.Parent then
				Pad = FindPadForCoords(Coords)
			end
			local Visual = Pad and Pad:FindFirstChild("Visual")
			if not Visual then
				return
			end

			local Destination = Visual.Position + Vector3.new(0, 2, 0)
			local Longest = 0

			-- Counted from the CONFIRMED amounts, which is what makes the ramp track a real deposit.
			local Moved = 0
			for _, Amount in pairs(Taken) do
				Moved += tonumber(Amount) or 0
			end
			if Moved > 0 and FeedDelivered[Pad] then
				FeedDelivered[Pad] += Moved
			end

			for MaterialName, Amount in pairs(Taken) do
				-- CURRENCY LINES FLY TOO, but they need their icon from config rather than the item catalog,
				-- which has no Cash entry - without this a cash deposit moved silently and invisibly.
				local IsCurrency = PlotExpansionConfig.CurrencyIcons
					and PlotExpansionConfig.CurrencyIcons[MaterialName] ~= nil
				local Entry = ItemCatalog.Items[MaterialName]
				local Image = IsCurrency and PlotExpansionConfig.CurrencyIcons[MaterialName]
					or (Entry and Entry.Image)

				if Image then
					-- One icon per UNIT is right for materials, where a chunk is at most DepositMaxPerTick.
					-- A cash chunk is a thirtieth of the whole line, so on a 40,000 plot it is over a
					-- thousand - hence a separate ceiling on how many coins one tick may throw.
					local Count = IsCurrency
						and math.clamp(Amount, 1, PlotExpansionConfig.DepositMaxPerTick or 20)
						or Amount

					DepositFlyEffect.Play(Destination, Image, Count, PlotExpansionConfig.DepositPopSoundName)
					Longest = math.max(Longest, DepositFlyEffect.GetDuration(Count))
				end
			end

			-- Held open for exactly as long as this batch is in the air, so the pad is visibly
			-- receiving while the icons travel rather than puffing once and going quiet.
			if Longest > 0 then
				PlayDepositPadVfx(Pad, Destination, Longest)
			end

			-- Only this pad's numbers, not a full rebuild. A full refresh here restarts every pad's
			-- tweens mid-feed and makes the pad the player is stood on physically resize under them.
			UpdatePadAmounts(Pad, Coords)
		end)

		local GameWorld = workspace:WaitForChild("GAME")
		local PlotsContainer = GameWorld:WaitForChild(PlotExpansionConfig.PlotsFolderName)
		Plot = PlotsContainer:WaitForChild(LocalPlayer.Name)
		Origin = Plot:WaitForChild("Origin")
		LandFolder = Plot:WaitForChild("Land")

		InventoryClient.Start()

		-- The banner is left visible in StarterGui for design work; hide it until something unlocks.
		local Banner = GetUnlockBanner()
		if Banner then
			Banner.Visible = false
		end

		-- Spawned rather than awaited: preloading yields on the network, and nothing below it should
		-- wait on an icon to finish downloading before plots can be set up.
		task.spawn(PreloadUnlockIcons)

		for _, Land in pairs(LandFolder:GetChildren()) do
			if PlotExpansionUtils.ParseCoords(Land.Name) then
				SetupBuyPrompts(Land)
				HandleLandArrived(Land)
			end
		end

		LandFolder.ChildAdded:Connect(function(Land)
			if not PlotExpansionUtils.ParseCoords(Land.Name) then
				return
			end

			SetupBuyPrompts(Land)
			HandleLandArrived(Land)

			-- The errand is done: the plot the guide was pointing at has just been bought. Dropping the
			-- latch here stops a stale highlight appearing on some other pad later.
			if PlotGuideController.GetTargetCoords() == Land.Name then
				PlotGuideController.Clear()
			end

			RefreshCurrentPlotPads()
		end)

		InventoryClient.BindToInventoryUpdate():Connect(function()
			RefreshCurrentPlotPads()
		end)

		RunService.RenderStepped:Connect(TrackStandingChunk)

		-- Restarts a feed whenever the player is stood on a pad and one is not already running.
		-- Throttled rather than every frame: it walks the owned tiles, and a feed only ever needs to
		-- resume within a fraction of a second to feel continuous.
		local PollAccumulator = 0
		RunService.Heartbeat:Connect(function(DeltaTime)
			PollAccumulator += DeltaTime
			if PollAccumulator < 0.15 then
				return
			end
			PollAccumulator = 0

			PollDepositPads()
		end)

		-- Visiting rings, on their own slower clock. Nothing about them is interactive, so a pass every
		-- half second is plenty - and it walks every other player's tiles, which is the one loop here
		-- whose cost grows with the number of people in the server.
		task.spawn(function()
			while true do
				task.wait(0.5)
				RefreshForeignPads()
			end
		end)
	end)
end

return PlotExpansionController
