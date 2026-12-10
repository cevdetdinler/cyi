-- ResourceNodeController.luau
-- Client feel for resource nodes. The server owns ResourceState; this controller renders exactly
-- one local visual model per live node under a dedicated "_ResourceVisual" folder.
--
-- VISUAL CONTRACT
--   State 0 is the real authored node model left in place under the plot tile.
--   States 1..N clone from Assets.GAME.ResourceNodeAssets.<Category>.<Node>.DestroyedStates.
--   Every state is aligned by PrimaryPart CFrame against the authored node PrimaryPart CFrame.
--   Visual clones are marked ResourceNodeVisual and stripped of ResourceNode_* tags so they never
--   register as a second tree. The full/default tree is never reparented into _ResourceVisual.
--
-- COLLISION CONTRACT
--   Collision always follows what is DRAWN. Hiding the authored model also drops its CanCollide /
--   CanQuery / CanTouch (restored from the captured authored values when it comes back), and each
--   destroyed-state clone keeps its template's authored collision. So the stump is solid, the
--   chopped-away tree is not, and there is never an invisible full tree left standing to hover on.
--
-- INPUT CONTRACT
--   Hold-to-chop. Pressing anywhere on screen starts swinging and holding keeps it going. There is
--   no aiming step and the click target is never read - the swing is driven by the INPUT alone, so
--   the axe swings whenever a tool is held, whether or not anything is in range. Hits are resolved
--   separately: each attempt re-picks the CLOSEST interactive node within its ChopRange, so a
--   depleted tree hands off to the next without releasing. Works for mouse, touch and gamepad R2
--   via InputService.Clicked/.Released.
--
-- FIRST-CHOP WARMUP
--   Destroyed-state templates are ContentProvider-preloaded at Start, and each node's state clones
--   are built one-per-frame right after it registers, so the first chop only reparents an existing
--   model instead of cloning a mesh model mid-swing.
--
-- API:
--   ResourceNodeController.Start()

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

local InputService = require(RivetClient:WaitForChild("Input"):WaitForChild("InputService"))
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))
local GoldFarmerConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("GoldFarmerConfig"))
local GalaxyToolsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("GalaxyToolsConfig"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))
local ToolAnimator = require(script.Parent:WaitForChild("ToolAnimator"))
local MaterialPopEffect = require(script.Parent:WaitForChild("MaterialPopEffect"))
local DetailCullConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DetailCullConfig"))
local DetailCull = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("DetailCull"))
local FruitDropEffect = require(script.Parent:WaitForChild("FruitDropEffect"))
-- Gem pickup (v3.9.222). Self-contained: it listens on its own remote, started from Start below.
local GemDropEffect = require(script.Parent:WaitForChild("GemDropEffect"))

local function ResolveSharedGameFolder()
	for _ = 1, 50 do
		for _, Child in ipairs(Shared:GetChildren()) do
			if Child.Name == "GAME" and Child:FindFirstChild("Resources") then
				return Child
			end
		end
		task.wait(0.1)
	end
	return Shared:WaitForChild("GAME")
end

local ResourceNodeUtils = require(ResolveSharedGameFolder():WaitForChild("Resources"):WaitForChild("ResourceNodeUtils"))

local ResourceNodeController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Registry = {} -- Node -> runtime
local Registering = {} -- Node -> true while waiting for its tile to settle before registering
local RequestChopRemote = nil

local VISUAL_FOLDER_NAME = "_ResourceVisual"
local EXPECTED_RESOURCE_PARTS_ATTRIBUTE = "ExpectedResourceParts"

local TILT_ANGLE = math.rad(24)
local SPRING_BACK_SECONDS = 0.34
local HIGHLIGHT_SECONDS = 0.26
local REGROW_PULSE_SECONDS = 0.32
local REGROW_START_SCALE = 0.8
-- Cleanup window for a destroy sound whose clip has NOT streamed yet, where TimeLength reads 0 and so
-- cannot be used. Must clear the longest destroy clip in the catalog or the sound is cut off mid-
-- waveform, which clicks: Tree_Fall is 2.884s and ShinyPrize 1.873s, so this has headroom over both.
-- The Sound is destroyed either way; being generous here costs one idle instance for a few seconds.
local DestroySoundFallbackSeconds = 5
local CHOP_REQUEST_DEBOUNCE_SECONDS = 0.45
-- How long an UNANSWERED request suppresses the next one. Matched to the debounce, so a request the
-- server drops costs nothing: the following swing goes out on schedule instead of being held back.
--
-- It was 0.9 - two swing beats - and the server drops a request more often than it looks: the per-node
-- hit lock is shared with the WORKERS, so a hired rig swinging at the same tree silently eats the
-- player's chop and the hold then skipped a beat with no feedback at all. The debounce below is still
-- what rate-limits the remote, and it is already longer than the server's own HitDebounceSeconds.
local CHOP_REQUEST_TIMEOUT_SECONDS = 0.45
local SWING_INTERVAL_SECONDS = 0.45 -- held-swing cadence; matches the chop debounce so swings line up with hits

local LastChopRequest = {} -- Node -> os.clock()
local IsHolding = false -- true while the chop input is held down
local LastSwingTime = 0

-- ---------------------------------------------------------------------------------------------
-- Visual model management
-- ---------------------------------------------------------------------------------------------

local function EnsurePrimaryPart(Model, PreferredName, PreferNamedReference)
	if not Model:IsA("Model") then
		return nil
	end

	if typeof(PreferredName) == "string" and PreferredName ~= "" then
		local Preferred = Model:FindFirstChild(PreferredName, true)
		if Preferred and Preferred:IsA("BasePart") then
			Model.PrimaryPart = Preferred
			return Preferred
		end
	end

	if PreferNamedReference then
		local Holder = Model:FindFirstChild("Holder", true)
		if Holder and Holder:IsA("BasePart") then
			Model.PrimaryPart = Holder
			return Holder
		end

		return nil
	end

	if Model.PrimaryPart then
		return Model.PrimaryPart
	end

	if not PreferNamedReference then
		local Holder = Model:FindFirstChild("Holder", true)
		if Holder and Holder:IsA("BasePart") then
			Model.PrimaryPart = Holder
			return Holder
		end
	end

	local Fallback = Model:FindFirstChildWhichIsA("BasePart", true)
	if Fallback then
		Model.PrimaryPart = Fallback
	end

	return Fallback
end

-- A destroyed-state clone physically REPLACES the authored node while that node is hidden, so it
-- keeps the template's authored CanCollide/CanQuery: the stump the player sees is the stump they
-- walk into. Only CanTouch is forced off - these are local visual clones and must never fire Touched
-- handlers that belong to the real, server-owned node.
--
-- "Holder" is the alignment marker every state model is built around, not geometry, so it is always
-- made fully inert. Left solid it would put a 1x1 plate at the node's reference frame that players
-- could stand on - and on a node whose reference part is not at the base, that plate floats.
local function PrepareVisualTree(Instance)
	Instance:SetAttribute("ResourceNodeVisual", true)
	ResourceNodeUtils.StripResourceTags(Instance)

	for _, Descendant in ipairs(Instance:GetDescendants()) do
		Descendant:SetAttribute("ResourceNodeVisual", true)

		if Descendant:IsA("BasePart") then
			Descendant.Anchored = true
			Descendant.CanTouch = false

			if Descendant.Name == "Holder" then
				Descendant.CanCollide = false
				Descendant.CanQuery = false
			end
		end
	end
end

local function CreateVisualRoot(Node)
	local Existing = Node:FindFirstChild(VISUAL_FOLDER_NAME)
	if Existing and Existing:IsA("Folder") then
		Existing:SetAttribute("ResourceNodeVisual", true)
		return Existing
	end
	if Existing then
		Existing:Destroy()
	end

	local VisualRoot = Instance.new("Folder")
	VisualRoot.Name = VISUAL_FOLDER_NAME
	VisualRoot:SetAttribute("ResourceNodeVisual", true)
	VisualRoot.Parent = Node

	return VisualRoot
end

local function IsAuthorableVisualChild(Child)
	return Child.Name ~= VISUAL_FOLDER_NAME
		and (Child:IsA("BasePart") or Child:IsA("Model") or Child:IsA("Folder"))
end

local function CountAuthorableVisualParts(Node)
	local Count = 0

	for _, Child in ipairs(Node:GetChildren()) do
		if IsAuthorableVisualChild(Child) then
			if Child:IsA("BasePart") then
				Count += 1
			end

			for _, Descendant in ipairs(Child:GetDescendants()) do
				if Descendant:IsA("BasePart") then
					Count += 1
				end
			end
		end
	end

	return Count
end

local function WaitForAuthoredVisualReady(Node, TimeoutSeconds)
	local ExpectedParts = tonumber(Node:GetAttribute(EXPECTED_RESOURCE_PARTS_ATTRIBUTE)) or 0
	local Deadline = os.clock() + (TimeoutSeconds or 5)
	local StableSeconds = ExpectedParts > 0 and 0.1 or 0.5
	local LastCount = -1
	local LastChangeTime = os.clock()

	while Node.Parent and os.clock() < Deadline do
		local Count = CountAuthorableVisualParts(Node)

		if Count ~= LastCount then
			LastCount = Count
			LastChangeTime = os.clock()
		end

		if ExpectedParts > 0 then
			if Count >= ExpectedParts and os.clock() - LastChangeTime >= StableSeconds then
				return true
			end
		elseif Count > 0 and os.clock() - LastChangeTime >= StableSeconds then
			return true
		end

		RunService.Heartbeat:Wait()
	end

	return CountAuthorableVisualParts(Node) > 0
end

local function AlignModelToReference(Model, ReferencePrimaryFrame, ReferencePivot, PreferredPrimaryName)
	local PrimaryPart = EnsurePrimaryPart(Model, PreferredPrimaryName, true)
	if PrimaryPart then
		local Transform = ReferencePrimaryFrame * PrimaryPart.CFrame:Inverse()
		Model:PivotTo(Transform * Model:GetPivot())
	else
		Model:PivotTo(ReferencePivot)
	end
end

local function ClearResourceVisualAttributes(Instance)
	if Instance:GetAttribute("ResourceNodeVisual") ~= nil then
		Instance:SetAttribute("ResourceNodeVisual", nil)
	end

	for _, Descendant in ipairs(Instance:GetDescendants()) do
		if Descendant:GetAttribute("ResourceNodeVisual") ~= nil then
			Descendant:SetAttribute("ResourceNodeVisual", nil)
		end
	end
end

local function RestoreLegacyWrappedFull(Node, VisualRoot)
	local LegacyFull = VisualRoot:FindFirstChild("_Full")
	if LegacyFull and LegacyFull:IsA("Model") then
		for _, Child in ipairs(LegacyFull:GetChildren()) do
			Child.Parent = Node
			ClearResourceVisualAttributes(Child)
		end
	end

	for _, Child in ipairs(VisualRoot:GetChildren()) do
		Child:Destroy()
	end
end

local function IsAuthoredBasePart(Node, Part)
	if not Part:IsA("BasePart") or not Part:IsDescendantOf(Node) then
		return false
	end

	local VisualRoot = Node:FindFirstChild(VISUAL_FOLDER_NAME)
	return not (VisualRoot and Part:IsDescendantOf(VisualRoot))
end

-- Collision is captured alongside transparency because the authored full model is hidden IN PLACE
-- (LocalTransparencyModifier) rather than reparented. Hiding it without taking its collision down
-- left an invisible full-size tree standing at every destroyed state - the player could jump onto a
-- tree that had already been chopped to a stump and hover there. CanQuery goes with it so the camera
-- and any raycast agree with what is actually drawn.
-- LocalTransparencyModifier is deliberately NOT captured, and that is the fix for invisible trees.
--
-- The other three are AUTHORED properties: a part really can ship non-colliding, so restoring a
-- remembered value is the only way foliage stays non-colliding through a regrow.
--
-- LocalTransparencyModifier is not like them. It is a CLIENT-SIDE RUNTIME OVERRIDE that starts at 0
-- on every part in the game, and the only thing that ever writes it is this controller, three lines
-- below. Remembering it meant remembering our own output - so any capture taken while the node
-- happened to be hidden recorded 1 as the part's "authored" value, and from then on every restore
-- faithfully put the tree back to invisible. The tree then only appeared when it was hit, because a
-- hit parents a separate _State model that this never touches.
--
-- MEASURED: 2 of 210 live nodes were sitting at ResourceState 0, with no state model, with every
-- authored part at LocalTransparencyModifier 1. Both had LastChopAgent=Worker - chopped by a hired
-- worker rather than by the player, which is why they were invisible "before you start to hit them".
--
-- A part that is genuinely meant to be invisible says so with Transparency, which is authored and
-- which nothing here touches. So restoring 0 is always right.
local function CaptureAuthoredPartState(Part)
	return {
		CanCollide = Part.CanCollide,
		CanQuery = Part.CanQuery,
		CanTouch = Part.CanTouch,
	}
end

-- Restores the CAPTURED values rather than assuming true, so parts authored as non-colliding
-- (foliage, markers) stay non-colliding when the node regrows.
local function ApplyAuthoredPartVisibility(Part, State, IsVisible)
	if IsVisible then
		-- Always 0, never a remembered value. See CaptureAuthoredPartState.
		Part.LocalTransparencyModifier = 0
		Part.CanCollide = State.CanCollide
		Part.CanQuery = State.CanQuery
		Part.CanTouch = State.CanTouch
	else
		Part.LocalTransparencyModifier = 1
		Part.CanCollide = false
		Part.CanQuery = false
		Part.CanTouch = false
	end
end

local function TrackAuthoredPart(Runtime, Part)
	if Runtime.AuthoredPartStates[Part] then
		return
	end

	local State = CaptureAuthoredPartState(Part)
	Runtime.AuthoredPartStates[Part] = State
	ApplyAuthoredPartVisibility(Part, State, not (Runtime.ShownState > 0 or Runtime.PendingState > 0))
end

local function CaptureAuthoredPartStates(Node)
	local States = {}
	for _, Descendant in ipairs(Node:GetDescendants()) do
		if IsAuthoredBasePart(Node, Descendant) then
			States[Descendant] = CaptureAuthoredPartState(Descendant)
			ClearResourceVisualAttributes(Descendant)
		end
	end

	return States
end

local function SetAuthoredVisible(Runtime, IsVisible)
	for Part, State in pairs(Runtime.AuthoredPartStates) do
		if Part.Parent then
			ApplyAuthoredPartVisibility(Part, State, IsVisible)
		end
	end
end

local function GetStateModel(Runtime, StateIndex)
	if StateIndex <= 0 then
		return nil
	end

	local Cached = Runtime.StateCache[StateIndex]
	if Cached then
		return Cached
	end

	local Template = ResourceNodeUtils.GetStateModelTemplate(Runtime.NodeName, StateIndex)
	if not Template then
		warn("ResourceNodeController: missing state model " .. Runtime.NodeName .. " state " .. StateIndex)
		return nil
	end

	local Clone = Template:Clone()
	Clone.Name = "_State" .. tostring(StateIndex)
	EnsurePrimaryPart(Clone, Runtime.ReferencePartName, true)
	PrepareVisualTree(Clone)

	Runtime.StateCache[StateIndex] = Clone
	return Clone
end

-- Builds every destroyed-state clone for a node ahead of time, one per frame, so the first chop is
-- just a reparent. Cloning a mesh model on the first hit is what made trees pop in badly mid-swing.
-- Templates are checked directly first so nodes with no authored states (Stone) warm silently.
local function PrewarmStateCache(Runtime)
	for StateIndex = 1, ResourceNodeUtils.GetMaxState() do
		if not Runtime.Active then
			return
		end

		if ResourceNodeUtils.GetStateModelTemplate(Runtime.NodeName, StateIndex) then
			GetStateModel(Runtime, StateIndex)

			-- DestroyRuntime may have run during the Heartbeat:Wait() on the previous
			-- iteration. If so, anything we just added to StateCache is orphaned: the
			-- cleanup loop in DestroyRuntime already ran and will not see this entry.
			if not Runtime.Active then
				for _, Cached in pairs(Runtime.StateCache or {}) do
					if Cached then
						Cached:Destroy()
					end
				end
				Runtime.StateCache = {}
				return
			end
		end

		RunService.Heartbeat:Wait()
	end
end

-- Forces the destroyed-state meshes/textures resident once, up front, instead of streaming them in
-- on the frame a player first swings at a given node type.
local function PreloadStateTemplates()
	local Templates = {}

	for _, Tag in ipairs(ResourceNodeUtils.BuildTagList()) do
		local NodeName = ResourceNodeUtils.GetNodeNameFromTag(Tag)
		for StateIndex = 1, ResourceNodeUtils.GetMaxState() do
			local Template = NodeName and ResourceNodeUtils.GetStateModelTemplate(NodeName, StateIndex)
			if Template then
				table.insert(Templates, Template)
			end
		end
	end

	if #Templates > 0 then
		pcall(function()
			ContentProvider:PreloadAsync(Templates)
		end)
	end
end

local function ShowState(Node, Runtime, StateIndex)
	if Runtime.CurrentVisual and Runtime.CurrentVisual.Parent then
		Runtime.CurrentVisual.Parent = nil
	end

	if StateIndex <= 0 then
		Runtime.CurrentVisual = nil
		SetAuthoredVisible(Runtime, true)
		return nil
	end

	local Target = GetStateModel(Runtime, StateIndex)
	Runtime.CurrentVisual = Target

	if not Target then
		SetAuthoredVisible(Runtime, true)
		return nil
	end

	AlignModelToReference(Target, Runtime.BasePrimaryFrame, Runtime.BasePivot, Runtime.ReferencePartName)
	SetAuthoredVisible(Runtime, false)
	Target.Parent = Runtime.VisualRoot
	return Target
end

local function DestroyRuntime(Runtime)
	Runtime.Active = false

	if Runtime.StateConnection then
		Runtime.StateConnection:Disconnect()
	end
	if Runtime.DestroyConnection then
		Runtime.DestroyConnection:Disconnect()
	end
	if Runtime.ChildAddedConnection then
		Runtime.ChildAddedConnection:Disconnect()
	end
	if Runtime.AuthoredDescendantConnection then
		Runtime.AuthoredDescendantConnection:Disconnect()
	end
	SetAuthoredVisible(Runtime, true)
	if Runtime.VisualRoot then
		Runtime.VisualRoot:Destroy()
	end
	LastChopRequest[Runtime.Node] = nil

	for _, Cached in pairs(Runtime.StateCache or {}) do
		if Cached then
			Cached:Destroy()
		end
	end
	Runtime.StateCache = {}
end

-- ---------------------------------------------------------------------------------------------
-- Tweens
-- ---------------------------------------------------------------------------------------------

local function TweenPivot(Model, FromCF, ToCF, Duration, Style, Direction)
	if not Model or not Model.Parent then
		return
	end

	local PivotValue = Instance.new("CFrameValue")
	PivotValue.Value = FromCF

	local Connection = PivotValue:GetPropertyChangedSignal("Value"):Connect(function()
		if Model and Model.Parent then
			Model:PivotTo(PivotValue.Value)
		end
	end)

	local Tween = TweenService:Create(PivotValue, TweenInfo.new(Duration, Style, Direction), { Value = ToCF })
	Tween:Play()
	Tween.Completed:Wait()

	Connection:Disconnect()
	PivotValue:Destroy()

	if Model and Model.Parent then
		Model:PivotTo(ToCF)
	end
end

-- Grow-in pop on regrow.
--
-- RELATIVE to whatever the model was authored at. ScaleTo sets an ABSOLUTE scale, so the old version
-- pulsed every node from 0.8 to 1.0 regardless of its own size - fine for a tree authored at 1.0, but
-- bamboo is authored at 0.005, so regrowing set it to full size and left it 160 times too big.
-- Same trap as the bomb in v1.1.3.
local function PulseSize(Model, Duration)
	if not Model or not Model.Parent then
		return
	end

	local Ok, Base = pcall(function()
		return Model:GetScale()
	end)
	if not Ok or type(Base) ~= "number" or Base <= 0 then
		Base = 1
	end

	if not pcall(function()
		Model:ScaleTo(Base * REGROW_START_SCALE)
	end) then
		return
	end

	local ScaleValue = Instance.new("NumberValue")
	ScaleValue.Value = REGROW_START_SCALE

	local Connection = ScaleValue:GetPropertyChangedSignal("Value"):Connect(function()
		if Model and Model.Parent then
			pcall(function()
				Model:ScaleTo(Base * ScaleValue.Value)
			end)
		end
	end)

	local Tween = TweenService:Create(ScaleValue, TweenInfo.new(Duration, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Value = 1 })
	Tween:Play()
	Tween.Completed:Wait()

	Connection:Disconnect()
	ScaleValue:Destroy()

	if Model and Model.Parent then
		-- Back to the model's OWN scale, not to 1.
		pcall(function()
			Model:ScaleTo(Base)
		end)
	end
end

local function PulseHighlight(Model)
	if not Model or not Model.Parent then
		return
	end

	local Highlight = Instance.new("Highlight")
	Highlight.FillColor = Color3.fromRGB(255, 255, 255)
	Highlight.OutlineColor = Color3.fromRGB(255, 255, 255)
	Highlight.FillTransparency = 1
	Highlight.OutlineTransparency = 1
	Highlight.Adornee = Model
	Highlight.Parent = Model

	local InTween = TweenService:Create(Highlight, TweenInfo.new(HIGHLIGHT_SECONDS / 2, Enum.EasingStyle.Quad), {
		FillTransparency = 0.35,
		OutlineTransparency = 0,
	})
	InTween:Play()
	InTween.Completed:Wait()

	local OutTween = TweenService:Create(Highlight, TweenInfo.new(HIGHLIGHT_SECONDS / 2, Enum.EasingStyle.Quad), {
		FillTransparency = 1,
		OutlineTransparency = 1,
	})
	OutTween:Play()
	OutTween.Completed:Wait()

	Highlight:Destroy()
end

local function GetTiltedPivot(BasePivot, ChopDir)
	local Axis = Vector3.yAxis:Cross(ChopDir)
	if Axis.Magnitude < 0.001 then
		Axis = Vector3.xAxis
	end

	local BasePosition = BasePivot.Position
	local Rotation = CFrame.fromAxisAngle(Axis.Unit, TILT_ANGLE)
	return CFrame.new(BasePosition) * Rotation * CFrame.new(-BasePosition) * BasePivot
end

-- ---------------------------------------------------------------------------------------------
-- State transitions
-- ---------------------------------------------------------------------------------------------

-- NODE FEEDBACK IS THE LOCAL PLAYER'S ISLAND ONLY.
--
-- Nodes are discovered with CollectionService:GetTagged, which returns EVERY tagged node in the world.
-- Every client therefore ran the whole reaction for every tree any player or worker touched, anywhere
-- on the server - and three parts of that reaction are aimed at the LOCAL PLAYER rather than at the
-- tree, so they leaked straight across islands:
--
--   MaterialPopEffect  icons fly INTO your character and its sound - named "Pop" - is parented to
--                      YOUR HumanoidRootPart. Someone else chopping anything popped on your head.
--   FruitDropEffect    same shape: the fruit flies into YOU and Upgrade_2 plays on YOUR root. Fires
--                      when a tree is FELLED and is not covered by MaterialPop.ShowForWorkers, so
--                      another island's workers set it off too.
--   PulseHighlight     the white flash on the struck tree. Only the owner should see their island lit
--                      up.
--
-- Rolloff never helped any of these, because none of them play at the node: they play on you, at
-- whatever distance. That is why the islands being 786 to 1573 studs apart hid the node sounds and
-- not this.
--
-- WHAT IS DELIBERATELY NOT GATED: ShowState and the tilt/spring-back. Those describe the TREE, and a
-- foreign tree must still render at the right state if this client can see it at all.
--
-- IF A SHARED AREA EVER SHIPS - a Center island with its own nodes - this is the line to relax, and
-- the rolloff is what will keep the node sounds sane. Today every node lives on a private plot.
-- Uses the same Plots:FindFirstChild(LocalPlayer.Name) idiom every other client controller here uses.
-- The islands this player has been granted permission to work on, by owner UserId.
--
-- Pushed by IslandPermissionService and never assumed: an empty table means no permissions, which is
-- also the correct answer before the first push arrives.
local AllowedIslands = {}

-- Is this node one the local player may actually work?
--
-- Their own island, or one whose owner has granted them access. The plot folder is named after its
-- owner, which is the same idiom every other client controller uses to find it.
local function MayWorkNode(Node)
	local GameFolder = workspace:FindFirstChild("GAME")
	local Plots = GameFolder and GameFolder:FindFirstChild("Plots")
	if not Plots then
		return false
	end

	local Own = Plots:FindFirstChild(LocalPlayer.Name)
	if Own and Node:IsDescendantOf(Own) then
		return true
	end

	for UserId in pairs(AllowedIslands) do
		local Owner = Players:GetPlayerByUserId(UserId)
		local Plot = Owner and Plots:FindFirstChild(Owner.Name)
		if Plot and Node:IsDescendantOf(Plot) then
			return true
		end
	end

	return false
end

local function IsLocalPlayerNode(Node)
	local GameFolder = workspace:FindFirstChild("GAME")
	local Plots = GameFolder and GameFolder:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	return Plot ~= nil and Node:IsDescendantOf(Plot)
end

-- WHO OWNS THE ISLAND THIS NODE STANDS ON, for the refusal toast.
--
-- The plot folder is NAMED AFTER ITS OWNER - the same idiom MayWorkNode above uses to find it - so the
-- owner is already knowable at the point of refusal without asking the server anything.
--
-- DISPLAY NAME WHEN THE PLAYER IS RESOLVABLE, folder name otherwise. The folder carries the USERNAME,
-- and a player whose display name differs would otherwise be told to go and ask somebody who, as far as
-- they can see, is not in the server.
local function NodeOwnerName(Node)
	local GameFolder = workspace:FindFirstChild("GAME")
	local Plots = GameFolder and GameFolder:FindFirstChild("Plots")
	if not Plots then
		return nil
	end

	for _, Plot in ipairs(Plots:GetChildren()) do
		if Node:IsDescendantOf(Plot) then
			local Owner = Players:FindFirstChild(Plot.Name)
			return (Owner and Owner.DisplayName) or Plot.Name
		end
	end

	return nil
end

-- Hit sound for the node, from ResourceNodeCatalog.Nodes[<n>].HitSound. Resolved recursively by name
-- under SoundService.SFX, the same lookup RIVET uses, so it works wherever the sound is filed.
-- Parented to the node so it plays positionally at the tree. Missing sounds are skipped silently.
local function PlayHitSound(Node, Runtime)
	-- MayWorkNode, not IsLocalPlayerNode: a friend with permission is swinging a real axe at a real
	-- tree, and hearing nothing makes the swing feel like it did not land.
	if not MayWorkNode(Node) then
		return
	end

	local Entry = ResourceNodeUtils.GetEntry(Runtime.NodeName)
	local SoundName = Entry and Entry.HitSound
	if not SoundName or SoundName == "" then
		return
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(SoundName, true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Anchor = Node.PrimaryPart or Node:FindFirstChildWhichIsA("BasePart", true)
	if not Anchor then
		return
	end

	local Sound = Template:Clone()

	-- Nudge the pitch each hit so a fast chop burst does not read as one sample looping.
	local Variance = tonumber(ResourceNodeCatalog.Settings.HitSoundPitchVariance) or 0
	if Variance > 0 then
		Sound.PlaybackSpeed = Template.PlaybackSpeed * (1 + ((math.random() * 2) - 1) * Variance)
	end

	-- Kept local to the tree being chopped. Without this a worker's chopping is audible from
	-- anywhere on the map, since the imported clips default to a 10000 stud rolloff.
	Sound.RollOffMode = Enum.RollOffMode.InverseTapered
	Sound.RollOffMinDistance = tonumber(ResourceNodeCatalog.Settings.HitSoundMinDistance) or 10
	Sound.RollOffMaxDistance = tonumber(ResourceNodeCatalog.Settings.HitSoundMaxDistance) or 70
	Sound.Parent = Anchor
	-- Pitch changes the real duration, so scale the cleanup window with it.
	local Speed = math.max(Sound.PlaybackSpeed, 0.01)
	Debris:AddItem(Sound, math.max(Sound.TimeLength / Speed, 2))
	Sound:Play()
end

-- Scales every keypoint of a particle Size curve, so the authored shape of the curve is preserved and
-- only its magnitude changes. Envelopes scale too, keeping the random spread proportional.
local function ScaleSizeSequence(Sequence, Scale)
	local Keypoints = {}
	for _, Keypoint in ipairs(Sequence.Keypoints) do
		table.insert(Keypoints, NumberSequenceKeypoint.new(
			Keypoint.Time,
			Keypoint.Value * Scale,
			Keypoint.Envelope * Scale
		))
	end
	return NumberSequence.new(Keypoints)
end

-- Hit VFX for the node, from ResourceNodeCatalog.Nodes[<n>].HitVfx. The authored template is cloned
-- to the chop point and every ParticleEmitter inside it is enabled for Settings.HitVfxSeconds, then
-- switched off and left to finish. Cleanup waits out the longest emitter lifetime so trailing
-- particles are never cut off mid-flight. A missing template is skipped silently.
local function PlayHitVfx(Node, Runtime, ChopDir)
	local Entry = ResourceNodeUtils.GetEntry(Runtime.NodeName)
	local VfxName = Entry and Entry.HitVfx
	if not VfxName or VfxName == "" then
		return
	end

	local Settings = ResourceNodeCatalog.Settings
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	-- Older hit effects live in Particles and newer ones in FX_Assets, so check both rather than
	-- forcing every effect into one folder or silently failing when it is in the other.
	local Folder = GameAssets and GameAssets:FindFirstChild(Settings.HitVfxFolderName or "Particles")
	local Template = Folder and Folder:FindFirstChild(VfxName)

	if not Template and Settings.HitVfxFallbackFolderName then
		local Fallback = GameAssets and GameAssets:FindFirstChild(Settings.HitVfxFallbackFolderName)
		Template = Fallback and Fallback:FindFirstChild(VfxName)
	end
	if not Template then
		return
	end

	local Vfx = Template:Clone()

	-- The authored template is an ordinary part, so make the clone inert: it must never fall, collide,
	-- block a raycast, or be picked up as node geometry.
	local function MakeInert(Instance)
		if Instance:IsA("BasePart") then
			Instance.Anchored = true
			Instance.CanCollide = false
			Instance.CanQuery = false
			Instance.CanTouch = false
			Instance.CastShadow = false
			Instance.Locked = true
		end
	end

	MakeInert(Vfx)
	local Emitters = {}
	local LongestLifetime = 0

	for _, Descendant in ipairs(Vfx:GetDescendants()) do
		MakeInert(Descendant)
		if Descendant:IsA("ParticleEmitter") then
			table.insert(Emitters, Descendant)
			Descendant.Enabled = true
			LongestLifetime = math.max(LongestLifetime, Descendant.Lifetime.Max)

			local SizeScale = tonumber(Settings.HitVfxSizeScale) or 1
			if SizeScale ~= 1 then
				Descendant.Size = ScaleSizeSequence(Descendant.Size, SizeScale)
			end
		end
	end

	if #Emitters == 0 then
		Vfx:Destroy()
		return
	end

	-- Sit it on the face being chopped rather than dead centre in the trunk. LastChopDir points from
	-- the player toward the node, so stepping back along it lands on the player's side.
	local Origin = Runtime.BasePrimaryFrame.Position + Vector3.new(0, Settings.HitVfxHeight or 3, 0)
	if typeof(ChopDir) == "Vector3" and ChopDir.Magnitude > 0.001 then
		Origin -= ChopDir.Unit * (Settings.HitVfxTowardChopper or 0)
	end

	if Vfx:IsA("BasePart") then
		Vfx.CFrame = CFrame.new(Origin)
	elseif Vfx:IsA("Model") then
		Vfx:PivotTo(CFrame.new(Origin))
	end

	Vfx.Parent = workspace

	local ActiveSeconds = Settings.HitVfxSeconds or 0.5
	task.delay(ActiveSeconds, function()
		for _, Emitter in ipairs(Emitters) do
			if Emitter.Parent then
				Emitter.Enabled = false
			end
		end
	end)

	Debris:AddItem(Vfx, ActiveSeconds + LongestLifetime + 0.25)
end

-- Destruction cue, split into sound and VFX because they fire at DIFFERENT moments.
--
-- The VFX waits for the server-confirmed state change, so the particles match the visual swap. The
-- SOUND is played predictively the instant the felling swing is sent, because waiting for the round
-- trip put it noticeably behind the swing that caused it. A mispredict is possible if the server
-- rejects that chop, but the client has already checked range and debounce, so it is rare and costs
-- only an early sound - never any material.
-- RETURNS WHETHER IT ACTUALLY PLAYED, and the caller in TryChop depends on that.
--
-- The felling sound is played PREDICTIVELY on the swing that will drop the tree, and a flag stops the
-- confirmed state change playing it a second time. That flag used to be latched BEFORE this function
-- ran, so every early return below - the node not being workable at that instant, no DestroySound in
-- the catalogue entry, a missing template, a node with no BasePart to hang the sound on - suppressed
-- the confirmed play as well. The tree then came down in complete silence: the prediction never made
-- a sound, and the confirmation was told one had already been made.
--
-- Latching on the RESULT means a prediction that produced nothing leaves the confirmed path free to
-- play it a moment later, which is exactly the behaviour there was before the prediction existed.
local function PlayDestroySound(Node, Runtime)
	-- Same reason as the hit sound: a helper should hear the tree they felled come down.
	if not MayWorkNode(Node) then
		return false
	end

	local Entry = ResourceNodeUtils.GetEntry(Runtime.NodeName)
	local SoundName = Entry and Entry.DestroySound
	if not SoundName or SoundName == "" then
		return false
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(SoundName, true)
	local Anchor = Node.PrimaryPart or Node:FindFirstChildWhichIsA("BasePart", true)
	if not Template or not Template:IsA("Sound") or not Anchor then
		return false
	end

	local Sound = Template:Clone()
	Sound.Parent = Anchor

	-- Kept local to the tree that fell. This had NO rolloff, and the imported clips sit on Roblox's
	-- default 10000 studs - so every tree felled anywhere in the server, by any player or any of their
	-- workers, was heard by everyone at full volume. Found in a two player test.
	--
	-- Still worth keeping now that MayWorkNode gates this to islands you may work: rolloff is what makes
	-- a tree across the plot quieter than one you are standing under. (The gate was IsLocalPlayerNode
	-- until v3.9.19, which is why a helper heard nothing; this note was left behind naming it.)
	Sound.RollOffMode = Enum.RollOffMode.InverseTapered
	Sound.RollOffMinDistance = tonumber(ResourceNodeCatalog.Settings.DestroySoundMinDistance) or 12
	Sound.RollOffMaxDistance = tonumber(ResourceNodeCatalog.Settings.DestroySoundMaxDistance) or 90

	-- A gilded tree gets a second sound ON TOP of its fall, not instead of it: the tree still comes
	-- down, it just paid out as well.
	--
	-- Cloned whole so the asset's PitchShiftSoundEffect comes with it - rebuilding the Sound by hand
	-- would silently drop the child effect and it would play at the wrong pitch.
	-- Read from the LATCH as well as the attribute.
	--
	-- The server clears IsGold the moment the tree hits max state, and the confirmed destroy path runs
	-- after that reply lands - so checking the attribute alone would miss the sound exactly when the
	-- tree was gold. The latch is set while it is still true.
	local WasGold = Node:GetAttribute("IsGold") == true or Runtime.WasGold == true
	if WasGold then
		Runtime.WasGold = false
		local GoldTemplate = Sfx and Sfx:FindFirstChild(GoldFarmerConfig.DestroySoundName or "", true)
		if GoldTemplate and GoldTemplate:IsA("Sound") then
			local GoldSound = GoldTemplate:Clone()
			GoldSound.Volume = tonumber(GoldFarmerConfig.DestroySoundVolume) or 0.6
			GoldSound.Parent = Anchor
			-- The payout sound rides with the fall, so it is bounded the same way.
			GoldSound.RollOffMode = Enum.RollOffMode.InverseTapered
			GoldSound.RollOffMinDistance = tonumber(ResourceNodeCatalog.Settings.DestroySoundMinDistance) or 12
			GoldSound.RollOffMaxDistance = tonumber(ResourceNodeCatalog.Settings.DestroySoundMaxDistance) or 90
			Debris:AddItem(GoldSound, math.max(GoldSound.TimeLength, 2) + 1)

			-- Parented immediately but played a beat later, so the anchor is already resolved and the
			-- clip has time to stream before it is needed.
			task.delay(tonumber(GoldFarmerConfig.DestroySoundDelay) or 0.25, function()
				if GoldSound.Parent then
					GoldSound:Play()
				end
			end)
		end
	end

	-- SEEK BEFORE Play(), NEVER AFTER. THIS IS THE TREE-FELLING POP.
	--
	-- The old comment here said TimePosition set before Play() is discarded once playback starts, and
	-- that is simply not true for a loaded sound. MEASURED, reading TimePosition once a frame for six
	-- frames on Tree_Fall:
	--     plain Play        0.000 0.021 0.021 0.043 0.064 0.085
	--     seek then Play    0.500 0.521 0.543 0.564 0.585   <- starts at the offset and runs on
	--     Play then seek    0.500 0.564 0.607 0.628 0.649
	--
	-- Seeking after Play means the engine renders the head of the clip and THEN jumps the read head.
	-- That discontinuity is an audible click, once per tree felled, which is exactly how it was
	-- reported. Seeking first starts playback at the offset with no jump at all.
	--
	-- The old "wait for Loaded, then seek" branch was the same fault and worse: it jumped even further
	-- into a clip that was already audible.
	local StartSeconds = tonumber(ResourceNodeCatalog.Settings.DestroySoundStartSeconds) or 0
	local Length = Sound.TimeLength

	-- Length is 0 until the clip has streamed. Skipping the seek then is the RIGHT degradation: the
	-- first frames of a fall are worth more than a 0.03s trim, and the clip is cached from then on.
	if Length > 0 and StartSeconds > 0 and StartSeconds < Length then
		Sound.TimePosition = StartSeconds
	else
		StartSeconds = 0
	end

	-- The cleanup window had the SAME unloaded-clip trap: TimeLength 0 collapsed it to the 2s floor,
	-- and Tree_Fall is 2.884s - so the first fall of a session was cut 0.9s early, which is its own
	-- click. The floor now clears the longest destroy clip in the catalog (Tree_Fall 2.884, ShinyPrize
	-- 1.873) rather than being a number that happens to suit short clips.
	-- The fallback applies ONLY when the length is unknown - as a floor it would hold every loaded
	-- clip alive for seconds after it finished.
	local Remaining = Length > 0 and (Length - StartSeconds) or DestroySoundFallbackSeconds
	Debris:AddItem(Sound, Remaining + 0.5)

	Sound:Play()

	-- The prediction in TryChop latches its "already played" flag from this.
	return true
end

local function PlayDestroyVfx(Node, Runtime)
	local Entry = ResourceNodeUtils.GetEntry(Runtime.NodeName)
	local VfxName = Entry and Entry.DestroyVfx
	if not VfxName or VfxName == "" then
		return
	end

	local Settings = ResourceNodeCatalog.Settings
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local GameAssets = Assets and Assets:FindFirstChild("GAME")
	local Folder = GameAssets and GameAssets:FindFirstChild(Settings.DestroyVfxFolderName or "FX_Assets")
	local Template = Folder and Folder:FindFirstChild(VfxName)
	if not Template or not Template:IsA("BasePart") then
		return
	end

	local Vfx = Template:Clone()
	Vfx.Anchored = true
	Vfx.CanCollide = false
	Vfx.CanQuery = false
	Vfx.CanTouch = false
	Vfx.CastShadow = false
	Vfx.Locked = true
	Vfx.Transparency = 1

	-- The emitter part is a VOLUME, so centring it on the base would bury half of it in the ground.
	-- Lift it by half its height so the volume sits on the base instead.
	local Lift = Settings.DestroyVfxHeight or 0
	if Settings.DestroyVfxUseVolumeCentre ~= false then
		Lift = Lift + (Vfx.Size.Y / 2)
	end
	Vfx.CFrame = CFrame.new(Runtime.BasePrimaryFrame.Position + Vector3.new(0, Lift, 0))

	local Emitters = {}
	local LongestLifetime = 0
	for _, Descendant in ipairs(Vfx:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") then
			Emitters[#Emitters + 1] = Descendant
			Descendant.Enabled = true
			LongestLifetime = math.max(LongestLifetime, Descendant.Lifetime.Max)
		end
	end

	if #Emitters == 0 then
		Vfx:Destroy()
		return
	end

	Vfx.Parent = workspace

	local ActiveSeconds = Settings.DestroyVfxSeconds or 0.25
	task.delay(ActiveSeconds, function()
		for _, Emitter in ipairs(Emitters) do
			if Emitter.Parent then
				Emitter.Enabled = false
			end
		end
	end)

	-- Outlive the last particle so nothing is cut off mid-flight.
	Debris:AddItem(Vfx, ActiveSeconds + LongestLifetime + 0.25)
end

-- Set by ResourceNodeService on every accepted hit: "Worker" for a hired worker, "" for a player.
local function IsWorkerHit(Node)
	return Node:GetAttribute("LastChopAgent") == "Worker"
end

-- Waits until the local swing's contact frame. See ImpactAlignSeconds. Returns immediately for a hit
-- that is not the local player's (no recent swing) or when the moment has already passed.
local function WaitForContactFrame(Runtime)
	local AlignSeconds = tonumber(ResourceNodeCatalog.Settings.ImpactAlignSeconds) or 0
	if AlignSeconds <= 0 or not Runtime.LastSwingClock then
		return
	end

	local Remaining = AlignSeconds - (os.clock() - Runtime.LastSwingClock)
	if Remaining > 0 and Remaining <= AlignSeconds then
		task.wait(Remaining)
	end
end

-- THE PAYOUT HALF OF A HIT - the fruit and the material pop. Split out of AnimateHit in v3.9.259 so a
-- PREDICTED hit can show the tree reacting at once and still only show what was granted once the
-- server has actually granted it. The reasoning for who sees each one is at the call sites below.
local function PlayFruitPayout(Node, Runtime)
	local FruitName = Node:GetAttribute("LastChopFruit")
	if IsLocalPlayerNode(Node) and typeof(FruitName) == "string" and FruitName ~= "" then
		FruitDropEffect.Play(Runtime.BasePrimaryFrame.Position, FruitName)
	end
end

local function PlayMaterialPayout(Node, Runtime)
	local IsRecipient = IsLocalPlayerNode(Node)
	local PopsForWorkers = (ResourceNodeCatalog.MaterialPop or {}).ShowForWorkers == true
	local Entry = ResourceNodeUtils.GetEntry(Runtime.NodeName)
	if IsRecipient and Entry and Entry.Material and (PopsForWorkers or not IsWorkerHit(Node)) then
		local PopConfig = ResourceNodeCatalog.MaterialPop
		local SpawnHeight = (PopConfig and PopConfig.SpawnHeight) or 3
		local Origin = Runtime.BasePrimaryFrame.Position + Vector3.new(0, SpawnHeight, 0)
		local Amount = tonumber(Node:GetAttribute("LastChopAmount"))
		MaterialPopEffect.Play(Origin, Entry.Material, Amount)

		-- Server decides whether the hit was lucky; the client only renders it.
		MaterialPopEffect.ShowBonus(Origin, tonumber(Node:GetAttribute("LastChopBonus")))

		local BonusDrop = Node:GetAttribute("LastChopBonusDrop")
		if typeof(BonusDrop) == "string" and BonusDrop ~= "" then
			local BonusAmount = tonumber(Node:GetAttribute("LastChopBonusDropAmount")) or 1
			MaterialPopEffect.Play(Origin, BonusDrop, BonusAmount)
		end
	end
end

-- The server confirming a hit the client already showed: only what was granted is new.
--
-- Waits for the contact frame first, because on a fast connection the confirm beats the axe to the
-- tree and the pop should not. The LastChop* stamps are read after that wait; the next hit cannot
-- replace them inside it, since the server lands at most one hit per PlayerHitIntervalSeconds.
local function PlayHitPayout(Node, Runtime, NewState)
	WaitForContactFrame(Runtime)

	if NewState >= ResourceNodeUtils.GetMaxState() then
		PlayFruitPayout(Node, Runtime)
	end
	PlayMaterialPayout(Node, Runtime)
end

-- Predicted is nil for a hit the server reports (another player's, a worker's, or prediction off),
-- and { ChopDir = ... } for the local player's own swing shown before the server has answered.
local function AnimateHit(Node, Runtime, NewState, TransitionId, Predicted)
	if Runtime.TransitionId ~= TransitionId then
		return
	end

	-- Hold the reaction until the axe has visually reached the tree. Without this the whole reaction
	-- lands one round trip after the swing STARTED, which is usually earlier than the animation's
	-- contact frame and shifts with ping. Only ever waits toward that point: if the server took longer
	-- than ImpactAlignSeconds to reply, Remaining is negative and nothing is added.
	-- AnimateHit is already task.spawn'd, so yielding here is safe.
	local AlignSeconds = tonumber(ResourceNodeCatalog.Settings.ImpactAlignSeconds) or 0
	if AlignSeconds > 0 and Runtime.LastSwingClock then
		local Remaining = AlignSeconds - (os.clock() - Runtime.LastSwingClock)

		-- The upper bound guards a stale clock: only ever wait up to one alignment window.
		if Remaining > 0 and Remaining <= AlignSeconds then
			task.wait(Remaining)

			if Runtime.TransitionId ~= TransitionId then
				return
			end
		end
	end

	local ChopDir = (Predicted and Predicted.ChopDir) or Node:GetAttribute("LastChopDir")
	if typeof(ChopDir) ~= "Vector3" or ChopDir.Magnitude < 0.001 then
		ChopDir = Vector3.new(0, 0, 1)
	end

	-- Resolved ONCE per hit rather than per effect: this runs on every swing of every worker on the
	-- server, and it decides four separate things below.
	--
	-- MayWorkNode rather than IsLocalPlayerNode, so a permitted helper gets the swing animation, the
	-- shake and the pop as well as the sound - all four halves of the same feedback.
	local IsMine = MayWorkNode(Node)

	local NewVisual = ShowState(Node, Runtime, NewState)

	PlayHitSound(Node, Runtime)
	PlayHitVfx(Node, Runtime, ChopDir)

	-- Final state reached: the tree is down and only the trunk is left. The sound has usually already
	-- been played predictively at swing time (see TryChop), so only play it here if it was not - which
	-- now covers a WORKER felling it, where there is no local swing to predict from. It used to cover
	-- another PLAYER felling it too; PlayDestroySound refuses nodes on an island you may not work, so
	-- that case ends there instead. (It refused everything off your OWN island until v3.9.19, which is
	-- what silenced a permitted helper.)
	if NewState >= ResourceNodeUtils.GetMaxState() then
		PlayDestroyVfx(Node, Runtime)

		if not Runtime.DestroySoundPredicted then
			PlayDestroySound(Node, Runtime)
		end

		-- Rare drop. The server already rolled and granted it; this only renders the pickup. It used to be
		-- skipped for a worker's hit because that fruit went into hut storage and flying it into the player
		-- would have been a lie. Since v1.8.0 a worker pays the player directly, so it is no longer a lie -
		-- and at 5% per tree felled it is rare enough to be a moment rather than noise.
		--
		-- OWNER ONLY, and specifically the RECIPIENT rather than anyone permitted to swing here. The fruit
		-- flies into the LOCAL character and its pickup sound plays on the local root, so without this
		-- another island's trees were throwing fruit at you - and because this path is not covered by
		-- MaterialPop.ShowForWorkers, their WORKERS did it too, on every tree they felled.
		--
		-- IsMine is not the right test any more: it is MayWorkNode, which a permitted HELPER passes, and
		-- the fruit goes to the island's owner. Showing it to the helper would promise them a pickup they
		-- never receive. Same reasoning as the material pop below.
		--
		-- NOT FOR A PREDICTED HIT: the fruit is the server's roll, so it waits for the confirm
		-- (PlayHitPayout).
		if not Predicted then
			PlayFruitPayout(Node, Runtime)
		end
	end

	Runtime.DestroySoundPredicted = false

	-- Cosmetic only: the server already granted this hit's material and stamped the rolled amount on
	-- the node. Popped from the node so the feedback reads as coming out of the tree.
	--
	-- A WORKER's hit pops nothing, by config rather than by rule now. It used to be a correctness
	-- question - the yield went to the hut, so icons homing into the player would have claimed materials
	-- they did not receive - but since v1.8.0 the player IS paid, and this is purely about volume: five
	-- level-5 workers swing about eight times a second. See MaterialPop.ShowForWorkers.
	--
	-- Everything above this point still plays for a worker hit, because the tilt, sound, VFX and state
	-- swap are feedback about the TREE, not about the payout.
	--
	-- OWNER ONLY, for the same reason as the fruit: MaterialPopEffect flies its icons into the LOCAL
	-- character and parents its sound to the local root part, so every chop on every island in the
	-- server was popping on your head. Distance could never have hidden it - it never played at the
	-- node in the first place.
	-- THE POP FOLLOWS THE PAYOUT, NOT THE PERMISSION.
	--
	-- IsMine above is MayWorkNode, which is true for a permitted HELPER as well as the owner - right for
	-- the tilt, the sound and the state swap, because those are feedback about the TREE.
	--
	-- This is different. MaterialPopEffect flies its icons into the LOCAL character, so playing it for a
	-- helper shows them materials homing into their own body that go into somebody else's inventory -
	-- exactly the false claim the note above warns about. The drops go to the island's OWNER, so only
	-- the owner sees them fly.
	--
	-- The code is PlayMaterialPayout now (v3.9.259). Its bonus drop - coal from rock - pops from the same
	-- Origin as the normal yield; it once passed a "Position" that did not exist here, so the coal only
	-- ever appeared in the inventory with nothing erroring.
	--
	-- NOT FOR A PREDICTED HIT: the amount is the server's roll, so it waits for the confirm
	-- (PlayHitPayout).
	if not Predicted then
		PlayMaterialPayout(Node, Runtime)
	end

	if NewVisual then
		local NewRestPivot = NewVisual:GetPivot()
		local NewTiltedPivot = GetTiltedPivot(NewRestPivot, ChopDir)

		-- OWNER ONLY. The tilt and spring-back below stay for everyone - they are how a tree reacts to
		-- being hit - but the white flash is a "you did that" cue and belongs to the island's owner.
		--
		-- AND ONLY WITHIN THE ISLAND RADIUS (Marc, v3.9.31). A Highlight is a full-screen render pass in
		-- Roblox, and a crew of five workers swinging about eight times a second was creating and tweening
		-- one per swing whether or not the player was anywhere near the island. Nobody watching a flash
		-- 3,000 studs away needs it, and the tween runs regardless.
		if IsMine and DetailCull.IsNear(Runtime.BasePrimaryFrame.Position, DetailCullConfig.HighlightRadius) then
			task.spawn(PulseHighlight, NewVisual)
		end
		NewVisual:PivotTo(NewTiltedPivot)
		if Runtime.TransitionId == TransitionId then
			TweenPivot(NewVisual, NewTiltedPivot, NewRestPivot, SPRING_BACK_SECONDS, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		end
		if Runtime.TransitionId == TransitionId then
			AlignModelToReference(NewVisual, Runtime.BasePrimaryFrame, Runtime.BasePivot, Runtime.ReferencePartName)
		end
	end
end

local function AnimateRegrow(Node, Runtime, NewState, TransitionId)
	if Runtime.TransitionId ~= TransitionId then
		return
	end

	local NewVisual = ShowState(Node, Runtime, NewState)
	if NewVisual then
		PulseSize(NewVisual, REGROW_PULSE_SECONDS)
		if Runtime.TransitionId == TransitionId then
			AlignModelToReference(NewVisual, Runtime.BasePrimaryFrame, Runtime.BasePivot, Runtime.ReferencePartName)
		end
	end
end

local function HandleStateChange(Node, Runtime)
	local MaxState = ResourceNodeUtils.GetMaxState()
	local NewState = math.clamp(tonumber(Node:GetAttribute("ResourceState")) or 0, 0, MaxState)
	local OldState = Runtime.ShownState
	local PreviousServerState = Runtime.PendingState
	Runtime.PendingState = NewState
	Runtime.ChopRequestPending = false
	Runtime.ChopRequestDeadline = 0

	-- THE SERVER CATCHING UP WITH A HIT THIS CLIENT ALREADY SHOWED (v3.9.259). The tree has tilted, the
	-- sound has played and the stage has changed; all that is new is what was granted.
	if Runtime.PredictedState then
		if NewState > PreviousServerState and NewState <= Runtime.PredictedState then
			if NewState >= Runtime.PredictedState then
				Runtime.PredictedState = nil
			end
			task.spawn(PlayHitPayout, Node, Runtime, NewState)
			return
		end

		-- Past the prediction (a worker hit as well) or backwards (a regrow): the server wins outright
		-- and the normal path below animates from whatever is on screen.
		Runtime.PredictedState = nil
	end

	if NewState == OldState then
		return
	end

	Runtime.ShownState = NewState
	Runtime.TransitionId += 1
	local TransitionId = Runtime.TransitionId

	if NewState > OldState then
		task.spawn(AnimateHit, Node, Runtime, NewState, TransitionId)
	else
		task.spawn(AnimateRegrow, Node, Runtime, NewState, TransitionId)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Predicted hits (v3.9.259)
-- ---------------------------------------------------------------------------------------------
--
-- Marc: "the axe hits are delayed so it doesn't feel overall responsive and feels choppy". Every
-- reaction used to wait for the server's reply, so on a phone at 200ms the tree moved after the axe
-- had already been through it. Now the LOCAL PLAYER'S OWN swing shows the hit straight away - tilt,
-- sound, chips and the next stage, at the swing's contact frame - and the server's reply adds only
-- the material pop and fruit, which are its rolls to make.
--
-- REFUSED HITS SNAP BACK. If the server has not agreed within PredictConfirmSeconds, the tree returns
-- to the real state. The client already refuses everything it can know about (range, ownership,
-- regrowing), and the server no longer drops jittered or worker-locked swings, so this is rare.
--
-- ONLY THIS CLIENT PREDICTS. Everyone else watching still sees the hit when the server reports it,
-- exactly as before.

-- DOES THIS PLAYER'S SWING FELL THE WHOLE TREE? (v3.9.264) True with the Galaxy Tools pass, whose
-- InstantFell finishes the struck tree in one swing on the server. Predicting a single stage for it
-- made every galaxy swing first look like an ordinary chop and then jump to felled when the server
-- answered - which is half of what Alex reported as "galaxy axe doesnt always register".
--
-- Frenzy also fells in one hit, but its FrenzyUntil stamp is the SERVER's os.clock, which this client
-- cannot compare against - so Frenzy keeps the single-stage prediction and the server jump.
--
-- PurchaseController is RIVET's; it is only READ here, lazily, so a missing module just means no
-- full-fell prediction rather than an error.
local CachedPurchaseController = nil

local function HasInstantFell()
	if GalaxyToolsConfig.Enabled == false or GalaxyToolsConfig.InstantFell == false then
		return false
	end

	if CachedPurchaseController == nil then
		local Ok, Module = pcall(function()
			return require(RivetClient:WaitForChild("Commerce"):WaitForChild("PurchaseController"))
		end)
		CachedPurchaseController = (Ok and Module) or false
	end
	if not CachedPurchaseController then
		return false
	end

	local Ok, Owned = pcall(CachedPurchaseController.OwnsPass, GalaxyToolsConfig.PassName or "GalaxyTools")
	return Ok and Owned == true
end

-- Puts a node back to what the server says, dropping any prediction. Used when the server refuses a
-- swing (ChopRefused, v3.9.264) and, as the fallback, when no answer arrives in PredictConfirmSeconds.
local function SnapBack(Node, Runtime)
	Runtime.PredictedState = nil
	Runtime.PredictDeadline = 0
	Runtime.DestroySoundPredicted = false

	local Real = Runtime.PendingState
	if Runtime.ShownState ~= Real then
		Runtime.ShownState = Real
		Runtime.TransitionId += 1
		local Visual = ShowState(Node, Runtime, Real)
		if Visual then
			AlignModelToReference(Visual, Runtime.BasePrimaryFrame, Runtime.BasePivot, Runtime.ReferencePartName)
		end
	end
end

-- FellAll: the swing fells the whole tree (HasInstantFell), so the prediction goes straight to the
-- last state rather than one step.
local function PredictHit(Node, Runtime, ChopDir, FellAll)
	if ResourceNodeCatalog.Settings.PredictHits == false then
		return
	end

	local MaxState = ResourceNodeUtils.GetMaxState()
	local Target = if FellAll then MaxState else Runtime.ShownState + 1
	if Target > MaxState or Target <= Runtime.ShownState then
		return
	end

	Runtime.PredictedState = Target
	Runtime.ShownState = Target
	Runtime.TransitionId += 1
	task.spawn(AnimateHit, Node, Runtime, Target, Runtime.TransitionId, { ChopDir = ChopDir })

	local Deadline = os.clock() + (tonumber(ResourceNodeCatalog.Settings.PredictConfirmSeconds) or 1.5)
	Runtime.PredictDeadline = Deadline

	task.delay(Deadline - os.clock(), function()
		-- A later prediction owns its own deadline, and a confirmed one has already cleared itself.
		if Registry[Node] ~= Runtime or Runtime.PredictDeadline ~= Deadline or not Runtime.PredictedState then
			return
		end

		SnapBack(Node, Runtime)
	end)
end

-- THE SERVER SAID NO (v3.9.264). Snap back now rather than after PredictConfirmSeconds, and free the
-- node for the next swing. Before this a refused galaxy swing left the tree drawn as felled, which also
-- took it out of TryChop's candidates - so the player could not swing at it again for 1.5s.
local function OnChopRefused(Node)
	local Runtime = typeof(Node) == "Instance" and Registry[Node] or nil
	if not Runtime then
		return
	end

	Runtime.ChopRequestPending = false
	Runtime.ChopRequestDeadline = 0

	if Runtime.PredictedState then
		SnapBack(Node, Runtime)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Registration
-- ---------------------------------------------------------------------------------------------

-- Tells the player why THEIR swing did nothing.
--
-- ONE CONNECTION ON A REMOTE, NOT A WATCHER ON EVERY NODE. This used to read three attributes that
-- the server stamped on the node itself - and a node is a replicated Workspace instance, so those
-- attributes reached EVERY client and every client ran this handler. One player swinging a level 1
-- axe at bamboo put "Axe Level 2 Required" on the screen of everyone in the server, including the
-- players who already had the axe and the ones nowhere near the node.
--
-- A refusal is addressed to one person, and an attribute has no addressee. The remote does, so there
-- is nothing left to filter here: if this fires, it was this player's swing that was refused.
-- See the tool gate in ResourceNodeService for the server half.
--
-- Throttled, because chopping is held down: without it a blocked node would stack a toast every swing
-- and bury the screen in the same message.
local LastBlockedToast = 0

local function OnChopBlocked(Tool, Level, WorkerContext)
	Level = tonumber(Level)
	if not Level then
		return
	end

	-- Named by the server, so a pickaxe node says Pickaxe rather than always Axe.
	Tool = tostring(Tool or "Axe")

	-- ABOUT A WORKER, NOT ABOUT YOU. WorkerService sends this when every node of a worker's material
	-- is above the owner's tool level, so the worker has nothing it is allowed to break. Already
	-- throttled on the server, so it is shown straight away rather than sharing the swing throttle.
	--
	-- Before this, the only signal was the plain "Pickaxe Level 3 Required" fired on every refused
	-- WORKER swing - which reached the owner wherever they stood and read as if they had swung.
	if type(WorkerContext) == "table" then
		Notify.Error(string.format("Your %s need %s Level %d for %s",
			tostring(WorkerContext.Workers or "Workers"), Tool, Level, tostring(WorkerContext.Material or "that")))
		return
	end

	local Now = os.clock()
	if Now - LastBlockedToast < (ResourceNodeCatalog.Settings.BlockedToastSeconds or 2) then
		return
	end
	LastBlockedToast = Now

	Notify.Error(Tool .. " Level " .. Level .. " Required")
	-- WHERE TO GET IT (v3.9.423) [Marc: a YouTuber was confused where to upgrade - "the bamboo hitting prompts
	-- are vague saying you need lvl 2 axe but doesn't specify where"]. A second toast straight after, which
	-- the toast stack draws underneath the red one. Named per tool - the Axe and the Pickaxe each have
	-- their own Upgrade Station (ToolUpgradeConfig.Stations).
	Notify.Info(string.format(ResourceNodeCatalog.Settings.UpgradeHintText or "Upgrade your %s at the Upgrade Station", Tool),
		ResourceNodeCatalog.Settings.UpgradeHintColour or Color3.fromRGB(255, 220, 90))
end

local function RegisterNode(Node)
	if Registry[Node] or Registering[Node] then
		return
	end

	if not ResourceNodeUtils.IsLiveNodeInstance(Node) and not ResourceNodeUtils.CanBecomeLiveNode(Node) then
		return
	end

	local NodeName = ResourceNodeUtils.GetNodeNameFromInstance(Node)
	if not NodeName then
		return
	end

	Registering[Node] = true

	task.spawn(function()
		if not ResourceNodeUtils.WaitForLiveNode(Node, 5) then
			Registering[Node] = nil
			return
		end

		ResourceNodeUtils.WaitForOwningTileSettled(Node)
		local VisualRoot = CreateVisualRoot(Node)
		RestoreLegacyWrappedFull(Node, VisualRoot)

		if not WaitForAuthoredVisualReady(Node, 5) then
			if VisualRoot.Parent then
				VisualRoot:Destroy()
			end
			Registering[Node] = nil
			return
		end

		Registering[Node] = nil

		if not ResourceNodeUtils.IsLiveNodeInstance(Node) or Registry[Node] then
			return
		end

		EnsurePrimaryPart(Node)
		local BasePivot = Node:GetPivot()
		local BasePrimaryFrame = (Node.PrimaryPart and Node.PrimaryPart.CFrame) or BasePivot
		local InitialState = math.clamp(tonumber(Node:GetAttribute("ResourceState")) or 0, 0, ResourceNodeUtils.GetMaxState())

		local Runtime = {
			Active = true,
			Node = Node,
			NodeName = NodeName,
			VisualRoot = VisualRoot,
			BasePivot = BasePivot,
			BasePrimaryFrame = BasePrimaryFrame,
			ReferencePartName = Node.PrimaryPart and Node.PrimaryPart.Name or nil,
			Position = BasePrimaryFrame.Position,
			AuthoredPartStates = CaptureAuthoredPartStates(Node),
			ShownState = InitialState,
			PendingState = InitialState,
			PredictedState = nil, -- set while a local swing is shown ahead of the server (v3.9.259)
			PredictDeadline = 0,
			ChopRequestPending = false,
			ChopRequestDeadline = 0,
			TransitionId = 0,
			StateCache = {},
			CurrentVisual = nil,
			StateConnection = nil,
			DestroyConnection = nil,
			ChildAddedConnection = nil,
			AuthoredDescendantConnection = nil,
		}

	Registry[Node] = Runtime
		ShowState(Node, Runtime, InitialState)
		task.spawn(PrewarmStateCache, Runtime)

		Runtime.StateConnection = Node:GetAttributeChangedSignal("ResourceState"):Connect(function()
			if Registry[Node] == Runtime then
				HandleStateChange(Node, Runtime)
			end
		end)

		Runtime.DestroyConnection = Node.Destroying:Connect(function()
			if Registry[Node] == Runtime then
				Registry[Node] = nil
				DestroyRuntime(Runtime)
			end
		end)

		Runtime.ChildAddedConnection = Node.ChildAdded:Connect(function(Child)
			if IsAuthorableVisualChild(Child) then
				ClearResourceVisualAttributes(Child)
			end
		end)

		Runtime.AuthoredDescendantConnection = Node.DescendantAdded:Connect(function(Descendant)
			if IsAuthoredBasePart(Node, Descendant) then
				TrackAuthoredPart(Runtime, Descendant)
			end
		end)
	end)
end

local function UnregisterNode(Node)
	Registering[Node] = nil

	local Runtime = Registry[Node]
	if not Runtime then
		return
	end

	Registry[Node] = nil
	DestroyRuntime(Runtime)
end

-- ---------------------------------------------------------------------------------------------
-- Chop input
-- ---------------------------------------------------------------------------------------------

-- Throttled like the tool-tier toast, and for the same reason: chopping is held down, so without it
-- standing in a visitor's tree would stack a toast every swing.
local LastForeignToast = 0

local function TryChop()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local MaxState = ResourceNodeUtils.GetMaxState()
	local ClosestNode = nil
	local ClosestDistance = math.huge

	-- Read once, not per node: the root does not move during the loop, and every property read is a trip
	-- into the engine - half of what the loop below still costs when it reads it per node (v3.9.484).
	local RootPosition = Root.Position

	for Node, Runtime in pairs(Registry) do
		-- DISTANCE FIRST (v3.9.484) [Marc: "find why fps drops when you left click and left click to mine or
		-- chop"]. This loop runs EVERY FRAME while the button is held, over every node in the SERVER - every
		-- island, ~375 nodes each - and it used to open with IsLiveNodeInstance, an ancestry, tag and
		-- nested-node walk: 3.95 ms a frame for 792 nodes on a fast PC, growing with every player who joins
		-- and several times worse on a phone. The cached position rules out all but the few nodes in reach
		-- for the price of a subtraction; the same checks as before then run on those alone.
		if Runtime.Active then
			local Distance = (Runtime.Position - RootPosition).Magnitude

			-- A NODE THAT IS GROWING BACK IS NOT A TARGET, exactly as a felled one is not.
			--
			-- Filtered out of the CANDIDATE loop rather than refused after the pick, so the swing moves on to
			-- the next tree in range instead of landing on nothing. The server refuses it too; this is the
			-- half that keeps the axe useful while one tree in a stand is busy finishing.
			if Distance < ClosestDistance
				and Distance <= ResourceNodeUtils.GetChopRange(Runtime.NodeName)
				and math.max(Runtime.PendingState, Runtime.PredictedState or 0) < MaxState
				and Node:GetAttribute("ResourceRegrowing") ~= true
				and ResourceNodeUtils.IsInteractive(Runtime.NodeName)
				and ResourceNodeUtils.IsLiveNodeInstance(Node) then
				ClosestDistance = Distance
				ClosestNode = Node
			end
		end
	end

	-- AN ISLAND THIS PLAYER MAY NOT WORK. The server refuses it outright, so firing would be a request
	-- that can only ever be thrown away - and a swing that silently does nothing reads as the axe being
	-- broken rather than as the tree not being theirs.
	--
	-- MayWorkNode rather than IsLocalPlayerNode: an owner who has granted permission expects their
	-- friend's swings to land, and refusing here would stop the request ever reaching the server.
	--
	-- Checked AFTER the node is picked rather than filtering the candidate loop, so the player is told
	-- why instead of the tree simply never being found. Islands are hundreds of studs apart, so a
	-- foreign node in range can never be hiding one of your own.
	if ClosestNode and not MayWorkNode(ClosestNode) then
		local Now = os.clock()
		if Now - LastForeignToast >= (ResourceNodeCatalog.Settings.BlockedToastSeconds or 2) then
			LastForeignToast = Now

			-- WHAT TO DO ABOUT IT, not just what went wrong [Marc, v3.9.152]. "Not Your Island" was
			-- accurate and useless: this island CAN be worked, the owner just has to allow it, and a
			-- player told only that it is not theirs has no reason to think otherwise.
			--
			-- NAMED, because that is the difference between advice and a shrug - the player now knows who
			-- to ask, and the owner grants it from the island permissions menu.
			--
			-- "Let you help" matches the permissions menu's own language, which labels a granted player
			-- "Can help on your island" and the button "Allow". The two should not drift apart.
			--
			-- The toast label is TextScaled and TextWrapped, so the longer line shrinks and wraps rather
			-- than overflowing, whatever the owner's name turns out to be.
			local Owner = NodeOwnerName(ClosestNode)
			Notify.Error(
				if Owner then "Ask " .. Owner .. " To Let You Help Here"
				else "Ask The Island Owner To Let You Help Here"
			)
		end
		return
	end

	if ClosestNode then
		local Now = os.clock()
		local Runtime = Registry[ClosestNode]
		if Runtime.ChopRequestPending and Now < Runtime.ChopRequestDeadline then
			return
		end

		local LastRequest = LastChopRequest[ClosestNode]
		if LastRequest and (Now - LastRequest) < CHOP_REQUEST_DEBOUNCE_SECONDS then
			return
		end
		LastChopRequest[ClosestNode] = Now
		Runtime.ChopRequestPending = true
		Runtime.ChopRequestDeadline = Now + CHOP_REQUEST_TIMEOUT_SECONDS

		-- Stamped so AnimateHit can align the reaction to this swing's contact frame. Only set for the
		-- LOCAL player's swings, so another player's chop reacts immediately on confirm - there is no
		-- local animation to line it up with.
		Runtime.LastSwingClock = Now

		-- If this swing is the one that fells the tree, play the destruction sound NOW rather than
		-- waiting for the server to confirm. The round trip put it audibly behind the swing that caused
		-- it. Guarded so the confirmed state change does not play it a second time.
		-- Counted from what is SHOWN, which includes any hit still waiting on the server.
		local ShownBase = math.max(Runtime.PendingState, Runtime.PredictedState or 0)

		-- A galaxy swing fells the whole tree, so it is a felling swing whatever stage the tree is at
		-- (v3.9.264) - but only if the tool can break this node at all, or the server refuses it.
		local CanBreak = ResourceNodeUtils.CanPlayerBreak(LocalPlayer, Runtime.NodeName)
		local FellAll = CanBreak and HasInstantFell()

		if (FellAll or ShownBase + 1 >= MaxState) and not Runtime.DestroySoundPredicted then
			-- Latched while IsGold is still set: the server clears it the moment the tree hits max
			-- state, and the confirmed destroy path runs after that reply lands.
			Runtime.WasGold = ClosestNode:GetAttribute("IsGold") == true
			-- SET FROM THE RESULT, not before the call. See the note on PlayDestroySound: latching it
			-- unconditionally meant any prediction that produced no sound also silenced the confirmed
			-- one, and the tree fell without a noise.
			Runtime.DestroySoundPredicted = PlayDestroySound(ClosestNode, Runtime) == true
		elseif not FellAll and ShownBase + 1 < MaxState then
			-- Not a felling swing, so clear any prediction left stuck by a rejected chop. Without this a
			-- single rejected request would silence the NEXT tree this node ever drops.
			Runtime.DestroySoundPredicted = false
		end

		RequestChopRemote:FireServer(ClosestNode)

		-- NOT PREDICTED when the tool is too weak for this node. The request still goes out above so the
		-- server answers with its "Axe Level N Required" toast, but showing the hit first would make the
		-- tree chop and then snap back. Same check the server makes, off the replicated <Tool>Level.
		if CanBreak then
			-- Same direction the server will stamp as LastChopDir: chopper to node, flat.
			local Flat = Vector3.new(Runtime.Position.X - Root.Position.X, 0, Runtime.Position.Z - Root.Position.Z)
			PredictHit(ClosestNode, Runtime, Flat.Magnitude > 0.001 and Flat.Unit or nil, FellAll)
		end
	end
end

-- The swing is driven by the INPUT, not by landing a hit. Holding swings the held tool on a fixed
-- cadence regardless of where the cursor is or whether anything is in range. Previously the swing
-- only played as part of a successful chop, so holding while outside ChopRange looked exactly like
-- the click had been ignored, and the only reliable way to be inside ChopRange was to be close
-- enough that the tree filled the cursor - which read as "you have to click ON the tree".
local function TrySwing()
	local ToolName = ToolAnimator.GetHeldTool()
	if not ToolName then
		return
	end

	-- THE ROD IS NOT SWUNG. Its clicks belong to FishingController - charging, casting and reeling -
	-- and an axe swing playing over the cast would fight the rod's own animations.
	if ToolName == "Fishing_Rod" then
		return
	end

	local Now = os.clock()
	if Now - LastSwingTime < SWING_INTERVAL_SECONDS then
		return
	end

	LastSwingTime = Now
	ToolAnimator.PlaySwing(ToolName)
end

local function OnPressed(_, WasGameProcessed)
	if WasGameProcessed then
		return
	end
	-- PLACING OR PICKING UP A DECORATION (v3.9.463): that click (or R2) is the placement, not a swing.
	-- Without this every placement also chopped the nearest node.
	if game:GetService("Players").LocalPlayer:GetAttribute("DecorPlacing") then
		return
	end

	IsHolding = true
	TrySwing()
	TryChop()
end

local function OnReleased()
	IsHolding = false
end

function ResourceNodeController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	GemDropEffect.Start()

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local ResourcesCommunication = Communication:WaitForChild("GAME"):WaitForChild("Resources")
		RequestChopRemote = ResourcesCommunication:WaitForChild("RequestChop")
		ResourcesCommunication:WaitForChild("ChopBlocked").OnClientEvent:Connect(OnChopBlocked)
		local ChopRefused = ResourcesCommunication:FindFirstChild("ChopRefused")
		if ChopRefused then
			ChopRefused.OnClientEvent:Connect(OnChopRefused)
		end

		-- WHICH ISLANDS THIS PLAYER MAY WORK, pushed by IslandPermissionService.
		--
		-- The same remote carries both halves: the first argument is the list an OWNER has granted, which
		-- only the permissions menu cares about, and the second is the list of owners who have granted
		-- THIS player - which is what the swing gate needs. Sent together so they cannot arrive out of
		-- step with each other.
		local Permissions = Communication:WaitForChild("GAME"):FindFirstChild("Permissions")
		local PermissionState = Permissions and Permissions:FindFirstChild("State")
		if PermissionState then
			PermissionState.OnClientEvent:Connect(function(_Granted, Allowed)
				-- nil means "this push was not about me", so the existing list stands rather than being
				-- cleared by a message meant for the menu.
				if type(Allowed) ~= "table" then
					return
				end

				table.clear(AllowedIslands)
				for _, UserId in ipairs(Allowed) do
					AllowedIslands[UserId] = true
				end
			end)

			-- ASKED FOR, not just waited on. A push sent before this listener existed is gone - FireClient
			-- does not queue - and without this the client would refuse its own swings for the whole
			-- session despite having been granted access.
			local Request = Permissions:FindFirstChild("Request")
			if Request then
				Request:FireServer()
			end
		end

		InputService.Start()

		task.spawn(PreloadStateTemplates)

		for _, Tag in ipairs(ResourceNodeUtils.BuildTagList()) do
			for _, Node in ipairs(CollectionService:GetTagged(Tag)) do
				RegisterNode(Node)
			end
			CollectionService:GetInstanceAddedSignal(Tag):Connect(RegisterNode)
			CollectionService:GetInstanceRemovedSignal(Tag):Connect(UnregisterNode)
		end

		-- ONE ATTEMPT PER NODE IS NOT ENOUGH UNDER STREAMING, and everything above this is one attempt.
		--
		-- GetTagged and the added signal both fire for a node the moment it is TAGGED, which under
		-- workspace.StreamingEnabled is not the moment its PARTS arrive. RegisterNode meets a model with
		-- nothing in it, CanBecomeLiveNode says no, and it returns - and nothing ever asks again. The node
		-- is then permanently invisible to this controller: no ResourceState connection, so it never
		-- animates a hit or a regrow, and TryChop cannot see it, so swinging at it does nothing at all.
		--
		-- MEASURED: a node 2,200 studs out sat unregistered with zero parts; standing next to it for ten
		-- seconds streamed its parts in (0 -> 2) and it was STILL unregistered. That is what a visitor
		-- walking onto another player's island hits - most of that island was far away when they joined -
		-- and it is why only the handful of tiles whose single attempt happened to land ever worked.
		--
		-- The sweep is cheap and idempotent: RegisterNode returns immediately for anything already
		-- registered, already registering, or still partless, so a node that cannot yet be built costs one
		-- table lookup per pass and nothing else.
		task.spawn(function()
			while true do
				task.wait(tonumber(ResourceNodeCatalog.Settings.RegisterSweepSeconds) or 2)

				for _, Tag in ipairs(ResourceNodeUtils.BuildTagList()) do
					for _, Node in ipairs(CollectionService:GetTagged(Tag)) do
						if not Registry[Node] and not Registering[Node] then
							RegisterNode(Node)
						end
					end
				end
			end
		end)

		InputService.Clicked:Connect(OnPressed)
		InputService.Released:Connect(OnReleased)

		RunService.Heartbeat:Connect(function()
			if not IsHolding then
				return
			end

			TrySwing()
			TryChop()
		end)
	end)
end

return ResourceNodeController
