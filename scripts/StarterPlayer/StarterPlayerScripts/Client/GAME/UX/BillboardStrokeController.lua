-- BillboardStrokeController.luau
-- Keeps a UIStroke inside a world BillboardGui the same THICKNESS RELATIVE TO THE BILLBOARD at any
-- distance.
--
-- THE PROBLEM, MEASURED
--   A BillboardGui whose Size is in studs renders at exactly
--       Size.Y.Scale * ViewportSize.Y / (2 * distance * tan(FOV / 2))
--   pixels tall. That was checked against a live buy prompt at 10 / 20 / 40 / 80 studs and matched to
--   the pixel (169.2 / 84.6 / 42.3 / 21.2 predicted, 169 / 85 / 42 / 21 measured). So the billboard's
--   size is exactly proportional to 1 / distance.
--
--   UIStroke.Thickness is in real pixels and does not follow. The buy prompt's 4.5px outline is 2.7%
--   of its height at 10 studs and 10.7% at 40 - the same card, drawn with a border four times heavier,
--   and at that point the outline is most of what you can see.
--
-- THE CORRECTION
--   Thickness = Authored * (ReferenceStuds / Distance) * (ViewportSize.Y / PixelReferenceHeight)
--
--   The distance term is the fix; the viewport term is the same phone correction LayoutController
--   applies to menu strokes, because a smaller screen shrinks the billboard too. Both are CLAMPED AT
--   1, so this can only ever thin a stroke - walking up to a prompt must not give it a fatter border
--   than was drawn - and floored at LayoutConfig.MinStrokeThickness, because below about a pixel a
--   border reads as missing rather than as thin.
--
--   Distance, not AbsoluteSize. A BillboardGui's AbsoluteSize is unreliable to read: it reports 0,0
--   while the billboard is not being drawn, and it lags behind the camera - a live sweep found
--   72px at 24 studs and 189px at 33 studs on identical prefabs. The formula above needs none of it.
--
-- WHAT IS LEFT ALONE
--   A billboard sized in OFFSET (Size.Y.Scale == 0) holds the same pixel size at every distance, so
--   its strokes are already right. RIVET's Prompt and RemovalPrompt are both authored that way. The
--   Size.Y.Scale > 0 test is the entire rule - there is no list of billboards to maintain.
--
-- OWNERSHIP
--   This module owns Thickness on every stroke it registers, and LayoutController's pixel-correction
--   pass skips them for exactly that reason. Two modules multiplying the same authored value is how
--   the wallet rows ended up fighting in 3.6.18.
--
--   The authored thickness is captured the FIRST time a stroke is seen and every write is computed
--   from that captured value, never from the live one - otherwise each pass would multiply the last
--   and walk every stroke to zero within seconds.
--
-- COVERAGE
--   Registration is by STROKE rather than by billboard, found through DescendantAdded on Workspace and
--   on PlayerGui. That covers content created long after startup - worker rigs, material pops, buy
--   prompts, the panels on processing machines - without re-walking anything, and it does not care
--   whether the stroke arrives before or after the billboard it lives in.
--
-- TWO PASSES, AND WHY  (v3.9.9)
--   This used to do the whole job on one 8Hz timer, on the reasoning that "a stroke landing one frame
--   late is invisible". That is true of a STILL camera and false of a moving one: thickness is a
--   function of distance, so a camera that is moving smoothly gets a stroke that steps eight times a
--   second. Marc reported it as the plot text strokes flickering when the camera moves, and it
--   measured as 37 discrete thickness changes in 5 seconds with a largest single step of 2.5px - on a
--   stroke only a few pixels thick, which is a very visible pop.
--
--   So the work is split by what actually changes at what rate:
--     RESOLVE, on the old 8Hz timer - prune dead strokes and re-read each billboard's ANCHOR POSITION
--       and reach. These change rarely, and the reads behind them (Adornee/Parent, IsA, GetPivot) are
--       what made a pass expensive.
--     APPLY, EVERY FRAME - distance and thickness from the cached position. Pure arithmetic.
--
--   Caching the position is what pays for the per-frame pass rather than costing anything: measured
--   over 886 tracked strokes, a pass went from 0.668ms to 0.063ms, so running it EVERY FRAME at 60fps
--   costs less per second than the old 8Hz pass did. A billboard that moves is up to one Resolve
--   stale, which for the width of an outline is nothing.
--
--   The 0.01px write threshold is doing more work than it looks like here. It is what keeps the write
--   count sane at frame rate: a distant stroke's thickness drifts slowly, crosses the threshold once
--   every several frames and writes a step too small to see, while a stroke you are walking up to
--   crosses it every frame and moves smoothly. The writes land where they are visible on their own.
--
-- ACTIVE SET  (v3.9.472) [Marc: "find a way to get the client fps to 90fps+"]
--   The per-frame pass above outgrew its numbers: a profile on the test island measured this module at
--   2.81 s of CPU in 20 s - about 140 ms every second, the single largest client cost. It tracked 2347
--   strokes in 791 billboards, and 768 of those billboards were the BUY PADS cloned around every owned tile
--   (4 per tile), DISABLED, ninety-seven percent of the work spent on outlines nobody could see. Only 125
--   billboards were even in reach of the camera.
--
--   So the work is now grouped by BILLBOARD and only an ACTIVE set is touched each frame:
--     ENABLED is followed by GetPropertyChangedSignal, one connection per billboard - no per-frame read,
--       and a billboard switched on joins the active set on the very next frame (the lag that made the
--       old Enabled gate a bad trade is gone).
--     SWEEP, every 0.5 s - prune destroyed billboards, re-read every anchor position and reach.
--     ACTIVE = enabled and within reach + ActiveMargin of the camera, rebuilt from cached values (no
--       instance reads) after every sweep and whenever something registers, drops or toggles.
--     REFRESH, on the old 8Hz interval - re-read positions only for ACTIVE billboards (the moving ones -
--       workers, boats - stay smooth) and prune their dead strokes.
--     APPLY, every frame - only the active billboards; skipped outright while the camera has not moved;
--       the last written thickness is cached, so the old per-stroke Stroke.Thickness READ is gone too.

-- API:
--   BillboardStrokeController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local LayoutConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("LayoutConfig"))

local BillboardStrokeController = {}

local IsStarted = false

-- How often every billboard is re-read, and how far past its reach one is still kept active, so a camera
-- moving fast between sweeps (a boat) never reaches a billboard the active set has not picked up yet.
local SWEEP_SECONDS = 0.5
local ACTIVE_MARGIN = 80

-- [BillboardGui] = { Billboard, Strokes = { [UIStroke] = authored thickness }, Last = { [UIStroke] = written },
--                    Enabled, Position, Reach, Connection }
local Groups = {}
-- The groups worth touching this frame; rebuilt from cached values only.
local Active = {}
local ActiveDirty = true
-- Set when something changed that the camera check would otherwise skip over.
local ForceApply = true
local LastEye = nil
local LastViewportScale = nil

local function Settings()
	return LayoutConfig.Billboards or {}
end

-- Only a STUD-sized billboard shrinks with distance. One sized in offset is already correct at every
-- range, and thinning its stroke would be a regression rather than a fix.
local function IsStudSized(Billboard)
	return Billboard.Size.Y.Scale > 0 or Billboard.Size.X.Scale > 0
end

-- Where the billboard actually is. Adornee wins when it is set, because that is what Roblox draws
-- against; otherwise the parent. Attachments and Models are both used as anchors here, so neither can
-- be assumed to be a BasePart.
local function AnchorPosition(Billboard)
	local Anchor = Billboard.Adornee or Billboard.Parent
	if not Anchor then
		return nil
	end

	if Anchor:IsA("BasePart") then
		return Anchor.Position
	elseif Anchor:IsA("Attachment") then
		return Anchor.WorldPosition
	elseif Anchor:IsA("Model") then
		local Ok, Pivot = pcall(Anchor.GetPivot, Anchor)
		return Ok and Pivot.Position or nil
	end

	return nil
end

-- The instance reads for one billboard: where it is and how far it is drawn.
local function Refresh(Group)
	local Billboard = Group.Billboard
	Group.Position = AnchorPosition(Billboard)
	Group.Reach = math.min(Billboard.MaxDistance, tonumber(Settings().MaxTrackedStuds) or 120)
end

local function Drop(Billboard, Group)
	Groups[Billboard] = nil
	if Group.Connection then
		Group.Connection:Disconnect()
	end
	ActiveDirty = true
end

local function Register(Stroke)
	-- NATIVE SCALING WINS (v3.9.267). A stroke authored with StrokeSizingMode.ScaledSize already keeps
	-- its thickness relative to its own element (border) or its rendered font size (text) at every
	-- distance and screen size - the engine does what this module approximates. Writing a pixel value
	-- into its Thickness would be read as a FRACTION and blow it up. The processor, bee hive, group chest
	-- and follow chest panels are authored that way; each stroke keeps its old pixel value in the
	-- FixedThickness attribute.
	if Stroke.StrokeSizingMode == Enum.StrokeSizingMode.ScaledSize then
		return
	end

	local Billboard = Stroke:FindFirstAncestorWhichIsA("BillboardGui")
	if not Billboard or not IsStudSized(Billboard) then
		return
	end

	local Group = Groups[Billboard]
	if not Group then
		Group = { Billboard = Billboard, Strokes = {}, Last = {}, Enabled = Billboard.Enabled }
		Group.Connection = Billboard:GetPropertyChangedSignal("Enabled"):Connect(function()
			Group.Enabled = Billboard.Enabled
			ActiveDirty = true
		end)
		Groups[Billboard] = Group
		Refresh(Group)
	end

	-- The authored thickness is captured the FIRST time a stroke is seen; see the header.
	if Group.Strokes[Stroke] == nil then
		Group.Strokes[Stroke] = Stroke.Thickness
		Group.Last[Stroke] = Stroke.Thickness
		ActiveDirty = true
	end
end

local function RegisterDescendant(Descendant)
	if Descendant:IsA("UIStroke") then
		Register(Descendant)
	end
end

local function ScanUnder(Root)
	for _, Descendant in ipairs(Root:GetDescendants()) do
		RegisterDescendant(Descendant)
	end
end

-- EVERY billboard: prune the destroyed, re-read position and reach.
local function Sweep()
	for Billboard, Group in pairs(Groups) do
		if Billboard.Parent == nil then
			Drop(Billboard, Group)
		else
			Refresh(Group)
		end
	end
	ActiveDirty = true
end

-- ACTIVE billboards only: fresh positions for the moving ones, and their dead strokes pruned.
local function RefreshActive()
	for _, Group in ipairs(Active) do
		local Billboard = Group.Billboard
		if Billboard.Parent == nil then
			Drop(Billboard, Group)
		else
			Refresh(Group)
			for Stroke in pairs(Group.Strokes) do
				if Stroke.Parent == nil then
					Group.Strokes[Stroke] = nil
					Group.Last[Stroke] = nil
				end
			end
		end
	end
	ForceApply = true
end

local function RebuildActive(Eye)
	table.clear(Active)
	for _, Group in pairs(Groups) do
		local Position = Group.Position
		if Group.Enabled and Position and (Eye - Position).Magnitude <= Group.Reach + ACTIVE_MARGIN then
			table.insert(Active, Group)
		end
	end
	ActiveDirty = false
	ForceApply = true
end

-- THE FAST PASS, run every frame - active billboards only, arithmetic plus the writes that matter.
local function Apply()
	local Camera = workspace.CurrentCamera
	if not Camera then
		return
	end

	local Reference = tonumber(Settings().StrokeReferenceStuds) or 15
	local MinThickness = tonumber(LayoutConfig.MinStrokeThickness) or 1

	-- Renamed from StrokeReferenceHeight in v3.8.70 - it governs corners and padding now, not just
	-- strokes - and corrected from 800 to the 1080 this UI is actually authored against.
	local ReferenceHeight = tonumber(LayoutConfig.PixelReferenceHeight) or 1080

	-- Matches LayoutController.PixelScale: scales UP as well as down, capped, so a billboard prompt
	-- on a 1440p screen is not left with the hairline it had at the old clamp of 1.
	local MaxScale = tonumber(LayoutConfig.MaxPixelScale) or 1.5

	local Eye = Camera.CFrame.Position
	local ViewportScale = ReferenceHeight > 0
		and math.min(Camera.ViewportSize.Y / ReferenceHeight, MaxScale)
		or 1

	if ActiveDirty then
		RebuildActive(Eye)
	end

	-- A camera that has not moved changes no distance, so there is nothing to recompute.
	if not ForceApply and LastEye and (Eye - LastEye).Magnitude < 0.01 and ViewportScale == LastViewportScale then
		return
	end
	LastEye, LastViewportScale, ForceApply = Eye, ViewportScale, false

	for _, Group in ipairs(Active) do
		local Position = Group.Position
		if Position then
			local Distance = (Eye - Position).Magnitude
			if Distance <= Group.Reach then
				-- max() on the distance only guards a divide by zero when the camera is inside the
				-- anchor part; the clamp is what caps the result at the authored value.
				local Scale = math.clamp(Reference / math.max(Distance, 0.1), 0, 1) * ViewportScale
				local Last = Group.Last
				for Stroke, Base in pairs(Group.Strokes) do
					local Wanted = math.max(Base * Scale, MinThickness)
					-- Written only when it actually moved - a property write that changes nothing still
					-- costs a re-render of the GUI it belongs to.
					if math.abs(Last[Stroke] - Wanted) > 0.01 then
						Stroke.Thickness = Wanted
						Last[Stroke] = Wanted
					end
				end
			end
		end
	end
end

function BillboardStrokeController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if Settings().Enabled == false then
		return
	end

	task.spawn(function()
		local Player = Players.LocalPlayer
		local PlayerGui = Player:WaitForChild("PlayerGui")

		ScanUnder(workspace)
		ScanUnder(PlayerGui)

		workspace.DescendantAdded:Connect(RegisterDescendant)

		-- PlayerGui as well as Workspace: RivetUI has ResetOnSpawn = true, so its billboards are
		-- destroyed and re-cloned on every death and the old registrations go stale. They drop
		-- themselves in the sweep and the fresh ones arrive through here.
		PlayerGui.DescendantAdded:Connect(RegisterDescendant)

		local Interval = tonumber(Settings().UpdateInterval) or 0.12
		local SinceRefresh = 0
		local SinceSweep = 0

		-- Heartbeat rather than RenderStepped: this is not in the render path's critical section, and
		-- the camera has already been moved for this frame by the time Heartbeat runs, so reading it
		-- here is reading where the stroke is about to be drawn.
		RunService.Heartbeat:Connect(function(DeltaTime)
			SinceSweep += DeltaTime
			SinceRefresh += DeltaTime
			if SinceSweep >= SWEEP_SECONDS then
				SinceSweep = 0
				Sweep()
			end
			if SinceRefresh >= Interval then
				SinceRefresh = 0
				RefreshActive()
			end

			Apply()
		end)

		Sweep()
		Apply()
	end)
end

return BillboardStrokeController
