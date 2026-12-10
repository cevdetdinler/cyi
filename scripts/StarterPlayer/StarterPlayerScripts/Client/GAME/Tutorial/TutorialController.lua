-- TutorialController.luau
-- Walks the player through TutorialConfig.Steps: one header line, one arrow, one spotlight at a time.
--
-- GUIDE ONLY. Nothing here blocks input, closes a menu, moves the camera or teleports anybody. A step
-- points at something and waits. That is deliberate - see the note in TutorialConfig.
--
-- THREE THINGS IT DRIVES, and only one of them is new:
--   the ARROW    Client.GAME.World.PlotGuideController, already built for plot hints
--   the HEADER   a line of text on the authored TutorialOverlay
--   the LIGHT    four black frames around a hole, ported from nomnomnom - the only new part
--
-- API:
--   TutorialController.Start()
--   TutorialController.Jump(IndexOrId)   -- for the /tutorial debug command
--   TutorialController.Restart()         -- server-driven, after /reset-data
--   TutorialController.Stop()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local TutorialConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("TutorialConfig"))
local TutorialUtils = require(Shared:WaitForChild("GAME"):WaitForChild("Tutorial"):WaitForChild("TutorialUtils"))
local PlotExpansionConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlotExpansionConfig"))
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))
-- THE SAME RULE THE GAME ITSELF USES to decide which pads exist. PlotService refuses a purchase with
-- it and PlotExpansionController hides a pad with it, so routing the arrow through it means the
-- tutorial can never point at a pad that is not there.
local PlotLevelUtils = require(Shared:WaitForChild("GAME"):WaitForChild("World"):WaitForChild("PlotLevelUtils"))

local ClientRoot = script.Parent.Parent.Parent
local PlayerDataClient = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local PlotGuideController = require(ClientRoot:WaitForChild("GAME"):WaitForChild("World"):WaitForChild("PlotGuideController"))
-- The same effect plot expansion and the merchant celebrate with, so finishing the tutorial looks
-- like the rest of the game rather than like something this file invented.
local FireworkEffect = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Effects"):WaitForChild("FireworkEffect"))

local TutorialController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local IsRunning = false

local Overlay, Header, Caption, Pointer, Ring, SkipFrame
local Panels = {}
local RenderConnection, BlockedConnection, ProcessConnection
local AdvanceRemote, SkipRemote

-- The rect the spotlight is currently drawn at, so an unmoved target is not re-tweened. nomnomnom
-- span five fresh tweens EVERY FRAME for as long as a step was up; this is that not being ported.
local LastRect = nil
local ActiveTweens = {}

-- Set by ChopBlocked, read by a step's ArmedBy. Cleared whenever a step begins.
local BlockedSince = {}

-- Coords -> when the server last reported a batch on that machine of ours, for Context.Processing
-- (v3.9.485). Set by Processing.ProcessState, which goes to the OWNER only and fires the moment a press is
-- accepted - so it is the press itself, one round trip later, from whichever of the three ways in (panel
-- button, world click, gamepad) it came. Compared against StepStartedAt, so it is never cleared.
local ProcessingSince = {}

-- When each highlight path most recently BECAME visible, for Context.VisibleFor. Cleared per step.
local VisibleSince = {}

-- GuiObject -> the Visible it had when the tutorial first hid it, for TutorialConfig.HideWhileRunning.
local ChromeWas = {}
-- GuiObject -> the Changed connection holding it hidden. See HideChrome.
local ChromeHeld = {}

local StepStartedAt = 0
-- The player's cash when the current step began, for Context.CashGained. Reset per step alongside
-- StepStartedAt - see the note on that function.
local StepStartCash = 0
-- When the current run began, for TutorialConfig.MaxRunSeconds. A run that never ends keeps the
-- player's events suppressed forever - see the config note.
local RunStartedAt = 0
local GaveUp = false

-- Has this run outstayed its welcome? A step polls until its predicate passes and nothing else ever
-- stops it, so this is the only thing that can end a tutorial the player has walked away from.
-- GUIDES SHARE THE OVERLAY, NOT THE STATE (v3.9.427). A guide (the pet guide, see the GUIDES section) has
-- its own running flag and its own clock, so it can never end, stall or time out the tutorial - and the
-- tutorial always wins the screen. ArmedWaiting is the one moment a guide may borrow it: the tutorial is
-- "running" but silent, waiting for the player to meet bamboo, which can last the whole session.
-- StartDecided: Start has finished deciding whether the tutorial runs this session; no guide begins
-- before that, or one could take the screen on join from a player who is mid-tutorial.
local GuideRunning = false
local GuideStartedAt = 0
-- Set when the Skip button ended a GUIDE (v3.9.452); read once by the guide's owner (ConsumeGuideSkipped).
local GuideSkipped = false
local ArmedWaiting = false
local StartDecided = false

local function HasRunTooLong(IsGuide)
	local Limit = tonumber(TutorialConfig.MaxRunSeconds)
	if not Limit or Limit <= 0 then
		return false
	end
	local Since = IsGuide and GuideStartedAt or RunStartedAt
	return Since > 0 and (os.clock() - Since) > Limit
end

-- The tutorial waits here before it puts anything on screen while a guide has it.
local function WaitForGuide()
	while GuideRunning and IsRunning do
		task.wait(0.25)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Overlay
-- ---------------------------------------------------------------------------------------------

local function ResolveOverlay()
	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not PlayerGui then
		return false
	end

	Overlay = PlayerGui:FindFirstChild(TutorialConfig.OverlayName)
	if not Overlay then
		return false
	end

	Header = Overlay:FindFirstChild("Header")
	Caption = Header and Header:FindFirstChild("Caption")
	Pointer = Overlay:FindFirstChild("Pointer")
	Ring = Overlay:FindFirstChild("ScreenHighlight")
	SkipFrame = Overlay:FindFirstChild("Skip")

	table.clear(Panels)
	for _, Name in ipairs({ "SH1", "SH2", "SH3", "SH4" }) do
		Panels[#Panels + 1] = Overlay:FindFirstChild(Name)
	end

	return Header ~= nil and Ring ~= nil and #Panels == 4
end

local function CancelTweens()
	for _, Tween in ipairs(ActiveTweens) do
		pcall(function() Tween:Cancel() end)
	end
	table.clear(ActiveTweens)
end

-- Hides the hole and the four panels. Called between steps and on teardown.
-- A SPOTLIGHT ON A BUTTON IN THE WORLD (v3.9.399) - the Sawmill's PROCESS, on its BillboardGui. Screen UI
-- only moves when a menu does, so the 0.25 s poll plus a tween was plenty; a billboard moves with EVERY
-- camera turn, and polled-and-tweened the hole trailed visibly behind the button [Marc: "moving your
-- camera breaks it though"]. Such a target is followed every frame instead, and snapped, not tweened.
local BillboardTarget = nil
local BillboardRing = true
local BillboardFollow = nil

-- HELD ON SCREEN AT ANY ZOOM (v3.9.511) [Marc: "when you zoom out on your camera it stops working"]. A
-- billboard's MaxDistance is measured from the CAMERA, so zooming out hid the Sawmill's panel and with it the
-- button the hole is cut round - the dim then lifted. The billboard being spotlit carries TutorialHeld while
-- it is, and its owner (ProcessorPanelController) lifts the range for it; let go when the spotlight is.
local HeldBillboard = nil
local SavedMaxDistance = nil

local function HoldBillboard(Target)
	local Billboard = Target and (Target:IsA("BillboardGui") and Target or Target:FindFirstAncestorWhichIsA("BillboardGui"))
	if Billboard == HeldBillboard then
		return
	end
	if HeldBillboard then
		HeldBillboard:SetAttribute("TutorialHeld", nil)
		if HeldBillboard.MaxDistance == math.huge and SavedMaxDistance then
			HeldBillboard.MaxDistance = SavedMaxDistance
		end
	end
	HeldBillboard = Billboard
	SavedMaxDistance = Billboard and Billboard.MaxDistance or nil
	if Billboard then
		Billboard:SetAttribute("TutorialHeld", true)
		-- At once, not on the owner's next sweep.
		Billboard.MaxDistance = math.huge
	end
end

local function ClearSpotlight()
	BillboardTarget = nil
	HoldBillboard(nil)
	CancelTweens()
	LastRect = nil
	if Ring then Ring.Visible = false end
	if Pointer then Pointer.Visible = false end
	for _, Panel in ipairs(Panels) do
		if Panel then Panel.Visible = false end
	end
end

-- A WORLD BUTTON BEHIND THE CAMERA (v3.9.460 LIVE HOTFIX) [Marc: "for the sawmill tutorial when you turn
-- your camera 180 degress from the sawmill the black screen goes away"]. A billboard behind the camera has
-- no screen position, so there is no hole to cut - and clearing the spotlight then lifted the whole dim,
-- which read as the step having ended. While its billboard is still in range (its own MaxDistance), the
-- screen stays dimmed with no hole, ring or hand; turning back cuts the hole again. Out of range - the
-- player walked off - it still clears, so the dim never hides the arrow leading back.
local function BillboardInRange(Target)
	if typeof(Target) ~= "Instance" then
		return false
	end
	local Billboard = Target:IsA("BillboardGui") and Target or Target:FindFirstAncestorWhichIsA("BillboardGui")
	if not (Billboard and Billboard.Enabled) then
		return false
	end
	local Adornee = Billboard.Adornee or Billboard.Parent
	local Position = nil
	if Adornee and Adornee:IsA("BasePart") then
		Position = Adornee.Position
	elseif Adornee and Adornee:IsA("Attachment") then
		Position = Adornee.WorldPosition
	elseif Adornee and Adornee:IsA("Model") then
		Position = Adornee:GetPivot().Position
	end
	local Camera = workspace.CurrentCamera
	if not (Position and Camera) then
		return false
	end
	local Range = (Billboard.MaxDistance > 0 and Billboard.MaxDistance < math.huge) and Billboard.MaxDistance or 60
	return (Camera.CFrame.Position - Position).Magnitude <= Range
end

-- The dim over the WHOLE screen, no hole: one panel covers it all, the other three hide.
local function DimWholeScreen()
	if not Overlay then
		return
	end
	CancelTweens()
	-- Forgotten, so the hole SNAPS back onto the button when it comes round again rather than sliding.
	LastRect = nil
	if Ring then Ring.Visible = false end
	if Pointer then Pointer.Visible = false end
	local Width, Height = Overlay.AbsoluteSize.X, Overlay.AbsoluteSize.Y
	local Overscan = math.ceil(math.max(100, Width * 0.3))
	for Index, Panel in ipairs(Panels) do
		if Panel then
			if Index == 1 then
				Panel.Visible = true
				Panel.Position = UDim2.fromOffset(-Overscan, -Overscan)
				Panel.Size = UDim2.fromOffset(Width + 2 * Overscan, Height + 2 * Overscan)
			else
				Panel.Visible = false
			end
		end
	end
end

-- THE SPOTLIGHT. Four black frames laid around the target's rect, with the hole between them.
--
-- No mask, no CanvasGroup, no stencil - which is why it works identically on every device. Each panel
-- OVERSCANS horizontally so a notch or a rounded corner can never reveal a seam at the screen edge.
-- ShowRing is the outline only. The dimming and the hole are the spotlight and are never optional -
-- a step that wants neither simply has no Highlight. See TutorialConfig's HighlightRing.
-- HidePointer (v3.9.455): a step that lights something to LOOK at rather than press - the pet guide's
-- perk slot - sets Step.HidePointer and gets the ring without the hand.
local function DrawSpotlight(Target, ShowRing, HidePointer)
	if not Overlay or not Ring then
		return
	end
	if HidePointer and Pointer then
		Pointer.Visible = false
	end

	local TopLeft, Size = TutorialUtils.GetRect(Target, Overlay)
	if not TopLeft then
		-- A world button turned away from but still in range: keep the screen dimmed (v3.9.460).
		if BillboardInRange(Target) then
			DimWholeScreen()
			return
		end
		-- Off screen, behind the camera, or not laid out yet. Hiding beats drawing a hole over
		-- nothing, which reads as a bug rather than as guidance.
		ClearSpotlight()
		return
	end

	local Inflate = tonumber(TutorialConfig.HighlightInflate) or 0.5
	local Centre = TopLeft + Size / 2
	local Grown = Size * (1 + Inflate)
	local Corner = Centre - Grown / 2

	local Width, Height = Overlay.AbsoluteSize.X, Overlay.AbsoluteSize.Y
	local X = math.floor(math.clamp(Corner.X, 0, Width))
	local Y = math.floor(math.clamp(Corner.Y, 0, Height))
	local W = math.floor(math.clamp(Grown.X, 0, Width - X))
	local H = math.floor(math.clamp(Grown.Y, 0, Height - Y))

	-- ASSERTED BEFORE THE EARLY RETURN BELOW, deliberately. ClearSpotlight hides the ring between steps,
	-- but the unmoved-target check can return before anything is written - so a step that hides its ring
	-- must not be able to inherit a visible one on a frame where the rect happened not to move.
	Ring.Visible = ShowRing ~= false

	-- Unmoved targets are left alone. Without this the tween restarts every poll and the hole never
	-- actually arrives anywhere.
	local Threshold = tonumber(TutorialConfig.HighlightRepositionThreshold) or 2
	if LastRect
		and math.abs(LastRect.X - X) < Threshold and math.abs(LastRect.Y - Y) < Threshold
		and math.abs(LastRect.W - W) < Threshold and math.abs(LastRect.H - H) < Threshold then
		return
	end

	-- On a billboard every draw SNAPS: it is called every frame (see BillboardTarget), and a tween restarted
	-- each frame never arrives.
	local First = LastRect == nil or Target:FindFirstAncestorWhichIsA("BillboardGui") ~= nil
	LastRect = { X = X, Y = Y, W = W, H = H }

	local Overscan = math.ceil(math.max(100, Width * 0.3))

	local Wanted = {
		[1] = { Position = UDim2.fromOffset(-Overscan, 0), Size = UDim2.fromOffset(Width + 2 * Overscan, Y) },
		[2] = { Position = UDim2.fromOffset(-Overscan, Y), Size = UDim2.fromOffset(X + Overscan, H) },
		[3] = { Position = UDim2.fromOffset(X + W, Y), Size = UDim2.fromOffset(math.max(0, Width - (X + W)) + Overscan, H) },
		[4] = { Position = UDim2.fromOffset(-Overscan, Y + H), Size = UDim2.fromOffset(Width + 2 * Overscan, math.max(0, Height - (Y + H))) },
	}

	CancelTweens()

	for Index, Panel in ipairs(Panels) do
		if Panel then
			Panel.Visible = true
			if First then
				-- The first draw SNAPS. Sliding in from wherever the panels were last left would
				-- sweep a black bar across the screen.
				Panel.Position = Wanted[Index].Position
				Panel.Size = Wanted[Index].Size
			else
				local Tween = TweenService:Create(
					Panel,
					TweenInfo.new(tonumber(TutorialConfig.HighlightTweenSeconds) or 0.25,
						Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					Wanted[Index])
				ActiveTweens[#ActiveTweens + 1] = Tween
				Tween:Play()
			end
		end
	end

	if Ring.Visible then
		Ring.Position = UDim2.fromOffset(X, Y)
		Ring.Size = UDim2.fromOffset(W, H)
	end

	-- THE HAND SITS ON THE BUTTON, NOT ON THE OUTLINE [Marc, v3.9.159: "the hand that shows the button
	-- that stands on top right of the highlight outline INSTEAD make it on the bottom right of the actual
	-- buttons that you have to click"].
	--
	-- X/Y/W/H above are the INFLATED rect - HighlightInflate grows the target by half again - so the old
	-- corner was floating well clear of the thing being pointed at, and the bigger the button the further
	-- out it drifted. TopLeft and Size are the target's own rect, so this lands on the button itself.
	--
	-- Clamped to the overlay the same way the ring is, so a button near the screen edge keeps the hand on
	-- screen. The Pointer's anchor is 0.5,0.5, so it straddles the corner rather than hanging off it.
	if Pointer and not HidePointer then
		local Right = math.floor(math.clamp(TopLeft.X + Size.X, 0, Width))
		local Bottom = math.floor(math.clamp(TopLeft.Y + Size.Y, 0, Height))
		Pointer.Visible = true
		Pointer.Position = UDim2.fromOffset(Right, Bottom)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Resolving what a step points at
-- ---------------------------------------------------------------------------------------------

-- "GameUI.MerchantMenu.Inner.SellSection.Footer.SellButton.ActualButton"
-- The first segment is a ScreenGui under PlayerGui; the rest is a plain child walk.
local function ResolvePath(Path)
	if type(Path) ~= "string" then
		return nil
	end

	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not PlayerGui then
		return nil
	end

	local Node = PlayerGui
	for Segment in Path:gmatch("[^%.]+") do
		Node = Node:FindFirstChild(Segment)
		if not Node then
			return nil
		end
	end

	return Node
end

-- IS THIS ACTUALLY ON SCREEN?
--
-- Not the same question as `Node.Visible`, and the difference caused a real bug: a GuiObject keeps
-- reporting Visible = true, and keeps a perfectly valid AbsolutePosition, while the panel it lives in
-- is hidden. ConfigurePanel.Footer.UpgradeButton.ActualButton measured (807, 590) 307x108 with
-- ConfigurePanel.Visible = false, so the spotlight happily cut a hole around a button nobody could
-- see - a dimmed screen with a lit empty rectangle in the middle of it, which reads as a broken game
-- rather than as guidance.
--
-- Only walking the ancestry answers it. Zero-size is included because a collapsed layout is just as
-- unclickable as a hidden one, and an off ScreenGui hides everything beneath it.
local function IsEffectivelyVisible(Node)
	if not Node or not Node:IsA("GuiObject") then
		return false
	end

	local Current = Node
	while Current and not Current:IsA("LayerCollector") do
		if Current:IsA("GuiObject") then
			if not Current.Visible then
				return false
			end
			if Current.AbsoluteSize.X <= 0 or Current.AbsoluteSize.Y <= 0 then
				return false
			end
		end
		Current = Current.Parent
	end

	if Current and Current:IsA("ScreenGui") and not Current.Enabled then
		return false
	end

	-- Reaching a LayerCollector means it is parented into a real GUI tree; a nil here means the node
	-- is floating detached and has no screen position at all.
	return Current ~= nil
end

local function GetPlotFolder()
	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild(PlotExpansionConfig.PlotsFolderName or "Plots")
	return Plots and Plots:FindFirstChild(LocalPlayer.Name) or nil
end

local function ParseCoords(Coords)
	local X, Y = tostring(Coords):match("^(-?%d+),(-?%d+)$")
	return tonumber(X), tonumber(Y)
end

-- Which pad on an owned tile faces a neighbouring one. Mirrors the +X/-X/+Y/-Y names the
-- BuyPrompts template uses.
local function PadNameBetween(FromX, FromY, ToX, ToY)
	if ToX > FromX then return "+X" end
	if ToX < FromX then return "-X" end
	if ToY > FromY then return "+Y" end
	if ToY < FromY then return "-Y" end
	return nil
end

-- THE TOP OF A TILE, not its middle.
--
-- A plot's GetPivot() is the model's bounding centre and the land slab is A HUNDRED AND ONE STUDS
-- TALL, so the pivot sits about FIFTY STUDS UNDERGROUND. Measured on the authored tiles:
--
--   "1,2" (worker hut)  pivot -66.08, surface -15.58  ->  50.50 studs below
--   "-2,3"              pivot -60.08, surface  -3.58  ->  56.50 studs below
--   "0,1" (sawmill)     pivot -15.08, surface -15.58  ->   0.50 studs below
--
-- Which is exactly the tester report: "the tutorial arrow is pointing under the worker hut island".
-- It went unnoticed until the hut because the sawmill - the only owned-tile arrow before it - happens
-- to have its pivot half a stud under the surface rather than fifty.
--
-- BIGGEST PART BY VOLUME, deliberately, and NOT the part named "Land": PlotLevelUtils documents that
-- tile "4,12" carries that name on a small mesh a whole terrace above its real slab. Volume has no
-- such ambiguity - on every authored tile the slab dwarfs everything else.
-- AND IT MUST ACTUALLY BE A SLAB, NOT MERELY THE BIGGEST THING HERE YET [Marc, v3.9.140: "the arrow
-- guide beam for a split second showed a point above the hut"].
--
-- "The slab dwarfs everything else" is true of a FINISHED tile and false of one still replicating. This
-- runs on the step loop's 0.25s poll, so it can easily read a tile whose hut has arrived and whose slab
-- has not - and then the biggest part present is the house, its top surface is a point in the air, and
-- the marker is planted above the roof until the next poll corrects it. That is the split second, and
-- it is the same fault reported earlier against the sawmill tile.
--
-- MEASURED ACROSS ALL 126 AUTHORED TILES rather than guessed:
--
--   every genuine slab      48,128 - 119,700 cubic studs   (47 to 133 studs tall)
--   largest decoration      28,190                         (Leaves, on the Mega Tree tile 3,7)
--
-- A clean gap, so MinTileSlabVolume sits between them with room on both sides. Height would NOT
-- separate them: tile 0,-1's slab is 47 studs and its second part is 48.
--
-- NO QUALIFYING PART MEANS NO ANSWER, not a best guess. The caller already treats nil as "not yet" and
-- simply tries again next poll, so the arrow appears a quarter second later instead of appearing in the
-- wrong place - which is the whole of the fix.
local function TileSurface(Tile)
	local Minimum = tonumber(TutorialConfig.MinTileSlabVolume) or 40000
	local Best, BestVolume = nil, -1
	for _, Descendant in ipairs(Tile:GetDescendants()) do
		if Descendant:IsA("BasePart") then
			local Volume = Descendant.Size.X * Descendant.Size.Y * Descendant.Size.Z
			if Volume >= Minimum and Volume > BestVolume then
				BestVolume, Best = Volume, Descendant
			end
		end
	end

	if not Best then
		return nil
	end

	local Ok, Pivot = pcall(function() return Tile:GetPivot().Position end)
	if not Ok then
		return nil
	end

	-- Lifted clear of the ground so the marker floats above the tile rather than in it.
	return Vector3.new(Pivot.X, Best.Position.Y + Best.Size.Y / 2 + 3, Pivot.Z)
end

-- Only coords the island actually has, so the search below cannot wander out to sea.
local function IsAuthoredCoord(Coords)
	if Coords == "0,0" then
		return true
	end
	return PlotExpansionConfig.PlotCosts[Coords] ~= nil
end

-- Where to point for a plot coord.
--
-- OWNED -> the tile itself. NOT OWNED -> the buy pad for the NEXT PLOT ALONG THE ROUTE, found by
-- walking outward from everything the player owns.
--
-- THIS USED TO BE A GREEDY STEP AND IT POINTED AT THE WRONG PLACE, which is what Marc reported about
-- the stone plot. The old version took the nearest owned tile by Manhattan distance and stepped one
-- square along the bigger axis - which knows nothing about the island's shape. From spawn toward
-- "-2,3" the bigger axis is Y, so it offered a pad heading north up the middle of the map, while the
-- actual route to stone runs WEST and then UP A RAMP.
--
-- THE ISLAND IS THREE FLAT TERRACES AND A PAD MAY ONLY OFFER A TILE ON ITS OWN LEVEL. The one
-- exception is a ramp. So "one step closer" is not a direction at all - it is a search, and the
-- connection rule belongs to PlotLevelUtils, which is what PlotService and PlotExpansionController
-- already decide with. Breadth-first from every owned tile at once gives the SHORTEST legal chain of
-- purchases, and the first unowned tile on it is the one to buy now.
local function ResolvePlotTarget(Coords)
	local Plot = GetPlotFolder()
	local Land = Plot and Plot:FindFirstChild("Land")
	if not Land then
		return nil
	end

	local Owned = {}
	local Queue, Head = {}, 1
	for _, Tile in ipairs(Land:GetChildren()) do
		if ParseCoords(Tile.Name) then
			Owned[Tile.Name] = Tile
			Queue[#Queue + 1] = Tile.Name
		end
	end

	local Have = Owned[Coords]
	if Have then
		return TileSurface(Have)
	end

	if not ParseCoords(Coords) or #Queue == 0 then
		return nil
	end

	-- SEEDED WITH EVERY OWNED TILE, not with the closest one. A player's territory is not a blob and
	-- the shortest route out of it rarely leaves from the tile nearest the target as the crow flies.
	local Seen, Previous = {}, {}
	for _, Name in ipairs(Queue) do
		Seen[Name] = true
	end

	local Steps = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
	local Reached = false

	while Head <= #Queue do
		local Node = Queue[Head]
		Head += 1

		if Node == Coords then
			Reached = true
			break
		end

		local X, Y = ParseCoords(Node)
		for _, Step in ipairs(Steps) do
			local Next = (X + Step[1]) .. "," .. (Y + Step[2])
			if not Seen[Next] and IsAuthoredCoord(Next) and PlotLevelUtils.AreConnected(Node, Next) then
				Seen[Next] = true
				Previous[Next] = Node
				Queue[#Queue + 1] = Next
			end
		end
	end

	if not Reached then
		-- Nothing legal leads there yet. Better to issue no arrow at all than to point somewhere the
		-- player cannot act on - which is the whole fault being fixed.
		return nil
	end

	-- Back down the chain to the first tile they do NOT own; its predecessor is the owned tile whose
	-- pad offers it.
	local Next = Coords
	while Previous[Next] and not Owned[Previous[Next]] do
		Next = Previous[Next]
	end

	local From = Previous[Next]
	local FromTile = From and Owned[From]
	if not FromTile then
		return nil
	end

	local FromX, FromY = ParseCoords(From)
	local NextX, NextY = ParseCoords(Next)
	local PadName = PadNameBetween(FromX, FromY, NextX, NextY)
	local Prompts = FromTile:FindFirstChild(PlotExpansionConfig.BuyPromptsName or "BuyPrompts")
	local Pad = PadName and Prompts and Prompts:FindFirstChild(PadName)
	local Visual = Pad and Pad:FindFirstChild("Visual")
	if Visual and Visual:IsA("BasePart") then
		-- Next: the tile this pad actually buys, for Context.Missing (v3.9.577).
		return Visual.Position, Visual, Next
	end

	return nil
end

-- Nearest live node of a given kind on this player's island.
-- WHERE TO PUT THE ARROW OVER A RESOURCE NODE.
--
-- Returns the TOP of the node, not its pivot.
--
-- These models pivot at their base, and PlotGuideConfig.MarkerHeight is a flat 10 studs above whatever
-- it is handed - which is fine for a plot tile, where the position is ground level, and wrong for
-- anything tall. Every tree in the game is 13 to 17 studs, so the arrow was landing three to seven
-- studs INSIDE the trunk. Rocks are about a stud, which is why it only ever looked broken on trees.
--
-- Measuring the model means the 10-stud offset means the same thing everywhere, and taller node art
-- added later cannot outgrow it.
local function ResolveNodeTarget(NodeName)
	local Plot = GetPlotFolder()
	if not Plot then
		return nil
	end

	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	local From = Root and Root.Position or Vector3.zero

	local Prefix = ResourceNodeCatalog.Settings.TagPrefix or "ResourceNode_"
	local Best, BestDistance, BestBase = nil, math.huge, nil

	-- A STUMP IS NOT SOMEWHERE TO SEND ANYONE (v3.9.577). "Nearest" was the tree they had just felled, so with
	-- logs still to get the arrow stayed on the stump beside them. Standing nodes first; if every one is down,
	-- the nearest stump is still the honest answer, because it is about to grow back.
	local function IsStanding(Node)
		if Node:GetAttribute("ResourceRegrowing") == true then
			return false
		end
		local Stages = tonumber(Node:GetAttribute("ExpectedResourceParts"))
		return not Stages or (tonumber(Node:GetAttribute("ResourceState")) or 0) < Stages
	end

	local Nodes = CollectionService:GetTagged(Prefix .. NodeName)
	local AnyStanding = false
	for _, Node in ipairs(Nodes) do
		if Node:IsDescendantOf(Plot) and IsStanding(Node) then
			AnyStanding = true
			break
		end
	end

	for _, Node in ipairs(Nodes) do
		if Node:IsDescendantOf(Plot) and (not AnyStanding or IsStanding(Node)) then
			local Ok, Pivot = pcall(function()
				return Node:GetPivot().Position
			end)

			if Ok then
				-- CHOSEN on the pivot, so "nearest" still means nearest on the ground rather than
				-- whichever node happens to be tallest.
				local Distance = (Pivot - From).Magnitude
				if Distance < BestDistance then
					local Top = Pivot.Y

					-- AIMED at the top. A Model can be measured; a lone BasePart node cannot, so it
					-- falls back to half its own height.
					if Node:IsA("Model") then
						local SizeOk, Box, Size = pcall(function()
							return Node:GetBoundingBox()
						end)
						if SizeOk then
							Top = Box.Position.Y + Size.Y / 2
						end
					elseif Node:IsA("BasePart") then
						Top = Node.Position.Y + Node.Size.Y / 2
					end

					-- Never BELOW the pivot: a model whose bounding box sits under its own pivot would
					-- otherwise drag the arrow into the ground.
					Best = Vector3.new(Pivot.X, math.max(Top, Pivot.Y), Pivot.Z)
					BestDistance = Distance
					BestBase = Pivot
				end
			end
		end
	end

	-- The foot of the node too (v3.9.577): the marker hovers over the top, but the chevrons have to lead to
	-- where the player walks. Aimed at the top they climbed out of the frame into the sky.
	return Best, BestBase
end

-- ---------------------------------------------------------------------------------------------
-- Getting the rest of the HUD out of the way
-- ---------------------------------------------------------------------------------------------

-- Hides everything in TutorialConfig.HideWhileRunning, remembering what each one was.
--
-- HELD DOWN WITH A PROPERTY SIGNAL, NOT BY POLLING, and that is the whole of what makes this work.
--
-- None of these belong to this file. The first version re-asserted on the tutorial's own 4Hz poll and
-- nine of the ten stayed hidden - MagicEventBar did not, because MagicEventController calls
-- UpdateVisibility on HEARTBEAT and re-shows the bar sixty times a second. A four-times-a-second
-- writer cannot beat a sixty-times-a-second one, and no polling rate is the right answer to that.
--
-- Listening to the property instead means whoever writes it, we get the last word: the write itself
-- is what wakes us. Setting a property to the value it already holds fires nothing, so our own write
-- cannot recurse.
--
-- Still called every poll, but now only to PICK UP NODES THAT DID NOT EXIST YET - a menu built on
-- first open, a banner cloned in later. Nodes already held cost nothing on those passes.
local function HideChrome()
	local List = TutorialConfig.HideWhileRunning
	if type(List) ~= "table" then
		return
	end

	for _, Path in ipairs(List) do
		local Node = ResolvePath(Path)
		if Node and Node:IsA("GuiObject") and not ChromeHeld[Node] then
			ChromeWas[Node] = Node.Visible
			ChromeHeld[Node] = Node:GetPropertyChangedSignal("Visible"):Connect(function()
				if Node.Visible then
					Node.Visible = false
				end
			end)
			Node.Visible = false
		end
	end
end

-- Puts back exactly what was there, NOT everything switched on.
--
-- An event bar that was correctly hidden when the tutorial began must not be flashed on at the end of
-- it. Whatever is stale after this is corrected by its owner's next update anyway - all of them have
-- a loop or a signal behind them.
local function RestoreChrome()
	-- Connections first. Putting a value back while its own guard is still listening would simply set
	-- it straight to false again.
	for _, Connection in pairs(ChromeHeld) do
		Connection:Disconnect()
	end
	table.clear(ChromeHeld)

	for Node, Was in pairs(ChromeWas) do
		if Node.Parent then
			Node.Visible = Was
		end
	end
	table.clear(ChromeWas)
end

-- ---------------------------------------------------------------------------------------------
-- The context a step predicate is handed
-- ---------------------------------------------------------------------------------------------

local function BuildContext()
	local Context = {}

	function Context.Data(Key)
		local Ok, Value = pcall(PlayerDataClient.Get, Key)
		return Ok and Value or nil
	end

	function Context.Count(ItemName)
		local Inventory = Context.Data("Inventory")
		local Generic = type(Inventory) == "table" and Inventory.Generic
		return (type(Generic) == "table" and tonumber(Generic[ItemName])) or 0
	end

	function Context.Cash()
		local Wallet = Context.Data("Wallet")
		return (type(Wallet) == "table" and tonumber(Wallet.Cash)) or 0
	end

	-- CASH EARNED SINCE THIS STEP BEGAN, which is a different question from how much they are holding
	-- [v3.9.118].
	--
	-- SellPlanks used to complete on `Cash() > 0` - fine while a new player started broke, and broken the
	-- moment they start with 100: the step would pass on its first poll without a single plank being
	-- sold, and the player would be walked past the one lesson that teaches where money comes from.
	--
	-- The same trap as Context.VisibleFor, which exists because Elapsed() counted from the wrong moment.
	-- A predicate about a CHANGE has to measure from the start of the step, not from zero.
	function Context.CashGained()
		return Context.Cash() - StepStartCash
	end

	-- PlotsUnlocked has been written both ways over the life of this game, so both are accepted
	-- rather than assuming one.
	function Context.Owns(Coords)
		local Unlocked = Context.Data("PlotsUnlocked")
		if type(Unlocked) ~= "table" then
			return false
		end
		if Unlocked[Coords] ~= nil and Unlocked[Coords] ~= false then
			return true
		end
		for _, Value in ipairs(Unlocked) do
			if Value == Coords then
				return true
			end
		end
		return false
	end

	-- The raw instance at a dot path, with NO visibility filter.
	--
	-- For a step whose Highlight is a FUNCTION rather than a path: a resolver that has to choose
	-- between several possible targets needs to look them up, and it should do so exactly the way a
	-- plain string Highlight would rather than reaching into PlayerGui by hand from config.
	--
	-- Unfiltered on purpose - the caller usually wants to ask "does this exist yet" separately from
	-- "is it on screen", and RunStep applies IsEffectivelyVisible to whatever comes back anyway.
	function Context.Find(Path)
		return ResolvePath(Path)
	end

	function Context.Visible(Path)
		-- Ancestry-aware on purpose: "the upgrades menu is open" must not be satisfied by a row that
		-- merely exists inside a closed menu.
		return IsEffectivelyVisible(ResolvePath(Path))
	end

	function Context.Workers(TypeId)
		local Data = Context.Data("WorkerData")
		local List = type(Data) == "table" and Data.Workers
		if type(List) ~= "table" then
			return 0
		end
		local Count = 0
		for _, Worker in ipairs(List) do
			if type(Worker) == "table" and Worker.Type == TypeId then
				Count += 1
			end
		end
		return Count
	end

	function Context.Elapsed()
		return os.clock() - StepStartedAt
	end

	-- SECONDS THIS PATH HAS BEEN CONTINUOUSLY ON SCREEN, or 0 if it is not.
	--
	-- Not the same as Elapsed(), and the softened steps need the difference. UpgradeWorker and
	-- BuyUpgrade both complete on a panel being OPEN rather than on a purchase, and both were
	-- written as `Visible(...) and Elapsed() > 2`. But Elapsed counts from the start of the STEP, so
	-- a player who spent thirty seconds walking to the hut had already satisfied the dwell before
	-- the panel opened, and the step completed on the very frame it appeared. The spotlight drew for
	-- one frame or not at all - losing precisely the thing those two steps exist to teach.
	function Context.VisibleFor(Path)
		if not Context.Visible(Path) then
			VisibleSince[Path] = nil
			return 0
		end
		VisibleSince[Path] = VisibleSince[Path] or os.clock()
		return os.clock() - VisibleSince[Path]
	end

	function Context.Blocked(Tool, Level)
		local Key = tostring(Tool) .. ":" .. tostring(Level)
		return BlockedSince[Key] ~= nil
	end

	-- HAS THE MACHINE AT Coords TAKEN A BATCH SINCE THIS STEP BEGAN (v3.9.485) [Marc: "right after you
	-- click process it should complete that stage"]. True once the press is ACCEPTED - the input has left
	-- the inventory and the batch is queued - not when its first output lands, which on the Sawmill is
	-- 0.78 s later and on the slower machines several seconds.
	function Context.Processing(Coords)
		local At = ProcessingSince[tostring(Coords)]
		return At ~= nil and At >= StepStartedAt
	end

	-- WHAT IS ALREADY ON A PLOT'S BUY PAD (v3.9.577). Pads take materials straight out of the inventory as the
	-- player stands on them, so "how many have they got towards this" is the bag plus the pad.
	function Context.Deposited(Coords, Material)
		local Deposits = Context.Data("PlotDeposits")
		local Tile = type(Deposits) == "table" and Deposits[Coords]
		return (type(Tile) == "table" and tonumber(Tile[Material])) or 0
	end

	-- "HOLD <what>", for the one thing nothing in the world shows: that gathering is press-and-hold. Read from
	-- the last input rather than the platform, because a phone reports no input at all until its first touch
	-- and InputService.Platform falls back to "PC" for that - the capabilities below are the fallback instead.
	function Context.HoldWord()
		local Last = UserInputService:GetLastInputType()
		if Last == Enum.UserInputType.Touch then
			return "Hold the screen"
		elseif Last.Name:find("Gamepad") then
			return "Hold R2"
		elseif Last == Enum.UserInputType.Keyboard or Last.Name:find("Mouse") then
			return "Hold click"
		elseif UserInputService.TouchEnabled then
			return "Hold the screen"
		elseif UserInputService.GamepadEnabled then
			return "Hold R2"
		end
		return "Hold click"
	end

	-- WHAT IS STILL SHORT FOR THE NEXT PURCHASE TOWARDS Coords, as a phrase, or nil if they can afford it. The
	-- route's next tile rather than Coords itself: the Worker Hut is two plots away, so what they need now is
	-- the plot the arrow is on. Text functions re-read every poll, so the answer is held for half a second.
	local MissingAt, MissingFor, MissingText = 0, nil, nil
	function Context.Missing(Coords)
		if MissingFor == Coords and os.clock() - MissingAt < 0.5 then
			return MissingText
		end
		local _, _, Next = ResolvePlotTarget(Coords)
		Next = Next or Coords
		local Costs = PlotExpansionConfig.PlotCosts and PlotExpansionConfig.PlotCosts[Next]
		local Parts = {}
		if type(Costs) == "table" and not Context.Owns(Next) then
			local Materials = {}
			for Material in pairs(Costs) do
				Materials[#Materials + 1] = Material
			end
			table.sort(Materials)
			for _, Material in ipairs(Materials) do
				local Short = (tonumber(Costs[Material]) or 0) - Context.Deposited(Next, Material) - Context.Count(Material)
				if Short > 0 then
					local Word = Material:lower()
					if Short == 1 then
						Word = Word:gsub("s$", "") -- "1 plank", the config's names are plural
					end
					Parts[#Parts + 1] = { Short, Word }
				end
			end
		end
		MissingAt, MissingFor = os.clock(), Coords
		if #Parts == 1 then
			MissingText = Parts[1][1] .. " more " .. Parts[1][2]
		elseif #Parts > 1 then
			local Words = {}
			for _, Part in ipairs(Parts) do
				Words[#Words + 1] = Part[1] .. " " .. Part[2]
			end
			MissingText = table.concat(Words, " + ")
		else
			MissingText = nil
		end
		return MissingText
	end

	-- A PAID UNLOCK'S HEADER (v3.9.577): the plain instruction once they can pay, and until then what to go and
	-- get. Reaching the pad short of materials used to end in silence - the pad's own "5/8" was the only clue.
	function Context.NeedText(Coords, Name, Ready)
		local Missing = Context.Missing(Coords)
		if Missing then
			return Name .. ": get " .. Missing
		end
		return Ready
	end

	return Context
end

-- ---------------------------------------------------------------------------------------------
-- Running a step
-- ---------------------------------------------------------------------------------------------

-- HEADER AND CAPTION ONLY.
--
-- Skip used to be driven from here too, off the same `Text ~= nil`. That was wrong the moment steps
-- were allowed to run WITHOUT a header: a step that points at a button and says nothing would also
-- have taken the skip option away, and skipping has to stay available for the whole tutorial.
-- "Is there text" and "is the tutorial visibly running" are different questions.
local function SetHeader(Text)
	if not Header then
		return
	end
	Header.Text = tostring(Text or "")
	Header.Visible = Text ~= nil
	if Caption then
		Caption.Visible = Text ~= nil
	end
end

local function SetSkipShown(Shown)
	if SkipFrame then
		SkipFrame.Visible = Shown and TutorialConfig.SkipEnabled ~= false
	end
end

-- Whether the step at Index comes AFTER TutorialConfig.SkipAfterStepId, i.e. that step is finished and
-- Skip may be offered (v3.9.257). An unknown or missing id offers it everywhere, as before.
local function SkipAllowedAt(Index)
	local AfterId = TutorialConfig.SkipAfterStepId
	if type(AfterId) ~= "string" or AfterId == "" then
		return true
	end
	for StepIndex, Step in ipairs(TutorialConfig.Steps or {}) do
		if Step.Id == AfterId then
			return Index > StepIndex
		end
	end
	return true
end

-- Index is nil for a GUIDE step (TutorialController.GuideStep) - one handed in by another controller
-- rather than read from TutorialConfig.Steps. Such a step never offers Skip.
local function RunStepObject(Step, Index, Context, IsGuide)
	local function Active()
		if IsGuide then
			return GuideRunning
		end
		return IsRunning
	end
	-- The tutorial never draws over a guide (v3.9.427).
	if not IsGuide then
		WaitForGuide()
		if not IsRunning then
			return false
		end
	end

	StepStartedAt = os.clock()
	-- Captured before the step's first poll, so CashGained measures from here rather than from zero.
	StepStartCash = Context.Cash()
	-- Not by a guide step: the tutorial's armed bamboo step may be waiting on this record underneath it.
	if not IsGuide then
		table.clear(BlockedSince)
	end
	table.clear(VisibleSince)
	ClearSpotlight()
	pcall(PlotGuideController.Clear)

	-- ARMED STEPS wait in silence. The axe step should not announce "bamboo needs a better axe"
	-- before the player has ever seen bamboo - it waits for the game to tell us they just tried.
	if Step.ArmedBy then
		-- Silent AND skipless: nothing is on screen during an armed wait, so a floating Skip button
		-- would be the only visible trace of a tutorial that is deliberately invisible.
		SetHeader(nil)
		SetSkipShown(false)
		-- THE HUD COMES BACK during an armed wait. Nothing is on screen and the player may be minutes
		-- away from meeting bamboo - holding their rewards and settings hostage that whole time would
		-- be a bug, not guidance.
		RestoreChrome()
		local Key = tostring(Step.ArmedBy.Tool) .. ":" .. tostring(Step.ArmedBy.Level)
		-- A guide may borrow the screen while this waits (v3.9.427).
		ArmedWaiting = true
		while IsRunning and not BlockedSince[Key] do
			if HasRunTooLong() then
				ArmedWaiting = false
				GaveUp = true
				return false
			end

			if Step.Done(Context) then
				ArmedWaiting = false
				return true
			end
			task.wait(tonumber(TutorialConfig.PollSeconds) or 0.25)
		end
		ArmedWaiting = false
		-- Armed while a guide is up: the hint waits for it to finish, then times itself from there.
		WaitForGuide()
		StepStartedAt = os.clock()
		StepStartCash = Context.Cash()
		if not IsRunning then
			return false
		end
	end

	-- Step.Text is optional. A step whose spotlight speaks for itself sets none, and the overlay then
	-- shows the hole, the pointer and the Skip button with no line of text above them.
	-- Text may be a FUNCTION (v3.9.456): re-read every poll, so a step can count down (the pet guide's
	-- first-dig wait). Plain strings behave exactly as before.
	local function StepText()
		if type(Step.Text) == "function" then
			local Ok, Value = pcall(Step.Text, Context)
			return Ok and Value or nil
		end
		return Step.Text
	end
	local ShownText = StepText()
	SetHeader(ShownText)
	-- Only once the player is past the step named in SkipAfterStepId (Sell Planks).
	-- A guide step offers Skip only if it asks to (AllowSkip, v3.9.452 - the pet guide after the hatch).
	SetSkipShown((Index ~= nil and SkipAllowedAt(Index)) or (Index == nil and Step.AllowSkip == true))

	local Poll = tonumber(TutorialConfig.PollSeconds) or 0.25
	local LastGuide = 0
	-- WHERE THE ARROW WAS LAST SENT, so an unchanged target is not re-sent. See the note below.
	local GuidedTo = nil

	while Active() do
		-- CHECKED INSIDE THE STEP LOOP, not just between steps. A single step waits indefinitely - this
		-- is where a run actually stalls, so it is where the give-up has to live.
		if HasRunTooLong(IsGuide) then
			-- A stalled guide just ends itself; only the tutorial's own give-up releases the player's events.
			if not IsGuide then
				GaveUp = true
			end
			return false
		end

		-- KeepChrome (v3.9.425): a guide step that needs the HUD - the pet guide sends the player to the
		-- Inventory button - leaves it alone.
		if not Step.KeepChrome then
			HideChrome()
		end

		if type(Step.Text) == "function" then
			local Now = StepText()
			if Now ~= ShownText then
				ShownText = Now
				SetHeader(ShownText)
			end
		end

		if Step.Done(Context) then
			return true
		end

		-- ARROW. Re-RESOLVED on a slow cadence, because the right target moves as plots are bought - but
		-- only re-SENT when it has actually changed.
		--
		-- SENDING IT ON A TIMER WAS A BUG WITH ARITHMETIC BEHIND IT [Marc, v3.9.110: "the guiding arrows
		-- disappear for like 0.4 seconds and come back"]. PlotGuideController ends the arrow when the
		-- player ARRIVES, which it is not allowed to do before PlotGuideConfig.MinSeconds = 1.6. This
		-- loop re-sent it every 2. So once the player was standing at the target:
		--
		--   t+1.6  arrived, EndArrow destroys the beam AND the marker
		--   t+2.0  this fires again and rebuilds both
		--
		-- 2 - 1.6 = 0.4 seconds of nothing, on a loop, for as long as the step lasts. Exactly the report.
		--
		-- AND IT IS THE OTHER HALF OF "it still prompts me again": step 3 points at the sawmill tile the
		-- player has just bought, so the arrow and the pad tint kept re-appearing over a plot they had
		-- already unlocked, which reads as being asked to do it twice.
		--
		-- ARRIVAL IS SUPPOSED TO BE FINAL. Guiding is for getting there; once there, the spotlight and the
		-- header carry the step. So the target is compared and only a genuine change re-sends it.
		-- BUT "NO ARROW" HAS TWO CAUSES, AND v3.9.110 CONFLATED THEM [Marc, v3.9.115: "why does the guide
		-- arrows disappear now?? like it shows up once for 0.5 seconds and disappears"].
		--
		-- That version stopped re-sending unless the TARGET changed, which killed the flicker - and also
		-- killed the only thing that had been quietly papering over every OTHER way the beam can die.
		-- PlotGuideController tears it down when the character reloads (GetRoot nil), on Clear, and at its
		-- MaxSeconds deadline. None of those change the target, so nothing put it back and the arrow was
		-- gone for the rest of the step.
		--
		-- So ask WHY it went, not just whether the target moved:
		--
		--   arrived          HasArrived true    leave it down - that is v3.9.110 working
		--   anything else    HasArrived false   put it back
		--
		-- THE LOST CASE IS CHECKED ON THE POLL rather than the two second cadence, so a beam that dies is
		-- back within 0.25s instead of up to 2s later. Only the routine re-resolve stays slow.
		local function GuideIsUp()
			-- A nil answer reads as "up", so a controller without these functions degrades to the v3.9.110
			-- behaviour rather than re-sending every single poll.
			local Ok, Value = pcall(PlotGuideController.IsGuiding)
			return (not Ok) or Value ~= false
		end

		local function GuideArrived()
			local Ok, Value = pcall(PlotGuideController.HasArrived)
			return (not Ok) or Value ~= false
		end

		if Step.Arrow then
			local Lost = GuidedTo ~= nil and not GuideIsUp() and not GuideArrived()

			if Lost or os.clock() - LastGuide > 2 then
				LastGuide = os.clock()
				local Position, Pad, BeamAt
				if Step.Arrow.Coords then
					Position, Pad = ResolvePlotTarget(Step.Arrow.Coords)
				elseif Step.Arrow.Node then
					Position, BeamAt = ResolveNodeTarget(Step.Arrow.Node)
				elseif type(Step.Arrow.Position) == "function" then
					-- Any point in the world (v3.9.425), e.g. the egg display.
					local Ok, Value = pcall(Step.Arrow.Position, Context)
					Position = Ok and typeof(Value) == "Vector3" and Value or nil
				end
				if Position then
					-- Rounded to a tenth of a stud: a node target is re-resolved from the player's own
					-- position each pass and floating point alone would make every comparison differ.
					local Key = string.format("%.1f_%.1f_%.1f", Position.X, Position.Y, Position.Z)
					if Key ~= GuidedTo or Lost then
						GuidedTo = Key
						-- Persist: the arrow belongs to the STEP, not to the walk [Marc, v3.9.116]. It stays
						-- until the step completes and RunStep's own Clear takes it down, rather than ending
						-- the moment the player gets near - which left them standing at the right place with
						-- nothing marking it.
						pcall(PlotGuideController.GuideTo, Position, {
							Coords = Step.Arrow.Coords,
							Marker = true,
							Persist = true,
							-- nil keeps PlotGuideController's default of 20 studs (v3.9.577).
							ArriveDistance = Step.Arrow.ArriveDistance,
							BeamPosition = BeamAt,
						})
					end
					-- Left outside the change test on purpose: HighlightPad already no-ops on the same pad,
					-- and a pad that is drawn LATER - they only exist on the tile you are standing on - still
					-- needs lighting without the arrow being re-sent to do it.
					if Pad then
						pcall(PlotGuideController.HighlightPad, Pad)
					end
				end
			end
		end

		-- SPOTLIGHT, re-resolved every poll because the target may not exist until the player opens
		-- the menu it lives in, and because LayoutController moves things on a phone.
		if Step.Highlight then
			local Target = type(Step.Highlight) == "function" and Step.Highlight(Context)
				or ResolvePath(Step.Highlight)
			-- A target that exists but is not on screen yet is the NORMAL case, not an error: step 9
			-- points into ConfigurePanel, which the player has not opened. The header keeps telling
			-- them what to do and the spotlight appears the moment the panel does.
			if Target and IsEffectivelyVisible(Target) then
				-- Opt-OUT, so every existing step keeps its ring without being edited.
				DrawSpotlight(Target, Step.HighlightRing ~= false, Step.HidePointer == true)

				-- A world button is then followed every frame until the spotlight is cleared.
				if Target:FindFirstAncestorWhichIsA("BillboardGui") then
					BillboardTarget = Target
					HoldBillboard(Target)
					BillboardRing = Step.HighlightRing ~= false
					if not BillboardFollow then
						BillboardFollow = RunService.RenderStepped:Connect(function()
							local Current = BillboardTarget
							if Current and Current.Parent and IsEffectivelyVisible(Current) then
								DrawSpotlight(Current, BillboardRing)
							elseif Current and Current.Parent and BillboardInRange(Current) then
								DimWholeScreen() -- turned away, still near it (v3.9.460)
							end
						end)
					end
				end
			elseif Target and BillboardInRange(Target) then
				-- A world button behind the camera but close by (v3.9.460): stay dimmed, keep following it.
				DimWholeScreen()
				BillboardTarget = Target
				BillboardRing = Step.HighlightRing ~= false
			else
				ClearSpotlight()
			end
		end

		task.wait(Poll)
	end

	return false
end

local function RunStep(Index, Context)
	local Step = TutorialConfig.GetStep(Index)
	if not Step then
		return false
	end
	return RunStepObject(Step, Index, Context, false)
end

-- THE FINISH. Fireworks around the player, wherever they happen to be standing.
--
-- Centred on the PLAYER rather than on any fixed point, the lesson MagicEventController already
-- records: a burst somewhere else reads as unrelated to what the player just did.
--
-- Wrapped and non-fatal. A missing FX asset must not stop the tutorial from completing - the header
-- and the saved step are what actually matter here, and the fireworks are the garnish.
local function PlayCompleteFireworks()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local Options = TutorialConfig.CompleteFireworks
	if Options == false then
		return
	end

	local Origin = Root.Position
	task.spawn(function()
		local Ok, Err = pcall(function()
			FireworkEffect.Play(Origin, {
				Count = math.max(1, math.floor(tonumber(Options and Options.Count) or 10)),
				SpreadStuds = tonumber(Options and Options.SpreadStuds) or 20,
				StaggerSeconds = tonumber(Options and Options.StaggerSeconds) or 0.16,
			})
		end)
		if not Ok then
			warn("[Tutorial] completion fireworks failed: " .. tostring(Err))
		end
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Skip
-- ---------------------------------------------------------------------------------------------

local function WireSkip()
	if not SkipFrame then
		return
	end

	local Button = SkipFrame:FindFirstChild("ActualButton")
	local Label = SkipFrame:FindFirstChild("TextLabel")
	if not Button or not Button:IsA("GuiButton") then
		return
	end

	local ArmedUntil = 0

	Button.Activated:Connect(function()
		local Now = os.clock()

		-- TWO PRESSES. One accidental tap on a phone must not end onboarding.
		if Now > ArmedUntil then
			ArmedUntil = Now + (tonumber(TutorialConfig.SkipConfirmSeconds) or 3)
			if Label then
				Label.Text = TutorialConfig.SkipConfirmText or "Tap again to confirm"
			end
			task.delay(tonumber(TutorialConfig.SkipConfirmSeconds) or 3, function()
				if Label and os.clock() > ArmedUntil - 0.05 then
					Label.Text = TutorialConfig.SkipText or "Skip Tutorial"
				end
			end)
			return
		end

		-- A GUIDE'S SKIP (v3.9.452): the button only shows on a guide step that allows it, and a guide only
		-- runs while the tutorial is finished or silently armed - so this press is the guide's. It ends the
		-- guide alone: never Stop() (that would end an armed tutorial too) and never SkipRemote (that marks
		-- the TUTORIAL finished on the server).
		if GuideRunning then
			GuideSkipped = true
			if Label then
				Label.Text = TutorialConfig.SkipText or "Skip Tutorial"
			end
			TutorialController.EndGuide()
			return
		end

		TutorialController.Stop()
		if SkipRemote then
			SkipRemote:FireServer()
		end
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Public
-- ---------------------------------------------------------------------------------------------

-- The header's sweeping gradient and the pointer's bounce. One binding for both, and the only per-frame
-- work the tutorial does. Shared by the tutorial and guide runs (v3.9.425); Stop disconnects it.
local function StartAnimating()
	if RenderConnection then
		return
	end
	local Gradient = Header and Header:FindFirstChildOfClass("UIGradient")
	local PointerScale = Pointer and Pointer:FindFirstChildOfClass("UIScale")
	local BaseBlue = Color3.fromRGB(110, 192, 255)
	if Gradient then
		Gradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, BaseBlue),
			ColorSequenceKeypoint.new(0.43, BaseBlue),
			ColorSequenceKeypoint.new(0.5, Color3.new(1, 1, 1)),
			ColorSequenceKeypoint.new(0.57, BaseBlue),
			ColorSequenceKeypoint.new(1, BaseBlue),
		})
	end

	RenderConnection = RunService.RenderStepped:Connect(function()
		local Clock = os.clock()
		if Gradient then
			Gradient.Offset = Vector2.new(-1 + ((Clock * 0.5) % 2), 0)
		end
		if Header and Header.Visible then
			Header.Rotation = math.sin(Clock * 2) * 3
		end
		if PointerScale and Pointer and Pointer.Visible then
			PointerScale.Scale = 1 + math.sin(Clock * 10) / 20
		end
	end)
end

-- Takes everything off the overlay and switches it off. Only when nobody is using it.
local function ReleaseOverlay()
	ClearSpotlight()
	SetHeader(nil)
	SetSkipShown(false)
	pcall(PlotGuideController.Clear)
	if Overlay then
		Overlay.Enabled = false
	end
	if RenderConnection then
		RenderConnection:Disconnect()
		RenderConnection = nil
	end
end

-- STOPS EVERYTHING - the tutorial AND any guide. Skip, /tutorial and /reset-data come through here.
function TutorialController.Stop()
	IsRunning = false
	GuideRunning = false
	ArmedWaiting = false
	RestoreChrome()
	ReleaseOverlay()
end

-- The tutorial's own ending (v3.9.427): leaves a running guide and its screen alone.
local function StopTutorial()
	IsRunning = false
	ArmedWaiting = false
	RestoreChrome()
	if not GuideRunning then
		ReleaseOverlay()
	end
end

-- Runs the step list from Index. Used by Start and by the /tutorial debug command.
local function RunFrom(Index)
	if IsRunning then
		return
	end
	IsRunning = true

	if Overlay then
		Overlay.Enabled = true
	end

	RunStartedAt = os.clock()
	GaveUp = false

	local Context = BuildContext()
	local Current = math.max(1, math.floor(tonumber(Index) or 1))

	-- THE ENDING IS A MOMENT, NOT THE END OF THE LIST [v3.9.119]. Tracked so it cannot fire twice when
	-- the remaining steps finish later - see the note on CompleteAfterStepId.
	local Celebrated = false

	local function Celebrate()
		if Celebrated then
			return
		end
		Celebrated = true

		-- Not over a guide (v3.9.427) - e.g. the axe was upgraded during the pet guide.
		WaitForGuide()
		if not IsRunning then
			return
		end
		SetHeader(TutorialConfig.CompleteText or "Tutorial complete - good luck out there!")
		-- Skip goes first: there is nothing left to skip, and leaving it under a "complete" banner
		-- invites a last tap that would read as having cancelled the thing they just finished.
		SetSkipShown(false)
		ClearSpotlight()
		pcall(PlotGuideController.Clear)
		PlayCompleteFireworks()
		task.wait(tonumber(TutorialConfig.CompleteHoldSeconds) or 5)
		-- Cleared before anything else runs, so a step that follows the celebration does not inherit
		-- "Tutorial complete" as its header.
		SetHeader(nil)
	end

	while IsRunning and Current <= TutorialConfig.StepCount() do
		local Completed = RunStep(Current, Context)
		if not Completed then
			break
		end

		-- Told to the server AFTER the step, so a disconnect mid-step resumes on that step rather
		-- than skipping it.
		if AdvanceRemote then
			AdvanceRemote:FireServer(Current)
		end

		-- CELEBRATE HERE IF THIS IS THE NAMED STEP, and then carry on down the list. Everything after it
		-- still runs, still reports, and still reaches the funnel - it is simply no longer holding the
		-- ending hostage. AxeStation is ArmedBy, so it goes silent and restores the HUD immediately,
		-- which is what makes the game feel finished while the bamboo hint stays armed.
		local Finished = TutorialConfig.GetStep(Current)
		if Finished and TutorialConfig.CompleteAfterStepId
			and Finished.Id == TutorialConfig.CompleteAfterStepId then
			Celebrate()
		end

		Current += 1
	end

	-- GAVE UP: ended through the SAME path the Skip button uses, deliberately. That already does
	-- everything this needs - the server marks the tutorial finished, which clears the in-tutorial flag,
	-- which fires the OnFinished callbacks that let the event services start talking to this player
	-- again. Reinventing any of that here would be a second way to do it, and a second way to get it
	-- wrong.
	if GaveUp then
		warn(("[Tutorial] abandoned after %d seconds without finishing - releasing the player's events")
			:format(math.floor(tonumber(TutorialConfig.MaxRunSeconds) or 1800)))
		if SkipRemote then
			SkipRemote:FireServer()
		end
		StopTutorial()
		return
	end

	-- The ordinary ending, for a run whose named step never came up - or for a config with
	-- CompleteAfterStepId set to nil. Celebrate guards itself, so a player who already had their
	-- fireworks at BuyUpgrade does not get a second set when the axe hint finally lands.
	if IsRunning and Current > TutorialConfig.StepCount() then
		Celebrate()
	end

	StopTutorial()
end

-- BACK TO STEP ONE, on the server's say-so rather than this client's.
--
-- Used by /reset-data, which wipes the profile in place with no rejoin - so nothing would otherwise
-- re-ask the question Start() answered once when the player joined.
--
-- The delay is the same one a real new player gets: the island has just been rebuilt and the character
-- respawned, and a header that appears in the same frame as the ground is missed.
function TutorialController.Restart()
	if TutorialConfig.Enabled == false then
		return false
	end

	TutorialController.Stop()

	task.spawn(function()
		task.wait(tonumber(TutorialConfig.StartDelaySeconds) or 3)
		RunFrom(1)
	end)

	return true
end

-- ---------------------------------------------------------------------------------------------
-- GUIDES (v3.9.425): short step lists owned by OTHER controllers (the pet guide), drawn with this
-- overlay - the same header, arrow and spotlight - without touching TutorialStep, the server's
-- in-tutorial flag or the Skip button. A guide step is a TutorialConfig-shaped table (Text, Arrow,
-- Highlight, HighlightRing, Done, plus KeepChrome); Arrow may also be { Position = function(ctx) }.
--
--   if TutorialController.BeginGuide() then
--       TutorialController.GuideStep(Step) -> true when Done, false if stopped
--       TutorialController.EndGuide()
--   end
--
-- WHO GETS THE SCREEN (v3.9.427) - the tutorial, always:
--   * BeginGuide refuses until Start has decided about the tutorial (StartDecided), and while the
--     tutorial is showing a step. The caller just asks again later.
--   * It is allowed during the tutorial's silent armed wait (ArmedWaiting - the bamboo/axe hint), which
--     can last a whole session; refusing there would mean no guide that session at all.
--   * If the armed hint fires, or the tutorial finishes, while a guide is up, the tutorial waits for the
--     guide (WaitForGuide) and then carries on. Ending either one never ends the other.
-- ---------------------------------------------------------------------------------------------

local GuideContext = nil

function TutorialController.IsBusy()
	return IsRunning or GuideRunning
end

function TutorialController.BeginGuide()
	if GuideRunning or not Overlay or not StartDecided then
		return false
	end
	if IsRunning and not ArmedWaiting then
		return false
	end
	GuideRunning = true
	GuideSkipped = false
	GuideStartedAt = os.clock()
	GuideContext = BuildContext()
	Overlay.Enabled = true
	SetSkipShown(false)
	StartAnimating()
	return true
end

function TutorialController.GuideStep(Step)
	if not GuideRunning or type(Step) ~= "table" or type(Step.Done) ~= "function" then
		return false
	end
	-- Each guide step gets the full MaxRunSeconds, so a long guide is not cut short as a stalled one.
	GuideStartedAt = os.clock()
	return RunStepObject(Step, nil, GuideContext, true)
end

-- True once if the Skip button ended the last guide (then resets).
function TutorialController.ConsumeGuideSkipped()
	local Was = GuideSkipped
	GuideSkipped = false
	return Was
end

function TutorialController.EndGuide()
	if not GuideRunning then
		return
	end
	GuideRunning = false
	SetSkipShown(false)
	if IsRunning then
		-- The tutorial is in its silent armed wait underneath: hand the screen back as it left it.
		ClearSpotlight()
		SetHeader(nil)
		pcall(PlotGuideController.Clear)
	else
		ReleaseOverlay()
	end
end

function TutorialController.Jump(IndexOrId)
	local Index = tonumber(IndexOrId) or TutorialConfig.IndexOf(tostring(IndexOrId))
	if not Index then
		return false, "NoSuchStep"
	end

	TutorialController.Stop()
	task.wait(0.2)
	task.spawn(RunFrom, Index)
	return true
end

function TutorialController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if TutorialConfig.Enabled == false then
		StartDecided = true
		return
	end

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication", 20)
		local GameFolder = Communication and Communication:FindFirstChild("GAME")
		local Folder = GameFolder and GameFolder:FindFirstChild("Tutorial")
		AdvanceRemote = Folder and Folder:FindFirstChild("Advance")
		SkipRemote = Folder and Folder:FindFirstChild("Skip")

		-- THE SERVER CAN START US OVER. Connected before the resume decision below, so a reset that
		-- lands during startup is not dropped on the floor.
		local BeginRemote = Folder and Folder:FindFirstChild("Begin")
		if BeginRemote then
			BeginRemote.OnClientEvent:Connect(function()
				TutorialController.Restart()
			end)
		end

		-- ChopBlocked is what arms the axe step. Connected once, for the whole session, because a
		-- player can meet bamboo long before that step comes up.
		local Resources = GameFolder and GameFolder:FindFirstChild("Resources")
		local Blocked = Resources and Resources:FindFirstChild("ChopBlocked")
		if Blocked then
			BlockedConnection = Blocked.OnClientEvent:Connect(function(Tool, Level)
				BlockedSince[tostring(Tool) .. ":" .. tostring(Level)] = os.clock()
			end)
		end

		-- ProcessState is what Context.Processing reads, connected once for the same reason. A batch queued
		-- or converting counts; the zeroed state a data reset or an idle machine sends does not.
		local Processing = GameFolder and GameFolder:FindFirstChild("Processing")
		local ProcessState = Processing and Processing:FindFirstChild("ProcessState")
		if ProcessState then
			ProcessConnection = ProcessState.OnClientEvent:Connect(function(Coords, State)
				if type(State) == "table"
					and ((tonumber(State.Remaining) or 0) > 0 or (tonumber(State.Processed) or 0) > 0) then
					ProcessingSince[tostring(Coords)] = os.clock()
				end
			end)
		end

		-- Waits for the overlay rather than looking once: PlayerGui is still filling at this point.
		local Deadline = os.clock() + 20
		while os.clock() < Deadline and not ResolveOverlay() do
			task.wait(0.25)
		end
		if not Overlay then
			warn("[Tutorial] " .. tostring(TutorialConfig.OverlayName) .. " not found - tutorial will not run")
			StartDecided = true
			return
		end

		WireSkip()

		StartAnimating()

		-- WHERE TO RESUME. The server owns this value; the client only reads it.
		--
		-- `nil` MEANS "NOT REPLICATED YET", NOT "STEP ZERO", AND CONFLATING THE TWO WAS A REAL BUG
		-- [v3.9.98, Marc: "the magic tree banner is still NOT fixed" / "this also happened after adding
		-- tutorial"].
		--
		-- This line was `tonumber(Get(...)) or 0`. PlayerDataClient.Get retries ten times at two second
		-- intervals and then RETURNS NIL - about eighteen seconds - so on any join where the profile is
		-- slower than that, a player who had FINISHED the tutorial read as step 0 and ran the whole
		-- thing again.
		--
		-- AND A RUNNING TUTORIAL HIDES THE EVENT HUD. HideChrome holds MagicEventBar and every banner
		-- down with a property-changed guard (v3.9.80), so the health bar simply never appears.
		--
		-- THE ASYMMETRY IS WHY THIS LOOKED SO STRANGE. The SERVER reads TutorialStep straight from the
		-- store, so it knows the player is finished and keeps sending event state - swings register, the
		-- tree takes damage, the hit VFX plays - while the client, believing it is mid-tutorial, hides
		-- the bar. Every symptom except the bar looks perfectly healthy.
		--
		-- It also explains why this never reproduced in Studio: replication is instant in a local
		-- playtest, so Get always returns on the first attempt and the bug needs real latency.
		--
		-- SO WAIT FOR A REAL ANSWER, and if one never comes, DO NOT RUN. Failing closed is the safe
		-- direction: not running costs a genuinely new player their tutorial, while running wrongly
		-- blanks the HUD of someone who finished it months ago.
		local Step = nil
		local DataDeadline = os.clock() + (tonumber(TutorialConfig.DataWaitSeconds) or 30)
		while os.clock() < DataDeadline do
			local Value = PlayerDataClient.Get(TutorialConfig.DataKey)
			if Value ~= nil then
				Step = tonumber(Value)
				break
			end
			task.wait(0.5)
		end

		if Step == nil then
			warn("[Tutorial] " .. tostring(TutorialConfig.DataKey) .. " never replicated - not running the "
				.. "tutorial rather than risking it on a player who has already finished")
			StartDecided = true
			return
		end

		if Step >= TutorialConfig.StepCount() then
			StartDecided = true
			return
		end

		-- THE DELAY IS SPENT DURING THE LOAD, NOT AFTER IT [Marc, v3.9.114: "it should already do that
		-- while the player is in the loading screen"].
		--
		-- THIS IS THE REVERSE OF WHAT IT USED TO DO, and the old reasoning is worth keeping because it was
		-- not wrong, it just valued something else: StartDelaySeconds was meant as a beat to take the world
		-- in, so it was moved AFTER the curtain on the grounds that three seconds spent behind a loading
		-- screen is not a beat at all.
		--
		-- The cost of that was dead time. A player who has already sat through the intro then waits three
		-- more seconds looking at a silent island, which is the worst place in the whole session to make
		-- somebody wait. Marc's call, and it is the right one: the wait is machinery, not pacing, so it
		-- belongs where the player is already occupied.
		--
		-- ORDER IS THE WHOLE IMPLEMENTATION. Waiting the delay BEFORE the curtain check means the two
		-- overlap, and the total becomes max(delay, remaining load) rather than their sum:
		--
		--   load takes 10s   3s elapses behind the curtain, then 7s more waiting for it - step 1 is up
		--                    the instant the screen lifts
		--   load takes 1s    3s from here, of which 2 are after the curtain - bounded by the delay, which
		--                    is the floor rather than an addition
		--
		-- SAFE TO RUN THE CLOCK DOWN EARLY because nothing here touches the world: the step list does not
		-- start until RunFrom below, so no arrow is resolved and no predicate is polled against a plot that
		-- has not spawned.
		task.wait(tonumber(TutorialConfig.StartDelaySeconds) or 3)

		-- AND THE CURTAIN STILL COMES FIRST for the actual start. The overlay draws BELOW the intro
		-- (DisplayOrder 500 against its 999), so a tutorial started early would be invisible behind it -
		-- and the player would miss whatever it said before they could see it.
		--
		-- IntroRunner DESTROYS its own ScreenGui when it finishes, so absence is the signal.
		local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local IntroName = TutorialConfig.LoadingScreenName
		if PlayerGui and IntroName then
			-- TIMED OUT RATHER THAN WAITED ON FOREVER. If the intro is ever renamed, or fails to tear
			-- itself down, a new player must still get their tutorial - late beats never.
			local Deadline = os.clock() + (tonumber(TutorialConfig.LoadingScreenWaitSeconds) or 60)
			while os.clock() < Deadline do
				local Intro = PlayerGui:FindFirstChild(IntroName)
				if not Intro or (Intro:IsA("ScreenGui") and not Intro.Enabled) then
					break
				end
				task.wait(0.25)
			end
		end

		-- Set in the same frame RunFrom claims IsRunning (no yield between), so no guide slips in.
		StartDecided = true
		RunFrom(Step + 1)
	end)
end

return TutorialController
