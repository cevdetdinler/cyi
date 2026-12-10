-- DecorationController.luau
-- Placing and picking up decorations on your own island. Design notes: Shared.CONFIG.World
-- .DecorationConfig. The server (Server.GAME.World.DecorationService) re-checks everything.
--
-- THIS MODULE HAS NO UI ON PURPOSE. The menu, the HUD button and the placement prompt belong to
-- DecorationMenuController, which is the stand-in until Alex's real menu [Marc: "currently add a temp hud
-- button and UI alex will make a real one later"]. Everything a UI needs is the API below, so replacing
-- the UI means replacing that one module and nothing here.
--
-- CONTROLS, TIMBER 2'S WAY (v3.9.486) [Marc: "port over how timber 2 did mobile & console support"]: one
-- ContextActionService bind per action, carrying its keyboard key, its gamepad button and - on a touch screen -
-- an on-screen button that RIVET's TouchButtonManager arcs round the jump button. Bound while a mode is on, at
-- PlatformUiConfig.DecorationKeys.Priority + 1, so they win over the catalog's own pad keys underneath:
--   Place     click / R2 / PLACE button       Rotate   R / D-pad left / ROTATE button (45 degrees)
--   Undo      F / D-pad up / UNDO button      Done     Q / B / DONE button
--   Clipping  Y / D-pad down                  Grid     U / L2           (Master Builder - see below)
-- The ghost aims at the mouse, the middle of the screen on a pad, and the last TAP on a phone (a tap moves it,
-- the PLACE button places it - a drag turns the camera, as before). A key billboard rides beside the ghost
-- on PC and console (Timber 2's), off on touch screens, where the buttons say it.
--
-- MASTER BUILDER (v3.9.486, a gamepass like Timber 2's): CLIPPING lets a piece stand inside others - the ghost
-- turns purple where it would have been red - and GRID OFF snaps to the fine grid. Without the pass a toggle
-- opens the purchase instead. The server re-checks the pass; these are only requests.
--
-- FRIENDS' ISLANDS (v3.9.486): standing on an island whose owner gave you the DECORATE permission, the catalog
-- and the ghost work on THAT island with THAT owner's decorations (RefreshTarget). Anywhere else, your own.
--
-- WHILE A MODE IS ON, the player carries a local DecorPlacing attribute, and the tool swing and item
-- pickups ignore clicks - otherwise every placement also chopped the nearest tree (v3.9.463).
-- The ghost is green where the server would accept it and red where it would not, because it is judged
-- with the server's own rules (Shared.GAME.World.DecorationUtils).
--
-- THE GHOST STANDS WHERE THE CURSOR IS (v3.9.462): on the first ground the camera ray reaches, or on top
-- of a box for a stackable item, and that height goes to the server with the placement.
--
-- FENCES (v3.9.464) [Marc: "fences are weird to place like how do they connect"]: near a post of the same
-- fence the ghost SNAPS to exactly one fence length from it (DecorationUtils.FenceMagnet - the last post
-- placed wins, so clicking along extends the run), and the panel that would be built is drawn as a see-
-- through preview between them. A red beam is left only for a post that is close but would NOT join.
--
-- API:
--   DecorationController.Start()
--   DecorationController.GetOwned() -> { [Id] = count }      unplaced, from the server's attribute
--   DecorationController.Buy(Id, Count) -> { Ok, Error? }
--   DecorationController.StartPlacing(Id)
--   DecorationController.StartPickUp()
--   DecorationController.Stop()
--   DecorationController.Rotate() / .Undo() / .Confirm()
--   DecorationController.Bulldoze() -> { Ok, Count?, Error? }   every decoration back into the inventory
--   DecorationController.GetMode() -> "None" | "Place" | "PickUp", Id
--   DecorationController.RefreshTarget() -> Owner     whose island to build on, from where the player stands
--   DecorationController.GetTargetOwner() -> Player
--   DecorationController.GetPlacedCount() -> number   placed on the target island
--   DecorationController.ToggleClip() / .ToggleFine() -> changed   (Master Builder)
--   DecorationController.GetToggles() -> ClipOn, FineOn
--   DecorationController.OwnsMasterBuilder() -> boolean
--   DecorationController.OwnedChanged   BindableEvent ()          the target's inventory or placed count
--   DecorationController.ModeChanged    BindableEvent (Mode, Id)
--   DecorationController.StatusChanged  BindableEvent (Ok, Reason, Joins, Clipped)   the ghost's verdict, on
--                                        change. Joins: for a fence post, how many panels placing it builds
--   DecorationController.TargetChanged  BindableEvent (Owner)
--   DecorationController.TogglesChanged BindableEvent (ClipOn, FineOn)   also when the pass is bought

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local DecorationConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("DecorationConfig"))
local PlatformUiConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("PlatformUiConfig"))
local MarketInfo = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("MarketInfo"))
local DecorationUtils = require(Shared:WaitForChild("GAME"):WaitForChild("World"):WaitForChild("DecorationUtils"))
local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))
local RivetClient = script.Parent.Parent.Parent:WaitForChild("RIVET")
local InputService = require(RivetClient:WaitForChild("Input"):WaitForChild("InputService"))
local KeybindIconManager = require(RivetClient:WaitForChild("UX"):WaitForChild("KeybindIconManager"))

local LocalPlayer = Players.LocalPlayer

local DecorationController = {}
DecorationController.OwnedChanged = Instance.new("BindableEvent")
DecorationController.ModeChanged = Instance.new("BindableEvent")
DecorationController.StatusChanged = Instance.new("BindableEvent")
DecorationController.TargetChanged = Instance.new("BindableEvent")
DecorationController.TogglesChanged = Instance.new("BindableEvent")

local VALID_COLOUR = Color3.fromRGB(90, 225, 110)
local INVALID_COLOUR = Color3.fromRGB(235, 70, 70)
local PICKUP_COLOUR = Color3.fromRGB(255, 205, 60)
local CLIP_COLOUR = DecorationConfig.ClipColour or Color3.fromRGB(147, 53, 255)

-- The build actions (see the header). Their touch buttons are bound in this order, which is the order
-- TouchButtonManager lays them round the jump button.
local ACTIONS = {
	Place = "DecorBuildPlace",
	Rotate = "DecorBuildRotate",
	Undo = "DecorBuildUndo",
	Stop = "DecorBuildStop",
	Clip = "DecorBuildClip",
	Grid = "DecorBuildGrid",
}
-- Keyboard keys are Timber 2's; the pad buttons are PlatformUiConfig.DecorationKeys, shared with the catalog.
local PadKeys = PlatformUiConfig.DecorationKeys or {}
local KEYS = {
	Place = { PadKeys.Place or Enum.KeyCode.ButtonR2 },
	Rotate = { Enum.KeyCode.R, PadKeys.Rotate or Enum.KeyCode.DPadLeft },
	Undo = { Enum.KeyCode.F, PadKeys.Undo or Enum.KeyCode.DPadUp },
	Stop = { Enum.KeyCode.Q, PadKeys.Back or Enum.KeyCode.ButtonB },
	Clip = { Enum.KeyCode.Y, PadKeys.Clip or Enum.KeyCode.DPadDown },
	Grid = { Enum.KeyCode.U, PadKeys.Grid or Enum.KeyCode.ButtonL2 },
}
DecorationController.Keys = KEYS

-- Judged no more often than this (v3.9.486). On the fine grid the snapped cell changes on almost every frame
-- the mouse moves; this caps the placement checks at ~30 a second, which the eye cannot tell from 60.
local MIN_JUDGE_SECONDS = 1 / 30
-- AND NEVER MORE THAN ABOUT AN EIGHTH OF THE TIME (v3.9.499). Placement is judged by real shapes now (DecorationUtils
-- .ShapeTouches): on open ground that is ~0.2 ms, but a big piece dragged through other decorations measured 5 ms
-- a check (the gazebo's pillars are one detailed mesh). After each check the next waits this many times as long as
-- it took, so a slow spot slows the ghost a little instead of the frame rate.
local JUDGE_COST_FACTOR = 8

local IsStarted = false
local Remotes = nil

local Mode = "None"
local CurrentId = nil
local Rot = 0
local Ghost = nil
local GhostHighlight = nil
local HoverHighlight = nil
local HoverModel = nil
-- The last spot judged: { LX, LZ, Rot, Ok, Reason }. Re-judged only when the snapped spot changes.
local Judged = nil
local LastStatus = nil
local TouchPoint = nil
local Requesting = false
-- Placed this session, newest last, for F: { Uid, Owner } - Owner is whose island it went on.
local UndoStack = {}
local LastJudgeAt = 0
local JudgeGap = MIN_JUDGE_SECONDS

-- WHOSE ISLAND (v3.9.486). The local player, or a friend who granted the DECORATE permission and whose island
-- the player was standing on when the catalog opened or a piece was picked (RefreshTarget).
local TargetOwner = LocalPlayer
-- [OwnerUserId] = true: islands this player may decorate. Server truth, from Permissions.State's 4th argument.
local DecorAllowed = {}
local OwnerConnections = {}

-- Master Builder's two toggles (session only - Timber 2 does the same).
local ClipOn, FineOn = false, false

local function OwnerOf()
	if TargetOwner and TargetOwner.Parent then
		return TargetOwner
	end
	return LocalPlayer
end

function DecorationController.GetTargetOwner()
	return OwnerOf()
end

function DecorationController.GetOwned()
	local Owned = {}
	local Raw = OwnerOf():GetAttribute(DecorationConfig.OwnedAttribute)
	if type(Raw) == "string" then
		for Id, N in Raw:gmatch("([^:,]+):(%d+)") do
			Owned[Id] = tonumber(N)
		end
	end
	return Owned
end

function DecorationController.GetPlacedCount()
	return tonumber(OwnerOf():GetAttribute(DecorationConfig.PlacedCountAttribute)) or 0
end

function DecorationController.GetMode()
	return Mode, CurrentId
end

local function GetPlot()
	return DecorationUtils.FindPlot(OwnerOf())
end

-- The island the player is standing on - the plot whose Land is under their feet - or nil (the sea, a boat).
local function IslandOwnerUnderPlayer()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	local GameFolder = workspace:FindFirstChild("GAME")
	local Plots = GameFolder and GameFolder:FindFirstChild("Plots")
	if not Root or not Plots then
		return nil
	end
	local Lands, OwnerOfLand = {}, {}
	for _, Plot in ipairs(Plots:GetChildren()) do
		local Land = Plot:FindFirstChild("Land")
		local Owner = Plot:FindFirstChild("Owner")
		if Land and Owner and Owner:IsA("ObjectValue") then
			table.insert(Lands, Land)
			OwnerOfLand[Land] = Owner.Value
		end
	end
	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = Lands
	local Hit = workspace:Raycast(Root.Position, Vector3.new(0, -60, 0), Params)
	if not Hit then
		return nil
	end
	for Land, Owner in pairs(OwnerOfLand) do
		if Hit.Instance:IsDescendantOf(Land) then
			return Owner
		end
	end
	return nil
end

-- The target's inventory and placed count drive the catalog, so their attributes are watched - the
-- target's, which is a friend's while building on their island.
local function WatchOwner(Owner)
	for _, Connection in ipairs(OwnerConnections) do
		Connection:Disconnect()
	end
	table.clear(OwnerConnections)
	for _, Attribute in ipairs({ DecorationConfig.OwnedAttribute, DecorationConfig.PlacedCountAttribute,
		DecorationConfig.MaxAttribute or "DecorMax" }) do
		table.insert(OwnerConnections, Owner:GetAttributeChangedSignal(Attribute):Connect(function()
			DecorationController.OwnedChanged:Fire()
		end))
	end
end

local function SetTarget(Owner)
	if Owner == TargetOwner then
		return
	end
	TargetOwner = Owner
	WatchOwner(Owner)
	DecorationController.TargetChanged:Fire(Owner)
	DecorationController.OwnedChanged:Fire()
end

-- WHOSE ISLAND TO BUILD ON, decided from where the player stands: a friend's, only if they have granted the
-- DECORATE permission; otherwise always your own. Asked when the catalog opens and when a piece is picked,
-- not every frame - the piece in hand is the island owner's, so the target must not change under it.
function DecorationController.RefreshTarget()
	local Owner = IslandOwnerUnderPlayer()
	if not (typeof(Owner) == "Instance" and Owner:IsA("Player") and Owner ~= LocalPlayer and Owner.Parent
		and DecorAllowed[Owner.UserId] == true) then
		Owner = LocalPlayer
	end
	SetTarget(Owner)
	return Owner
end

-- Sent with every placement and pick-up: whose island, and the Master Builder requests.
local function RequestFlags()
	return { Owner = OwnerOf().UserId, Clip = ClipOn or nil, Fine = FineOn or nil }
end

local function Invoke(Name, ...)
	if not Remotes then
		return { Ok = false, Error = "Not ready" }
	end
	local Ok, Result = pcall(Remotes[Name].InvokeServer, Remotes[Name], ...)
	if not Ok or type(Result) ~= "table" then
		return { Ok = false, Error = "Something went wrong" }
	end
	return Result
end

-- MASTER BUILDER (v3.9.486). Ownership from RIVET's client cache; required lazily so a commerce hiccup can
-- never stop this module loading.
local CachedPurchases = nil
local function GetPurchases()
	if CachedPurchases == nil then
		local Ok, Module = pcall(function()
			return require(RivetClient:WaitForChild("Commerce"):WaitForChild("PurchaseController"))
		end)
		CachedPurchases = Ok and Module or false
	end
	return CachedPurchases or nil
end

function DecorationController.OwnsMasterBuilder()
	local Purchases = GetPurchases()
	local Ok, Owned = pcall(function()
		return Purchases and Purchases.OwnsPass(DecorationConfig.MasterBuilderPass)
	end)
	return Ok and Owned == true
end

local function Toggle(Which)
	if not DecorationController.OwnsMasterBuilder() then
		local Purchases = GetPurchases()
		local PassId = (MarketInfo.Passes or {})[DecorationConfig.MasterBuilderPass]
		if Purchases and type(PassId) == "number" then
			Notify.Info("Clipping and free placement come with the Master Builder pass")
			pcall(Purchases.PromptPass, DecorationConfig.MasterBuilderPass)
		else
			Notify.Error("Master Builder isn't available yet")
		end
		return false
	end
	if Which == "Clip" then
		ClipOn = not ClipOn
	else
		FineOn = not FineOn
	end
	-- Judged again at once, under the new rules.
	Judged = nil
	DecorationController.TogglesChanged:Fire(ClipOn, FineOn)
	return true
end

function DecorationController.ToggleClip()
	return Toggle("Clip")
end

function DecorationController.ToggleFine()
	return Toggle("Fine")
end

function DecorationController.GetToggles()
	return ClipOn, FineOn
end

function DecorationController.Bulldoze()
	DecorationController.Stop()
	local Result = Invoke("PickUpAll")
	if Result.Ok then
		-- Bulldozing is your own island only; undo entries for a friend's island stay.
		for Index = #UndoStack, 1, -1 do
			if UndoStack[Index].Owner == LocalPlayer then
				table.remove(UndoStack, Index)
			end
		end
		Notify.Info("Bulldozed " .. tostring(Result.Count) .. " decoration" .. (Result.Count == 1 and "" or "s")
			.. " back into your inventory")
	else
		Notify.Error(Result.Error or "Could not bulldoze")
	end
	return Result
end

function DecorationController.Buy(Id, N)
	local Result = Invoke("Buy", Id, N or 1)
	if not Result.Ok then
		Notify.Error(Result.Error or "Could not buy that")
	end
	return Result
end

-- Fence beams: other post -> { Beam, Attachment }. World attachments on Terrain, so neither end belongs
-- to a model that could be destroyed under it.
local Beams = {}
local GhostAttachment = nil
-- Fence panel previews: other post -> see-through segment model.
local SegmentGhosts = {}

local function ClearBeams()
	for _, Pair in pairs(Beams) do
		Pair.Beam:Destroy()
		Pair.Attachment:Destroy()
	end
	Beams = {}
	for _, Preview in pairs(SegmentGhosts) do
		Preview:Destroy()
	end
	SegmentGhosts = {}
	if GhostAttachment then
		GhostAttachment:Destroy()
		GhostAttachment = nil
	end
end

local function UpdateBeams(Plot, Position)
	local Folder = Plot:FindFirstChild(DecorationConfig.PlotFolderName)
	local Links = DecorationUtils.FenceLinks(Folder, CurrentId, Position, nil)
	if not GhostAttachment then
		GhostAttachment = Instance.new("Attachment")
		GhostAttachment.Parent = workspace.Terrain
	end
	GhostAttachment.WorldPosition = Position + Vector3.new(0, 1, 0)

	local Keep, KeepPreview = {}, {}
	local Joins = 0
	for _, Link in ipairs(Links) do
		-- Previewed only if the server would really build it - the same SegmentCheck it runs. Otherwise
		-- it is a red beam like any post that won't join.
		local Builds = Link.Good and DecorationUtils.SegmentCheck(Plot, CurrentId,
			DecorationUtils.SegmentCFrame(Position, Link.Model:GetPivot().Position), nil, Link.Model)
		if Builds then
			-- WHAT WILL BE BUILT, drawn see-through where the server will put it.
			Joins += 1
			KeepPreview[Link.Model] = true
			-- Rebuilt each time it is judged: it is fitted to the gap (FitSegment), and the gap changes as the
			-- ghost moves. Judging runs on a cell change or a few times a second, not every frame.
			local Preview = SegmentGhosts[Link.Model]
			if Preview then
				Preview:Destroy()
				Preview = nil
				SegmentGhosts[Link.Model] = nil
			end
			do
				local Template = DecorationUtils.GetSegmentTemplate(CurrentId)
				if Template then
					Preview = Template:Clone()
					local Other = Link.Model:GetPivot().Position
					DecorationUtils.FitSegment(Preview, CurrentId, Vector3.new(Other.X - Position.X, 0, Other.Z - Position.Z).Magnitude)
					for _, Part in ipairs(Preview:GetDescendants()) do
						if Part:IsA("BasePart") then
							Part.Anchored = true
							Part.CanCollide = false
							Part.CanQuery = false
							Part.CanTouch = false
							Part.Transparency = math.max(Part.Transparency, 0.45)
						end
					end
					Preview.Parent = workspace.CurrentCamera
					SegmentGhosts[Link.Model] = Preview
				end
			end
			if Preview then
				Preview:PivotTo(DecorationUtils.SegmentCFrame(Position, Link.Model:GetPivot().Position))
			end
			continue
		end
		Keep[Link.Model] = true
		local Pair = Beams[Link.Model]
		if not Pair then
			local Attachment = Instance.new("Attachment")
			Attachment.Parent = workspace.Terrain
			local Beam = Instance.new("Beam")
			Beam.Attachment0 = GhostAttachment
			Beam.Attachment1 = Attachment
			Beam.Width0 = 0.4
			Beam.Width1 = 0.4
			Beam.FaceCamera = true
			Beam.LightEmission = 1
			Beam.Transparency = NumberSequence.new(0.2)
			Beam.Parent = workspace.Terrain
			Pair = { Beam = Beam, Attachment = Attachment }
			Beams[Link.Model] = Pair
		end
		Pair.Attachment.WorldPosition = Link.Model:GetPivot().Position + Vector3.new(0, 1, 0)
		Pair.Beam.Color = ColorSequence.new(INVALID_COLOUR)
	end
	for Model, Pair in pairs(Beams) do
		if not Keep[Model] then
			Pair.Beam:Destroy()
			Pair.Attachment:Destroy()
			Beams[Model] = nil
		end
	end
	for Model, Preview in pairs(SegmentGhosts) do
		if not KeepPreview[Model] then
			Preview:Destroy()
			SegmentGhosts[Model] = nil
		end
	end
	return Joins
end

-- THE KEY BILLBOARD beside the ghost (v3.9.486) - Timber 2's: what each key does, in the glyphs of whatever is
-- being played on. A copy of Assets.GAME.DecorationParts.GhostKeys on a world attachment kept by the ghost.
-- Not on a touch screen: the buttons round the jump button already say it.
local KeysBoard, KeysAnchor = nil, nil

local function PaintKeysBoard()
	if not KeysBoard then
		return
	end
	local Owns = DecorationController.OwnsMasterBuilder()
	local Hold = KeysBoard:FindFirstChild("Hold")
	local function Say(Row, Text)
		local Label = Hold and Hold:FindFirstChild(Row) and Hold[Row]:FindFirstChild("Label")
		if Label then
			Label.Text = Text
		end
	end
	Say("Clip", Owns and (ClipOn and "Clipping: ON" or "Clipping: OFF") or "Clipping (Master Builder)")
	Say("Grid", Owns and (FineOn and "Grid: OFF" or "Grid: ON") or "Grid Off (Master Builder)")
end

local function ClearKeysBoard()
	if KeysBoard then
		KeysBoard:Destroy()
		KeysBoard = nil
	end
	if KeysAnchor then
		KeysAnchor:Destroy()
		KeysAnchor = nil
	end
end

local function BuildKeysBoard()
	ClearKeysBoard()
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return
	end
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Parts = Assets and Assets:FindFirstChild("GAME") and Assets.GAME:FindFirstChild(DecorationConfig.PartsFolder)
	local Template = Parts and Parts:FindFirstChild("GhostKeys")
	if not Template or not Template:IsA("BillboardGui") then
		return
	end
	KeysAnchor = Instance.new("Attachment")
	KeysAnchor.Name = "DecorGhostKeys"
	KeysAnchor.Parent = workspace.Terrain
	KeysBoard = Template:Clone()
	KeysBoard.Adornee = KeysAnchor
	-- Beside the piece rather than over it, whatever its size: half its widest side plus a margin, to the right.
	local _, Size = DecorationUtils.GetTemplate(CurrentId)
	if Size then
		KeysBoard.StudsOffset = Vector3.new(math.max(Size.X, Size.Z) / 2 + KeysBoard.Size.X.Scale / 2 + 0.5, 0, 0)
	end
	KeysBoard.Parent = KeysAnchor
	local Hold = KeysBoard:FindFirstChild("Hold")
	for Row, Keys in pairs(KEYS) do
		local Image = Hold and Hold:FindFirstChild(Row) and Hold[Row]:FindFirstChild("Keybind")
		if Image and Image:IsA("ImageLabel") then
			KeybindIconManager.BindImageToKeybind(Image, Keys, false)
		end
	end
	PaintKeysBoard()
end

local function ClearGhost()
	if Ghost then
		Ghost:Destroy()
	end
	Ghost = nil
	GhostHighlight = nil
	Judged = nil
	LastStatus = nil
	ClearBeams()
	if KeysBoard then
		for _, Image in ipairs(KeysBoard:GetDescendants()) do
			if Image:IsA("ImageLabel") then
				pcall(KeybindIconManager.UnbindImage, Image)
			end
		end
	end
	ClearKeysBoard()
end

local function ClearHover()
	HoverModel = nil
	if HoverHighlight then
		HoverHighlight.Adornee = nil
		HoverHighlight.Enabled = false
	end
end

-- THE BUILD ACTIONS, Timber 2's way: one bind per action covering its key, its pad button and its touch
-- button. Re-bound on every mode change, so each mode carries exactly its own buttons. Every press is SUNK
-- here, so R2 does not also reach the catalog's pad keys underneath, nor D-pad up the rewards menu.
local function UnbindActions()
	for _, Name in pairs(ACTIONS) do
		ContextActionService:UnbindAction(Name)
	end
end

local function BindActions(NewMode)
	UnbindActions()
	if NewMode == "None" then
		return
	end
	local Priority = (tonumber(PlatformUiConfig.DecorationKeys and PlatformUiConfig.DecorationKeys.Priority) or 3000) + 1
	local function Bind(Action, Handler, TouchTitle)
		ContextActionService:BindActionAtPriority(ACTIONS[Action], function(_, State)
			if State == Enum.UserInputState.Begin then
				task.spawn(Handler)
			end
			return Enum.ContextActionResult.Sink
		end, TouchTitle ~= nil, Priority, table.unpack(KEYS[Action]))
		if TouchTitle then
			ContextActionService:SetTitle(ACTIONS[Action], TouchTitle)
		end
	end
	if NewMode == "Place" then
		Bind("Place", DecorationController.Confirm, "Place")
		Bind("Rotate", DecorationController.Rotate, "Rotate")
		Bind("Undo", DecorationController.Undo, "Undo")
		Bind("Stop", DecorationController.Stop, "Done")
		-- No touch buttons for these two: the catalog footer carries them on every device.
		Bind("Clip", DecorationController.ToggleClip, nil)
		Bind("Grid", DecorationController.ToggleFine, nil)
	else
		-- PICK UP: a tap on the decoration picks it up, so there is no PLACE button - R2 does it on a pad.
		Bind("Place", DecorationController.Confirm, nil)
		Bind("Undo", DecorationController.Undo, "Undo")
		Bind("Stop", DecorationController.Stop, "Done")
	end
end

local function SetMode(NewMode, Id)
	ClearGhost()
	ClearHover()
	Mode = NewMode
	LocalPlayer:SetAttribute("DecorPlacing", NewMode ~= "None" or nil)
	CurrentId = Id
	TouchPoint = nil
	BindActions(NewMode)
	DecorationController.ModeChanged:Fire(Mode, Id)
end

local function BuildGhost(Id)
	local Template = DecorationUtils.GetTemplate(Id)
	if not Template then
		return
	end
	Ghost = Template:Clone()
	-- A surface part is invisible on the real piece and stays so on the ghost.
	local Surface = DecorationUtils.SurfacePartOf(Ghost)
	for _, Part in ipairs(Ghost:GetDescendants()) do
		if Part:IsA("BasePart") then
			Part.CanCollide = false
			Part.CanQuery = false
			Part.CanTouch = false
			if Part ~= Surface then
				Part.Transparency = math.max(Part.Transparency, 0.35)
			end
		elseif Part:IsA("Script") or Part:IsA("LocalScript") then
			Part:Destroy()
		end
	end
	GhostHighlight = Instance.new("Highlight")
	GhostHighlight.FillTransparency = 0.6
	GhostHighlight.OutlineTransparency = 0.1
	GhostHighlight.DepthMode = Enum.HighlightDepthMode.Occluded
	GhostHighlight.Adornee = Ghost
	GhostHighlight.Parent = Ghost
	Ghost.Parent = workspace.CurrentCamera
	BuildKeysBoard()
end

-- Returns whether placing started. The island is decided first (RefreshTarget): the piece comes out of
-- that island owner's inventory.
function DecorationController.StartPlacing(Id)
	if not DecorationConfig.Items[Id] then
		return false
	end
	local Owner = DecorationController.RefreshTarget()
	if (DecorationController.GetOwned()[Id] or 0) < 1 then
		Notify.Error(Owner == LocalPlayer and "You don't have any of these yet"
			or (Owner.DisplayName .. " doesn't have any of these"))
		return false
	end
	SetMode("Place", Id)
	BuildGhost(Id)
	return true
end

function DecorationController.StartPickUp()
	DecorationController.RefreshTarget()
	SetMode("PickUp", nil)
end

function DecorationController.Stop()
	if Mode ~= "None" then
		SetMode("None", nil)
	end
end

function DecorationController.Rotate()
	if Mode == "Place" then
		Rot = (Rot + 1) % 8
	end
end

-- Whether a decoration is still on the island it went on - picking up a stack, the owner picking it up
-- themselves or a /reset-data can take ones the undo list still remembers.
local function StillPlaced(Uid, Owner)
	if not (Owner and Owner.Parent) then
		return false
	end
	local Plot = DecorationUtils.FindPlot(Owner)
	local Folder = Plot and Plot:FindFirstChild(DecorationConfig.PlotFolderName)
	if not Folder then
		return false
	end
	for _, Model in ipairs(Folder:GetChildren()) do
		if Model:GetAttribute("DecorUid") == Uid then
			return true
		end
	end
	return false
end

function DecorationController.Undo()
	if Requesting then
		return
	end
	local Entry = table.remove(UndoStack)
	while Entry and not StillPlaced(Entry.Uid, Entry.Owner) do
		Entry = table.remove(UndoStack)
	end
	if not Entry then
		Notify.Error("Nothing to undo")
		return
	end
	Requesting = true
	local Result = Invoke("PickUp", Entry.Uid, { Owner = Entry.Owner.UserId })
	Requesting = false
	if not Result.Ok then
		-- Kept, so a refusal for a moment (the helper cooldown, Busy) can be undone again.
		table.insert(UndoStack, Entry)
		Notify.Error(Result.Error or "Could not undo")
	end
end

function DecorationController.Confirm()
	if Requesting then
		return
	end
	if Mode == "Place" and Judged and CurrentId then
		if not Judged.Ok then
			Notify.Error(Judged.Reason or DecorationUtils.Reasons.Blocked)
			return
		end
		local Id = CurrentId
		local Owner = OwnerOf()
		Requesting = true
		local Result = Invoke("Place", Id, Judged.LX, Judged.LZ, Judged.Rot, Judged.HintY, Judged.BaseUid, RequestFlags())
		Requesting = false
		if not Result.Ok then
			Notify.Error(Result.Error or "Could not place that")
			return
		end
		table.insert(UndoStack, { Uid = Result.Uid, Owner = Owner })
		-- Re-judged next frame: the spot is now taken by what was just placed.
		Judged = nil
		-- Out of that decoration: placing ends. Read after the server's attribute lands.
		task.delay(0.15, function()
			if Mode == "Place" and CurrentId == Id and (DecorationController.GetOwned()[Id] or 0) < 1 then
				DecorationController.Stop()
			end
		end)
	elseif Mode == "PickUp" and HoverModel then
		local Uid = HoverModel:GetAttribute("DecorUid")
		local Owner = OwnerOf()
		Requesting = true
		local Result = Invoke("PickUp", Uid, { Owner = Owner.UserId })
		Requesting = false
		if not Result.Ok then
			Notify.Error(Result.Error or "Could not pick that up")
			return
		end
		for Index = #UndoStack, 1, -1 do
			if UndoStack[Index].Uid == Uid and UndoStack[Index].Owner == Owner then
				table.remove(UndoStack, Index)
			end
		end
		ClearHover()
	end
end

-- Where the player is pointing: the mouse, the last tap, or the middle of the screen on a pad.
local function GetAimRay()
	local Camera = workspace.CurrentCamera
	local Point
	if InputService.Platform == "Console" then
		Point = Camera.ViewportSize / 2
	elseif TouchPoint then
		-- A tap is in GUI space (below the top bar inset); the mouse below is in viewport space.
		return Camera:ScreenPointToRay(TouchPoint.X, TouchPoint.Y)
	elseif UserInputService.MouseEnabled then
		Point = UserInputService:GetMouseLocation()
	else
		Point = Camera.ViewportSize / 2
	end
	return Camera:ViewportPointToRay(Point.X, Point.Y)
end

local function AimAt(Include)
	local Ray = GetAimRay()
	local Params = RaycastParams.new()
	Params.FilterType = Enum.RaycastFilterType.Include
	Params.FilterDescendantsInstances = Include
	return workspace:Raycast(Ray.Origin, Ray.Direction * 500, Params)
end

local OFF_ISLAND = "Point at open ground on your island"

local function UpdatePlace()
	local Plot = GetPlot()
	local Land = Plot and Plot:FindFirstChild("Land")
	if not Ghost or not Land then
		return
	end
	-- Whose island, said plainly on a friend's.
	local OFF_ISLAND = OwnerOf() == LocalPlayer and OFF_ISLAND
		or ("Point at open ground on " .. OwnerOf().DisplayName .. "'s island")
	local Ray = GetAimRay()
	local Surface = DecorationUtils.FindSurface(Plot, CurrentId, Ray.Origin, Ray.Direction * 500)
	if not Surface then
		-- NOTHING TO STAND ON UNDER THE CURSOR - the sea, the sky, a farm plot (v3.9.479) [Marc: "not always
		-- it shows the decorations where im holding the mouse at"]. The ghost used to freeze at the last good
		-- spot and a click PLACED it there. Now it hides, the hint says why, and a click places nothing.
		Ghost.Parent = nil
		if KeysBoard then
			KeysBoard.Enabled = false
		end
		if DecorationConfig.Items[CurrentId].Fence ~= nil then
			ClearBeams()
		end
		Judged = { Ok = false, Reason = OFF_ISLAND }
		local Status = OFF_ISLAND .. "|nil"
		if Status ~= LastStatus then
			LastStatus = Status
			DecorationController.StatusChanged:Fire(false, OFF_ISLAND, nil)
		end
		return
	end
	if Ghost.Parent ~= workspace.CurrentCamera then
		Ghost.Parent = workspace.CurrentCamera
		if KeysBoard then
			KeysBoard.Enabled = true
		end
	end

	-- Rounded so a cursor sliding across one cell of gently rolling ground is not re-judged every frame.
	local function Round(Y)
		return math.floor(Y * 4 + 0.5) / 4
	end
	local BaseUid = Surface.Base and Surface.Base:GetAttribute("DecorUid") or nil
	local RawHint = not Surface.Base and Round(Surface.Position.Y) or nil
	-- On furniture its own grid (DecorationUtils.SnapOnBase), on the ground the island's.
	local RawLX, RawLZ
	if Surface.Base then
		RawLX, RawLZ = DecorationUtils.SnapOnBase(Plot, CurrentId, Surface.Base, Surface.Position, Rot, FineOn)
	else
		RawLX, RawLZ = DecorationUtils.Snap(Plot, CurrentId, Surface.Position, Rot, FineOn)
	end
	if not RawLX then
		return
	end

	-- Judged again only when the CURSOR's own cell, rotation, base or ground changes - and, on the fine grid
	-- where that is nearly every frame, no more than MIN_JUDGE_SECONDS apart.
	if Judged and Judged.KeyLX == RawLX and Judged.KeyLZ == RawLZ and Judged.Rot == Rot
		and Judged.BaseUid == BaseUid and Judged.KeyHint == RawHint then
		return
	end
	if Judged and Judged.KeyLX and os.clock() - LastJudgeAt < JudgeGap then
		return
	end
	LastJudgeAt = os.clock()

	-- WHERE TO TRY. For a fence post near another post of its fence, the magnet's spot first; and the
	-- cursor's own spot ALWAYS as the fallback (v3.9.469) [Marc: "check why you can't place fences on some
	-- places it just refuses"]: when the magnet's spot was blocked - a machine, a cliff edge, another
	-- fence's panel - the ghost stayed red there and nothing could be placed anywhere in that ring.
	local IsFence = DecorationConfig.Items[CurrentId].Fence ~= nil
	local Candidates = {}
	if IsFence and not Surface.Base then
		-- The post placed last is preferred, so clicking along keeps extending the same run.
		local Prefer = nil
		local Last = UndoStack[#UndoStack]
		local LastUid = Last and Last.Owner == OwnerOf() and Last.Uid or nil
		local Folder = Plot:FindFirstChild(DecorationConfig.PlotFolderName)
		if LastUid and Folder then
			for _, Model in ipairs(Folder:GetChildren()) do
				if Model:GetAttribute("DecorUid") == LastUid then
					Prefer = Model
					break
				end
			end
		end
		local Magnet = DecorationUtils.FenceMagnet(Plot, CurrentId, Surface.Position, Prefer)
		if Magnet then
			local MX, MZ = DecorationUtils.Snap(Plot, CurrentId, Magnet, Rot, FineOn)
			table.insert(Candidates, { LX = MX, LZ = MZ, HintY = Round(Magnet.Y) })
		end
	end
	table.insert(Candidates, { LX = RawLX, LZ = RawLZ, HintY = RawHint })

	local Chosen, Ok, Result, Clipped, _Units
	for Index, Candidate in ipairs(Candidates) do
		Chosen = Candidate
		Ok, Result, _Units, Clipped = DecorationUtils.Resolve(Plot, CurrentId, Candidate.LX, Candidate.LZ, Rot,
			{ HintY = Candidate.HintY, Base = Surface.Base, Clip = ClipOn })
		if Ok then
			break
		end
	end
	Clipped = Ok and Clipped == true
	JudgeGap = math.max(MIN_JUDGE_SECONDS, (os.clock() - LastJudgeAt) * JUDGE_COST_FACTOR)

	local Pivot
	if Ok then
		Pivot = Result
	else
		-- Shown at the cursor's own spot, on the surface it is on, so a red ghost still follows.
		Chosen = Candidates[#Candidates]
		local Frame = DecorationUtils.GetIslandFrame(Plot)
		local Spot = Frame * Vector3.new(Chosen.LX, 0, Chosen.LZ)
		Pivot = CFrame.new(Spot.X, Surface.Position.Y, Spot.Z) * Frame.Rotation
			* CFrame.Angles(0, math.rad(Rot * DecorationConfig.RotationStep), 0)
	end
	Judged = { KeyLX = RawLX, KeyLZ = RawLZ, KeyHint = RawHint, LX = Chosen.LX, LZ = Chosen.LZ, Rot = Rot,
		HintY = Chosen.HintY, BaseUid = BaseUid, Ok = Ok, Reason = not Ok and Result or nil, Clipped = Clipped }
	Ghost:PivotTo(Pivot)
	local Joins = nil
	if IsFence then
		-- No previews from a spot the post can't go: they would promise a fence that won't be built.
		Joins = Ok and UpdateBeams(Plot, Pivot.Position) or (ClearBeams() or 0)
	end
	-- Green where it goes, red where it can't, PURPLE where it goes only because clipping is on (Timber 2's).
	local Colour = not Ok and INVALID_COLOUR or (Clipped and CLIP_COLOUR or VALID_COLOUR)
	GhostHighlight.FillColor = Colour
	GhostHighlight.OutlineColor = Colour
	if KeysAnchor then
		local _, Size = DecorationUtils.GetTemplate(CurrentId)
		KeysAnchor.WorldPosition = Pivot.Position + Vector3.new(0, (Size and Size.Y or 2) * 0.6, 0)
	end

	local Status = (Ok and (Clipped and "clip" or "ok") or tostring(Result)) .. "|" .. tostring(Joins)
	if Status ~= LastStatus then
		LastStatus = Status
		DecorationController.StatusChanged:Fire(Ok, not Ok and Result or nil, Joins, Clipped)
	end
end

local function UpdatePickUp()
	local Plot = GetPlot()
	local Folder = Plot and Plot:FindFirstChild(DecorationConfig.PlotFolderName)
	local Model = nil
	if Folder then
		local Hit = AimAt({ Folder })
		if Hit then
			Model = Hit.Instance
			while Model and Model.Parent ~= Folder do
				Model = Model.Parent
			end
		end
	end
	if Model == HoverModel then
		return
	end
	HoverModel = Model
	if not HoverHighlight then
		HoverHighlight = Instance.new("Highlight")
		HoverHighlight.FillColor = PICKUP_COLOUR
		HoverHighlight.OutlineColor = PICKUP_COLOUR
		HoverHighlight.FillTransparency = 0.6
		HoverHighlight.DepthMode = Enum.HighlightDepthMode.Occluded
		HoverHighlight.Parent = workspace.CurrentCamera
	end
	HoverHighlight.Adornee = Model
	HoverHighlight.Enabled = Model ~= nil
end

-- OTHER ISLANDS' DECORATIONS LOAD AS YOU APPROACH (v3.9.502) - see DecorationConfig.LoadDistance. Out of range, an
-- island's Decorations folder is moved to a holder under ReplicatedStorage on THIS client only (not drawn, not
-- queried); the server keeps replicating into it wherever it is, so what is placed or picked up meanwhile is
-- already there when it comes back. Distance is to the island's LAND - the tiles' extents in its own frame,
-- re-measured every few seconds as islands expand - not to its Origin, which sits at one end of a long island.
local Stash = nil -- Folder under ReplicatedStorage
local Stashed = {} -- [Folder] = Plot
local Extents = {} -- [Plot] = { At = os.clock(), MinX, MaxX, MinZ, MaxZ }

local function IslandExtents(Plot)
	local Cached = Extents[Plot]
	if Cached and os.clock() - Cached.At < 5 then
		return Cached
	end
	local Frame = DecorationUtils.GetIslandFrame(Plot)
	local Land = Plot:FindFirstChild("Land")
	if not Frame or not Land then
		return nil
	end
	local MinX, MaxX, MinZ, MaxZ = math.huge, -math.huge, math.huge, -math.huge
	for _, Tile in ipairs(Land:GetChildren()) do
		local Position = Tile:IsA("Model") and Tile:GetPivot().Position or (Tile:IsA("BasePart") and Tile.Position)
		if Position then
			local Local = Frame:PointToObjectSpace(Position)
			MinX, MaxX = math.min(MinX, Local.X), math.max(MaxX, Local.X)
			MinZ, MaxZ = math.min(MinZ, Local.Z), math.max(MaxZ, Local.Z)
		end
	end
	if MinX == math.huge then
		return nil
	end
	-- Tile pivots are their centres; a tile reaches about half a tile (32) past it.
	Cached = { At = os.clock(), Frame = Frame, MinX = MinX - 32, MaxX = MaxX + 32, MinZ = MinZ - 32, MaxZ = MaxZ + 32 }
	Extents[Plot] = Cached
	return Cached
end

local function DistanceToIsland(Plot, Position)
	local Box = IslandExtents(Plot)
	if not Box then
		return math.huge
	end
	local Local = Box.Frame:PointToObjectSpace(Position)
	local DX = math.max(Box.MinX - Local.X, 0, Local.X - Box.MaxX)
	local DZ = math.max(Box.MinZ - Local.Z, 0, Local.Z - Box.MaxZ)
	return math.sqrt(DX * DX + DZ * DZ)
end

local function SweepIslandDecorations()
	local GameFolder = workspace:FindFirstChild("GAME")
	local Plots = GameFolder and GameFolder:FindFirstChild("Plots")
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Plots or not Root then
		return
	end
	if not Stash then
		Stash = Instance.new("Folder")
		Stash.Name = "_FarIslandDecorations"
		Stash.Parent = ReplicatedStorage
	end
	local Load = tonumber(DecorationConfig.LoadDistance) or 150
	local Unload = Load + (tonumber(DecorationConfig.LoadHysteresis) or 30)

	-- Gone with their island (the owner left). The server's removal of the island reaches this client as the
	-- island going, not as this folder going - it is not inside the island here - so it is destroyed by hand,
	-- or every visitor's island would stay in memory for the rest of the session.
	for Folder, Plot in pairs(Stashed) do
		if not Plot.Parent or Folder.Parent ~= Stash then
			Stashed[Folder] = nil
			Extents[Plot] = nil
			if not Plot.Parent and Folder.Parent == Stash then
				Folder:Destroy()
			end
		end
	end

	for _, Plot in ipairs(Plots:GetChildren()) do
		local Owner = Plot:FindFirstChild("Owner")
		local Mine = Owner and Owner:IsA("ObjectValue") and Owner.Value == LocalPlayer
		local InWorld = Plot:FindFirstChild(DecorationConfig.PlotFolderName)
		local Away = nil
		for Folder, Of in pairs(Stashed) do
			if Of == Plot then
				Away = Folder
			end
		end
		local Distance = Mine and 0 or DistanceToIsland(Plot, Root.Position)
		if InWorld and not Mine and Distance > Unload then
			Stashed[InWorld] = Plot
			InWorld.Parent = Stash
		elseif Away and (Mine or Distance <= Load) then
			Stashed[Away] = nil
			Away.Parent = Plot
		end
	end
end

function DecorationController.Start()
	if IsStarted then
		return
	end
	IsStarted = true
	if DecorationConfig.Enabled == false then
		return
	end

	task.spawn(function()
		while true do
			pcall(SweepIslandDecorations)
			task.wait(math.max(0.1, tonumber(DecorationConfig.LoadCheckSeconds) or 0.5))
		end
	end)

	task.spawn(function()
		Remotes = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Decorations")
	end)

	WatchOwner(LocalPlayer)

	-- WHICH ISLANDS THIS PLAYER MAY DECORATE (v3.9.486): Permissions.State's fourth argument, pushed by
	-- IslandPermissionService - and asked for, because a push sent before this listener existed is gone.
	task.spawn(function()
		local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Permissions", 30)
		local State = Folder and Folder:WaitForChild("State", 10)
		if not State then
			return
		end
		State.OnClientEvent:Connect(function(_Granted, _Allowed, _DecorGranted, AllowedDecor)
			if type(AllowedDecor) ~= "table" then
				return
			end
			table.clear(DecorAllowed)
			for _, UserId in ipairs(AllowedDecor) do
				if type(UserId) == "number" then
					DecorAllowed[UserId] = true
				end
			end
			-- Taken away while building on their island: back to your own, and told why.
			local Owner = OwnerOf()
			if Owner ~= LocalPlayer and not DecorAllowed[Owner.UserId] then
				DecorationController.Stop()
				SetTarget(LocalPlayer)
				Notify.Error(Owner.DisplayName .. " stopped letting you decorate their island")
			end
			-- Nothing left to undo on an island you may no longer touch.
			for Index = #UndoStack, 1, -1 do
				local Entry = UndoStack[Index]
				if Entry.Owner ~= LocalPlayer and not DecorAllowed[Entry.Owner.UserId] then
					table.remove(UndoStack, Index)
				end
			end
		end)
		local Request = Folder:FindFirstChild("Request")
		if Request then
			Request:FireServer()
		end
	end)

	-- The island's owner leaving takes their island with them.
	Players.PlayerRemoving:Connect(function(Player)
		if Player == TargetOwner and Player ~= LocalPlayer then
			DecorationController.Stop()
			SetTarget(LocalPlayer)
		end
	end)

	-- Buying Master Builder unlocks the toggles on the spot.
	task.spawn(function()
		local Purchases = GetPurchases()
		if Purchases and Purchases.Updated then
			Purchases.Updated:Connect(function(Name)
				if Name == DecorationConfig.MasterBuilderPass then
					DecorationController.TogglesChanged:Fire(ClipOn, FineOn)
				end
			end)
		end
	end)
	DecorationController.TogglesChanged.Event:Connect(PaintKeysBoard)

	-- The mouse only: keys, pad buttons and touch buttons are the build actions above (BindActions).
	UserInputService.InputBegan:Connect(function(Input, Processed)
		if Mode == "None" or Processed then
			return
		end
		if Input.UserInputType == Enum.UserInputType.MouseButton1 then
			task.spawn(DecorationController.Confirm)
		end
	end)

	-- TouchTap, not InputBegan: a drag to turn the camera starts with a touch too, and must not drag
	-- the ghost along with it.
	UserInputService.TouchTap:Connect(function(Positions, Processed)
		if Mode == "None" or Processed or not Positions[1] then
			return
		end
		TouchPoint = Vector2.new(Positions[1].X, Positions[1].Y)
		if Mode == "PickUp" then
			UpdatePickUp()
			task.spawn(DecorationController.Confirm)
		end
	end)

	-- THE VERDICT GOES STALE without the cursor moving: a tree regrows into the spot, a worker's island
	-- changes, something is placed or picked up. Re-judged a few times a second rather than trusted.
	local LastJudge = 0
	RunService.RenderStepped:Connect(function()
		if Mode == "Place" then
			if os.clock() - LastJudge > 0.3 then
				LastJudge = os.clock()
				Judged = nil
			end
			UpdatePlace()
		elseif Mode == "PickUp" and not TouchPoint then
			UpdatePickUp()
		end
	end)
end

return DecorationController
