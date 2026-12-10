-- PlatformUiScaler.lua
-- Adjusts the authored UI for the platform it is actually being viewed on. Console only, today.
--
-- API:
--   local PlatformUiScaler = require(Client.RIVET.UX.PlatformUiScaler)
--   PlatformUiScaler.Start()
--   PlatformUiScaler.Apply()          -- re-run by hand, e.g. after adding a frame at runtime
--   PlatformUiScaler.IsConsole() -> boolean
--
-- NOTES:
--   The UI is authored in viewport scale, so it already fits any resolution. What it cannot express
--   is TV viewing distance, which needs a size bump, and TV overscan, which needs edge-anchored
--   frames pulled away from the screen edge. Both live in Shared.CONFIG.Core.PlatformUiConfig.
--
--   Every adjustment is REVERSIBLE and computed from a snapshot taken at Start, never from the
--   frame's current values. A player who plugs in a controller mid-session flips to "Console" and
--   back, and re-deriving from current values would compound the scale on every flip.
--
--   The snapshot is taken BEFORE any menu opens for the same reason: MenuController parks a closed
--   menu one screen height off the bottom, so a later snapshot would record that as the frame's
--   home position.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local PlatformUiConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("PlatformUiConfig"))
local InputService = require(script.Parent.Parent:WaitForChild("Input"):WaitForChild("InputService"))

local LocalPlayer = Players.LocalPlayer

local PlatformUiScaler = {}

local IsStarted = false

-- [GuiObject] = { Scale = UIScale, BaseScale = number, BasePosition = UDim2 }
local Tracked = {}

function PlatformUiScaler.IsConsole()
	return InputService.Platform == "Console"
end

local function IsTargetGui(Gui)
	if not Gui:IsA("ScreenGui") then
		return false
	end

	for _, Name in ipairs(PlatformUiConfig.TargetScreenGuis) do
		if Gui.Name == Name then
			return true
		end
	end

	return false
end

-- Clamps a position's SCALE components into the safe band, leaving offsets alone.
--
-- A base position of scale (0, 0) means the frame is placed in RAW PIXELS at runtime rather than
-- anchored anywhere, and is returned untouched. The cursor-following hints are authored that way:
-- clamping their scale to the inset shunted them a twenty-fifth of the screen away from the thing
-- they were pointing at, which is worse than any overscan it would have saved them from. A frame
-- genuinely pinned to an edge carries a real scale, like the power timers at (0.012, 0.982).
local function InsetPosition(Position)
	if Position.X.Scale == 0 and Position.Y.Scale == 0 then
		return Position
	end

	local Inset = PlatformUiConfig.SafeInset
	local X = math.clamp(Position.X.Scale, Inset, 1 - Inset)
	local Y = math.clamp(Position.Y.Scale, Inset, 1 - Inset)

	return UDim2.new(X, Position.X.Offset, Y, Position.Y.Offset)
end

local function Track(Frame)
	if Tracked[Frame] or not Frame:IsA("GuiObject") then
		return
	end

	-- Reuses the authored UIScale where one exists rather than adding a second: Roblox applies only
	-- one UIScale per GuiObject, so a second would silently win or lose depending on order.
	local Scale = Frame:FindFirstChildOfClass("UIScale")
	if not Scale then
		Scale = Instance.new("UIScale")
		Scale.Name = "PlatformScale"
		Scale.Parent = Frame
	end

	Tracked[Frame] = {
		Scale = Scale,
		BaseScale = Scale.Scale,
		BasePosition = Frame.Position,
	}

	Frame.Destroying:Connect(function()
		Tracked[Frame] = nil
	end)
end

local function ApplyToFrame(Frame, Entry, Console)
	local TargetScale = Console and (Entry.BaseScale * PlatformUiConfig.ConsoleScale) or Entry.BaseScale
	if Entry.Scale.Parent and Entry.Scale.Scale ~= TargetScale then
		Entry.Scale.Scale = TargetScale
	end

	local Inset = InsetPosition(Entry.BasePosition)
	if Inset == Entry.BasePosition then
		-- Already inside the safe band, so its position is never written at all. That is what keeps
		-- MenuController the sole owner of every centred menu's position - it parks closed menus off
		-- the bottom of the screen, and a write from here would drag them back into view.
		return
	end

	local TargetPosition = Console and Inset or Entry.BasePosition
	if Frame.Position ~= TargetPosition then
		Frame.Position = TargetPosition
	end
end

function PlatformUiScaler.Apply()
	if PlatformUiConfig.Enabled == false then
		return
	end

	local Console = PlatformUiScaler.IsConsole()
	for Frame, Entry in pairs(Tracked) do
		if Frame.Parent then
			ApplyToFrame(Frame, Entry, Console)
		end
	end
end

function PlatformUiScaler.Start()
	if IsStarted then
		return
	end
	if PlatformUiConfig.Enabled == false then
		return
	end

	IsStarted = true
	InputService.Start()

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

	local function WatchGui(Gui)
		if not IsTargetGui(Gui) then
			return
		end

		for _, Child in ipairs(Gui:GetChildren()) do
			Track(Child)
		end

		Gui.ChildAdded:Connect(function(Child)
			Track(Child)
			PlatformUiScaler.Apply()
		end)
	end

	for _, Gui in ipairs(PlayerGui:GetChildren()) do
		WatchGui(Gui)
	end

	PlayerGui.ChildAdded:Connect(function(Gui)
		WatchGui(Gui)
		PlatformUiScaler.Apply()
	end)

	InputService.PlatformChanged:Connect(function()
		PlatformUiScaler.Apply()
	end)

	PlatformUiScaler.Apply()
end

return PlatformUiScaler
