-- BoostPackController.luau
-- The limited-time boost pack banner at the top of the screen.
--
-- THE SCHEDULE IS THIS PLAYER'S OWN, one fixed run per session. Two minutes after joining the first
-- banner slides down, weighted toward the Mega pack; fifteen minutes after it leaves, the other pack;
-- then four more half an hour apart, alternating, and then none. Each is on screen five minutes, or
-- until bought. A bought pack is never offered again, and a player who owns them all sees nothing.
-- The server only records purchases and pays receipts.
--
-- API:
--   BoostPackController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local MarketplaceService = game:GetService("MarketplaceService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local BoostPackConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("BoostPackConfig"))
local MarketInfo = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("MarketInfo"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local UiSfx = require(Shared:WaitForChild("UiSfx"))

local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local PurchaseController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Commerce"):WaitForChild("PurchaseController"))
local PlayerDataClient = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local TutorialConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("TutorialConfig"))
local BannerQueue = require(ClientRoot:WaitForChild("GAME"):WaitForChild("UI"):WaitForChild("BannerQueue"))
local MenuState = require(ClientRoot:WaitForChild("GAME"):WaitForChild("UX"):WaitForChild("MenuState"))

local BoostPackController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Banner = nil
local Home = nil
local Shown = false
local CurrentVariant = nil
local Buttonized = {}

-- THE SCHEDULE, on os.clock(). NextShowAt is when the banner next comes down; ShowUntil is when the
-- one on screen goes away. Only one of the two is ever in use.
local Generator = Random.new()
local NextShowAt = nil
local ShowUntil = nil

-- How many offers this session has made, and the last pack offered - the next one alternates from it.
local ShownCount = 0
local LastVariant = nil

-- Packs bought during THIS session, known before the server's attribute catches up, so a pack just
-- bought is never offered again in the gap before the round trip lands.
local BoughtLocally = {}

-- The Shown / Dismissed remotes that keep the run on the profile.
local RunRemotes = nil

local function GetBought()
	local Bought = BoostPackConfig.ParseBought(LocalPlayer:GetAttribute(BoostPackConfig.BoughtAttribute))
	for Id in pairs(BoughtLocally) do
		Bought[Id] = true
	end
	return Bought
end

-- True while the player's mouse is over the banner, so the auto-preview closing does not snatch the
-- panel away from someone who is reading it.
local Hovering = false

-- How far above the screen the banner sits while hidden, and how long the slide takes.
local SLIDE_SECONDS = 0.4

-- THE GLIMMER on the purchase button, timed exactly like the Exclusive Shop's buy buttons - a two
-- second sweep then a two second rest - so a pack and a shop card flash as the same kind of thing.
local SHINE_SWEEP = 2
local SHINE_REST = 2
local ShineClock = 0

local function FormatRemaining(Seconds)
	Seconds = math.max(0, math.floor(Seconds))
	return string.format("%02d:%02d", math.floor(Seconds / 60), Seconds % 60)
end

local function FindBanner()
	if Banner and Banner.Parent then
		return Banner
	end

	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local Rivet = Gui and Gui:FindFirstChild("RivetUI")
	local Bars = Rivet and Rivet:FindFirstChild("GameBars")
	Banner = Bars and Bars:FindFirstChild(BoostPackConfig.BannerName)

	-- HOME CAPTURED ONCE. Recapturing on a respawn, while the banner is slid off-screen, would make
	-- "off-screen" its home for good - the bug the event banners had.
	if Banner and not Home then
		Home = Banner.Position
	end

	return Banner
end

-- STEPS ASIDE FOR THE FRIENDSHIP BAR (Marc, v3.9.197): "move the mega potion pack right when there is
-- the friend ui frame, unless keep it as it is". Both sit at the top centre, so while
-- GameUI.FriendshipBar is up the banner's resting place moves to FRIEND_X - clear of that bar's
-- 0.33-0.67 span - and it returns to the authored Home the moment the bar goes.
-- 0.82, not the 0.78 it shipped with: the event bars carry a timer off their right end ("7:43")
-- that reached x ~0.72 and touched the pack at 0.78 (v3.9.201 screenshot).
local FRIEND_X = 0.82
local MOVE_SECONDS = 0.3
local SlideTween = nil -- the in/out slide, which owns Position while it plays
local Placed = nil -- where the banner is resting or heading

-- EVERYTHING THAT SHARES THE TOP-CENTRE SLOT (v3.9.201, Marc: "also make the potion pack move if an
-- event banner also spawns"). All four are authored at {0.5,0},{0.04,0}. The event bars slide off to
-- Y -0.28 before going invisible, so a bar only counts while it is visible AND on screen.
local TOP_SLOT_FRAMES = { "FriendshipBar", "MeteorEventBar", "MagicEventBar", "MegaTreeBar" }

local function TopSlotTaken()
	local Gui = LocalPlayer:FindFirstChildOfClass("PlayerGui")

	-- THE TUTORIAL'S INSTRUCTION TOO (v3.9.215, Marc: "in the tutorial the potion pack spawns on the
	-- tutorial menu UI, can we put it right side of it"). TutorialOverlay.Header sits at the top centre
	-- (Y ~0.12-0.19, X 0.3-0.7), under the pack's home; FRIEND_X clears it and the Skip button.
	local Tutorial = Gui and Gui:FindFirstChild("TutorialOverlay")
	local Header = Tutorial and Tutorial:FindFirstChild("Header")
	if Tutorial and Tutorial:IsA("ScreenGui") and Tutorial.Enabled and Header and Header.Visible then
		return true
	end

	local GameUI = Gui and Gui:FindFirstChild("GameUI")
	if not GameUI then
		return false
	end
	for _, Name in ipairs(TOP_SLOT_FRAMES) do
		local Bar = GameUI:FindFirstChild(Name)
		if Bar and Bar:IsA("GuiObject") and Bar.Visible and Bar.Position.Y.Scale >= 0 then
			return true
		end
	end
	return false
end

-- WHILE A QUEUED BANNER IS UP, THE PACK LEAVES THE TOP ENTIRELY (v3.9.269, Marc: "we need to fix banner
-- clipping fully"). Plot, biome, material and achievement unlocks and the mystery shop all appear in
-- this slot through BannerQueue, and the pack sat under them. Moving to FRIEND_X is not enough here:
-- that spot was chosen to clear the 0.34-wide event bars, and at 0.73-0.91 it still overlaps the
-- biome banner (0.25-0.75). A banner lasts a few seconds, so the offer simply ducks off the top and
-- glides back. IsBusy includes the trailing gap, so it does not bounce between two queued banners.
local function BannerQueueBusy()
	local Ok, Busy = pcall(BannerQueue.IsBusy)
	return Ok and Busy == true
end

-- AND WHILE A MENU IS OPEN (v3.9.269). The pack lives in RivetUI, which draws above GameUI's menus, and
-- at FRIEND_X its buy button sat over the close (X) button of the Inventory and Starter Pack menus -
-- seen in play - so a tap on the top of the X could land on BUY instead. A menu is a moment the player
-- is busy elsewhere; the offer waits off the top and glides back when it closes.
local function MenuOpen()
	local Ok, Open = pcall(MenuState.IsAnyOpen)
	return Ok and Open == true
end

-- ---------------------------------------------------------------------------------------------
-- COLLAPSE TO A TAB (v3.9.459 LIVE HOTFIX) [Marc: "for the potion packs can you add an arrow to hide it 1
-- minute in" -> "Collapse to a tab"]. CollapseAfterSeconds after the banner lands, an up-arrow appears on
-- it. Pressing it slides the banner off the top and leaves a small tab there - the pack's icon, a down
-- arrow and the time left; tapping the tab brings the banner back. The offer itself is unchanged: it still
-- ends when bought or when its five minutes run out, collapsed or not.
-- ---------------------------------------------------------------------------------------------
local COLLAPSE_AFTER = tonumber(BoostPackConfig.CollapseAfterSeconds) or 60
local ARROW_IMAGE = BoostPackConfig.CollapseArrowImage or "rbxassetid://118100827189097" -- the boat bar's arrow
local ShownAt = 0
local Collapsed = false
-- PRESSED ONCE, COLLAPSED FROM THEN ON (v3.9.459) [Marc: "pressing on the arrow button once should also
-- hide it for both for rest of the session" + "the state should also save when you rejoin"]: every later
-- pack arrives already collapsed - just the tab, still tappable to open it. SAVED on the profile through
-- the BoostPack.Collapsed remote, and read back from the BoostPackCollapsed attribute on join.
local CollapsedForSession = false
local CollapsedRemote = nil

local function KeepCollapsed()
	return CollapsedForSession
		or LocalPlayer:GetAttribute(BoostPackConfig.CollapsedAttribute or "BoostPackCollapsed") == true
end

-- ONLY A PLAYER'S FIRST PACK WAITS FOR THE ARROW (v3.9.473) [Marc: "first 60 seconds should be for players
-- first every 60 second for a potion pack" / "then they can put the arrow up and down depending on their
-- liking"]. Once it has been offered once - saved as BoostPackArrowSeen through the ArrowSeen remote - every
-- later pack, this session or any other, has it from the moment it lands. Collapsing counts too.
local ArrowSeenForSession = false
local ArrowSeenRemote = nil

local function ArrowAlreadySeen()
	return ArrowSeenForSession or KeepCollapsed() or LocalPlayer:GetAttribute("BoostPackArrowSeen") == true
end
local CollapseArrow = nil
local Tab = nil

local function TabBaseX()
	-- Where the banner would rest, so the tab sits right above it (the friendship-bar side step included).
	if TopSlotTaken() then
		return FRIEND_X, 0
	end
	return Home.X.Scale, Home.X.Offset
end

local function CurrentHome()
	-- Collapsed: parked off the top; the tab stands in for it.
	if Collapsed then
		local X, Offset = TabBaseX()
		return UDim2.new(X, Offset, -0.3, 0)
	end
	if BannerQueueBusy() or MenuOpen() then
		local At = TopSlotTaken() and FRIEND_X or Home.X.Scale
		return UDim2.new(At, Home.X.Offset, -0.3, 0)
	end
	if TopSlotTaken() then
		return UDim2.new(FRIEND_X, 0, Home.Y.Scale, Home.Y.Offset)
	end
	return Home
end

local function HiddenPosition()
	local At = CurrentHome()
	return UDim2.new(At.X.Scale, At.X.Offset, -0.3, 0)
end

-- The hover panel, rebuilt whenever the pack changes so it can never show a previous pack's contents.
--
-- EACH ITEM GETS ITS NAME, not just an icon and a number. "x2" under a purple bottle does not tell
-- anyone which potion it is; "Resource Potion II" does, and that is the thing a player is deciding
-- whether to pay for.
local function FillContents(Variant)
	local Panel = Banner:FindFirstChild("Contents")
	local Row = Panel and Panel:FindFirstChild("Row")
	local Template = Row and Row:FindFirstChild("CellTemplate")
	if not Template then
		return
	end

	for _, Child in ipairs(Row:GetChildren()) do
		if Child:IsA("GuiObject") and Child ~= Template then
			Child:Destroy()
		end
	end

	local Count = #Variant.Contents
	for Index, Entry in ipairs(Variant.Contents) do
		local Tile = Template:Clone()
		Tile.Name = "Item" .. Index
		Tile.LayoutOrder = Index
		Tile.Visible = true
		Tile.Size = UDim2.new(math.min(0.3, 0.92 / Count), 0, 1, 0)

		local Catalog = ItemCatalog.Items[Entry.Name]
		local Cell = Tile:FindFirstChild("Cell")

		local Icon = Cell and Cell:FindFirstChild("Icon")
		if Icon then
			Icon.Image = (Catalog and Catalog.Image) or ""
		end

		local Amount = Cell and Cell:FindFirstChild("Count")
		if Amount then
			Amount.Text = "x" .. tostring(Entry.Amount or 1)
		end

		local Name = Tile:FindFirstChild("ItemName")
		if Name then
			Name.Text = (Catalog and Catalog.DisplayName) or Entry.Name
		end

		Tile.Parent = Row
	end
end

local function ApplyVariant(Variant)
	CurrentVariant = Variant

	local Icon = Banner:FindFirstChild("Chest") and Banner.Chest:FindFirstChild("Icon")
	if Icon then
		Icon.Image = Variant.Icon
	end

	local Title = Banner:FindFirstChild("Title")
	if Title then
		Title.Text = Variant.Title
	end

	FillContents(Variant)

	-- THE PRICE FROM ROBLOX, never typed in, like every other price in the game.
	local Buy = Banner:FindFirstChild("PurchaseButton")
	local Price = Buy and Buy:FindFirstChild("Price")
	if Price then
		Price.Text = "..."
		task.spawn(function()
			local Ok, Text = pcall(PurchaseController.FormatProductCost, Variant.ProductName)
			if CurrentVariant == Variant and Price.Parent then
				-- WITH THE GLYPH. FormatProductCost puts the Robux symbol in the text itself, so the
				-- button carries no separate Robux icon image - two symbols side by side was the bug.
				Price.Text = (Ok and Text and Text ~= "Error") and tostring(Text):match("^%s*(.-)%s*$") or "BUY"
			end
		end)
	end
end

local function SetCollapsed(Value)
	Collapsed = Value == true
	if Collapsed and Banner then
		local Panel = Banner:FindFirstChild("Contents")
		if Panel then
			Panel.Visible = false
		end
		Hovering = false
	end
	if CollapseArrow then
		CollapseArrow.Visible = false
	end
end

local function SetShown(Visible)
	if Shown == Visible then
		return
	end
	Shown = Visible
	ShownAt = os.clock()
	-- Set before the slide below reads CurrentHome, so a session-collapsed pack never slides down at all.
	SetCollapsed(Visible and KeepCollapsed())

	local Info = TweenInfo.new(SLIDE_SECONDS, Enum.EasingStyle.Back,
		Visible and Enum.EasingDirection.Out or Enum.EasingDirection.In)

	if Visible then
		Banner.Position = HiddenPosition()
		Banner.Visible = true
		Placed = CurrentHome()
		SlideTween = TweenService:Create(Banner, Info, { Position = Placed })
		SlideTween:Play()
		if not Collapsed then
			pcall(UiSfx.Play, "MenuPopUp")
		end

		-- THE CONTENTS OPEN BY THEMSELVES FOR A MOMENT on arrival, so a player who never thinks to
		-- hover still sees what is inside. Closed again afterwards unless they are hovering by then.
		local Panel = Banner:FindFirstChild("Contents")
		local Preview = tonumber(BoostPackConfig.PreviewSeconds) or 0
		if Panel and Preview > 0 then
			Panel.Visible = true
			task.delay(SLIDE_SECONDS + Preview, function()
				if Panel.Parent and not Hovering then
					Panel.Visible = false
				end
			end)
		end
	else
		local Panel = Banner:FindFirstChild("Contents")
		if Panel then
			Panel.Visible = false
		end
		local Tween = TweenService:Create(Banner, Info, { Position = HiddenPosition() })
		SlideTween = Tween
		Placed = nil
		Tween.Completed:Once(function()
			if not Shown then
				Banner.Visible = false
			end
		end)
		Tween:Play()
	end
end

local UpdateCollapse -- defined below; the buttons call it

-- The up-arrow on the banner and the tab it leaves behind, built once (both are runtime GUI, no remotes).
local function BuildCollapse()
	if CollapseArrow and CollapseArrow.Parent and Tab and Tab.Parent then
		return
	end

	CollapseArrow = Banner:FindFirstChild("CollapseArrow")
	if not CollapseArrow then
		CollapseArrow = Instance.new("ImageButton")
		CollapseArrow.Name = "CollapseArrow"
		CollapseArrow.Image = ARROW_IMAGE
		CollapseArrow.Rotation = tonumber(BoostPackConfig.CollapseArrowUpRotation) or 0
		-- Just the arrow - no background (Marc: "the arrow background should be transparent").
		CollapseArrow.BackgroundTransparency = 1
		CollapseArrow.AnchorPoint = Vector2.new(0.5, 0.5)
		-- Bottom-left corner of the banner, clear of the BUY button (bottom centre) and the chest (right).
		CollapseArrow.Position = UDim2.fromScale(0.04, 0.95)
		CollapseArrow.SizeConstraint = Enum.SizeConstraint.RelativeYY
		CollapseArrow.Size = UDim2.fromScale(0.42, 0.42)
		CollapseArrow.ZIndex = 12
		CollapseArrow.Visible = false
		local Scale = Instance.new("UIScale")
		Scale.Parent = CollapseArrow
		CollapseArrow.Parent = Banner
		pcall(MenuController.Buttonize, CollapseArrow, Scale, 1.1, { IconRotation = false })
		CollapseArrow.Activated:Connect(function()
			pcall(UiSfx.PlayClick)
			if not KeepCollapsed() and CollapsedRemote then
				CollapsedRemote:FireServer()
			end
			CollapsedForSession = true
			SetCollapsed(true)
			UpdateCollapse()
		end)
	end

	local Bars = Banner.Parent
	Tab = Bars:FindFirstChild("BoostPackTab")
	if not Tab then
		Tab = Instance.new("TextButton")
		Tab.Name = "BoostPackTab"
		Tab.Text = ""
		Tab.AutoButtonColor = false
		Tab.BackgroundColor3 = Color3.fromRGB(28, 28, 36)
		Tab.BackgroundTransparency = 0.15
		Tab.AnchorPoint = Vector2.new(0.5, 0)
		Tab.Position = UDim2.new(Home.X.Scale, Home.X.Offset, 0, 0)
		Tab.Size = UDim2.fromScale(0.075, 0.055)
		Tab.ZIndex = 5
		Tab.Visible = false
		local Corner = Instance.new("UICorner")
		Corner.CornerRadius = UDim.new(0.3, 0)
		Corner.Parent = Tab
		local Stroke = Instance.new("UIStroke")
		Stroke.Thickness = 2
		Stroke.Color = Color3.new(0, 0, 0)
		Stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		Stroke.Parent = Tab
		local Scale = Instance.new("UIScale")
		Scale.Parent = Tab

		local Icon = Instance.new("ImageLabel")
		Icon.Name = "Icon"
		Icon.BackgroundTransparency = 1
		Icon.AnchorPoint = Vector2.new(0, 0.5)
		Icon.Position = UDim2.fromScale(0.04, 0.5)
		Icon.SizeConstraint = Enum.SizeConstraint.RelativeYY
		Icon.Size = UDim2.fromScale(0.9, 0.9)
		Icon.ScaleType = Enum.ScaleType.Fit
		Icon.ZIndex = 6
		Icon.Parent = Tab

		local Time = Instance.new("TextLabel")
		Time.Name = "Time"
		Time.BackgroundTransparency = 1
		Time.AnchorPoint = Vector2.new(1, 0.5)
		Time.Position = UDim2.fromScale(0.7, 0.5)
		Time.Size = UDim2.fromScale(0.42, 0.7)
		Time.TextScaled = true
		Time.FontFace = Font.new("rbxasset://fonts/families/FredokaOne.json")
		Time.TextColor3 = Color3.new(1, 1, 1)
		Time.Text = ""
		Time.ZIndex = 6
		local TimeStroke = Instance.new("UIStroke")
		TimeStroke.Thickness = 1.5
		TimeStroke.Parent = Time
		Time.Parent = Tab

		local Down = Instance.new("ImageLabel")
		Down.Name = "Arrow"
		Down.BackgroundTransparency = 1
		Down.Image = ARROW_IMAGE
		Down.Rotation = (tonumber(BoostPackConfig.CollapseArrowUpRotation) or 0) + 180
		Down.AnchorPoint = Vector2.new(1, 0.5)
		Down.Position = UDim2.fromScale(0.97, 0.5)
		Down.SizeConstraint = Enum.SizeConstraint.RelativeYY
		Down.Size = UDim2.fromScale(0.6, 0.6)
		Down.ZIndex = 6
		Down.Parent = Tab

		Tab.Parent = Bars
		pcall(MenuController.Buttonize, Tab, Scale, 1.06, { IconRotation = false })
		Tab.Activated:Connect(function()
			pcall(UiSfx.PlayClick)
			SetCollapsed(false)
			UpdateCollapse()
		end)
	end
end

-- Arrow and tab, kept in step with the offer once a second (Tick) and straight after a press.
function UpdateCollapse(Left)
	if not (CollapseArrow and Tab) then
		return
	end
	Left = Left or (ShowUntil and (ShowUntil - os.clock())) or 0
	local Away = BannerQueueBusy() or MenuOpen()
	-- THE MINUTE'S WAIT IS ONLY FOR THE FIRST PACK EVER (v3.9.473) [Marc: "the arrow button doesn't show up
	-- until you have to wait another 1 minute"]. It used to apply to EVERY pack - including the banner opened
	-- from the tab, which then could not be put away again for a minute. See ArrowAlreadySeen.
	local Seen = ArrowAlreadySeen()
	CollapseArrow.Visible = Shown and not Collapsed and (Seen or (os.clock() - ShownAt) >= COLLAPSE_AFTER)
	if CollapseArrow.Visible and not Seen then
		-- The first time it is ever offered: remembered, so no later pack waits.
		ArrowSeenForSession = true
		if ArrowSeenRemote then
			ArrowSeenRemote:FireServer()
		end
	end
	Tab.Visible = Shown and Collapsed and not Away
	if Tab.Visible then
		local X, Offset = TabBaseX()
		Tab.Position = UDim2.new(X, Offset, 0, 0)
		Tab.Icon.Image = CurrentVariant and CurrentVariant.Icon or ""
		Tab.Time.Text = FormatRemaining(Left or 0)
	end
end

local function Wire()
	local Panel = Banner:FindFirstChild("Contents")
	BuildCollapse()

	-- HOVER THE BANNER TO SEE WHAT IS INSIDE. Tapping it on a phone, which has no hover, toggles it.
	local Actual = Banner:FindFirstChild("ActualButton")
	if Actual and Actual:IsA("GuiButton") and not Buttonized[Actual] then
		Buttonized[Actual] = true
		pcall(MenuController.Buttonize, Actual, Banner:FindFirstChildOfClass("UIScale") or Banner, 1.04,
			{ IconRotation = false })

		Actual.MouseEnter:Connect(function()
			Hovering = true
			if Panel then Panel.Visible = true end
		end)
		Actual.MouseLeave:Connect(function()
			Hovering = false
			if Panel then Panel.Visible = false end
		end)
		Actual.Activated:Connect(function()
			if Panel then Panel.Visible = not Panel.Visible end
		end)
	end

	local Buy = Banner:FindFirstChild("PurchaseButton")
	local BuyActual = Buy and Buy:FindFirstChild("ActualButton")
	if BuyActual and BuyActual:IsA("GuiButton") and not Buttonized[BuyActual] then
		Buttonized[BuyActual] = true
		pcall(MenuController.Buttonize, BuyActual, Buy:FindFirstChildOfClass("UIScale") or Buy, 1.06,
			{ IconRotation = false })

		BuyActual.Activated:Connect(function()
			pcall(UiSfx.PlayClick)
			if CurrentVariant then
				pcall(PurchaseController.PromptProduct, CurrentVariant.ProductName)
			end
		end)
	end
end

-- Ends whatever is on screen and books the next offer in the run, or none if the run is over.
--
-- The SERVER is told too, and it is the server's saved NextAt that a later session reads - this local
-- booking only covers the rest of the current session.
local function Dismiss()
	ShowUntil = nil
	SetShown(false)
	CurrentVariant = nil
	SetCollapsed(false)
	if Tab then
		Tab.Visible = false
	end

	if BoostPackConfig.ForceOpen then
		NextShowAt = os.clock() + 3
		return
	end

	if RunRemotes then
		RunRemotes.Dismissed:FireServer()
	end

	local Gap = BoostPackConfig.GapAfter(ShownCount)
	NextShowAt = Gap and (os.clock() + Gap) or nil
end

local function Tick()
	if not FindBanner() then
		return
	end

	Wire()

	local Now = os.clock()

	-- DUE: pick a pack and bring it down.
	if not ShowUntil and NextShowAt and Now >= NextShowAt then
		local Bought = GetBought()

		-- The first offer is weighted toward the Mega pack; every later one is the other pack from last
		-- time. Both skip anything already bought, and nil means they own everything.
		local Variant
		if ShownCount == 0 then
			Variant = BoostPackConfig.PickFirst(Generator, Bought)
		else
			Variant = BoostPackConfig.PickNext(LastVariant, Bought)
		end

		if Variant then
			ShownCount += 1
			LastVariant = Variant
			ApplyVariant(Variant)
			ShowUntil = Now + (tonumber(BoostPackConfig.ShowSeconds) or 300)
			NextShowAt = nil
			SetShown(true)

			-- SPENT THE MOMENT IT APPEARS, on the profile, so leaving mid-offer does not buy it back.
			if RunRemotes and not BoostPackConfig.ForceOpen then
				RunRemotes.Shown:FireServer(Variant.Id)
			end
		else
			-- EVERYTHING BOUGHT. Nothing left to offer, ever, so the schedule simply stops.
			NextShowAt = nil
		end
	end

	if ShowUntil then
		local Left = ShowUntil - Now

		-- UNBOUGHT AT THE END OF THE FIVE MINUTES: gone.
		if Left <= 0 then
			Dismiss()
			return
		end

		local Pill = Banner:FindFirstChild("Pill")
		local Remaining = Pill and Pill:FindFirstChild("Remaining")
		if Remaining then
			Remaining.Text = FormatRemaining(Left)
		end
		UpdateCollapse(Left)
	else
		UpdateCollapse(0)
	end
end

function BoostPackController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if BoostPackConfig.Enabled == false then
		return
	end

	-- WHERE THE RUN STANDS, from the profile - not from zero, which is what let a rejoin restart it.
	--
	-- Read off the attribute the server sets on join. Waited for briefly: the banner is not due for
	-- two minutes anyway, so there is time, and guessing "fresh" for someone mid-run would hand them
	-- the run again.
	task.spawn(function()
		local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("BoostPack", 20)
		if Folder then
			RunRemotes = {
				Shown = Folder:WaitForChild("Shown"),
				Dismissed = Folder:WaitForChild("Dismissed"),
			}
			CollapsedRemote = Folder:FindFirstChild("Collapsed")
			ArrowSeenRemote = Folder:FindFirstChild("ArrowSeen")
		end

		if BoostPackConfig.ForceOpen then
			NextShowAt = os.clock() + 2
			return
		end

		local Deadline = os.clock() + 30
		local Run = BoostPackConfig.ParseRun(LocalPlayer:GetAttribute(BoostPackConfig.RunAttribute))
		while not Run and os.clock() < Deadline do
			task.wait(0.5)
			Run = BoostPackConfig.ParseRun(LocalPlayer:GetAttribute(BoostPackConfig.RunAttribute))
		end

		if not Run then
			-- Never arrived. Offering nothing is the safe failure: a missed offer costs a sale, a
			-- wrongly repeated run makes the "limited" packs not limited.
			warn("[BoostPackController] no saved run arrived - no offers this session")
			return
		end

		ShownCount = Run.Shown
		LastVariant = Run.Last and BoostPackConfig.GetById(Run.Last) or nil

		if Run.Wait < 0 then
			-- THE RUN IS OVER. Six offers have been made, ever.
			NextShowAt = nil
		elseif Run.Shown == 0 then
			-- THE FIRST OFFER COMES RIGHT AFTER THE TUTORIAL - finished or skipped, both end it the same
			-- way, by the saved step reaching the last one. Not during it: the pack would be talking over
			-- the one thing a new player must pay attention to.
			--
			-- A player who finished the tutorial long ago (everyone already playing when this shipped)
			-- never sees it end, so they fall back to two minutes into the session.
			local Total = TutorialConfig.StepCount()
			local function ReadStep()
				local Ok, Value = pcall(PlayerDataClient.Get, TutorialConfig.DataKey)
				return Ok and tonumber(Value) or nil
			end

			-- Waited for like the tutorial itself waits: guessing wrong either shows the pack mid-tutorial
			-- or makes a finished player sit through a tutorial-length wait.
			local Step = ReadStep()
			local StepDeadline = os.clock() + 30
			while Step == nil and os.clock() < StepDeadline do
				task.wait(0.5)
				Step = ReadStep()
			end

			if Step ~= nil and Step < Total then
				-- IN THE TUTORIAL. Watch for it to end, then bring the pack down a moment later.
				NextShowAt = nil
				task.spawn(function()
					while true do
						task.wait(1)
						local Now = ReadStep()
						if Now and Now >= Total then
							NextShowAt = os.clock() + (tonumber(BoostPackConfig.AfterTutorialSeconds) or 3)
							return
						end
					end
				end)
			else
				NextShowAt = os.clock() + (tonumber(BoostPackConfig.FirstShowSeconds) or 120)
			end
		else
			-- SECONDS OF PLAY LEFT on the gap, as the server counted them - time away did not count
			-- down. Still never sooner than a couple of minutes in, so it does not greet them on load.
			local Wait = math.max(Run.Wait, tonumber(BoostPackConfig.RejoinDelaySeconds) or 120)
			NextShowAt = os.clock() + Wait
		end
	end)

	-- BOUGHT: gone at once, rather than sitting there offering something they already have for the rest
	-- of its five minutes. Matched on the product id, so cancelling the prompt leaves it up.
	MarketplaceService.PromptProductPurchaseFinished:Connect(function(UserId, ProductId, IsPurchased)
		if UserId ~= LocalPlayer.UserId or not IsPurchased or not CurrentVariant then
			return
		end
		local Wanted = MarketInfo.Products[CurrentVariant.ProductName]
		if Wanted and tonumber(ProductId) == tonumber(Wanted) then
			BoughtLocally[CurrentVariant.Id] = true
			Dismiss()
		end
	end)

	task.spawn(function()
		while true do
			pcall(Tick)
			task.wait(1)
		end
	end)

	-- THE GLIMMER, per frame. Only while the banner is showing - there is no reason to animate a thing
	-- sitting off the top of the screen.
	game:GetService("RunService").RenderStepped:Connect(function(Delta)
		if not (Shown and Banner and Banner.Parent) then
			return
		end

		-- The friendship bar came or went while the banner was up: glide to the new resting place.
		-- Never during the in/out slide, which owns Position until it lands.
		if Home and not (SlideTween and SlideTween.PlaybackState == Enum.PlaybackState.Playing) then
			local Want = CurrentHome()
			if Placed ~= Want then
				Placed = Want
				TweenService:Create(Banner, TweenInfo.new(MOVE_SECONDS, Enum.EasingStyle.Quad,
					Enum.EasingDirection.Out), { Position = Want }):Play()
			end
		end

		local Buy = Banner:FindFirstChild("PurchaseButton")
		local Shine = Buy and Buy:FindFirstChild("Shine")
		local Gradient = Shine and Shine:FindFirstChildOfClass("UIGradient")
		if not Gradient then
			return
		end

		ShineClock = (ShineClock + Delta) % (SHINE_SWEEP + SHINE_REST)
		local Sweep = math.min(ShineClock / SHINE_SWEEP, 1)

		-- Scaled by the button's aspect, as the shop does, so the band crosses at the same speed.
		local Height = math.max(Buy.AbsoluteSize.Y, 1)
		local Aspect = Buy.AbsoluteSize.X / Height
		local From = -2 * Aspect
		local To = 6 * Aspect

		Gradient.Offset = Vector2.new(0, From + (To - From) * Sweep)
	end)
end

return BoostPackController
