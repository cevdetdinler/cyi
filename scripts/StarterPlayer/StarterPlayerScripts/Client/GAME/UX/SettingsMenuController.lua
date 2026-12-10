-- SettingsMenuController.luau
-- The settings button on the left bar and the three-tab panel it opens: Settings, Update Log, Redeem.
--
-- Ported from Timber 2's SettingHandlerClient (extracted to C:\Users\madin\timber2-settings-port\).
-- The shape is Timber 2's; the defects listed in that folder's README are not.
--
-- THE ROW'S NAME IS THE SETTING NAME, and its SHAPE decides its control. There is no registration
-- list in here at all: this walks the Hold and asks three questions of each Frame -
--
--   a child called "Bar"      -> a slider,  stores a number 0-1
--   a child called "Button"   -> a toggle,  stores a boolean
--   a child called "Button1"  -> an N-way,  stores the digits after "Button"
--
-- - so adding a setting is a validator in PlayerSettings.ValidSettings, a default in
-- PlayerDataTemplate.Settings, and a correctly-named Frame here. Nothing to register.
--
-- FIRST MATCH WINS, so a toggle must not also own a child called "Bar". A row that matches nothing
-- is skipped in silence, which is the one sharp edge in the design.
--
-- THIS MODULE DOES NOT APPLY ANYTHING. It writes the setting and draws the control;
-- SettingsApplyController turns volume into volume, and the other four settings are read at their
-- point of use. Timber 2 mixed the two, and that is why joining its game fired four notifications:
-- its load pass called the same functions the click handlers used, and those both applied the value
-- AND raised a toast. There are no toasts here at all - the slider moves, the button flips, the
-- volume changes. The player can see and hear every one of these settings take effect.
--
-- THE SERVER IS AUTHORITY AND THE UI IS OPTIMISTIC. A click writes the control immediately and fires
-- the remote; when the profile replicates back, Sync redraws every row from the SAVED value. So a
-- setting the server refuses snaps back on its own, with no special handling here.
--
-- API:
--   SettingsMenuController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Communication = ReplicatedStorage:WaitForChild("Communication")

local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
-- For the auto-open only, and it asks one question: is anything else already on screen. Safe to
-- require from here - MenuState reaches for MenuExclusivity and Signal and nothing in this folder.
local MenuState = require(script.Parent:WaitForChild("MenuState"))
local MenuButtonize = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuButtonize"))
local InputService = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Input"):WaitForChild("InputService"))
local Notify = require(script.Parent:WaitForChild("Notify"))

local PlayerSettings = require(Shared:WaitForChild("RIVET"):WaitForChild("Player"):WaitForChild("PlayerSettings"))
local PlayerDataProxy = require(Shared:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataProxy"))
local UpdateLogConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("UpdateLogConfig"))
local CodesConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("CodesConfig"))
-- For the redeem loot banner's firework sound. Required at module scope rather than reached for inside
-- the handler because pcall(UiSfx.Play, ...) INDEXES UiSfx before pcall is ever called - a nil global
-- there throws straight through the pcall instead of being caught by it.
local UiSfx = require(Shared:WaitForChild("UiSfx"))
-- Read for three things the auto-open needs and should not keep its own copy of: which data key holds
-- the tutorial's progress, how long to wait for it, and what the loading curtain is called.
local TutorialConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("TutorialConfig"))

local SettingsMenuController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

-- How many list rows should fill the update-log scroller, and how tall a row is authored.
--
-- IN PIXELS, because the canvas is AutomaticSize and a SCALE height inside one is measured against a
-- height it is helping to decide. That circularity is what pinned the rewards track in GAME v3.9.16
-- and the shop rows in v3.9.14. The pixels are then scaled to the screen by a UIScale - see FitScroll.
local ListRowHeight = 44
local ListRowsVisible = 6
-- No real ceiling (v3.9.557) - see ContentScaleRange.
local ListScaleRange = NumberRange.new(0.45, 4)

-- The height the update-log detail pane was authored to read well at.
local ContentReferenceHeight = 260
-- THE CEILINGS WERE 1.3 AND 1.25 until v3.9.557, and they are what stopped the update log scaling on a big
-- screen [Marc: "does the setting UI scale properly btw the contents mainly"]. Both fits reach their old
-- ceiling on a window about 1110px tall, so on Alex's 1440p monitor the log drew at 76% of the size its
-- panel called for while the panel kept growing around it, and at 4K it would be half. The fit is already
-- the smaller of the two axes, so it can never outgrow its box; 4 only guards a bad measurement (4K needs
-- about 2.5). The floors stay: below them the text is too small to read, and the list scrolls instead.
local ContentScaleRange = NumberRange.new(0.55, 4)

-- AND THE WIDTHS THEY WERE AUTHORED AGAINST (v3.9.151), which is the half this was missing.
--
-- FitScroll used to divide by HEIGHT alone. That is only correct while the panel keeps one shape, and
-- it does not: LayoutConfig.Menus.Settings.Phone swaps the aspect from 1.8 to 1.3, so on a phone the
-- scroller loses far more WIDTH than height. A height-only fit therefore left the content at the same
-- scale in a much narrower box, and the detail pane's authored 180px icon went from taking 35% of the
-- width on desktop to about 46% on a phone, squeezing the title and date column into what was left.
--
-- MEASURED FROM THE DESKTOP THAT ALREADY READS CORRECTLY rather than picked: the content scroller is
-- 640px wide there at scale 1.25, so the content is authored for 640 / 1.25 = 512px. The list is 260px
-- at 1.30, so 200px. Deriving them this way is what makes the change a NO-OP on desktop - the width
-- term lands exactly on the scale the height term was already clamping to.
local ContentReferenceWidth = 512
local ListReferenceWidth = 200

local Menu = nil
local Inner = nil
local Hold = nil
local Tabs = {}
local Rows = {}
local CurrentSlider = nil
local LastStep = -1
local IsSyncing = false

local UpdateRemote = nil
local RedeemRemote = nil
local MarkSeenRemote = nil

-- Named "Badge" because that is what every other unread dot in this game is called - the rewards
-- button on the right bar, the achievements button on the bottom bar, and the two tabs inside the
-- rewards menu. Both of these are CLONES of those, so they match by construction rather than by eye.
local TabBadge = nil
local HudBadge = nil
local HudIcon = nil
local VisibleWatched = false

-- Matched to the other five bar buttons. Buttonize's DEFAULTS include rotating the icon on hover,
-- which reads as a heavy tilt on a large square button - turned off through its own option rather
-- than by resetting the rotation afterwards, which would fight the tween.
local HoverScale = 1.08
local BarButtonOptions = { IconRotation = false }

-- The bar icon swaps to an open cog while the menu is up, so the button shows the state rather than
-- the player having to look at the screen to know. Same pattern as the other four bar buttons.
local ClosedIcon = "rbxassetid://85247271950216"
local OpenIcon = "rbxassetid://80205781476008"

local function ApplyHudIcon()
	if HudIcon then
		HudIcon.Image = Menu.Visible and OpenIcon or ClosedIcon
	end
end

-- Which panel each tab button shows. Button2 is absent: Timber 2 had a Stats tab there and this game
-- does not, so the gap in the numbering is deliberate and matches the authored ButtonHold.
local TabPanels = {
	Button1 = "SettingsFrame",
	Button3 = "UpdateLogs",
	Button4 = "RedeemFrame",
}

local Messages = CodesConfig.Messages or {}

local function Entries()
	return UpdateLogConfig.Entries or {}
end

-- "3 Days", "1 Hour", "12 Seconds" - the largest unit that is not zero.
--
-- Timber 2's version had `Days = Days - Weeks*24` where it meant *7. It never showed, because the
-- Weeks branch returns before the broken value is read and the line subtracts nothing when Weeks is
-- zero - but it is written correctly here rather than carried across.
local function Relative(Seconds)
	Seconds = math.max(0, math.floor(tonumber(Seconds) or 0))

	local Minutes = Seconds // 60
	Seconds = Seconds % 60
	local Hours = Minutes // 60
	Minutes = Minutes % 60
	local Days = Hours // 24
	Hours = Hours % 24
	local Weeks = Days // 7
	Days = Days % 7

	if Weeks > 0 then
		return Weeks, Weeks == 1 and "Week" or "Weeks"
	elseif Days > 0 then
		return Days, Days == 1 and "Day" or "Days"
	elseif Hours > 0 then
		return Hours, Hours == 1 and "Hour" or "Hours"
	elseif Minutes > 0 then
		return Minutes, Minutes == 1 and "Minute" or "Minutes"
	end

	return Seconds, Seconds == 1 and "Second" or "Seconds"
end

-- Server-synced epoch, the same one the starter-pack timer reads. os.time() is the fallback rather
-- than the source: a client clock can be days out, and this is only a cosmetic label.
local function Now()
	local Attribute = workspace:GetAttribute("Time")
	if type(Attribute) == "number" and Attribute > 0 then
		return Attribute
	end

	return os.time()
end

-- Scales an authored-in-pixels scroll canvas to the screen it is actually on.
--
-- ONE UIScale ON THE CANVAS, not a resize of every child: it takes row heights, text sizes, list
-- padding and gutters together, in one number. The Hold's WIDTH is then set to 1/Scale so the
-- rendered width still spans the frame - the scale would otherwise shrink it too.
--
-- FITTED ON BOTH AXES, SMALLER WINS (v3.9.151). Whichever axis runs out first is the one that decides,
-- which is the only version of this that survives the panel changing shape between profiles. See the
-- note on the reference widths above for why height alone was wrong and why this is a no-op on desktop.
local function FitScroll(ScrollFrame, ReferenceWidth, ReferenceHeight, Range)
	local HoldFrame = ScrollFrame:FindFirstChild("Hold")
	local ScaleObject = HoldFrame and HoldFrame:FindFirstChild("RowScale")
	if not ScaleObject or not ScaleObject:IsA("UIScale") then
		return
	end

	local VisibleX = ScrollFrame.AbsoluteSize.X
	local VisibleY = ScrollFrame.AbsoluteSize.Y
	if VisibleX < 1 or VisibleY < 1 or ReferenceWidth < 1 or ReferenceHeight < 1 then
		return
	end

	local Wanted = math.clamp(
		math.min(VisibleY / ReferenceHeight, VisibleX / ReferenceWidth),
		Range.Min,
		Range.Max
	)
	ScaleObject.Scale = Wanted
	HoldFrame.Size = UDim2.new(1 / Wanted, 0, 0, 0)
end

local function ShowTab(TabName)
	for Name, PanelName in pairs(TabPanels) do
		local Panel = Inner:FindFirstChild(PanelName)
		if Panel then
			Panel.Visible = Name == TabName
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- SETTINGS ROWS
-- ---------------------------------------------------------------------------------------------

local function ClassifyRow(Row)
	if Row:FindFirstChild("Bar") then
		return "Slider"
	end
	if Row:FindFirstChild("Button") then
		return "Toggle"
	end
	if Row:FindFirstChild("Button1") then
		return "Choice"
	end

	return nil
end

local function Write(Name, Value)
	if UpdateRemote then
		UpdateRemote:FireServer(Name, Value)
	end
end

-- Redraws every control from the SAVED profile. The one place a control's resting state is decided.
local function Sync()
	IsSyncing = true

	for _, Entry in ipairs(Rows) do
		local Value = PlayerSettings.GetSetting(Entry.Name)

		if Entry.Kind == "Slider" then
			-- Not while the player is dragging this one: the profile is a frame or two behind the
			-- finger, and writing it back mid-drag makes the knob stutter against the pointer.
			if CurrentSlider ~= Entry.Bar then
				local Number = math.clamp(tonumber(Value) or 0.5, 0, 1)
				Entry.Bar.Slider.Position = UDim2.fromScale(Number, 0.5)
			end
		elseif Entry.Kind == "Toggle" then
			local On = Value == true
			MenuController.ButtonColor(Entry.Button, On and 1 or 2)
			local Label = Entry.Button:FindFirstChild("TextLabel")
			if Label then
				Label.Text = On and "On" or "Off"
			end
		elseif Entry.Kind == "Choice" then
			for Index, Button in pairs(Entry.Buttons) do
				MenuController.ButtonColor(Button, Value == Index and 1 or 2)
			end
		end
	end

	IsSyncing = false
end

-- The slider tick. One place to change the sound, and resolved once rather than per step.
--
-- The Sound itself came across with the mockup - it was parented to Timber 2's SettingHandlerClient,
-- which this module replaces - and now lives in SoundService.SFX as SliderPop, where it is in the
-- SFX SoundGroup like every other effect and follows the SFX slider.
local function PlaySliderTick()
	MenuButtonize.PlaySfx("SliderPop")
end

local function DragSlider(Bar)
	local Width = Bar.AbsoluteSize.X
	if Width < 2 then
		return
	end

	local Value = (InputService.Position.X - Bar.AbsolutePosition.X) / (Width - 1)
	Value = math.clamp(math.round(Value * 100) / 100, 0, 1)
	Bar.Slider.Position = UDim2.new(Value, 0, 0.5, 0)

	-- A tick every 10%, so a drag across the bar sounds like ten steps rather than a continuous tone.
	-- Keyed on the STEP rather than the distance moved: Timber 2 compared against the last value that
	-- ticked, which meant a slow drag back and forth across one boundary could retrigger endlessly.
	local Step = math.floor(Value * 10)
	if Step ~= LastStep then
		LastStep = Step
		PlaySliderTick()
		local Scale = Bar:FindFirstChild("UIScale")
		if Scale then
			TweenService:Create(Scale, TweenInfo.new(0.1), { Scale = 1.03 }):Play()
			task.delay(0.1, function()
				if Scale.Parent then
					TweenService:Create(Scale, TweenInfo.new(0.1), { Scale = 1 }):Play()
				end
			end)
		end
	end
end

local function ReleaseSlider(Bar)
	if not Bar or CurrentSlider ~= Bar then
		return
	end

	CurrentSlider = nil
	LastStep = -1
	Write(Bar.Parent.Name, Bar.Slider.Position.X.Scale)
end

local function BuildRows()
	for _, Row in ipairs(Hold:GetChildren()) do
		if not Row:IsA("Frame") then
			continue
		end

		local Kind = ClassifyRow(Row)
		if not Kind then
			continue
		end

		local Entry = { Name = Row.Name, Kind = Kind, Row = Row }

		if Kind == "Slider" then
			Entry.Bar = Row.Bar
			local Detect = Entry.Bar:FindFirstChild("ActualButton")
			if Detect then
				Detect.MouseButton1Down:Connect(function()
					CurrentSlider = Entry.Bar
					LastStep = -1
					-- Moved on the press as well as the drag, so a tap anywhere on the bar jumps the
					-- knob there. Without it a tap does nothing until the finger moves.
					DragSlider(Entry.Bar)
				end)
				Detect.MouseButton1Up:Connect(function()
					ReleaseSlider(Entry.Bar)
				end)
			end
		elseif Kind == "Toggle" then
			Entry.Button = Row.Button
			local Detect = Entry.Button:FindFirstChild("ActualButton")
			if Detect then
				MenuController.Buttonize(Detect, Entry.Button)
				Detect.MouseButton1Click:Connect(function()
					local Next = PlayerSettings.GetSetting(Entry.Name) ~= true
					Write(Entry.Name, Next)

					-- Drawn immediately rather than waiting for the profile to come back, so the button
					-- answers the press on the same frame. Sync corrects it if the server disagrees.
					MenuController.ButtonColor(Entry.Button, Next and 1 or 2)
					local Label = Entry.Button:FindFirstChild("TextLabel")
					if Label then
						Label.Text = Next and "On" or "Off"
					end
				end)
			end
		elseif Kind == "Choice" then
			Entry.Buttons = {}
			for _, Button in ipairs(Row:GetChildren()) do
				local Index = Button:IsA("Frame") and tonumber(string.match(Button.Name, "^Button(%d+)$"))
				local Detect = Index and Button:FindFirstChild("ActualButton")
				if Detect then
					Entry.Buttons[Index] = Button
					MenuController.Buttonize(Detect, Button)
					Detect.MouseButton1Click:Connect(function()
						Write(Entry.Name, Index)
						for OtherIndex, OtherButton in pairs(Entry.Buttons) do
							MenuController.ButtonColor(OtherButton, OtherIndex == Index and 1 or 2)
						end
					end)
				end
			end
		end

		table.insert(Rows, Entry)
	end
end

-- ---------------------------------------------------------------------------------------------
-- REDEEM
-- ---------------------------------------------------------------------------------------------

local function BuildRedeem()
	local Panel = Inner:FindFirstChild("RedeemFrame")
	local Button = Panel and Panel:FindFirstChild("Redeem")
	local Detect = Button and Button:FindFirstChild("ActualButton")
	local Label = Button and Button:FindFirstChild("TextLabel")
	local BoxHold = Panel and Panel:FindFirstChild("BoxHold")
	local TextBox = BoxHold and BoxHold:FindFirstChild("TextBox")
	if not Detect or not Label or not TextBox then
		return
	end

	MenuController.Buttonize(Detect, Button)
	MenuController.ButtonColor(Button, 1)
	MenuController.Shine(Button)

	local Idle = Messages.Idle or "Redeem!"
	Label.Text = Idle

	-- GetPropertyChangedSignal, not Changed. Changed fires for EVERY property on a TextBox, so
	-- Timber 2's version re-ran this on focus, on selection, on cursor moves.
	TextBox:GetPropertyChangedSignal("Text"):Connect(function()
		local Max = CodesConfig.MaxLength or 40
		if #TextBox.Text > Max then
			TextBox.Text = string.sub(TextBox.Text, 1, Max)
		end
	end)

	local function Say(Text)
		Label.Text = Text
		task.delay(3, function()
			-- Only if nothing has been said since, so a second attempt does not get wiped early.
			if Label.Text == Text then
				Label.Text = Idle
			end
		end)
	end

	-- THE LOOT BANNER ON A SUCCESSFUL REDEEM (v3.9.147), borrowed from RewardsController rather than
	-- rebuilt - the same call the gifts, the group chest, the follow chest and the starter pack make, so
	-- a code reads as the same kind of payout rather than a one-off.
	--
	-- REQUIRED LAZILY, exactly as FriendshipController does it, and for the same reason: this module is
	-- a UX controller that starts early, RewardsController pulls in four more modules and the banner
	-- instance, and none of that is needed until somebody actually types a code.
	--
	-- THE BANNER SITS OVER THE OPEN MENU rather than closing it. LootBanner is ZIndex 30 against the
	-- Settings panel's 3 under Sibling behaviour, so the player reads their loot without the panel they
	-- are typing in being yanked away - and the box stays open for a second code.
	local function ShowCodeLoot(Rewards)
		if type(Rewards) ~= "table" or #Rewards == 0 then
			return
		end

		pcall(function()
			local Rewards2 = require(script.Parent.Parent:WaitForChild("Progression")
				:WaitForChild("RewardsController"))

			-- The title is passed THROUGH, with no fallback of its own. CodesConfig.LootTitle is unset, so
			-- this is nil and PlayLoot keeps the authored "Loot!" - a code then looks exactly like a gift,
			-- which is what was asked for. A fallback here would quietly defeat that.
			Rewards2.ShowLoot(
				Rewards,
				CodesConfig.LootTitle,
				tonumber(CodesConfig.LootHoldSeconds) or 5
			)

			-- ShowLoot only raises the banner; the celebration is a separate call on purpose, because
			-- plenty of things show loot that should NOT set off fireworks. A code should.
			Rewards2.PlayFireworks()
		end)

		pcall(UiSfx.Play, "Fireworks")
	end

	local Busy = false
	Detect.MouseButton1Click:Connect(function()
		if Busy then
			return
		end
		Busy = true

		-- WRAPPED, and this is the whole reason. An error thrown inside the server's OnServerInvoke
		-- comes back out of InvokeServer as an error here, so in Timber 2 the line that cleared the
		-- debounce never ran and the button was dead for the rest of the session. CodeService no longer
		-- throws, but the client should not be relying on that.
		-- TWO RETURN VALUES since v3.9.147: the message, and on success the reward list for the banner.
		-- The closure returns the invoke's values unchanged, so pcall hands both straight through. Every
		-- refusal still returns a bare string and Rewards is simply nil.
		local Ok, Reply, Rewards = pcall(function()
			return RedeemRemote:InvokeServer(TextBox.Text)
		end)
		Busy = false

		if not Ok or type(Reply) ~= "string" then
			Say(Messages.Unavailable or "Try again")
			return
		end

		Say(Reply)
		if Reply == Messages.Success then
			TextBox.Text = ""
			ShowCodeLoot(Rewards)
		end
	end)
end

-- ---------------------------------------------------------------------------------------------
-- UPDATE LOG
-- ---------------------------------------------------------------------------------------------

local function RefreshBadge()
	local Last = PlayerDataProxy.Get("LastUpdatePlayed")
	local HasNew = (tonumber(Last) or 0) < #Entries()

	if TabBadge then
		TabBadge.Visible = HasNew
	end
	if HudBadge then
		HudBadge.Visible = HasNew
	end

	return HasNew
end

local function BuildUpdateLog()
	local Panel = Inner:FindFirstChild("UpdateLogs")
	if not Panel then
		return
	end

	local ListScroll = Panel:WaitForChild("UpdateScroll")
	local ContentScroll = Panel:WaitForChild("ContentScroll")
	local ListHold = ListScroll:WaitForChild("Hold")
	local ContentHoldRoot = ContentScroll:WaitForChild("Hold")
	local Template = ListHold:FindFirstChild("Example")
	local LineHold = ContentHoldRoot:FindFirstChild("ContentHold")
	local LineTemplate = LineHold and LineHold:FindFirstChild("Example")
	if not Template or not LineTemplate then
		return
	end

	-- RECURSIVE, because these three live inside the Header row rather than directly under the Hold:
	-- Hold > Header > Icon, and Hold > Header > TextColumn > Title, Date.
	local TitleLabel = ContentHoldRoot:FindFirstChild("Title", true)
	local DateLabel = ContentHoldRoot:FindFirstChild("Date", true)
	-- Optional per-entry picture, sitting to the LEFT of the title. nomnomnom's update log has one and
	-- this did not.
	local IconLabel = ContentHoldRoot:FindFirstChild("Icon", true)

	local function View(Index)
		local Entry = Entries()[Index]
		if not Entry then
			return
		end

		-- NO VERSION ON THE TITLE (Marc, v3.9.122). It used to append "  v1.0" from Entry.Version.
		--
		-- A version number is an INTERNAL handle - it means something to whoever ships the build and
		-- nothing to the player reading what changed. The list tab never showed one either, so the detail
		-- pane was the only place it appeared and the two disagreed about what an update is called.
		--
		-- The field is gone from UpdateLogConfig too, so this is not merely hidden data still being
		-- carried.
		if TitleLabel then
			TitleLabel.Text = string.upper(tostring(Entry.Title or "UPDATE"))
		end

		-- AN ENTRY WITHOUT AN ICON HIDES THE IMAGE, it does not draw an empty one. Visible rather than
		-- transparent, because a UIListLayout skips an invisible child - so the header row closes up and the
		-- title slides left on its own. No second branch here for "entry with no picture".
		if IconLabel then
			local Image = Entry.Icon
			local Has = type(Image) == "string" and Image ~= ""
			IconLabel.Image = Has and Image or ""
			IconLabel.Visible = Has
		end

		if DateLabel then
			local Added = tonumber(Entry.TimeAdded)
			if Added and Added > 0 and Now() - Added < 60 then
				-- Under a minute old, or stamped in the future (published before the release time it
				-- carries): "Just now!" rather than "-3 Hours ago!" (v3.9.294).
				DateLabel.Text = UpdateLogConfig.JustNowText or "Just now!"
			elseif Added and Added > 0 then
				local Amount, Unit = Relative(Now() - Added)
				DateLabel.Text = Amount .. " " .. Unit .. (UpdateLogConfig.DateSuffix or " ago!")
			else
				DateLabel.Text = UpdateLogConfig.UnknownDateText or ""
			end
		end

		for _, Child in ipairs(LineHold:GetChildren()) do
			-- Named Line_N rather than after their own text, which is what Timber 2 did: a content line
			-- that happened to read "Example" would have survived every clear.
			if Child:IsA("TextLabel") and Child ~= LineTemplate then
				Child:Destroy()
			end
		end

		for LineIndex, Text in ipairs(Entry.Content or {}) do
			local Line = LineTemplate:Clone()
			Line.Name = "Line_" .. LineIndex
			Line.LayoutOrder = LineIndex
			Line.Text = "- " .. tostring(Text)
			Line.Visible = true
			Line.Parent = LineHold
		end

		ContentScroll.CanvasPosition = Vector2.new()
	end

	for Index, Data in ipairs(Entries()) do
		local Tab = Template:Clone()
		Tab.Name = "Update_" .. Index
		-- Newest at the TOP, which is the order a player wants to read them in.
		Tab.LayoutOrder = -Index
		Tab.Visible = true
		Tab.TextLabel.Text = string.upper(tostring(Data.Title or ("Update " .. Index)))

		-- PER-ENTRY LOOK (v3.9.313): an entry's ButtonStyle recolours its own button - gradient, outline and
		-- text - so one update can stand out (Update 1's orange). Entries without one keep the template.
		local Style = Data.ButtonStyle
		if type(Style) == "table" then
			local Gradient = Tab:FindFirstChildOfClass("UIGradient")
			if Gradient and type(Style.Gradient) == "table" and typeof(Style.Gradient[1]) == "Color3" then
				Gradient.Color = ColorSequence.new(Style.Gradient[1], Style.Gradient[2] or Style.Gradient[1])
			end
			local Stroke = Tab:FindFirstChildOfClass("UIStroke")
			if Stroke and typeof(Style.Stroke) == "Color3" then
				Stroke.Color = Style.Stroke
			end
			if typeof(Style.Text) == "Color3" then
				Tab.TextLabel.TextColor3 = Style.Text
			end
		end

		Tab.Parent = ListHold

		local Detect = Tab:FindFirstChild("ActualButton")
		if Detect then
			MenuController.Buttonize(Detect, Tab)
			Detect.MouseButton1Click:Connect(function()
				View(Index)
			end)
		end
	end

	-- The NEWEST, not the first. Timber 2 opened entry 1 - so a player who clicked in because of an
	-- unread badge landed on the oldest update in the game.
	View(#Entries())

	local function Fit()
		FitScroll(ListScroll, ListReferenceWidth, ListRowHeight * ListRowsVisible, ListScaleRange)
		FitScroll(ContentScroll, ContentReferenceWidth, ContentReferenceHeight, ContentScaleRange)
	end

	ListScroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(Fit)
	ContentScroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(Fit)
	-- Deferred as well as bound: the panel is built while the menu is hidden, where AbsoluteSize is
	-- zero, so the first useful measurement only exists after it has been shown once.
	Menu:GetPropertyChangedSignal("Visible"):Connect(function()
		if Menu.Visible then
			task.defer(Fit)
		end
	end)
	Fit()
end

-- ---------------------------------------------------------------------------------------------

local function OpenClose(Open)
	if Menu.Visible == Open then
		return
	end

	Menu.Visible = Open
	ApplyHudIcon()
	if Open then
		Notify.MenuOpen()
	else
		Notify.MenuClose()
	end
end

-- ---------------------------------------------------------------------------------------------
-- AUTO-OPEN
-- ---------------------------------------------------------------------------------------------

-- SHOW THE NEWS ONCE, RATHER THAN WAITING TO BE ASKED. Ported from nomnomnom's UpdateLogClient, which
-- opens its panel five seconds after join when there is something unread and the tutorial is done.
--
-- The reasoning for doing it at all is in UpdateLogConfig.AutoOpen: a dot on a button in the corner is
-- an invitation to notice news, not news. The GUARDS below are this game's rather than nomnomnom's,
-- because nomnomnom has no MenuExclusivity to collide with and no loading curtain to draw behind.

-- Waits for the intro to tear itself down, the same way TutorialController does and for the same
-- reason: the curtain is DisplayOrder 999 and every menu in this game is below it, so a panel opened
-- early is a panel the player never sees.
--
-- TIMED OUT rather than waited on forever. An intro that is renamed, or that fails to remove itself,
-- must not cost the player their update log.
local function WaitForCurtain()
	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local IntroName = TutorialConfig.LoadingScreenName
	if not PlayerGui or not IntroName then
		return
	end

	local Deadline = os.clock() + (tonumber(TutorialConfig.LoadingScreenWaitSeconds) or 60)
	while os.clock() < Deadline do
		local Intro = PlayerGui:FindFirstChild(IntroName)
		if not Intro or (Intro:IsA("ScreenGui") and not Intro.Enabled) then
			return
		end
		task.wait(0.25)
	end
end

-- true, false, or nil for "the profile has not replicated yet".
--
-- THE THIRD ANSWER IS THE POINT. Reading a missing TutorialStep as zero is what cost v3.9.98 a working
-- event HUD, and the same mistake here would pop this panel over a brand new player's first step.
local function TutorialFinished()
	local Value = PlayerDataProxy.Get(TutorialConfig.DataKey)
	if Value == nil then
		return nil
	end

	return (tonumber(Value) or 0) >= TutorialConfig.StepCount()
end

local function AutoOpen()
	if UpdateLogConfig.AutoOpen == false then
		return
	end

	WaitForCurtain()

	local Finished = nil
	local Deadline = os.clock() + (tonumber(TutorialConfig.DataWaitSeconds) or 30)
	while os.clock() < Deadline do
		Finished = TutorialFinished()
		if Finished ~= nil then
			break
		end
		task.wait(0.5)
	end

	-- Mid-tutorial, or never answered. Both stay shut: the badge is still there, and a player who
	-- finishes the tutorial during THIS session gets greeted on their next join instead of being
	-- interrupted in the middle of their first ten minutes.
	if Finished ~= true then
		return
	end

	task.wait(math.max(0, tonumber(UpdateLogConfig.AutoOpenDelaySeconds) or 5))

	if not RefreshBadge() then
		return
	end

	-- ASKED AFTER THE WAIT, NOT BEFORE IT. The starter pack shows itself on this same join, and the
	-- player may well have opened something of their own in those five seconds. Anything already on
	-- screen means this has missed its moment - and MenuExclusivity would close whatever it is, which is
	-- the one thing an uninvited panel must never do.
	if Menu.Visible or MenuState.IsAnyOpen() then
		return
	end

	-- The tab first, so the panel is already showing the update when it appears rather than the settings
	-- rows for a frame.
	ShowTab("Button3")
	OpenClose(true)

	-- Marks it read, exactly as clicking the tab does - which is also what stops this happening twice.
	if MarkSeenRemote then
		MarkSeenRemote:FireServer()
	end
end

function SettingsMenuController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		Menu = GameUI and GameUI:WaitForChild("Settings", 10)
		if not Menu then
			return
		end

		Inner = Menu:WaitForChild("Inner")
		Hold = Inner:WaitForChild("SettingsFrame"):WaitForChild("Hold")

		local GameFolder = Communication:WaitForChild("GAME")
		UpdateRemote = GameFolder:WaitForChild("Settings"):WaitForChild("Update")
		RedeemRemote = GameFolder:WaitForChild("Codes"):WaitForChild("Redeem")
		MarkSeenRemote = GameFolder:WaitForChild("UpdateLog"):WaitForChild("MarkSeen")

		Menu.Visible = false

		-- Tabs.
		local ButtonHold = Inner:WaitForChild("ButtonHold")
		for TabName in pairs(TabPanels) do
			local Tab = ButtonHold:FindFirstChild(TabName)
			local Detect = Tab and Tab:FindFirstChild("ActualButton")
			if Detect then
				Tabs[TabName] = Tab
				MenuController.Buttonize(Detect, Tab)
				Detect.MouseButton1Click:Connect(function()
					ShowTab(TabName)
					if TabName == "Button3" and RefreshBadge() then
						MarkSeenRemote:FireServer()
					end
				end)
			end
		end
		TabBadge = Tabs.Button3 and Tabs.Button3:FindFirstChild("Badge")

		local Close = Menu:FindFirstChild("Close")
		if Close and Close:IsA("GuiButton") then
			MenuController.Buttonize(Close, Close)
			Close.MouseButton1Click:Connect(function()
				OpenClose(false)
			end)
		end

		BuildRows()
		BuildRedeem()
		BuildUpdateLog()
		ShowTab("Button1")

		-- THE BOTTOM-BAR BUTTON, and it took moving to get there.
		--
		-- It was authored in RivetUI.GameBars.LeftBar, which was switched OFF - and switching it on put
		-- the button straight through the wallet's material column: measured 123 x 117px of overlap on a
		-- 1080p screen, and the wallet only grows taller as more materials unlock. So it moved to the
		-- BottomBar alongside Inventory, Achievements, Upgrades and Shop, which is where every other
		-- menu button in this game already lives. LeftBar is left hidden and holds only its Template.
		--
		-- Nothing wired it before either way: MenuController's ProcessButton only handles the RIVET
		-- lobby bar, and this game's menus are opened by their own controllers.
		--
		-- NO KEYBIND. The other four bottom-bar buttons get a KeybindGlyph because something binds a key
		-- to them; this one binds nothing, so it has no glyph rather than a glyph that lies. On a
		-- controller it is reached the same way every other menu is, through the gamepad cursor.
		-- SettingsBar, not BottomBar. The button was authored into its own bar in the corner rather than
		-- alongside the other four, and WaitForChild on the wrong parent does not error - it waits ten
		-- seconds and quietly returns nil, so the button simply never worked.
		--
		-- WRAPPED IN A FUNCTION because RivetUI has ResetOnSpawn = true: the bar is destroyed and copied
		-- fresh on every respawn, so a button captured once becomes a corpse that still hovers and does
		-- nothing. Returns whether it managed to bind, so the retry below knows when to stop.
		local function BindBarButton()
			local RivetUI = PlayerGui:FindFirstChild("RivetUI")
			local GameBars = RivetUI and RivetUI:FindFirstChild("GameBars")
			local SettingsBar = GameBars and GameBars:FindFirstChild("SettingsBar")
			local HudButton = SettingsBar and SettingsBar:FindFirstChild("Settings")
			local HudDetect = HudButton and HudButton:FindFirstChild("ActualButton")
			if not HudDetect then
				return false
			end

			HudBadge = HudButton:FindFirstChild("Badge")
			MenuController.Buttonize(HudDetect, HudButton, HoverScale, BarButtonOptions)
			HudDetect.MouseButton1Click:Connect(function()
				OpenClose(not Menu.Visible)
			end)

			-- The icon swaps while the menu is up, so the button itself shows the state - the same thing
			-- the inventory, achievements, shop and rewards buttons all do.
			HudIcon = HudButton:FindFirstChild("Icon")
			ApplyHudIcon()

			-- WATCHED ON THE PROPERTY, not just painted inside OpenClose.
			--
			-- MenuExclusivity closes a menu by writing Visible directly, and ThankYouController does the
			-- same when it suppresses one behind its popup. Neither route goes through OpenClose, so an
			-- icon painted only there kept the pressed cog after the menu had already gone.
			--
			-- Guarded, because BindBarButton re-runs on every respawn and a second connection would paint
			-- twice for no reason.
			if not VisibleWatched then
				VisibleWatched = true
				Menu:GetPropertyChangedSignal("Visible"):Connect(ApplyHudIcon)
			end

			-- The badge belongs to the NEW button, so it has to be redrawn rather than left at whatever
			-- the fresh copy was authored with.
			RefreshBadge()
			return true
		end

		PlayerGui:WaitForChild("RivetUI", 20)
		BindBarButton()

		-- Rebound whenever RivetUI comes back. Deferred and retried, because the ScreenGui is parented
		-- before the bar underneath it replicates - a single attempt would miss and leave the button dead
		-- until the next respawn.
		PlayerGui.ChildAdded:Connect(function(Child)
			if Child.Name ~= "RivetUI" then
				return
			end

			task.defer(function()
				for _ = 1, 50 do
					if BindBarButton() then
						return
					end
					task.wait(0.1)
				end

				warn("[SettingsMenuController] the settings bar button never came back after a respawn")
			end)
		end)

		Sync()
		RefreshBadge()

		-- One redraw per profile change rather than one per setting: Sync walks every row anyway, and
		-- the six of them cost nothing.
		PlayerDataProxy.BindToUpdate("Settings"):Connect(Sync)
		PlayerDataProxy.BindToUpdate("LastUpdatePlayed"):Connect(RefreshBadge)

		-- Its own thread: it waits on the curtain, then on the profile, then on a five second beat, and
		-- none of that should hold up the slider bindings below.
		task.spawn(AutoOpen)

		RunService.RenderStepped:Connect(function()
			if CurrentSlider then
				DragSlider(CurrentSlider)
			end
		end)

		-- The backstop for a release that never lands on the bar. MouseButton1Up only fires if the
		-- pointer is still over the button, and dragging a slider to either end takes it off - so
		-- without this a drag past the edge left the knob following the mouse forever.
		InputService.Released:Connect(function()
			ReleaseSlider(CurrentSlider)
		end)
	end)
end

return SettingsMenuController
