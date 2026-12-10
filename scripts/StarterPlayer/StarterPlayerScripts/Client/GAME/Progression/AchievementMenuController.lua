-- AchievementMenuController.luau
-- The trophy button on the bottom bar, and the menu it opens.
--
-- Mirrors the inventory button: same open and closed icons, same toggle, same Buttonize treatment.
--
-- The icon follows the MENU's Visible property rather than the click, so anything else closing the
-- panel - menu exclusivity, a respawn - cannot leave the open icon showing over a closed menu.
--
-- API:
--   AchievementMenuController.Start()

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local MenuController = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local AchievementCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("AchievementCatalog"))
local BannerQueue = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("BannerQueue"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local RarityConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("RarityConfig"))
local ButtonSparkle = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ButtonSparkle"))

local AchievementMenuController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local ClosedIcon = "rbxassetid://95574967086611"
local OpenIcon = "rbxassetid://82039335825900"

-- Read from config rather than hardcoded, so there is one place to change it.
local CashIcon = AchievementCatalog.CurrencyIcon or ""
local LitDotGradient = ColorSequence.new(Color3.fromRGB(255, 170, 0), Color3.fromRGB(255, 255, 0))
local UnlitDotColour = Color3.fromRGB(70, 70, 80)

-- The reward strip sits in a DIFFERENT place depending on the card's state.
--
-- In progress, the bar, counter and pips are all showing and the only empty band is between the bar
-- and the pips. Claimable, all three are hidden and that band is where the claim button goes - so the
-- rewards move up out of its way.
-- 0.75 rather than 0.79: the tile's COUNT text hangs below the tile's own frame, so the strip
-- draws lower than its bounds suggest and was clipping the stage pips.
local RewardPositionInProgress = UDim2.fromScale(0.5, 0.75)
local RewardPositionClaimable = UDim2.fromScale(0.5, 0.335)

local HoverScale = 1.08
local ButtonOptions = { IconRotation = false }

local Menu = nil
local BarButton = nil
local CollectRemote = nil
local StateRemote = nil
local MenuCards = {}

-- Declared BEFORE the function that closes over it, which is the trap that has caught this codebase
-- three times now.
local function SetButtonIcon(IsOpen)
	local Icon = BarButton and BarButton:FindFirstChild("Icon")
	if Icon then
		Icon.Image = IsOpen and OpenIcon or ClosedIcon
	end
end


-- The unlock banner.
--
-- Mirrors the material one, token guard included: a second achievement landing mid-animation
-- would otherwise have the earlier timer hide the banner out from under the newer one.
local BannerToken = 0

local function ShowUnlockBanner(DisplayName)
	local PlayerGui = LocalPlayer:FindFirstChild("PlayerGui")
	local GameUI = PlayerGui and PlayerGui:FindFirstChild("GameUI")
	local Banner = GameUI and GameUI:FindFirstChild("AchievementUnlockBanner")
	local Content = Banner and Banner:FindFirstChild("Content")
	if not Banner or not Content then
		return
	end

	BannerToken += 1
	local Token = BannerToken

	local Title = Content:FindFirstChild("Title", true)
	if Title then
		Title.Text = "ACHIEVEMENT UNLOCKED"
	end

	local Label = Content:FindFirstChild("Achievement", true)
	if Label then
		Label.Text = tostring(DisplayName)
	end

	-- One shared icon for every achievement, from config: a per-achievement image would mean twelve
	-- pictures for something on screen for three seconds.
	local Icon = Content:FindFirstChild("Icon")
	if Icon then
		Icon.Image = AchievementCatalog.BannerIcon or ""
		Icon.Visible = (Icon.Image ~= "")
	end

	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(AchievementCatalog.BannerSoundName or "", true)
	if Template and Template:IsA("Sound") then
		local Sound = Template:Clone()
		Sound.Parent = SoundService
		Debris:AddItem(Sound, math.max(Sound.TimeLength, 3))
		Sound:Play()
	end

	Banner.Visible = true
	TweenService:Create(Content, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ GroupTransparency = 0 }):Play()

	task.delay(3, function()
		if BannerToken ~= Token or not Content.Parent then
			return
		end

		TweenService:Create(Content, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ GroupTransparency = 1 }):Play()

		task.delay(0.45, function()
			if BannerToken == Token and Banner.Parent then
				Banner.Visible = false
			end
		end)
	end)
end

-- Scrolls the list to the first card that can be claimed.
--
-- Ordered by LayoutOrder rather than whatever pairs() returns, so "the first one" means the
-- first you would see rather than an arbitrary pick that changes between runs.
--
-- Claim the top one and the next takes its place, so a stack of rewards walks down the list on
-- its own.
-- Shows or hides the little red badge on the trophy button.
--
-- Driven by the same repaint that fills the cards, so it cannot disagree with what the menu shows.
local function SetBadge(Claimable)
	local Badge = BarButton and BarButton:FindFirstChild("Badge")
	if Badge then
		Badge.Visible = Claimable > 0
	end
end

local function ScrollToClaimable(Menu, Cards)
	local Scroll = Menu.Inner:FindFirstChild("ScrollingFrame")
	if not Scroll then
		return
	end

	local Best, BestOrder = nil, math.huge
	for _, Card in pairs(Cards) do
		local Cover = Card:FindFirstChild("Completed")
		if Cover and Cover.Visible and Card.LayoutOrder < BestOrder then
			Best = Card
			BestOrder = Card.LayoutOrder
		end
	end

	if not Best then
		return
	end

	-- Deferred a frame: a card repainted this tick has not been laid out yet, so its
	-- AbsolutePosition is still where it was before.
	task.defer(function()
		if not Best.Parent or not Scroll.Parent then
			return
		end

		-- The card's offset WITHIN the canvas, not its screen position - so it lands correctly
		-- wherever the list is already scrolled to.
		local Offset = (Best.AbsolutePosition.Y - Scroll.AbsolutePosition.Y) + Scroll.CanvasPosition.Y

		-- Nudged up by a fraction of a row so the card does not sit flush against the top edge,
		-- which reads as cut off rather than scrolled to.
		local Target = math.max(0, Offset - (Best.AbsoluteSize.Y * 0.15))

		TweenService:Create(
			Scroll,
			TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ CanvasPosition = Vector2.new(0, Target) }
		):Play()
	end)
end

-- Fills one card from a player's real progress.
local function PaintCard(Card, Name, Definition, Entry)
	local StageIndex = math.max(1, math.floor(tonumber(Entry and Entry.Stage) or 1))
	local Progress = math.max(0, tonumber(Entry and Entry.Progress) or 0)

	-- Past the last stage means the whole ladder is done: there is nothing further to claim, so the
	-- card shows the final stage complete rather than a blank.
	local Finished = StageIndex > #Definition.Stages
	local Stage = Definition.Stages[math.min(StageIndex, #Definition.Stages)]

	local Needed = tonumber(Stage.Needed) or 1
	local Ready = Finished or Progress >= Needed

	local Title = Card:FindFirstChild("Title")
	if Title then
		Title.Text = Definition.DisplayName or Name
	end

	local Desc = Card:FindFirstChild("Desc")
	if Desc then
		Desc.Text = Definition.Description or ""
	end

	local Icon = Card:FindFirstChild("Icon")
	if Icon and Definition.Icon and Definition.Icon ~= "" then
		Icon.Image = Definition.Icon
	end

	local Counter = Card:FindFirstChild("Counter")
	if Counter then
		Counter.Text = Finished and (Needed .. "/" .. Needed)
			or (math.min(Progress, Needed) .. "/" .. Needed)
	end

	-- The CLIP carries the progress width, not the fill.
	--
	-- Fill is a full-width rounded bar and Clip cuts it off - so the fill keeps its bevel at both
	-- ends and the clip crops it flat at the progress point. Sizing the FILL instead squashed the
	-- rounded end inward and made the bevel look wrong.
	local Clip = Card:FindFirstChild("Clip", true)
	if Clip then
		Clip.Size = UDim2.fromScale(Finished and 1 or math.clamp(Progress / Needed, 0, 1), 1)

		local Fill = Clip:FindFirstChild("Fill")
		if Fill then
			Fill.Size = UDim2.fromScale(1, 1)
		end
	end

	-- PIPS AND REWARD TILES ARE REBUILT ONLY WHEN THE STAGE CHANGES (v3.9.250). Both depend on nothing but
	-- the stage, yet every state push - every two seconds, for EVERY card - destroyed and re-cloned all of
	-- them. The live error report caught that exhausting a slow client's script budget inside PaintCard
	-- ("Script timeout ... AchievementMenuController:516, PaintCard"). The bar, counter and cover above
	-- and below still update on every push.
	local RebuildStage = Card:GetAttribute("_PaintedStage") ~= StageIndex
	if RebuildStage then
		Card:SetAttribute("_PaintedStage", StageIndex)
	end

	-- One pip per stage, lit up to the one being worked on.
	local DotHold = Card:FindFirstChild("DotHold")
	local DotTemplate = DotHold and DotHold:FindFirstChild("Template")
	if RebuildStage and DotHold and DotTemplate then
		for _, D in ipairs(DotHold:GetChildren()) do
			if D:IsA("Frame") and D ~= DotTemplate then
				D:Destroy()
			end
		end

		for I = 1, #Definition.Stages do
			local Dot = DotTemplate:Clone()
			Dot.Name = "Dot" .. I
			Dot.Visible = true
			Dot.LayoutOrder = I
			Dot.Size = UDim2.fromScale(1 / (#Definition.Stages + 1), 1)

			local Gradient = Dot:FindFirstChildOfClass("UIGradient")
			if I <= StageIndex then
				Dot.BackgroundColor3 = Color3.new(1, 1, 1)
				if not Gradient then
					Gradient = Instance.new("UIGradient")
					Gradient.Parent = Dot
				end
				Gradient.Color = LitDotGradient
				Gradient.Rotation = -90
			else
				-- The gradient is REMOVED rather than recoloured: it multiplies with the background, so
				-- leaving it on a grey dot makes it read as half-lit.
				if Gradient then
					Gradient:Destroy()
				end
				Dot.BackgroundColor3 = UnlitDotColour
			end

			Dot.Parent = DotHold
		end
	end

	-- the rewards
	local RewardHold = Card:FindFirstChild("Hold")
	local RewardTemplate = RewardHold and RewardHold:FindFirstChild("Template")
	if RebuildStage and RewardHold and RewardTemplate then
		-- Forced hidden rather than trusted: a template left visible in StarterGui would render as a
		-- duplicate tile on every card, which is exactly what happened.
		RewardTemplate.Visible = false

		for _, D in ipairs(RewardHold:GetChildren()) do
			if D:IsA("Frame") and D ~= RewardTemplate then
				D:Destroy()
			end
		end

		local Order = 0
		for Item, Count in pairs(Stage.Rewards or {}) do
			Order += 1
			local Reward = RewardTemplate:Clone()
			Reward.Name = "Reward" .. Order
			Reward.Visible = true
			Reward.LayoutOrder = Order

			local CatalogEntry = ItemCatalog.Items[Item]
			local RewardIcon = Reward:FindFirstChild("Icon", true)
			if RewardIcon then
				local CurrencyImage = AchievementCatalog.CurrencyIcons and AchievementCatalog.CurrencyIcons[Item]
				RewardIcon.Image = (CatalogEntry and CatalogEntry.Image) or CurrencyImage or CashIcon
			end

			local Header = Reward:FindFirstChild("Header")
			if Header then
				Header.Text = "x" .. tostring(Count)
			end

			-- An ITEM takes its rarity gradient; CASH keeps the authored gold, since currency has no
			-- tier.
			local Inner = Reward:FindFirstChild("Inner")
			if Inner and CatalogEntry then
				local Tier = RarityConfig.Get(CatalogEntry.Rarity)
				local Gradient = Inner:FindFirstChildOfClass("UIGradient")
				if not Gradient then
					Gradient = Instance.new("UIGradient")
					Gradient.Parent = Inner
				end
				Gradient.Color = Tier.CardGradient
				Gradient.Rotation = Tier.CardGradientRotation

				local Stroke = Inner:FindFirstChildOfClass("UIStroke")
				if Stroke then
					Stroke.Color = Tier.CardStroke
				end
			end

			Reward.Parent = RewardHold
		end
	end

	-- the claim cover
	local Completed = Card:FindFirstChild("Completed")
	if Completed then
		Completed.Visible = Ready and not Finished
	end

	local RewardStrip = Card:FindFirstChild("Hold")
	if RewardStrip then
		RewardStrip.Position = (Ready and not Finished) and RewardPositionClaimable
			or RewardPositionInProgress
	end

	-- Pips, bar and counter are hidden while the claim cover is up: a finished card is about the
	-- reward, not the ladder already climbed.
	for _, ChildName in ipairs({ "DotHold", "Bar", "Counter" }) do
		local Child = Card:FindFirstChild(ChildName)
		if Child then
			Child.Visible = not (Ready and not Finished)
		end
	end
end

-- Binding the bar button, RE-RUNNABLY.
--
-- RivetUI has ResetOnSpawn = true, so PlayerGui destroys and re-clones that whole ScreenGui - and this
-- button with it - on every respawn. A connection made once in Start dies with the first death and the
-- button is inert for the rest of the session: it works, then silently stops.
--
-- Same trap and the same cure as InventoryController and UpgradesController, which both already do
-- this. This one was missed.
local BoundConnection = nil

local function BindBarButton()
	if not Menu then
		return
	end

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local RivetUI = PlayerGui:WaitForChild("RivetUI", 15)
	local GameBars = RivetUI and RivetUI:WaitForChild("GameBars", 10)
	local Bar = GameBars and GameBars:WaitForChild("BottomBar", 10)
	local Button = Bar and Bar:WaitForChild("Achievements", 10)
	local Actual = Button and Button:WaitForChild("ActualButton", 10)
	if not Actual then
		return
	end

	-- A rebind that yielded long enough for ANOTHER respawn would bind an already-replaced RivetUI,
	-- leaving the live one inert - the exact failure this exists to prevent.
	if RivetUI.Parent ~= PlayerGui then
		return
	end

	if BoundConnection then
		BoundConnection:Disconnect()
	end

	-- Repointed at the FRESH button, or the icon and badge would keep writing to the dead one.
	BarButton = Button

	-- The clone is authored closed, but the MENU is not reset on spawn and may still be open behind it.
	SetButtonIcon(Menu.Visible)

	local Scale = Button:FindFirstChildOfClass("UIScale")
	MenuController.Buttonize(Actual, Scale or Button, HoverScale, ButtonOptions)

	BoundConnection = Actual.Activated:Connect(function()
		Menu.Visible = not Menu.Visible

		-- The same burst the inventory and upgrades buttons use, from the shared helper.
		pcall(function()
			ButtonSparkle.Burst(Button, 3, 0.45)
		end)

		if Menu.Visible then
			Notify.MenuOpen()

			-- Scrolled on OPEN too: anything that became claimable while the menu was shut would
			-- otherwise sit unnoticed further down the list.
			ScrollToClaimable(Menu, MenuCards)
		else
			Notify.MenuClose()
		end
	end)
end

function AchievementMenuController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		Menu = GameUI and GameUI:WaitForChild("AchievementsMenu", 10)
		if not Menu then
			return
		end

		local RivetUI = PlayerGui:WaitForChild("RivetUI", 20)
		local GameBars = RivetUI and RivetUI:WaitForChild("GameBars", 10)
		local Bar = GameBars and GameBars:WaitForChild("BottomBar", 10)
		BarButton = Bar and Bar:WaitForChild("Achievements", 10)
		if not BarButton then
			return
		end

		-- Resolved BEFORE the cards are built: Repaint is connected during that, and StateRemote
		-- was being assigned afterwards - so the connect ran against nil and the menu never opened.
		local Communication = game:GetService("ReplicatedStorage"):WaitForChild("Communication")
		local Achievements = Communication:WaitForChild("GAME"):WaitForChild("Achievements")
		CollectRemote = Achievements:WaitForChild("Collect")
		StateRemote = Achievements:WaitForChild("State")

		Menu.Visible = false
		SetButtonIcon(false)

		local Hold = Menu.Inner.ScrollingFrame.Hold
		local Template = Hold:FindFirstChild("CardTemplate")

		-- THE SCROLL LENGTH IS SET FROM THE GRID (v3.9.408) [Marc: "in the achievement UI i can't see the 4
		-- circles that show the progress i think the scrollframe cuts it short"]. AutomaticCanvasSize
		-- measured the canvas 9 px SHORT of the grid (1931 vs 1940) - the cells overflow Hold, which is only
		-- window-sized - and each card's DotHold hangs half its height below the card on top of that. So the
		-- last row lost its bottom edge and its four progress circles. The canvas is now the grid's own
		-- height plus room for the circles, re-fitted whenever the grid or the window changes size. Cells
		-- are sized off Hold (the window), not the canvas, so this cannot feed back into itself.
		do
			local Scroll = Menu.Inner.ScrollingFrame
			local Grid = Hold:FindFirstChildOfClass("UIGridLayout")
			if Grid then
				-- The row gap is authored as a SCALE of Hold, and Hold follows the canvas once the canvas is
				-- set by hand - so the gap would grow with the canvas and the canvas with the gap (measured:
				-- 190 px between rows). It is turned into pixels off the WINDOW height instead, which is what
				-- the authored scale amounted to while the canvas was automatic (0.06 of 356 = 21 px).
				local AuthoredGap = Grid.CellPadding
				local function FitCanvas()
					local Window = Scroll.AbsoluteSize.Y
					Grid.CellPadding = UDim2.new(AuthoredGap.X.Scale, AuthoredGap.X.Offset, 0,
						math.floor(AuthoredGap.Y.Scale * Window + AuthoredGap.Y.Offset + 0.5))
					-- The circles: DotHold is 10% of a card tall and centred on its bottom edge, so half of it
					-- overhangs. Plus a little air so the last row does not sit on the frame's edge.
					local CellHeight = Grid.AbsoluteCellSize.Y
					local Overhang = math.ceil(CellHeight * 0.05) + 12
					Scroll.AutomaticCanvasSize = Enum.AutomaticSize.None
					Scroll.CanvasSize = UDim2.fromOffset(0, math.ceil(Grid.AbsoluteContentSize.Y) + Overhang)
				end
				Grid:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(FitCanvas)
				Scroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(FitCanvas)
				FitCanvas()
			end
		end

		-- The samples I built by hand go; the TEMPLATE stays, since it is what the styling lives on.
		for _, Child in ipairs(Hold:GetChildren()) do
			if Child:IsA("Frame") and Child ~= Template then
				Child:Destroy()
			end
		end

		if not Template then
			return
		end

		-- One card per achievement, built once and repainted thereafter.
		--
		-- Rebuilding on every state change would drop the Buttonize connections and restart any
		-- hover mid-motion, so the cards are made once and only their contents change.
		local Cards = {}
		MenuCards = Cards
		local Order = 0
		for Name, Definition in pairs(AchievementCatalog.Definitions) do
			Order += 1
			local Card = Template:Clone()
			Card.Name = Name
			Card.Visible = true
			Card.LayoutOrder = Order
			Card.Parent = Hold
			Cards[Name] = Card

			local Completed = Card:FindFirstChild("Completed")
			local ClaimButton = Completed and Completed:FindFirstChild("Button")
			local Actual = ClaimButton and ClaimButton:FindFirstChild("ActualButton")
			if Actual then
				local Scale = ClaimButton:FindFirstChildOfClass("UIScale")
				MenuController.Buttonize(Actual, Scale or ClaimButton, HoverScale, ButtonOptions)

				Actual.Activated:Connect(function()
					-- The server decides whether this is claimable; the cover only means it LOOKS ready.
					CollectRemote:FireServer(Name)
				end)
			end
		end

		-- Which achievements were already claimable last time state arrived.
		--
		-- Without this the banner would fire on every push - every two seconds - for as long as a
		-- reward sat unclaimed. It has to announce the TRANSITION into claimable, not the state.
		local WasClaimable = {}
		local HasSeenState = false

		local function Repaint(Data)
			local Claimable = 0
			local Finished = 0
			local NowClaimable = {}

			for Name, Definition in pairs(AchievementCatalog.Definitions) do
				local Card = Cards[Name]
				if Card then
					local Entry = Data and Data[Name]
					PaintCard(Card, Name, Definition, Entry)

					local StageIndex = math.max(1, math.floor(tonumber(Entry and Entry.Stage) or 1))
					if StageIndex > #Definition.Stages then
						Finished += 1
					else
						local Stage = Definition.Stages[StageIndex]
						if (tonumber(Entry and Entry.Progress) or 0) >= (tonumber(Stage.Needed) or 1) then
							Claimable += 1
							NowClaimable[Name] = true

							-- Announced only on the transition, and never on the FIRST state of a
							-- session: a player rejoining with three rewards banked would otherwise
							-- be shown three banners for things they earned days ago.
							if HasSeenState and not WasClaimable[Name] then
								-- QUEUED, not shown directly.
								--
								-- This banner used to draw itself the moment it fired, so an achievement
								-- landing at the same time as a plot or material unlock put two banners
								-- in the same screen space at once. Its own token guard only stopped a
								-- SECOND ACHIEVEMENT colliding with the first - it knew nothing about
								-- the other banners.
								local DisplayName = Definition.DisplayName or Name
								BannerQueue.Enqueue({
									Priority = BannerQueue.Priority.AchievementUnlock,
									-- 3s hold plus the 0.45s fade the function itself uses.
									Seconds = 3.45,
									Show = function()
										ShowUnlockBanner(DisplayName)
									end,
								})
							end
						end
					end
				end
			end

			WasClaimable = NowClaimable
			HasSeenState = true

			SetBadge(Claimable)

			-- Only while the menu is OPEN.
			--
			-- State arrives every two seconds whether you are looking or not; scrolling a hidden list
			-- does nothing useful and would fight you if you had scrolled somewhere yourself and then
			-- closed it.
			if Menu.Visible then
				ScrollToClaimable(Menu, Cards)
			end

			local Header = Menu.Inner:FindFirstChild("Completed")
			if Header then
				-- Shows what is CLAIMABLE when there is anything to claim, and the completed count
				-- otherwise: a number you can act on beats a number you cannot.
				local Total = 0
				for _ in pairs(AchievementCatalog.Definitions) do
					Total += 1
				end
				Header.Text = (Claimable > 0) and (Claimable .. " READY TO CLAIM")
					or (Finished .. " / " .. Total .. " COMPLETED")
			end
		end

		-- Painted immediately from nothing, so the menu reads 0/N rather than the template's
		-- placeholder text before the first state arrives.
		Repaint(nil)

		StateRemote.OnClientEvent:Connect(Repaint)

		local Actual = BarButton:FindFirstChild("ActualButton")
		if Actual then
			BindBarButton()

			-- Rebound when RivetUI is re-cloned after a respawn. task.defer so the new ScreenGui's
			-- children have finished replicating before the button is resolved out of it.
			PlayerGui.ChildAdded:Connect(function(Child)
				if Child.Name == "RivetUI" then
					task.defer(BindBarButton)
				end
			end)
		end

		local Close = Menu:FindFirstChild("Close")
		if Close then
			MenuController.Buttonize(Close, Close, HoverScale, ButtonOptions)
			Close.Activated:Connect(function()
				Menu.Visible = false
				Notify.MenuClose()
			end)
		end

		-- The icon follows the MENU, not the click.
		Menu:GetPropertyChangedSignal("Visible"):Connect(function()
			SetButtonIcon(Menu.Visible)
		end)
	end)
end

return AchievementMenuController
