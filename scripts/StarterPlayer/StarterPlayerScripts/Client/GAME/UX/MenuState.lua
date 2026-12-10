-- MenuState.luau
-- One answer to "is a menu open, and which one", for everything that needs to react to menus.
--
-- API:
--   MenuState.Start()
--   MenuState.IsAnyOpen() -> boolean
--   MenuState.GetOpenMenu() -> GuiObject?   -- the most recently opened one still on screen
--   MenuState.Changed:Connect(function(IsOpen, MenuFrame) end)
--
-- WHY THIS IS NOT MenuController. The obvious source is MenuController.CurrentUI, and it is wrong
-- here: this game's menus live in GameUI and their own controllers write Visible directly -
-- AchievementMenuController does `Menu.Visible = not Menu.Visible` - so MenuController.OpenUI is
-- never called and CurrentUI stays nil the entire time a menu is on screen. RivetUI.Menus holds only
-- the four inert RIVET examples.
--
-- So Visible is watched instead, which is also what MenuExclusivity does, for the reason it
-- documents: a rule every controller has to remember is a rule that gets forgotten. The menu list
-- comes from MenuExclusivity.GetMenuNames() rather than a second copy here.
--
-- CHANGES ARE DEFERRED AND COALESCED. MenuExclusivity closes every rival the instant one opens, so
-- switching menus flips several Visible properties in a single frame - the new one true, the old
-- ones false. Firing per property would report closed-then-open and make every listener flinch;
-- deferring and then asking what is CURRENTLY open collapses that burst into one event, or none.

local Players = game:GetService("Players")

local Signal = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("Core"):WaitForChild("Signal"))
local MenuExclusivity = require(script.Parent:WaitForChild("MenuExclusivity"))

local LocalPlayer = Players.LocalPlayer

local MenuState = {
	Changed = Signal.New(),
}

local IsStarted = false
local IsOpen = false
local OpenMenu = nil

-- A set rather than a count: a frame can report Visible more than once and a counter would drift.
local OpenMenus = {}
local LastOpened = nil
local Bound = {}
local SyncQueued = false

function MenuState.IsAnyOpen()
	return IsOpen
end

function MenuState.GetOpenMenu()
	return OpenMenu
end

local function ResolveOpenMenu()
	-- The most recently opened one that is still up, so a family like Garden + SeedPicker reports the
	-- picker sitting on top rather than whichever the table happens to iterate first.
	if LastOpened and OpenMenus[LastOpened] then
		return LastOpened
	end

	for Frame in pairs(OpenMenus) do
		return Frame
	end

	return nil
end

local function QueueSync()
	if SyncQueued then
		return
	end

	SyncQueued = true
	task.defer(function()
		SyncQueued = false

		local WantOpen = next(OpenMenus) ~= nil
		local Menu = ResolveOpenMenu()

		-- Fires when the MENU changes as well as when open/closed does, so a listener that cares which
		-- frame is up - the gamepad cursor does - follows a switch between two menus.
		if WantOpen == IsOpen and Menu == OpenMenu then
			return
		end

		IsOpen = WantOpen
		OpenMenu = Menu
		MenuState.Changed:Fire(IsOpen, OpenMenu)
	end)
end

local function Watch(Frame)
	if Bound[Frame] or not Frame:IsA("GuiObject") then
		return
	end
	Bound[Frame] = true

	Frame:GetPropertyChangedSignal("Visible"):Connect(function()
		if Frame.Visible then
			OpenMenus[Frame] = true
			LastOpened = Frame
		else
			OpenMenus[Frame] = nil
		end
		QueueSync()
	end)

	Frame.Destroying:Connect(function()
		Bound[Frame] = nil
		OpenMenus[Frame] = nil
		if LastOpened == Frame then
			LastOpened = nil
		end
		QueueSync()
	end)

	if Frame.Visible then
		OpenMenus[Frame] = true
		LastOpened = Frame
		QueueSync()
	end
end

function MenuState.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		if not GameUI then
			return
		end

		local Names = MenuExclusivity.GetMenuNames()

		-- Waited for individually, in their own threads, for the same reason MenuExclusivity does it:
		-- GameUI replicates before its children, so a single non-yielding sweep silently misses
		-- whichever menus have not landed yet, and an unwatched menu never reports itself open.
		for _, Name in ipairs(Names) do
			task.spawn(function()
				local Frame = GameUI:WaitForChild(Name, 20)
				if Frame then
					Watch(Frame)
				end
			end)
		end

		GameUI.ChildAdded:Connect(function(Child)
			for _, Name in ipairs(Names) do
				if Child.Name == Name then
					Watch(Child)
					return
				end
			end
		end)
	end)
end

return MenuState
