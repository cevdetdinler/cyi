-- HudPushController.luau
-- Slides the HUD rails off the screen edge while a menu is open, on devices that need the room.
--
-- WHY THIS EXISTS. On a phone a centred panel and the HUD rails compete for the same space, and the
-- three bottom-bar buttons ended up underneath every large menu. The first fix shrank every panel to
-- dodge them, which cost readability on the device that could least afford it. This moves the bars
-- instead: they are not usable while a menu is open anyway, so for that period they leave.
--
-- Menu open/close comes from MenuState, which is the single watcher for it - see that module for why
-- it reads Visible rather than MenuController.CurrentUI.
--
-- IT ALSO FOLLOWS THE WINDOW, and that is not decoration [Marc, v3.9.129: "when you resize your windows
-- like on the roblox and make it back full screen the side UIs re pushed to the center"]. Two separate
-- things made a desktop resize strand the rails mid-screen:
--
--   THE PROFILE GATE BLOCKED RESTORING AS WELL AS PUSHING. LayoutConfig maps DisplaySize.Small to the
--   Phone profile, so shrinking a PC window far enough turns this controller ON. Open a menu there and
--   the rails are pushed; maximise, and the profile goes back to Desktop; close the menu and Sync
--   returned at the gate before reaching Restore. The rails stayed where the push left them, for the
--   rest of the session.
--   The gate now decides whether to PUSH. It never decides whether to restore - being out of scope is
--   a reason to put the HUD back, not a reason to abandon it off screen.
--
--   AND THE TRAVEL IS MEASURED IN PIXELS, so it is only right for the viewport it was measured on. The
--   offsets that cleared a 1000px window leave the rails sitting in the middle of a 1470px one. Nothing
--   watched the viewport at all, so they were never recomputed.
--
-- API:
--   HudPushController.Start()
--   HudPushController.IsPushed() -> boolean
--
-- Config: LayoutConfig.HudPush - Enabled, Profiles, TweenSeconds, Frames.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LayoutConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("LayoutConfig"))
local LayoutController = require(script.Parent:WaitForChild("LayoutController"))
local MenuState = require(script.Parent:WaitForChild("MenuState"))

local LocalPlayer = Players.LocalPlayer

local HudPushController = {}

local IsStarted = false
local IsPushed = false

-- [GuiObject] = the position it sits at when the HUD is home. Captured at the moment of the first
-- push rather than at startup, because LayoutController may have moved a frame for the profile
-- first - PowerTimers is repositioned on phones - and restoring to the authored value would undo it.
local HomePositions = {}

function HudPushController.IsPushed()
	return IsPushed
end

local function Settings()
	return LayoutConfig.HudPush or {}
end

local function Resolve(Path)
	local PlayerGui = LocalPlayer:FindFirstChild("PlayerGui")
	local Current = PlayerGui
	for Part in string.gmatch(Path, "[^%.]+") do
		if not Current then
			return nil
		end
		Current = Current:FindFirstChild(Part)
	end
	return Current
end

-- Where a frame goes to be off screen, and WHICH EDGE it leaves by, both worked out from the frame
-- itself rather than listed in config.
--
-- A rail hugging an edge should leave by that edge - anything else drags it across the screen the
-- player is trying to read - so the side is taken from where the frame actually sits.
--
-- THE TRAVEL IS IN PIXELS, NOT SCALE, and the first version got this wrong. Working in scale means
-- assuming a frame's Position scale maps onto the viewport, and it does not: RivetUI does not ignore
-- the GUI inset, so its children are laid out against a shorter area than the camera reports. The
-- bottom bar was moved by the arithmetically correct 0.179 of the screen and still sat 28px inside
-- it. AbsolutePosition and AbsoluteSize are already resolved pixels, whatever the parent chain did,
-- so the distance computed from them is exact and the same code works in either ScreenGui.
--
-- Measured while the frame is at HOME, which is guaranteed because Push only calls this after
-- recording HomePositions and before moving anything.
-- Is this element actually being drawn? Visible is per-instance, and a visible child inside a hidden
-- parent draws nothing.
local function IsRendering(Object)
	local Current = Object
	while Current and Current:IsA("GuiObject") do
		if not Current.Visible then
			return false
		end
		Current = Current.Parent
	end
	return true
end

-- The rectangle a bar actually OCCUPIES, which is not the same as the rectangle it declares.
--
-- Roblox does not clip descendants unless asked to, and these rails all overflow themselves: the
-- wallet declares 60px of width and paints 266, because its cash readout hangs out of the side, and
-- the right rail's rewards button sits 41px outside its own left edge. Pushing by the frame's own
-- AbsoluteSize therefore moved the FRAME off screen and left its contents in view - the wallet
-- readout and the spinning gift button were still sitting there over the menu.
--
-- Only what is currently RENDERING is measured. Counting hidden descendants would drag the wallet's
-- collapsed material list into the sum and send the bar 300px further than it needs to go.
local function RenderedBounds(Frame)
	local Position, Size = Frame.AbsolutePosition, Frame.AbsoluteSize
	local MinX, MinY = Position.X, Position.Y
	local MaxX, MaxY = Position.X + Size.X, Position.Y + Size.Y

	for _, Descendant in ipairs(Frame:GetDescendants()) do
		if Descendant:IsA("GuiObject") then
			local ChildSize = Descendant.AbsoluteSize
			if ChildSize.X > 0 and ChildSize.Y > 0 and IsRendering(Descendant) then
				local ChildPosition = Descendant.AbsolutePosition
				MinX = math.min(MinX, ChildPosition.X)
				MinY = math.min(MinY, ChildPosition.Y)
				MaxX = math.max(MaxX, ChildPosition.X + ChildSize.X)
				MaxY = math.max(MaxY, ChildPosition.Y + ChildSize.Y)
			end
		end
	end

	return MinX, MinY, MaxX, MaxY
end

local function OffscreenTarget(Frame, Base)
	local Viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
	local Position, Size = Frame.AbsolutePosition, Frame.AbsoluteSize
	local MinX, MinY, MaxX, MaxY = RenderedBounds(Frame)
	local Margin = 20

	-- Side is chosen from the FRAME's own centre, not the painted bounds. A bar that overflows to one
	-- side would otherwise have its centre dragged toward the middle of the screen and be sent out
	-- through the wrong edge.
	local CentreX = (Position.X + (Size.X / 2)) / math.max(Viewport.X, 1)
	local CentreY = (Position.Y + (Size.Y / 2)) / math.max(Viewport.Y, 1)

	if CentreX <= 0.3 then
		return Base - UDim2.fromOffset(MaxX + Margin, 0)
	end

	if CentreX >= 0.7 then
		return Base + UDim2.fromOffset((Viewport.X - MinX) + Margin, 0)
	end

	-- Horizontally central, so it leaves through the nearer of the top and bottom.
	if CentreY >= 0.5 then
		return Base + UDim2.fromOffset(0, (Viewport.Y - MinY) + Margin)
	end

	return Base - UDim2.fromOffset(0, MaxY + Margin)
end

-- TRACKED PER FRAME so a later write can cancel one that is still running. A push tween lasts 0.15s and
-- the resize coalesce is 0.1s, so a drag-resize during a push WILL land mid-tween - and a tween that is
-- still playing overwrites a plain Position assignment every frame until it finishes, which would undo
-- the re-aim and leave the rail at the old screen's offset.
local ActiveTweens = {}

local function StopTween(Frame)
	local Existing = ActiveTweens[Frame]
	if Existing then
		Existing:Cancel()
		ActiveTweens[Frame] = nil
	end
end

local function Glide(Frame, Target)
	StopTween(Frame)

	local Tween = TweenService:Create(
		Frame,
		TweenInfo.new(tonumber(Settings().TweenSeconds) or 0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Position = Target }
	)
	ActiveTweens[Frame] = Tween

	-- Cleared only if it is still OURS: a newer tween may have replaced it before this one finished.
	Tween.Completed:Connect(function()
		if ActiveTweens[Frame] == Tween then
			ActiveTweens[Frame] = nil
		end
	end)

	Tween:Play()
end

-- Position written directly, with any tween cancelled first.
local function Snap(Frame, Position)
	StopTween(Frame)
	Frame.Position = Position
end

-- THE HOME TRAVELS WITH THE FRAME (v3.9.386) as the "HudPushHome" attribute, set while it is pushed.
-- LayoutController reads and writes that instead of Position while it is set, so when the phone layout
-- moves a bar that is currently off screen (the settings rail goes to the top right), the move becomes
-- this bar's new home instead of being overwritten on restore. See LayoutController.SetHomePosition.
local HUD_HOME = "HudPushHome"
local WatchedHome = {}

local function WatchHome(Frame)
	if WatchedHome[Frame] then
		return
	end
	WatchedHome[Frame] = Frame:GetAttributeChangedSignal(HUD_HOME):Connect(function()
		local NewHome = Frame:GetAttribute(HUD_HOME)
		if typeof(NewHome) ~= "UDim2" or HomePositions[Frame] == nil or NewHome == HomePositions[Frame] then
			return
		end
		HomePositions[Frame] = NewHome
		-- Re-aimed from the NEW home: snapped there, measured a frame later, sent off screen again - the
		-- same two steps Repush uses, for the same reason.
		Snap(Frame, NewHome)
		task.defer(function()
			if IsPushed and HomePositions[Frame] == NewHome and Frame.Parent then
				Snap(Frame, OffscreenTarget(Frame, NewHome))
			end
		end)
	end)
	Frame.Destroying:Connect(function()
		local Connection = WatchedHome[Frame]
		if Connection then
			Connection:Disconnect()
		end
		WatchedHome[Frame] = nil
		HomePositions[Frame] = nil
	end)
end

local function Push()
	for _, Path in ipairs(Settings().Frames or {}) do
		local Frame = Resolve(Path)
		if Frame and Frame:IsA("GuiObject") then
			-- Only captured if it is not already recorded, so a second push while one is in flight
			-- cannot record the off-screen position as home and strand the bar there.
			if HomePositions[Frame] == nil then
				HomePositions[Frame] = Frame.Position
			end
			WatchHome(Frame)
			Frame:SetAttribute(HUD_HOME, HomePositions[Frame])

			Glide(Frame, OffscreenTarget(Frame, HomePositions[Frame]))
		end
	end
end

local function Restore()
	for Frame, Home in pairs(HomePositions) do
		if Frame.Parent then
			Glide(Frame, Home)
			Frame:SetAttribute(HUD_HOME, nil)
		end
		HomePositions[Frame] = nil
	end
end

-- RE-AIMS AN ALREADY-PUSHED HUD at the screen it is on now.
--
-- The rails are snapped HOME first and measured a frame later, because OffscreenTarget reads
-- AbsolutePosition and AbsoluteSize - which is what the frame is doing right now, not what it would do
-- at rest. Measuring it where it already sits would push it a second screen-width further every time.
--
-- Snapped rather than tweened, and the one frame at home is the cost: during a drag-resize the whole
-- screen is already moving, and a tween would lag behind the window instead of tracking it.
local function Repush()
	for Frame, Home in pairs(HomePositions) do
		if Frame.Parent then
			Snap(Frame, Home)
		end
	end

	task.defer(function()
		if not IsPushed then
			return
		end
		for Frame, Home in pairs(HomePositions) do
			if Frame.Parent then
				Snap(Frame, OffscreenTarget(Frame, Home))
			end
		end
	end)
end

-- Should the HUD be out of the way RIGHT NOW? Every caller asks this one question rather than passing
-- its own idea of the answer around, so a menu event and a resize event cannot disagree.
local function ShouldPush()
	if Settings().Enabled == false then
		return false
	end
	if (Settings().Profiles or {})[LayoutController.GetProfile()] ~= true then
		return false
	end

	return MenuState.IsAnyOpen()
end

-- MenuState has already coalesced the burst of Visible changes a menu switch produces, so the menu path
-- only ever reaches this once per real transition.
--
-- ViewportChanged says the screen moved under us: the state may be unchanged and the pixel offsets
-- still stale, which is the one case that needs a re-aim rather than a transition.
local function Sync(ViewportChanged)
	local Wanted = ShouldPush()

	if Wanted ~= IsPushed then
		IsPushed = Wanted
		if Wanted then
			Push()
		else
			Restore()
		end
		return
	end

	if Wanted and ViewportChanged then
		Repush()
	end
end

function HudPushController.Start()
	if IsStarted then
		return
	end
	if Settings().Enabled == false then
		return
	end

	IsStarted = true

	MenuState.Start()
	-- The signal's own argument is ignored on purpose: ShouldPush asks MenuState directly, so there is
	-- one answer rather than one per caller.
	MenuState.Changed:Connect(function()
		Sync(false)
	end)
	Sync(false)

	-- A window being dragged fires this on more or less every frame, so it is coalesced the same way
	-- LayoutController coalesces its pixel pass.
	local ResyncQueued = false

	local function QueueResync()
		if ResyncQueued then
			return
		end

		ResyncQueued = true
		task.delay(0.1, function()
			ResyncQueued = false
			Sync(true)
		end)
	end

	-- THE PROFILE FLIP. Crossing a DisplaySize breakpoint is what turns this controller on and off on a
	-- desktop, and it is the half that stranded the rails: without this, nothing noticed that pushing had
	-- stopped being appropriate until the next menu opened.
	GuiService:GetPropertyChangedSignal("ViewportDisplaySize"):Connect(QueueResync)

	-- AND PLAIN RESIZES, which usually cross no breakpoint at all. The profile is unchanged, the push
	-- state is unchanged, and every pixel offset is now measured against the wrong screen.
	local CameraConnection = nil

	local function BindCamera()
		if CameraConnection then
			CameraConnection:Disconnect()
			CameraConnection = nil
		end

		local Camera = workspace.CurrentCamera
		if Camera then
			CameraConnection = Camera:GetPropertyChangedSignal("ViewportSize"):Connect(QueueResync)
		end
	end

	BindCamera()
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(BindCamera)

	-- A respawn rebuilds RivetUI from scratch, which discards the pushed positions and orphans every
	-- entry here. Cleared so the next push captures the fresh frames rather than tweening instances
	-- that are no longer parented to anything.
	--
	-- ActiveTweens GOES TOO, AND IT IS A LEAK IF IT DOES NOT [v3.9.143]. HomePositions was cleared here
	-- from the start; ActiveTweens was added alongside it in v3.9.129 and was not. Both are STRONG tables
	-- keyed by Frame, so every respawn left up to eleven destroyed RivetUI frames pinned in memory by a
	-- table nothing would ever look at again - the entries are only removed by a tween's own Completed,
	-- which never arrives for a frame that was destroyed mid-tween.
	--
	-- Cancelled rather than dropped, so a tween still running against a destroyed frame stops rather than
	-- being left to finish against nothing.
	LocalPlayer.CharacterAdded:Connect(function()
		for Frame in pairs(ActiveTweens) do
			StopTween(Frame)
		end
		table.clear(ActiveTweens)

		table.clear(HomePositions)
		IsPushed = false
		Sync(false)
	end)
end

return HudPushController
