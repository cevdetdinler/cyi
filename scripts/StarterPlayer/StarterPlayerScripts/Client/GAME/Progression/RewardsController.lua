-- RewardsController.luau
-- The Rewards button on the right bar, and the two-track menu it opens.
--
-- Mirrors AchievementMenuController: the badge is the same '!' frame, the button icon follows the
-- MENU's Visible property rather than the click (so menu exclusivity or a respawn cannot leave the
-- open icon over a closed menu), and Buttonize does the hover.
--
-- The client DRAWS; it does not decide. Every card's claimable state comes from the server's state
-- push, and a claim sends an index and nothing else. The one thing computed locally is the countdown,
-- which ticks off the last pushed value rather than costing a remote per second.
--
-- API:
--   RewardsController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local BannerQueue = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("BannerQueue"))
local ButtonSparkle = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ButtonSparkle"))
local FireworkEffect = require(script.Parent.Parent:WaitForChild("Effects"):WaitForChild("FireworkEffect"))
-- The inventory's hover panel, reused so loot tiles describe an item exactly as the bag does.
local InventoryHintController = require(script.Parent.Parent:WaitForChild("Inventory"):WaitForChild("InventoryHintController"))

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RewardsConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("RewardsConfig"))
-- For the like goal's message and colour, which live beside the other outward-facing config.
local MasterConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("MasterConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local RarityConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("RarityConfig"))
local EnchantmentConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("EnchantmentConfig"))
local AchievementCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("AchievementCatalog"))
local UiSfx = require(Shared:WaitForChild("UiSfx"))
local PlatformUiConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("PlatformUiConfig"))
local KeybindIconManager = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("KeybindIconManager"))
-- Golden / Diamond fish share their base fish's image; the loot banner tints and glints them (v3.9.240).
local ItemVariantStyle = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Inventory"):WaitForChild("ItemVariantStyle"))

local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local REWARDS_ACTION = "GameRewardsToggleGamepad"

local RewardsController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local ClosedIcon = RewardsConfig.ButtonIcon
local OpenIcon = RewardsConfig.ButtonPressedIcon
local CurrencyIcon = AchievementCatalog.CurrencyIcon or ""
-- GEMS (v3.9.395): the daily and timed tracks pay Gems now, and everything below assumed Currency meant
-- Cash - a gem reward drew the cash icon and a "$". Same image as the wallet bar's GemsHold.
local GemIcon = "rbxassetid://111201659987970"

local HoverScale = 1.08
local ButtonOptions = { IconRotation = false }

-- Degrees per second for every sunburst - the one behind the bar button and the one behind each
-- claimable gift. Slow: it is a glow that happens to turn, not a spinner.
local SunburstSpeed = 18

-- FIREWORKS, the same shared effect the Thank You popup and the achievement reward use, so a change to
-- how a firework looks lands everywhere at once.
--
-- Ringed EVENLY around the player rather than scattered: several random points can land almost on top
-- of each other and read as one firework instead of several. Staggered for the same reason - all of
-- them bursting on one frame is a single large bang.
-- Two, not five. Five ringed around the character read as a barrage for something that happens
-- twelve times a day; a pair still says "celebration" without taking over the screen.
local FireworkCount = 2
local FireworkSpread = 9

-- How high they climb before bursting. 16 put the bursts up near the top of the screen, well above the
-- gift you just opened; this keeps them in view around the character.
--
-- In config rather than here so the height can be tuned without a code change.
local function FireworkHeight()
	return tonumber(RewardsConfig.FireworkLaunchStuds) or 10
end

local function FireworkStartHeight()
	return tonumber(RewardsConfig.FireworkStartHeight) or 1
end

local function PlayFireworks()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end

	local Origin = Root.Position

	for Index = 1, FireworkCount do
		local Angle = (math.pi * 2) * ((Index - 1) / FireworkCount)
		local Offset = Vector3.new(math.cos(Angle) * FireworkSpread, 0, math.sin(Angle) * FireworkSpread)

		FireworkEffect.Play(Origin + Offset, {
			AssetFolder = "FX_Assets",
			AssetName = "Firework",
			Count = 1,
			StartHeight = FireworkStartHeight(),
			LaunchStuds = FireworkHeight(),
			-- Shorter climb for a shorter distance, or they crawl up and hang there.
			LaunchSeconds = 0.3,
			BurstSeconds = 0.25,
			FlySeconds = 0.4,
			SpreadStuds = 0,
			StaggerSeconds = Index * 0.1,
			HeightVariance = 0,
		})
	end
end
local Menu = nil
local BarButton = nil
local ClaimRemote = nil
local Banner = nil
local BannerToken = 0
-- The authored Loot! heading, captured on first use so an overridden one can be restored.
local DefaultBannerTitle = nil
local Tabs = { Timed = nil, Daily = nil }
local Sections = { Timed = nil, Daily = nil }
local Templates = { Timed = nil, Daily = nil }
local Cards = { Timed = {}, Daily = {} }

local ActiveTrack = "Timed"
local LastState = nil

-- Bumped every time the menu's Visible changes, whoever changed it - the bar button, the Close button,
-- the gamepad key, menu exclusivity. A claim's delayed close snapshots it and compares before acting,
-- so it can tell that the player has taken the menu somewhere in the meantime and leave it alone.
local MenuToken = 0

-- Every GameUI menu in this codebase toggles Visible directly rather than going through
-- MenuController.OpenUI, and it has to.
--
-- OpenUI bails unless the frame is in OriginalMenuPositions, and that table is filled once at startup
-- from the children of RivetUI.Menus. RewardsMenu lives in GameUI, so it is not in there and every
-- ToggleUI call was returning before it did anything. AchievementMenuController, MerchantController
-- and the rest all set Visible by hand for the same reason.
local function SetMenuOpen(IsOpen, Silent)
	if not Menu then
		return
	end

	local WasOpen = Menu.Visible
	Menu.Visible = IsOpen

	-- Only on a real change, so a repaint or a close-on-claim that was already shut stays silent.
	if IsOpen ~= WasOpen and not Silent then
		pcall(UiSfx.Play, IsOpen and (RewardsConfig.OpenSoundName or "MenuPopUp")
			or (RewardsConfig.CloseSoundName or "MenuCancel"))
	end
end

-- Set when the state arrives, counted down locally. os.clock rather than the server value so the
-- display keeps moving between pushes, which are minutes apart.
local WindowDeadline = nil

-- The server's playtime figure, advanced locally between pushes.
--
-- Playtime accrues in real time for anyone actually in the server, so the client can carry it forward
-- honestly rather than freezing every card timer until the next push - which is minutes away, and
-- would make a countdown that visibly does not count.
local Playtime = 0

-- Declared before anything closes over it - the trap this codebase has hit repeatedly.
local function SetButtonIcon(IsOpen)
	local Icon = BarButton and BarButton:FindFirstChild("Icon")
	if Icon then
		Icon.Image = IsOpen and OpenIcon or ClosedIcon
	end
end

-- The '!' on the bar button, and the burst behind it.
--
-- Both move together on purpose. A sunburst that is always on is decoration and the button looks
-- identical whether or not anything is waiting; tied to the same condition as the badge, it becomes
-- the thing that catches your eye from across the screen and the badge just confirms it.
local function SetBadge(HasClaimable)
	local Ready = HasClaimable == true

	local Badge = BarButton and BarButton:FindFirstChild("Badge")
	if Badge then
		Badge.Visible = Ready
	end

	local Sunburst = BarButton and BarButton:FindFirstChild("Sunburst")
	if Sunburst then
		Sunburst.Visible = Ready
	end
end

-- The mark on a TAB, so an open menu still says which track is waiting. The bar button only says
-- "something" - once you are inside, that is no longer the useful question.
local function SetTabBadge(Track, HasClaimable)
	local Tab = Tabs[Track]
	local Badge = Tab and Tab:FindFirstChild("Badge")
	if Badge then
		Badge.Visible = HasClaimable == true
	end
end

-- FORMATTING ---------------------------------------------------------------------------------------

local function FormatDuration(Seconds)
	Seconds = math.max(math.floor(tonumber(Seconds) or 0), 0)

	if Seconds < 60 then
		return Seconds .. "S"
	end

	local Minutes = math.floor(Seconds / 60)
	if Minutes < 60 then
		return Minutes .. " MIN"
	end

	local Hours = Minutes / 60
	-- Trimmed rather than rounded: 1.5 reads as "1.5 HR", 2.0 reads as "2 HR".
	if Hours % 1 == 0 then
		return math.floor(Hours) .. " HR"
	end

	return string.format("%.1f HR", Hours)
end

local function FormatClock(Seconds)
	Seconds = math.max(math.floor(tonumber(Seconds) or 0), 0)
	local Hours = math.floor(Seconds / 3600)
	local Minutes = math.floor((Seconds % 3600) / 60)
	local Rest = Seconds % 60

	if Hours > 0 then
		return string.format("%d:%02d:%02d", Hours, Minutes, Rest)
	end

	return string.format("%d:%02d", Minutes, Rest)
end

local function FormatAmount(Reward)
	local Amount = tonumber(Reward.Amount) or 1
	if Reward.Type == "Currency" then
		-- Thousands separators, because 12000 and 1200 are one glance apart otherwise.
		local Text = tostring(math.floor(Amount))
		while true do
			local Replaced
			Text, Replaced = Text:gsub("^(%-?%d+)(%d%d%d)", "%1,%2")
			if Replaced == 0 then
				break
			end
		end
		if Reward.Name == "Gems" then
			return Text .. " Gems"
		end
		return "$" .. Text
	end

	return "x" .. tostring(math.floor(Amount))
end

-- An ENCHANT reward (v3.9.400) is drawn from EnchantmentConfig, not the item catalogue: its image and its rarity.
local function EnchantEntry(Reward)
	return Reward.Type == "Enchant" and EnchantmentConfig.Get(Reward.Name) or nil
end

local function RewardRarity(Reward)
	local Entry = EnchantEntry(Reward) or ((Reward.Type ~= "Currency") and ItemCatalog.Items[Reward.Name]) or nil
	return Entry and Entry.Rarity or RarityConfig.Default
end

local function RewardIcon(Reward)
	if Reward.Type == "Currency" then
		return Reward.Name == "Gems" and GemIcon or CurrencyIcon
	end
	local Enchant = EnchantEntry(Reward)
	if Enchant then
		return Enchant.Image or ""
	end

	local Entry = ItemCatalog.Items[Reward.Name]
	return (Entry and Entry.Image) or ""
end

-- CARDS --------------------------------------------------------------------------------------------

-- One card, reused across refreshes. Rebuilding the grid every push would drop the scroll position
-- and restart every Buttonize tween mid-hover.
--
-- The two tracks no longer share a shape: TIMED is a grid of gift boxes with the button on the whole
-- tile, DAILY is still the merchant-style card with a CLAIM button inside it. So the press target is
-- looked up rather than assumed.
local function ClaimTarget(Card)
	local Direct = Card:FindFirstChild("ActualButton")
	if Direct then
		return Direct, Card:FindFirstChildOfClass("UIScale") or Card
	end

	local Button = Card:FindFirstChild("ClaimButton")
	if Button then
		return Button:FindFirstChild("ActualButton"), Button:FindFirstChildOfClass("UIScale") or Button
	end

	return nil, nil
end

-- Reasserts the claim button's authored look from config.
--
-- Belt and braces: the template already carries these, but the styling has been lost twice to things
-- overwriting the template, and a button that silently reverts to a default green is worse than one
-- extra assignment per card.
local function StyleClaimButton(Button)
	local Style = RewardsConfig.ClaimButtonStyle
	if not Button or type(Style) ~= "table" then
		return
	end

	Button.BackgroundColor3 = Style.Background

	local Gradient = Button:FindFirstChildOfClass("UIGradient")
	if Gradient then
		Gradient.Color = ColorSequence.new(Style.GradientTop, Style.GradientBottom)
		Gradient.Rotation = Style.GradientRotation
	end

	-- Strokes in SCALE (v3.9.483): a share of the button's shorter side, and of the label's text size.
	local Stroke = Button:FindFirstChildOfClass("UIStroke")
	if Stroke then
		Stroke.Color = Style.Stroke
		Stroke.StrokeSizingMode = Enum.StrokeSizingMode.ScaledSize
		Stroke.Thickness = Style.StrokeScale
	end

	local Label = Button:FindFirstChild("TextLabel")
	local TextStroke = Label and Label:FindFirstChildOfClass("UIStroke")
	if TextStroke then
		TextStroke.Color = Style.TextStroke or Style.Stroke
		TextStroke.StrokeSizingMode = Enum.StrokeSizingMode.ScaledSize
		TextStroke.Thickness = Style.TextStrokeScale or Style.StrokeScale
	end
end

-- The star burst the bottom-bar buttons use, shared rather than re-grown here so a change to how a
-- sparkle looks lands on the inventory, achievements, upgrades and rewards buttons at once.
--
-- Emitted into the FRAME, not the ActualButton inside it: ButtonSparkle parents the stars to whatever
-- it is handed, and an invisible full-size button would scatter them from the wrong bounds.
--
-- pcall'd everywhere it is called - a sparkle that throws must never take a claim with it.
local SparkleCount = 6
local SparkleScale = 0.55

local function Sparkle(Frame)
	if Frame then
		pcall(ButtonSparkle.Burst, Frame, SparkleCount, SparkleScale)
	end
end

local function GetCard(Track, Index)
	local Existing = Cards[Track][Index]
	if Existing then
		return Existing
	end

	local Card = Templates[Track]:Clone()
	Card.Name = Track .. Index
	Card.Visible = true
	Card.LayoutOrder = Index
	Card.Parent = Templates[Track].Parent

	local Actual, Scale = ClaimTarget(Card)
	if Actual then
		MenuController.Buttonize(Actual, Scale, HoverScale, ButtonOptions)
		Actual.Activated:Connect(function()
			-- The KEY is read off the card at press time rather than captured here, because a card is
			-- reused for a different index when the daily window slides.
			local Key = Card:GetAttribute("ClaimKey")
			if not Key or not ClaimRemote then
				return
			end

			-- A gift tile is clickable everywhere, including while it is still counting down. Refusing
			-- here rather than firing keeps a locked press from costing a round trip and a state push.
			if Card:GetAttribute("State") ~= "Claimable" then
				return
			end

			pcall(UiSfx.PlayClick)

			-- On the press, not on the server's answer. A burst that waits on the round trip reads as
			-- lag on a button that has already been pushed.
			--
			-- The DAILY card sparkles from its claim button; a TIMED gift has no button, so the whole
			-- tile is the target.
			Sparkle(Card:FindFirstChild("ClaimButton") or Card)

			ClaimRemote:FireServer(Track, Key)
		end)
	end

	Cards[Track][Index] = Card
	StyleClaimButton(Card:FindFirstChild("ClaimButton"))
	return Card
end

-- A TIMED gift. State is "Claimable", "Locked" or "Claimed".
--
-- The box carries everything: no title, no amount, no cover. What is INSIDE is deliberately not shown
-- - it is a gift you open, so the label is the countdown, then the invitation, then nothing.
local ClaimedTint = Color3.fromRGB(120, 120, 130)

-- Drives the donut. Progress is 0 to 1 of the way to THIS gift's threshold.
--
-- The ring is 32 pips laid on a circle, lit in order from twelve o'clock. Pips rather than a rotating
-- half-ring: Roblox stops clipping once a ClipsDescendants frame is spun by a rotated ancestor, which
-- silently made every ring read as full. A rotating half-ring needs a half-ring IMAGE to rotate, and
-- there is no ring asset in the place.
local RingLit = Color3.fromRGB(13, 255, 0)
local RingDim = Color3.fromRGB(24, 28, 44)
local RingDimTransparency = 0.45

local function SetRing(Card, Progress)
	local Ring = Card:FindFirstChild("Ring")
	if not Ring then
		return
	end

	local Segments = Ring:GetAttribute("Segments") or 0
	if Segments < 1 then
		return
	end

	Progress = math.clamp(tonumber(Progress) or 0, 0, 1)

	-- Rounded UP, so any progress at all lights the first pip. A ring that reads as completely empty
	-- after the player has been here twenty minutes is worse than one pip of encouragement.
	local Lit = math.ceil(Progress * Segments)
	if Progress <= 0 then
		Lit = 0
	end

	for Index = 1, Segments do
		local Pip = Ring:FindFirstChild("Pip" .. Index)
		if Pip then
			local IsLit = Index <= Lit
			Pip.BackgroundColor3 = IsLit and RingLit or RingDim
			Pip.BackgroundTransparency = IsLit and 0 or RingDimTransparency
		end
	end
end

-- Check and Sunburst are authored in SCALE on the template and must stay that way. Both were
-- originally dropped in at their source image's PIXEL size - a 600px tick and a 343px burst - on a
-- card that measures ~116px. The tick covered a third of the menu and buried the two cards next to
-- it; nothing here resizes them, so the template is the only place that number lives.
local function PaintGift(Card, State, TimerText, Progress, IconAsset)
	Card:SetAttribute("State", State)

	local Icon = Card.Icon
	local Label = Card.Label
	local Check = Card:FindFirstChild("Check")
	local Ring = Card:FindFirstChild("Ring")
	local Sunburst = Card:FindFirstChild("Sunburst")

	-- Per-gift box art. Set before the state branches, so a repaint that only changes state keeps
	-- whatever image the card already had rather than reverting to the template's.
	if IconAsset and IconAsset ~= "" then
		Icon.Image = IconAsset
	end

	if State == "Claimed" then
		-- Greyed rather than hidden: an empty slot reads as broken, a grey box with a tick reads as
		-- done. The ring goes with it - a full donut on an opened gift is just noise.
		Icon.ImageColor3 = ClaimedTint
		Icon.ImageTransparency = 0.35
		Label.Text = ""
		if Check then
			Check.Visible = true
		end
		if Ring then
			Ring.Visible = false
		end
		if Sunburst then
			Sunburst.Visible = false
		end
		return
	end

	Icon.ImageColor3 = Color3.new(1, 1, 1)
	Icon.ImageTransparency = 0
	if Check then
		Check.Visible = false
	end
	if Ring then
		Ring.Visible = true
	end

	local IsReady = (State == "Claimable")
	if Sunburst then
		-- Only behind a gift you can actually open. On every tile it would be wallpaper; on one it is
		-- the thing your eye goes to.
		Sunburst.Visible = IsReady
	end

	if IsReady then
		Label.Text = "CLAIM!"
		SetRing(Card, 1)
	else
		Label.Text = TimerText or ""
		SetRing(Card, Progress or 0)
	end
end

-- Paints a DAILY card's background in the rarity of what it holds, using the same
-- CardGradient/CardStroke the merchant, garden and achievement cards use - so a Legendary day looks
-- Legendary everywhere in the game, not just here.
--
-- Cash has no tier and takes the default rather than being forced into one.
local function PaintRarity(Card, Reward)
	local Tier = RarityConfig.Get(RewardRarity(Reward))

	-- The ROOT gradient and stroke, not the BackgroundGradient overlay: that one is a dotted texture
	-- sitting on top at 0.65 transparency, and tinting it would wash the colour out to nothing.
	local Gradient = Card:FindFirstChildOfClass("UIGradient")
	if Gradient then
		Gradient.Color = Tier.CardGradient
		Gradient.Rotation = Tier.CardGradientRotation
	end

	local Stroke = Card:FindFirstChildOfClass("UIStroke")
	if Stroke then
		Stroke.Color = Tier.CardStroke
	end
end

-- A DAILY card. Three layouts, not one.
--
-- Only a CLAIMABLE card has a button, and on the other two that space was left empty - the icon and
-- amount sat high with a fifth of the card doing nothing under them. So the content drops into the
-- middle when there is no button to make room for.
--
-- On a CLAIMED card the amount is hidden outright: the cover's CLAIMED sits along the bottom and the
-- two were landing on each other. What a day paid out stops being useful once you have taken it.
-- The card is LANDSCAPE - wider than tall - so the icon is sized off the card's height rather than
-- its width, or it would grow with the card and swallow the title and the button.
local ClaimableIconPosition = UDim2.fromScale(0.5, 0.44)
local ClaimableIconSize = UDim2.fromScale(0.34, 0.38)
local CentredIconPosition = UDim2.fromScale(0.5, 0.52)
local CentredIconSize = UDim2.fromScale(0.40, 0.46)

-- THE REST OF A DAY'S REWARDS, DRAWN (v3.9.396) [Marc: "instead of putting +2 you should show the other
-- rewards in a smaller frame beside the main reward"]. A column of small tiles on the card's LEFT - the
-- left because the amount sits bottom-RIGHT on a claimable card - with the main icon nudged right to
-- make room. At most MaxExtraTiles are drawn; anything past that still reads as "+N" on the last tile.
-- Hidden on a claimed card, like the amount. Built from the client's own RewardsConfig, so a day the
-- server describes differently (a test override) falls back to the old "+N".
local MaxExtraTiles = 2
local ExtrasColumnX = 0.06
local ShiftedIconX = 0.57

local function ShortAmount(Reward)
	local Amount = math.floor(tonumber(Reward.Amount) or 1)
	if Reward.Type ~= "Currency" then
		return "x" .. Amount
	end
	local Text = Amount >= 1000000 and string.format("%.1fM", Amount / 1000000)
		or Amount >= 10000 and string.format("%dK", Amount // 1000)
		or Amount >= 1000 and string.format("%.1fK", Amount / 1000)
		or tostring(Amount)
	Text = Text:gsub("%.0([KM])", "%1")
	return (Reward.Name == "Cash" and "$" or "") .. Text
end

local function PaintExtras(Card, Extras, Visible, IconY, IconHeight)
	local Column = Card:FindFirstChild("Extras")
	local Key = ""
	for _, Extra in ipairs(Extras or {}) do
		Key ..= tostring(Extra.Name) .. ":" .. tostring(Extra.Amount) .. ";"
	end

	if Key == "" then
		if Column then
			Column.Visible = false
		end
		return false
	end

	if not Column then
		Column = Instance.new("Frame")
		Column.Name = "Extras"
		Column.BackgroundTransparency = 1
		Column.AnchorPoint = Vector2.new(0, 0.5)
		Column.ZIndex = 6
		local List = Instance.new("UIListLayout")
		List.FillDirection = Enum.FillDirection.Vertical
		List.VerticalAlignment = Enum.VerticalAlignment.Center
		List.HorizontalAlignment = Enum.HorizontalAlignment.Left
		List.SortOrder = Enum.SortOrder.LayoutOrder
		List.Padding = UDim.new(0.06, 0)
		List.Parent = Column
		Column.Parent = Card
	end

	Column.Position = UDim2.fromScale(ExtrasColumnX, IconY)
	-- 1.3x the main icon's height: two tiles at the icon's own height read too small to make out.
	Column.Size = UDim2.fromScale(0.3, math.min(IconHeight * 1.3, 0.6))
	Column.Visible = Visible

	if Column:GetAttribute("Key") == Key then
		return true
	end
	Column:SetAttribute("Key", Key)
	for _, Child in ipairs(Column:GetChildren()) do
		if Child:IsA("GuiObject") then
			Child:Destroy()
		end
	end

	local Shown = math.min(#Extras, MaxExtraTiles)
	for Index = 1, Shown do
		local Extra = Extras[Index]
		local Tile = Instance.new("Frame")
		Tile.Name = "Extra" .. Index
		Tile.LayoutOrder = Index
		Tile.ZIndex = 6
		Tile.BackgroundColor3 = Color3.new(0, 0, 0)
		Tile.BackgroundTransparency = 0.72
		-- Square, sized off the column's height so two always fit with the gap.
		Tile.Size = UDim2.fromScale(0, 0.47)
		local Aspect = Instance.new("UIAspectRatioConstraint")
		Aspect.AspectType = Enum.AspectType.ScaleWithParentSize
		Aspect.DominantAxis = Enum.DominantAxis.Height
		Aspect.Parent = Tile
		local Corner = Instance.new("UICorner")
		Corner.CornerRadius = UDim.new(0.2, 0)
		Corner.Parent = Tile

		local Icon = Instance.new("ImageLabel")
		Icon.Name = "Icon"
		Icon.BackgroundTransparency = 1
		Icon.AnchorPoint = Vector2.new(0.5, 0.5)
		Icon.Position = UDim2.fromScale(0.5, 0.45)
		Icon.Size = UDim2.fromScale(0.78, 0.78)
		Icon.ScaleType = Enum.ScaleType.Fit
		Icon.ZIndex = 7
		Icon.Image = RewardIcon(Extra)
		Icon.Parent = Tile
		if Extra.Type ~= "Currency" then
			ItemVariantStyle.Apply(Icon, Extra.Name)
		end

		local Count = Instance.new("TextLabel")
		Count.Name = "Count"
		Count.BackgroundTransparency = 1
		Count.AnchorPoint = Vector2.new(1, 1)
		Count.Position = UDim2.fromScale(1.05, 1.02)
		Count.Size = UDim2.fromScale(1.1, 0.42)
		Count.ZIndex = 8
		Count.Font = Card.Amount.Font
		Count.TextScaled = true
		Count.TextXAlignment = Enum.TextXAlignment.Right
		Count.TextColor3 = Color3.new(1, 1, 1)
		local Outline = Instance.new("UIStroke")
		-- A share of the count's text size (v3.9.483) - what 1.5px drew at 1080p.
		Outline.StrokeSizingMode = Enum.StrokeSizingMode.ScaledSize
		Outline.Thickness = 0.0894
		Outline.Color = Color3.new(0, 0, 0)
		Outline.Parent = Count
		local More = (Index == Shown) and (#Extras - Shown) or 0
		Count.Text = ShortAmount(Extra) .. (More > 0 and (" +" .. More) or "")
		Count.Parent = Tile

		-- The same hover panel the loot banner and the bag use.
		InventoryHintController.BindReward(Tile, Extra)
		Tile.Parent = Column
	end
	return true
end

local function PaintCard(Card, Title, Reward, State, TimerText, ExtraCount, Extras)
	Card:SetAttribute("State", State)
	Card.Title.Text = Title
	Card.Icon.Image = RewardIcon(Reward)

	-- A day can pay more than one thing. With the extras drawn as tiles (above) the amount is just the
	-- headline's; without them it still says how much else is coming, as before.
	local HasExtraTiles = type(Extras) == "table" and #Extras > 0
	local AmountText = FormatAmount(Reward)
	if ExtraCount and ExtraCount > 0 and not HasExtraTiles then
		AmountText = string.format("%s +%d", AmountText, ExtraCount)
	end
	Card.Amount.Text = AmountText

	-- HOVER ON THE DAY'S MAIN REWARD (v3.9.400) [Marc: "and also the hover too for daily rewards"]. Bound to
	-- the ICON, not the card: the extra tiles sit inside the card, and a card-wide bind would win the hover
	-- over them.
	-- Only when it changes: every Bind connects AncestryChanged, and cards repaint on every state push.
	local HintKey = tostring(Reward.Type) .. ":" .. tostring(Reward.Name)
	if Card.Icon:GetAttribute("HintKey") ~= HintKey then
		Card.Icon:SetAttribute("HintKey", HintKey)
		InventoryHintController.BindReward(Card.Icon, Reward)
	end

	PaintRarity(Card, Reward)

	local IsClaimable = (State == "Claimable")
	local IsClaimed = (State == "Claimed")

	Card.ClaimButton.Visible = IsClaimable

	-- Behind the icon, amount and button, on the one day you can actually take. Turned by the same
	-- accumulator as the gift bursts, so the two tabs are in phase with each other.
	local Sunburst = Card:FindFirstChild("Sunburst")
	if Sunburst then
		Sunburst.Visible = IsClaimable
	end

	if IsClaimable then
		Card.Icon.Position = ClaimableIconPosition
		Card.Icon.Size = ClaimableIconSize
		-- Bottom right, tucked just above the button.
		Card.Amount.Visible = true
		Card.Amount.AnchorPoint = Vector2.new(1, 1)
		Card.Amount.Position = UDim2.fromScale(0.95, 0.71)
		Card.Amount.TextXAlignment = Enum.TextXAlignment.Right
	else
		Card.Icon.Position = CentredIconPosition
		Card.Icon.Size = CentredIconSize
		-- Centred under the icon, and gone entirely once the day is claimed.
		Card.Amount.Visible = not IsClaimed
		Card.Amount.AnchorPoint = Vector2.new(0.5, 0.5)
		Card.Amount.Position = UDim2.fromScale(0.5, 0.85)
		Card.Amount.TextXAlignment = Enum.TextXAlignment.Center
	end

	local Timer = Card:FindFirstChild("Timer")
	if Timer then
		Timer.Visible = (State == "Locked") and (TimerText ~= nil)
		if TimerText then
			Timer.Text = TimerText
		end
	end

	local Cover = Card.Cover
	Cover.Visible = IsClaimed
	if IsClaimed then
		Cover.Title.Text = "CLAIMED"
	end

	-- The extra rewards beside the icon, and the icon moved over for them.
	local IconY = Card.Icon.Position.Y.Scale
	if PaintExtras(Card, HasExtraTiles and Extras or nil, not IsClaimed, IconY, Card.Icon.Size.Y.Scale) and not IsClaimed then
		Card.Icon.Position = UDim2.fromScale(ShiftedIconX, IconY)
	end
end

local function RefreshTimed(State)
	local Used = {}
	local ClaimedCount = 0

	for Position, Entry in ipairs(State.Timed) do
		local Card = GetCard("Timed", Position)
		Used[Position] = true
		Card:SetAttribute("ClaimKey", Entry.Index)

		local CardState = "Locked"
		if Entry.Claimed then
			CardState = "Claimed"
			ClaimedCount += 1
		elseif Entry.Unlocked then
			CardState = "Claimable"
		end

		-- Kept on the card so the tick below can count it down without re-reading the state table, and
		-- so a card knows what to do when its own timer reaches zero.
		Card:SetAttribute("UnlockAt", Entry.Seconds)
		Card:SetAttribute("IsClaimed", Entry.Claimed == true)

		local Remaining = math.max(Entry.Seconds - Playtime, 0)
		PaintGift(Card, CardState, FormatClock(Remaining), Playtime / Entry.Seconds,
			Entry.Icon or RewardsConfig.DefaultGiftIcon)

		-- NO HOVER PANEL ON TIMED GIFTS (v3.9.402) [Marc: "when hovered on timed gifts do not show the
		-- contents like remove the entire panel"]. The gift stays a surprise; v3.9.400's contents panel is gone.
	end

	for Position, Card in pairs(Cards.Timed) do
		if not Used[Position] then
			Card.Visible = false
		end
	end

	local Bar = Sections.Timed and Sections.Timed:FindFirstChild("WindowBar")
	local Counter = Bar and Bar:FindFirstChild("Claimed")
	if Counter then
		Counter.Text = string.format("%d/%d GIFTS CLAIMED", ClaimedCount, #State.Timed)
	end
end

-- THE NEXT DAILY'S COUNTDOWN (v3.9.268) [Marc: "what if a person has the gift menu open and waiting for
-- the gift by counting the actual seconds back"]. The daily card used to have no timer and only turned
-- claimable when the server pushed - which since this version is within 5s, but someone watching the
-- clock would still see it sit at zero. Now the next day's card counts down off the server's DailyWait
-- and flips itself at zero, exactly like the timed gifts.
--
-- It can only ever flip LATE, never early: the deadline starts when the push ARRIVES, after the server
-- measured the wait, and DailyWait is rounded down to whole seconds on the server side of the line.
-- The server still validates the claim, and its own 5s check stays as the backstop.
local DailyDeadline = nil -- os.clock() at which the next day unlocks, nil when nothing is counting
local DailyNext = nil -- { Card, Title, Reward, Extra } for the card that is counting down

local function RefreshDaily(State)
	local Used = {}
	DailyNext = nil

	local Wait = tonumber(State.DailyWait) or 0
	if State.DailyReady ~= true and Wait > 0 then
		DailyDeadline = os.clock() + Wait
	else
		DailyDeadline = nil
	end

	for Position, Entry in ipairs(State.Daily) do
		local Card = GetCard("Daily", Position)
		Used[Position] = true
		Card:SetAttribute("ClaimKey", Entry.Day)
		-- Exactly ONE daily card can be claimable: the next unclaimed day, and only if today's has not
		-- already been taken. Everything ahead of it is locked no matter how long you wait.
		local IsNext = (Entry.Day == (State.DailyIndex or 0) + 1)
		local CardState = "Locked"
		if Entry.Claimed then
			CardState = "Claimed"
		elseif IsNext and State.DailyReady then
			CardState = "Claimable"
		end

		-- No timer on this track: a daily card is gated on the calendar, not on a countdown the player
		-- can watch tick. Passing nil leaves the label hidden.
		--
		-- RewardCount is the whole day's payout; anything past the headline is shown as "+N".
		local Extra = math.max(0, (tonumber(Entry.RewardCount) or 1) - 1)

		-- The extras themselves, for the tiles - read from the shared config, and only trusted when it agrees
		-- with the server on the count and the headline. Otherwise the card falls back to "+N".
		local Extras = nil
		if Extra > 0 then
			local All = RewardsConfig.GetDailyRewards(Entry.Day)
			if type(All) == "table" and #All == Extra + 1 and Entry.Reward and All[1].Name == Entry.Reward.Name then
				Extras = table.move(All, 2, #All, 1, {})
			end
		end

		-- Only the NEXT day counts down; every day after it is simply locked.
		local TimerText = nil
		if IsNext and CardState == "Locked" and DailyDeadline then
			-- Rounded UP, so the card reads 0:01 until the moment it flips rather than sitting on 0:00.
			TimerText = FormatClock(math.ceil(DailyDeadline - os.clock()))
			DailyNext = { Card = Card, Title = "DAY " .. Entry.Day, Reward = Entry.Reward, Extra = Extra, Extras = Extras }
		end

		PaintCard(Card, "DAY " .. Entry.Day, Entry.Reward, CardState, TimerText, Extra, Extras)
	end

	for Position, Card in pairs(Cards.Daily) do
		if not Used[Position] then
			Card.Visible = false
		end
	end

	-- The day you are ON, which is the next unclaimed one - not how many you have taken. Capped, so
	-- the hundredth day does not read as DAY 101 once the track is finished.
	local Bar = Sections.Daily and Sections.Daily:FindFirstChild("DayBar")
	local Label = Bar and Bar:FindFirstChild("Day")
	if Label then
		local Day = math.min((State.DailyIndex or 0) + 1, State.DailyCount or RewardsConfig.DailyCount)
		Label.Text = "DAY " .. Day
	end
end

-- Split per track rather than one combined answer: the bar button wants "anything at all", each tab
-- wants its own, and the button's answer is just the two OR'd together.
local function HasClaimableTimed(State)
	for _, Entry in ipairs(State.Timed) do
		if Entry.Unlocked and not Entry.Claimed then
			return true
		end
	end

	return false
end

local function ApplyState(State)
	if type(State) ~= "table" then
		return
	end

	LastState = State
	WindowDeadline = os.clock() + (tonumber(State.WindowRemaining) or 0)
	Playtime = tonumber(State.Playtime) or 0

	local TimedReady = HasClaimableTimed(State)
	local DailyReady = State.DailyReady == true

	SetTabBadge("Timed", TimedReady)
	SetTabBadge("Daily", DailyReady)
	SetBadge(TimedReady or DailyReady)

	-- Painted even while the menu is shut: opening it should show the truth immediately rather than
	-- yesterday's cards for a frame.
	RefreshTimed(State)
	RefreshDaily(State)
end

-- TABS ---------------------------------------------------------------------------------------------

-- Applies a tab's SELECTED or ACTIVE look.
--
-- Copied from MerchantController.PaintTab rather than reinvented, because the look is stored ON THE
-- TAB: two disabled UIGradients holding the colours plus attributes for the stroke and background.
-- The first version here just toggled Enabled on those gradients, which did nothing visible - they are
-- swatches, not layers.
local function PaintTab(Tab, IsSelected)
	if not Tab then
		return
	end

	local Key = IsSelected and "Selected" or "Active"
	local Stored = Tab:FindFirstChild(Key .. "Gradient")
	local Live = Tab:FindFirstChildOfClass("UIGradient")

	if Stored and Live then
		Live.Color = Stored.Color
		Live.Rotation = Stored.Rotation
	end

	local Stroke = Tab:FindFirstChildOfClass("UIStroke")
	if Stroke then
		local Colour = Tab:GetAttribute(Key .. "Stroke")
		if Colour then
			Stroke.Color = Colour
		end
		local Alpha = Tab:GetAttribute(Key .. "StrokeTransparency")
		if Alpha then
			Stroke.Transparency = Alpha
		end
	end

	-- The stroke on the TEXT, which PaintTab in the merchant does not touch. Authored per tab and
	-- never repainted, it kept whichever state that tab happened to be in when the menu was built -
	-- so TIMED and DAILY had different coloured outlines regardless of which one you were on.
	local Label = Tab:FindFirstChild("TextLabel")
	local TextStroke = Label and Label:FindFirstChildOfClass("UIStroke")
	if TextStroke then
		local Colour = Tab:GetAttribute(Key .. "TextStroke")
		if Colour then
			TextStroke.Color = Colour
		end
	end

	local Background = Tab:GetAttribute(Key .. "BackgroundTransparency")
	if Background then
		Tab.BackgroundTransparency = Background
	end
end

-- THE LOOT BANNER -----------------------------------------------------------------------------------
--
-- The menu stays open through a claim, so this is no longer the only thing telling the player what
-- they got - the tile flips to a tick behind it. It sits above the bottom bar rather than over the
-- middle of the screen, which matters more now, not less: it must not cover the grid the player is
-- still standing in.
--
-- RIVET's ToastsService takes an Extra rewards table and ignores it - SpawnClientToast never reads the
-- parameter - so this is not duplicating something that already works.
--
-- Tiles are rebuilt each time rather than pooled: a loot drop is one to six squares once every several
-- minutes, and reuse would mean clearing stale rarity gradients off tiles nobody can see.
local FadeInSeconds = 0.25
local FadeOutSeconds = 0.4

-- SIZES THE LOOT STRIP'S SCROLL AREA BY HAND (v3.9.396). AutomaticCanvasSize was tried first and never grew
-- the canvas here (measured: 12 tiles = 680 px of content, canvas stuck at the 395 px window), so the list
-- centred and spilled off both edges. The canvas is set from the layout's real width instead: a list that
-- fits stays centred with nothing to scroll; one that doesn't starts at the left edge and scrolls.
local function FitLootStrip(Hold)
	local List = Hold:FindFirstChildOfClass("UIListLayout")
	if not (List and Hold:IsA("ScrollingFrame")) then
		return
	end
	local Width = List.AbsoluteContentSize.X
	local Overflows = Width > Hold.AbsoluteSize.X + 1
	List.HorizontalAlignment = Overflows and Enum.HorizontalAlignment.Left or Enum.HorizontalAlignment.Center
	Hold.CanvasSize = UDim2.fromOffset(Overflows and math.ceil(Width) or 0, 0)
end

-- Builds the tiles and runs the banner. Called by the QUEUE, not directly - see ShowLoot below.
local function PlayLoot(Rewards, TitleText, HoldSeconds)
	if not Banner then
		return
	end

	local Content = Banner:FindFirstChild("Content")
	local Hold = Content and Content:FindFirstChild("Hold")
	local Template = Hold and Hold:FindFirstChild("Template")
	if not Template then
		return
	end

	-- The heading, so a caller can say WHY the loot arrived. Restored to the authored text when no
	-- override is given, or a friendship banner would leave its message on the next daily claim.
	--
	-- LOOKED UP UNDER Content, NOT Banner, and that was a real bug from v3.9.147 back (fixed v3.9.148).
	-- The authored tree is LootBanner > Content > Title, and FindFirstChild does not recurse - so this
	-- resolved to nil on EVERY call and no loot banner had ever shown its caller's heading. Every one of
	-- them read the authored "Loot!": the follow chest's "Thanks for following!", the group chest's
	-- "Daily Group Reward!", the starter pack's and the friendship meter's. It failed silently because
	-- the nil is guarded - nothing errored, the title simply never changed.
	local Title = Content:FindFirstChild("Title")
	if Title then
		if DefaultBannerTitle == nil then
			DefaultBannerTitle = Title.Text
		end
		Title.Text = TitleText or DefaultBannerTitle
	end

	for _, Child in ipairs(Hold:GetChildren()) do
		if Child:IsA("GuiObject") and Child.Name ~= "Template" then
			Child:Destroy()
		end
	end

	-- HOLD SCROLLS SIDEWAYS (v3.9.396) [Marc: "you can scroll horizontally to see all the rewards"]. It was a
	-- plain Frame, so a farm collect with more than ~7 kinds of reward ran off both edges and was clipped.
	-- Back to the start each time, so a long list always opens on its first reward.
	if Hold:IsA("ScrollingFrame") then
		Hold.CanvasPosition = Vector2.zero
		-- Wired once: re-fit whenever the tiles or the window change size (a rotate, a layout pass).
		if not Hold:GetAttribute("FitWired") then
			Hold:SetAttribute("FitWired", true)
			local List = Hold:FindFirstChildOfClass("UIListLayout")
			if List then
				List:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
					FitLootStrip(Hold)
				end)
			end
			Hold:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
				FitLootStrip(Hold)
			end)
		end
	end

	for Index, Reward in ipairs(Rewards) do
		local Tile = Template:Clone()
		Tile.Name = "Loot" .. Index
		Tile.LayoutOrder = Index
		Tile.Visible = true

		Tile.Icon.Image = RewardIcon(Reward)
		if Reward.Type ~= "Currency" then
			ItemVariantStyle.Apply(Tile.Icon, Reward.Name)
		end
		Tile.Count.Text = "x" .. tostring(math.floor(tonumber(Reward.Amount) or 1))

		-- HOVER FOR WHAT IT IS - the inventory's own panel, so the loot banner describes an item the same
		-- way the bag does. BindReward since v3.9.400, so Cash, Gems and enchantments describe themselves too.
		InventoryHintController.BindReward(Tile, Reward)

		-- CASH has no tier, so it takes the default rather than being forced into one. An item takes
		-- its catalogue rarity, coloured the way every other card in the game is.
		local Tier = RarityConfig.Get(RewardRarity(Reward))

		local Gradient = Tile:FindFirstChildOfClass("UIGradient")
		if Gradient then
			Gradient.Color = Tier.CardGradient
			Gradient.Rotation = Tier.CardGradientRotation
		end

		local Stroke = Tile:FindFirstChildOfClass("UIStroke")
		if Stroke then
			Stroke.Color = Tier.CardStroke
		end

		Tile.Parent = Hold
	end
	FitLootStrip(Hold)

	-- Token guard, the same one the achievement banner uses. The queue already stops two loot banners
	-- overlapping, but this also covers a banner cancelled some other way mid-fade.
	BannerToken += 1
	local Token = BannerToken

	Banner.Visible = true
	Content.GroupTransparency = 1
	TweenService:Create(Content, TweenInfo.new(FadeInSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ GroupTransparency = 0 }):Play()

	-- STAYS UP WHILE IT IS BEING READ (v3.9.396). The fade waits for the hold time AND for the player to stop
	-- scrolling the strip (2.5 s after the last scroll) and to take the cursor / finger off it - otherwise a
	-- long list faded mid-scroll.
	local Deadline = os.clock() + (tonumber(HoldSeconds) or tonumber(RewardsConfig.LootBannerSeconds) or 4)
	local ScrollWatch = Hold:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
		Deadline = math.max(Deadline, os.clock() + 2.5)
	end)
	local function PointerOnStrip()
		local Inset = GuiService:GetGuiInset()
		local At = UserInputService:GetMouseLocation() - Inset
		local Min, Size = Hold.AbsolutePosition, Hold.AbsoluteSize
		return At.X >= Min.X and At.X <= Min.X + Size.X and At.Y >= Min.Y and At.Y <= Min.Y + Size.Y
	end

	task.spawn(function()
		repeat
			task.wait(0.2)
		until BannerToken ~= Token or not Content.Parent or (os.clock() >= Deadline and not PointerOnStrip())
		ScrollWatch:Disconnect()
		if BannerToken ~= Token or not Content.Parent then
			return
		end

		TweenService:Create(Content, TweenInfo.new(FadeOutSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
			{ GroupTransparency = 1 }):Play()

		task.delay(FadeOutSeconds, function()
			if BannerToken == Token and Banner.Parent then
				Banner.Visible = false
			end
		end)
	end)
end

-- Shown IMMEDIATELY, not queued.
--
-- It was going through BannerQueue at the lowest priority, which meant a loot banner could sit behind
-- a plot unlock and arrive seconds after the click that earned it - detached from the sound, the
-- fireworks and the button press. For a banner that IS the response to a press, late is worse than
-- overlapping.
--
-- Safe to leave the queue because it does not share space with the queued banners: those all sit
-- top-centre, this one sits at the bottom above the bar. Measured, not assumed - toasts 736-774, loot
-- 798-922, large toasts 925-979.
--
-- The token guard inside PlayLoot still handles the only real collision left, which is a second claim
-- landing while the first banner is fading.
local function ShowLoot(Rewards, TitleText, HoldSeconds)
	if not Banner or type(Rewards) ~= "table" or #Rewards == 0 then
		return
	end

	PlayLoot(Rewards, TitleText, HoldSeconds)
end

-- Public, so anything that grants loot can use the ONE banner rather than building a second one.
--
-- The friendship meter calls this on completion. Kept as a thin pass-through so the queue reasoning
-- above stays in one place rather than being duplicated by every caller.
function RewardsController.ShowLoot(Rewards, TitleText, HoldSeconds)
	ShowLoot(Rewards, TitleText, HoldSeconds)
end

-- A ring of fireworks around the player.
--
-- Exposed for the same reason as ShowLoot: the friendship meter's completion should look like every
-- other reward moment in the game rather than inventing its own celebration.
function RewardsController.PlayFireworks()
	PlayFireworks()
end

local function SelectTrack(Track)
	ActiveTrack = Track

	for Name, Section in pairs(Sections) do
		Section.Visible = (Name == Track)
	end

	for Name, Tab in pairs(Tabs) do
		PaintTab(Tab, Name == Track)
	end
end

-- START ----------------------------------------------------------------------------------------------

-- Wires the bar button: hover, press, icon, and the badge/burst asserted off.
--
-- SEPARATE FROM Start, AND RE-RUNNABLE, because RivetUI has ResetOnSpawn = true. Every respawn - and
-- /reset-data ends with Player:LoadCharacter() - destroys RivetUI and copies a fresh one from
-- StarterGui. The button this captured at startup is then a destroyed instance with no connections,
-- so the Rewards button stopped opening anything after a reset or a death.
--
-- GameUI has ResetOnSpawn = false, which is why the MENU itself kept working: only the button died.
local function BindBarButton(PlayerGui)
	local RivetUI = PlayerGui:FindFirstChild("RivetUI")
	local Bars = RivetUI and RivetUI:FindFirstChild("GameBars")
	local Bar = Bars and Bars:FindFirstChild("RightBar")
	local Clamp = Bar and Bar:FindFirstChild("ClampingFrame")
	local Button = Clamp and Clamp:FindFirstChild("Rewards")
	if not Button then
		return false
	end

	BarButton = Button

	local Actual = Button:FindFirstChild("ActualButton")
	if Actual then
		MenuController.Buttonize(Actual, Button:FindFirstChildOfClass("UIScale") or Button,
			HoverScale, ButtonOptions)

		-- A fresh instance every time, so this cannot double up.
		Actual.Activated:Connect(function()
			SetMenuOpen(not Menu.Visible)
		end)
	end

	-- OPENED STRAIGHT FROM THE PAD. Same reasoning as the inventory: the cursor only exists while a
	-- menu is already open, so without a key of its own the gift menu was reachable on console only
	-- by opening something else first or summoning the free cursor.
	--
	-- Bound unconditionally - a gamepad-only KeyCode never fires on a keyboard, and rebinding under
	-- the same name replaces the previous bind, which is what makes this safe on every respawn.
	local RewardsKey = (PlatformUiConfig.MenuKeys or {}).Rewards
	if RewardsKey then
		ContextActionService:BindAction(REWARDS_ACTION, function(_, State)
			if State == Enum.UserInputState.Begin then
				SetMenuOpen(not Menu.Visible)
			end
		end, false, RewardsKey)

		-- The hint, top left of the gift icon - the same placement the inventory uses, so the two bar
		-- buttons read as one convention rather than two.
		local Glyph = Button:FindFirstChild("KeybindGlyph")
		if not Glyph then
			Glyph = Instance.new("ImageLabel")
			Glyph.Name = "KeybindGlyph"
			Glyph.BackgroundTransparency = 1
			Glyph.BorderSizePixel = 0
			Glyph.AnchorPoint = Vector2.new(0, 0)
			Glyph.Position = UDim2.fromScale(0.02, 0.02)
			-- SMALLER THAN THE INVENTORY'S 0.42 ON PURPOSE. A DPad glyph is a four-way cross with four
			-- arms of detail, where the inventory's is a single letter in a circle - at matching sizes
			-- the cross reads as much the heavier of the two and crowds the gift underneath it.
			Glyph.Size = UDim2.fromScale(0.33, 0.33)
			Glyph.ScaleType = Enum.ScaleType.Fit
			Glyph.Visible = false
			-- Above the button's own click target, which covers the whole frame - anything below it is
			-- drawn underneath and never seen.
			Glyph.ZIndex = (Actual and Actual.ZIndex or Button.ZIndex) + 1

			local Ratio = Instance.new("UIAspectRatioConstraint")
			Ratio.AspectRatio = 1
			Ratio.AspectType = Enum.AspectType.FitWithinMaxSize
			Ratio.DominantAxis = Enum.DominantAxis.Height
			Ratio.Parent = Glyph

			Glyph.Parent = Button
		end

		KeybindIconManager.BindImageToKeybind(Glyph, { RewardsKey }, false)
	end

	SetButtonIcon(Menu and Menu.Visible)

	-- Repainted from the last state rather than left off: a respawn mid-session must not hide a badge
	-- for a gift that is still sitting there waiting.
	if LastState then
		local Ready = HasClaimableTimed(LastState) or LastState.DailyReady == true
		SetBadge(Ready)
	else
		SetBadge(false)
	end

	return true
end

-- THE LOOT BANNER CLEARS THE TOAST STACK (v3.9.269) [Marc: "we need to fix banner clipping fully"].
--
-- The loot banner sits bottom-centre (bottom at 0.855) and the RIVET toast stack grows UPWARD from the
-- bottom of the screen in the same column. One toast stays below it; several reach into it - seen in
-- play with a claim and four toasts: "Loot!" and the icons drawn straight across the toast text. A claim
-- and its toasts arrive together all the time (the like goal sends both on purpose).
--
-- The TOASTS are RIVET's and are only READ here. The banner, which is ours, lifts itself so its bottom
-- sits a gap above the highest toast it would otherwise overlap - the same rules as BannerQueue.Layout:
--   * hidden -> back at its authored place, so the next claim starts from home;
--   * within one showing it only moves UP and glides, so a toast expiring does not drop it mid-read;
--   * capped, so a tall stack cannot carry it past the middle of the screen.
-- RivetUI is ResetOnSpawn, so the toast holder is looked up fresh each frame rather than cached.
local LOOT_TOAST_GAP_PIXELS = 6
local LOOT_MAX_BOTTOM_FRACTION = 0.45 -- the banner's bottom never rises above this much of the screen
local LootHome = nil
local LootLift = nil -- the lift applied during the current showing; nil while hidden

local function LayoutLootBanner()
	if not Banner or not Banner.Parent then
		return
	end
	if not LootHome then
		LootHome = Banner.Position
	end

	if not Banner.Visible then
		LootLift = nil
		if Banner.Position ~= LootHome then
			Banner.Position = LootHome
		end
		return
	end

	local Parent = Banner.Parent
	local ParentTop = Parent.AbsolutePosition.Y
	local ParentHeight = Parent.AbsoluteSize.Y
	local Height = Banner.AbsoluteSize.Y

	-- Where the banner would be at home, in pixels.
	local HomeTop = ParentTop + LootHome.Y.Scale * ParentHeight + LootHome.Y.Offset - Banner.AnchorPoint.Y * Height
	local HomeBottom = HomeTop + Height
	local Left = Banner.AbsolutePosition.X
	local Right = Left + Banner.AbsoluteSize.X

	-- The visible toasts, as rectangles in the same column as the banner.
	--
	-- VISIBILITY, NOT THE NAME: ToastsService clones Template and the clones KEEP the name "Template", so
	-- filtering by name skipped every real toast (measured: 0 seen with four on screen). The authored
	-- original is the one that is Visible = false.
	local Rects = {}
	-- RivetToasts first (its own ScreenGui since v3.9.270 / RIVET 1.13.46), RivetUI as the fallback.
	local PlayerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local ToastScreen = PlayerGui and (PlayerGui:FindFirstChild("RivetToasts") or PlayerGui:FindFirstChild("RivetUI"))
	local Toasts = ToastScreen and ToastScreen:FindFirstChild("Toasts")
	local Holder = Toasts and Toasts:FindFirstChild("NotificationHolder")
	if Holder and Holder:IsA("GuiObject") and Holder.Visible then
		for _, Toast in ipairs(Holder:GetChildren()) do
			if Toast:IsA("GuiObject") and Toast.Visible then
				local X0 = Toast.AbsolutePosition.X
				local X1 = X0 + Toast.AbsoluteSize.X
				if X0 < Right and Left < X1 then
					local Y0 = Toast.AbsolutePosition.Y
					table.insert(Rects, { Y0, Y0 + Toast.AbsoluteSize.Y })
				end
			end
		end
	end

	-- LIFT UNTIL CLEAR, not just past the toasts at the HOME spot. The first version only looked at toasts
	-- overlapping the banner's home rectangle, so a lifted banner came to rest on the toast above them
	-- (measured: banner 494-591 against a toast at 574-605). Each pass lifts past every toast the banner
	-- would still touch at its new height; a stack is a handful of rows, so a few passes always settle.
	local MaxLift = math.max(0, HomeBottom - (ParentTop + ParentHeight * LOOT_MAX_BOTTOM_FRACTION))
	local Lift = 0
	for _ = 1, 8 do
		local Top = HomeTop - Lift
		local Bottom = HomeBottom - Lift
		local Highest = nil
		for _, Rect in ipairs(Rects) do
			if Rect[1] < Bottom + LOOT_TOAST_GAP_PIXELS and Top < Rect[2] then
				Highest = math.min(Highest or math.huge, Rect[1])
			end
		end
		if not Highest then
			break
		end
		local Needed = math.ceil(HomeBottom - (Highest - LOOT_TOAST_GAP_PIXELS))
		if Needed <= Lift or Lift >= MaxLift then
			break
		end
		Lift = math.min(Needed, MaxLift)
	end

	local Glide = LootLift ~= nil
	if LootLift then
		Lift = math.max(Lift, LootLift)
	end
	LootLift = Lift

	local Want = UDim2.new(LootHome.X.Scale, LootHome.X.Offset, LootHome.Y.Scale, LootHome.Y.Offset - Lift)
	if Banner.Position ~= Want then
		if Glide then
			TweenService:Create(Banner, TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Position = Want }):Play()
		else
			Banner.Position = Want
		end
	end
end

function RewardsController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 20)
	Menu = GameUI and GameUI:WaitForChild("RewardsMenu", 20)
	Banner = GameUI and GameUI:WaitForChild("LootBanner", 10)

	-- Every frame, but only real work while the banner is up: hidden it is one property read. Warned
	-- once, not per frame, if it ever fails - a per-frame warn would bury the output.
	local LootLayoutWarned = false
	RunService.Heartbeat:Connect(function()
		local Ok, Err = pcall(LayoutLootBanner)
		if not Ok and not LootLayoutWarned then
			LootLayoutWarned = true
			warn("[RewardsController] loot banner layout: " .. tostring(Err))
		end
	end)

	if not Menu then
		warn("[RewardsController] no RewardsMenu")
		return
	end

	local RivetUI = PlayerGui:WaitForChild("RivetUI", 20)

	local Inner = Menu:WaitForChild("Inner")
	Tabs.Timed = Inner.Tabs.TimedTab
	Tabs.Daily = Inner.Tabs.DailyTab
	Sections.Timed = Inner.TimedSection
	Sections.Daily = Inner.DailySection
	Templates.Timed = Sections.Timed.ScrollingFrame.Hold.CardTemplate
	Templates.Daily = Sections.Daily.ScrollingFrame.Hold.CardTemplate

	SelectTrack("Timed")

	for Name, Tab in pairs(Tabs) do
		local Actual = Tab:FindFirstChild("ActualButton")
		if Actual then
			MenuController.Buttonize(Actual, Tab:FindFirstChildOfClass("UIScale") or Tab, HoverScale, ButtonOptions)
			Actual.Activated:Connect(function()
				pcall(UiSfx.PlayClick)
				SelectTrack(Name)
			end)
		end
	end

	local Close = Menu:FindFirstChild("Close")
	if Close then
		MenuController.Buttonize(Close, Close, HoverScale, ButtonOptions)
		Close.Activated:Connect(function()
			SetMenuOpen(false)
		end)
	end

	-- Off until the server says otherwise. The tab badges are authored on the menu and the first state
	-- push is a round trip away, so whatever was saved in StarterGui is what the player stares at for
	-- that window - and an exclamation mark on a fresh profile with nothing to claim is worse than no
	-- badge at all. Asserted here rather than trusted to the authored value, which is the thing that
	-- went wrong.
	SetTabBadge("Timed", false)
	SetTabBadge("Daily", false)

	BindBarButton(PlayerGui)

	-- REBOUND whenever RivetUI comes back. It has ResetOnSpawn = true, so every respawn destroys it -
	-- and /reset-data finishes with LoadCharacter(), which is why the button died on a reset.
	--
	-- Deferred: the ChildAdded fires as the ScreenGui is parented, before GameBars and the button
	-- underneath it have been replicated in.
	PlayerGui.ChildAdded:Connect(function(Child)
		if Child.Name ~= "RivetUI" then
			return
		end

		task.defer(function()
			-- Up to five seconds of retries rather than one attempt: the bar arrives a frame or several
			-- after the ScreenGui does, and a single miss would leave the button dead until the next
			-- respawn.
			for _ = 1, 50 do
				if BindBarButton(PlayerGui) then
					return
				end
				task.wait(0.1)
			end

			warn("[RewardsController] the rewards bar button never came back after a respawn")
		end)
	end)

	-- Following the MENU rather than the click: anything else closing it keeps the icon honest. Bound
	-- to the MENU, which survives a respawn, so this connection is made once.
	Menu:GetPropertyChangedSignal("Visible"):Connect(function()
		MenuToken += 1
		SetButtonIcon(Menu.Visible)
	end)

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Rewards")
	ClaimRemote = Folder:WaitForChild("Claim")

	-- THE LIKE GOAL (v3.9.161). The server pays everyone in the room and says so here.
	--
	-- CHAT AND THE LOOT BANNER (v3.9.254, Marc: "does it announce it like in the reward gift frame we have
	-- like how it announces for chest collection"). It was chat-only on the grounds that an unprompted
	-- banner interrupts; Marc wants it to read like a chest claim instead - banner, fireworks, and a toast
	-- the server sends. The banner only appears when the server says the item actually reached THIS
	-- player (the 3rd argument); a full inventory gets the chat line alone.
	--
	-- FindFirstChild, not WaitForChild: the folder is authored, but a place saved without it must not
	-- hang this thread forever and take the rest of Start with it.
	task.spawn(function()
		local LikeFolder = Communication.GAME:FindFirstChild("LikeRewards")
		local Reached = LikeFolder and LikeFolder:FindFirstChild("Reached")
		if not Reached then
			return
		end

		local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))

		Reached.OnClientEvent:Connect(function(Milestone, DisplayName, Reward)
			local Config = MasterConfig.LikeRewards or {}
			local Template = Config.Message or "Like goal reached! Everyone got a %s!"

			-- pcall'd around the format: a Message edited to drop the %s, or to carry two, would otherwise
			-- throw inside a remote handler and take the announcement down silently.
			local Ok, Line = pcall(string.format, Template, tostring(DisplayName or "reward"))
			if not Ok then
				Line = "Like goal reached! Everyone got a reward!"
			end

			-- No [Tip!] prefix - this is an event, not an advert - so it goes out in the goal's own colour.
			Notify.ChatLine(Line, Config.MessageColour)
			pcall(UiSfx.Play, RewardsConfig.FireworkSoundName or "Fireworks")
			pcall(PlayFireworks)

			if type(Reward) == "table" and Reward.Name then
				pcall(function()
					ShowLoot({ { Type = Reward.Type or "Item", Name = Reward.Name, Amount = Reward.Amount or 1 } },
						Config.LootTitle or "Like Goal Reached!", tonumber(Config.LootHoldSeconds) or 5)
				end)
			end
		end)
	end)

	Folder:WaitForChild("State").OnClientEvent:Connect(ApplyState)

	Folder:WaitForChild("Claimed").OnClientEvent:Connect(function(_Track, Rewards)
		-- The gift sound is the answer to the PRESS, so it plays now. Everything below it is sequenced
		-- against the menu leaving instead.
		pcall(UiSfx.Play, RewardsConfig.ClaimSoundName or "GiftOpen")

		-- Fireworks in the world, not confetti over the UI, and the loot banner under them. Both are
		-- held until the panel is gone: they are the celebration for a menu you have left, and playing
		-- them through an open one is the thing the delayed close exists to avoid.
		--
		-- pcall'd, and the bang is a separate sound from the gift opening - one is the box, the other
		-- is the celebration.
		local function Celebrate()
			pcall(PlayFireworks)
			pcall(UiSfx.Play, RewardsConfig.FireworkSoundName or "Fireworks")

			-- Both tracks send a LIST. The single-table shape is still accepted so an older server, or
			-- a caller that has not been updated, does not silently show nothing.
			if type(Rewards) == "table" then
				ShowLoot(Rewards.Type and { Rewards } or Rewards)
			end
		end

		-- THE MENU IS LEFT ALONE. Claiming a gift is not a reason to take the panel away: the player may
		-- have several waiting, and shutting it between each one put a close in the middle of what is
		-- meant to be a reward. Only the Close button closes this menu.
		--
		-- The tile they just pressed is still in front of them when the state push repaints it as a grey
		-- box with a tick, which is the thing that says it is now theirs.
		if RewardsConfig.ClaimClosesMenu == false then
			Celebrate()
			return
		end

		-- THE MENU HOLDS FOR A BEAT RATHER THAN CLOSING ON THE PRESS.
		--
		-- Closing on the same frame threw the payoff away. The server's state push repaints the opened
		-- gift as a grey box with a tick, and that is the thing that says it is now YOURS - it was
		-- landing on a panel that had already gone. The hold is long enough for the round trip to come
		-- back and be seen, and then the menu leaves so the fireworks are not behind it.
		--
		-- SILENT, both ways out. The close normally plays MenuCancel, and MenuCancel landing on the
		-- same frame as GiftOpen is what made the gift sound seem to cut off - two clips starting
		-- together, one of them a short blunt one. The claim has its own sound; the menu does not need
		-- to announce itself on the way out.
		local Hold = tonumber(RewardsConfig.ClaimCloseSeconds) or 0
		if Hold <= 0 then
			SetMenuOpen(false, true)
			Celebrate()
			return
		end

		-- Snapshotted so the close can be abandoned if the player shuts the menu themselves during the
		-- hold, opens another one over it, or shuts it and opens it again: pulling a panel out from
		-- under someone who has already moved on is worse than leaving it up. The celebration runs
		-- either way - it is owed for the claim, not for the close.
		local Token = MenuToken
		task.delay(Hold, function()
			if MenuToken == Token then
				SetMenuOpen(false, true)
			end

			Celebrate()
		end)
	end)

	-- The sunbursts turn. One accumulator drives every one of them, so they stay in phase rather than
	-- each drifting from whenever its gift happened to become claimable.
	local SunburstAngle = 0

	-- Holder -> its Sunburst, looked up once (weak keys, so a replaced card or bar button drops out).
	local SunburstCache = setmetatable({}, { __mode = "k" })
	local function SunburstOf(Holder)
		if not Holder then
			return nil
		end
		local Sun = SunburstCache[Holder]
		if Sun == nil or (Sun and not Sun.Parent) then
			Sun = Holder:FindFirstChild("Sunburst") or false
			SunburstCache[Holder] = Sun
		end
		return Sun or nil
	end

	-- The window countdown and every locked card's timer, ticked locally off the last push.
	local Accumulated = 0
	RunService.Heartbeat:Connect(function(Delta)
		Playtime += Delta

		SunburstAngle = (SunburstAngle + Delta * SunburstSpeed) % 360
		-- SUNBURSTS ARE CACHED, AND THE CARDS' ONLY TURN WHILE THE MENU IS OPEN (v3.9.472) [Marc: "get the
		-- client fps to 90fps+"]. Every frame used to FindFirstChild the burst on every gift card - menu
		-- open or not. A card's burst inside a closed menu cannot be seen, so it waits for the menu.
		local ButtonSun = SunburstOf(BarButton)
		-- Only while it is up. Turning a hidden burst every frame is work nobody can see.
		if ButtonSun and ButtonSun.Visible then
			ButtonSun.Rotation = SunburstAngle
		end
		-- Only the visible ones: rotating a hidden burst on all twelve gifts every frame is work
		-- nobody can see. Both tracks, so the daily card's burst turns with the gifts rather than
		-- sitting still next to them.
		if Menu and Menu.Visible then
			for _, Set in ipairs({ Cards.Timed, Cards.Daily }) do
				for _, Card in pairs(Set) do
					local Sun = SunburstOf(Card)
					if Sun and Sun.Visible then
						Sun.Rotation = SunburstAngle
					end
				end
			end
		end

		Accumulated += Delta
		if Accumulated < 0.25 then
			return
		end
		Accumulated = 0

		if WindowDeadline then
			local Bar = Sections.Timed and Sections.Timed:FindFirstChild("WindowBar")
			local Label = Bar and Bar:FindFirstChild("Time")
			if Label then
				Label.Text = FormatClock(WindowDeadline - os.clock())
			end
		end

		-- The next daily, ticked the same way as the gifts below.
		if DailyDeadline and DailyNext and DailyNext.Card.Parent then
			local Remaining = DailyDeadline - os.clock()
			if Remaining > 0 then
				local Timer = DailyNext.Card:FindFirstChild("Timer")
				if Timer then
					Timer.Text = FormatClock(math.ceil(Remaining))
				end
			else
				DailyDeadline = nil
				PaintCard(DailyNext.Card, DailyNext.Title, DailyNext.Reward, "Claimable", nil, DailyNext.Extra, DailyNext.Extras)
				SetBadge(true)
				SetTabBadge("Daily", true)
			end
		end

		for _, Card in pairs(Cards.Timed) do
			local UnlockAt = Card:GetAttribute("UnlockAt")
			if Card.Visible and UnlockAt and not Card:GetAttribute("IsClaimed") then
				local Remaining = UnlockAt - Playtime

				if Remaining > 0 then
					Card.Label.Text = FormatClock(Remaining)
					SetRing(Card, Playtime / UnlockAt)
				elseif Card:GetAttribute("State") ~= "Claimable" then
					-- Flipped locally the moment the timer runs out rather than waiting for a push.
					-- The server only pushes when the FIRST claimable appears, so a second gift
					-- unlocking while one is already waiting would otherwise sit at 0:00 until
					-- something else happened. The claim is still validated server-side, so being
					-- optimistic here cannot hand anything out early.
					--
					-- PaintGift, not just a label change: this is where the ring completes and the
					-- sunburst comes on, and the two have to land on the same frame as the text.
					PaintGift(Card, "Claimable")
					SetBadge(true)
					-- The TIMED tab specifically: this gift unlocking says nothing about the daily one.
					SetTabBadge("Timed", true)
				end
			end
		end
	end)
end

return RewardsController
