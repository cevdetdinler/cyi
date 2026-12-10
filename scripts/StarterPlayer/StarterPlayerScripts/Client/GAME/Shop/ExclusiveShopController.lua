-- ExclusiveShopController.luau
--
-- Client side of the Robux shop. Right now it does one job: turn the sunbursts behind whatever is
-- claimable. The purchase wiring comes later, once the products exist.
--
-- The shop's rows are AUTHORED in StarterGui, not generated - Marc builds them by hand. So this reads
-- the tree rather than owning it: anything named Sunburst anywhere under the menu gets turned, which
-- means a burst added to a new row later needs no change here.
--
-- API:
--   ExclusiveShopController.Start()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local PurchaseController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Commerce"):WaitForChild("PurchaseController"))

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local LuckyPackConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("LuckyPackConfig"))
-- The cash row's packs: which product each card buys and how much it grants.
local ExclusiveShopConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("ExclusiveShopConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
-- The hover panel the inventory and the merchant already use.
local InventoryHintController = require(script.Parent.Parent:WaitForChild("Inventory"):WaitForChild("InventoryHintController"))
-- Used for the Loot Pack card's amounts, the same compact formatting every other count in the game
-- uses.
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local UiSfx = require(Shared:WaitForChild("UiSfx"))
local MarketInfo = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("MarketInfo"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local ExclusiveShopController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Menu = nil
local BarButton = nil

local ClosedIcon = "rbxassetid://124936268931297"
local OpenIcon = "rbxassetid://92468803403901"

local ClaimFreeRemote = nil
local IntentRemote = nil
local LastState = nil

-- Whether the strip has been positioned at least once this session, so the first push can jump
-- straight to the live step instead of animating from the start of the ladder.
local HasScrolled = false

-- The bar button's own burst turns more slowly than the ones inside the menu. It sits on the HUD the
-- whole session, and anything that spins at menu speed there reads as an alert rather than a shine.
local BarSunburstSpeed = 6

local function SetButtonIcon(IsOpen)
	local Icon = BarButton and BarButton:FindFirstChild("Icon")
	if Icon then
		Icon.Image = IsOpen and OpenIcon or ClosedIcon
	end
end

local function SetMenuOpen(IsOpen)
	if not Menu then
		return
	end

	local WasOpen = Menu.Visible
	Menu.Visible = IsOpen

	-- Only on a real change, so a repaint or a close that was already shut stays silent.
	if IsOpen == WasOpen then
		return
	end

	if IsOpen then
		-- Both: MenuPopUp is the sound every menu in the game makes, and OpenShop is this one's own
		-- flourish on top. They are different lengths and volumes, so they layer rather than clash -
		-- the pop lands first and the shop sting carries on under it.
		pcall(UiSfx.Play, "MenuPopUp")
		pcall(UiSfx.Play, "OpenShop")
	else
		pcall(UiSfx.Play, "MenuCancel")
	end
end

-- Degrees per second. Matches the rewards menu so the two do not turn at visibly different rates.
local SunburstSpeed = 18

-- CLOUD DRIFT.
--
-- The clouds sit flush at 0,0 / 1,1 with their bleed coming from an ImageRect window, so moving the
-- FRAME would undo all of that and bring the gap back. The window slides instead: same frame, a
-- different slice of the source, which reads as the clouds passing across.
--
-- A small CIRCLE rather than a sweep. Both axes on the same slow clock, a quarter turn apart, so the
-- clouds wander around where they already are and come back - they never leave the composition Marc
-- authored, they just refuse to sit perfectly still.
--
-- Deliberately tiny. At 14 source pixels against an 800 wide window this is under two percent of the
-- image; you notice it only if you look, which is the point.
local CloudDriftX = 34
local CloudDriftY = 24
local CloudDriftSeconds = 16

-- SCROLLING TEXTURE.
--
-- Seconds for one full tile of travel. The texture is twice its mask's height and tiled at half that,
-- so sliding it down by exactly one mask height lands on a frame identical to the start - the reset is
-- invisible and the motion reads as endless.
local TextureScrollSeconds = 14

-- WIDTH TO HEIGHT of one rendered tile.
--
-- Not a constant any more: the aspect is read from whatever is authored on the texture the first time
-- it is seen, and held to from then on. Forcing a fixed number here overwrote the tile size Marc set
-- in Studio every refresh, so the shape could only ever be changed in code.
--
-- Held rather than left alone because TileSize is a fraction of the TEXTURE, and the texture is far
-- taller than it is wide - so the two axes do not scale together on their own.
local function TileAspectFor(Texture)
	local Stored = Texture:GetAttribute("TileAspect")
	if Stored then
		return Stored
	end

	local Width = Texture.AbsoluteSize.X
	local Height = Texture.AbsoluteSize.Y
	if Width < 1 or Height < 1 then
		return nil
	end

	local TileWidth = Texture.TileSize.X.Scale * Width + Texture.TileSize.X.Offset
	local TileHeight = Texture.TileSize.Y.Scale * Height + Texture.TileSize.Y.Offset
	if TileHeight < 1 then
		return nil
	end

	local Aspect = TileWidth / TileHeight
	Texture:SetAttribute("TileAspect", Aspect)
	return Aspect
end

-- Rebuilt on a timer rather than every frame: GetDescendants over a whole menu sixty times a second to
-- find two ImageLabels is work for nothing, and bursts only appear or vanish when a step is claimed.
local RefreshInterval = 1

local Sunbursts = {}
local Clouds = {}
local Textures = {}
local Shines = {}

-- SHIMMER.
--
-- A white band sweeps diagonally down each card, then the card rests before the next pass.
--
-- Driven from ONE shared clock rather than a tween per card, which is what makes every frame flash on
-- the same beat. Thirteen independent tweens started at thirteen slightly different moments would
-- drift apart within seconds and read as noise.
local ShineSweepSeconds = 2
local ShineRestSeconds = 2

-- Overlay goes above the button's fill but BELOW its label and icon: a glaze over the button, not
-- over the price written on it.
local ShineZIndex = 6

-- Buttonize is not idempotent - calling it twice on the same button stacks two sets of hover
-- connections and the scale fights itself. This remembers what has already been wired, so the
-- once-a-second sweep can pick up newly authored rows without touching the ones already done.
-- WEAK KEYS (v3.9.144). This only records "I have already wired this button", and some of the buttons
-- it records live in RivetUI, which is rebuilt on every respawn - so held strongly it pinned a dead
-- button per death, permanently. A weak key is collected once nothing else references the instance,
-- which for a destroyed button is immediately; a live one is still reachable through the DataModel, so
-- the guard keeps working exactly as before.
local Buttonized = setmetatable({}, { __mode = "k" })

-- The authored gradient of a buy button, captured before it is greyed for an owned pass so the exact
-- colour can be put back rather than guessed at.
local OwnedGradientBackup = {}

local HoverScale = 1.06
local ButtonOptions = { IconRotation = false }

-- Wires every pressable thing in the shop for hover and press feel.
--
-- Found by SHAPE rather than by a list of names: anything with an ActualButton inside it is a button,
-- which means a row you add in Studio later is picked up with no code change - the same reason the
-- sunbursts are found by name.
local function WireButtons()
	if not Menu then
		return
	end

	for _, Descendant in ipairs(Menu:GetDescendants()) do
		if Descendant.Name == "ActualButton" and Descendant:IsA("GuiButton")
			and not Buttonized[Descendant] then

			local Frame = Descendant.Parent
			local Scale = Frame and Frame:FindFirstChildOfClass("UIScale")
			if Scale then
				Buttonized[Descendant] = true
				pcall(MenuController.Buttonize, Descendant, Scale, HoverScale, ButtonOptions)

				-- A GAMEPASS CARD: the card above the button names the pass it sells.
				local Card = Frame.Parent
				local PassName = Card and Card:GetAttribute("PassName")
				if PassName then
					Descendant.Activated:Connect(function()
						pcall(UiSfx.PlayClick)

						-- Read at press time rather than captured: a pass bought in this session
						-- should stop prompting without the card being rebuilt.
						--
						-- From the CARD, not from PurchaseController: its cache can be half filled at
						-- startup, and the attribute is written by PaintPassCard from the corrected
						-- list. Falls back to the cache only if the card has not been painted yet.
						local Owned = Card:GetAttribute("Owned")
						if Owned == nil then
							Owned = false
							pcall(function()
								Owned = PurchaseController.OwnsPass(PassName) == true
							end)
						end

						if Owned then
							return
						end

						pcall(PurchaseController.PromptPass, PassName)
					end)
				end

				-- THE LOOT PACK card. Its own product, so there is no intent to latch - unlike the lucky
				-- pack steps below, and unlike the three Offer_ cards that point at Merchant_Tier ids.
				local LootCard = Descendant:FindFirstAncestor(ExclusiveShopConfig.LootPack.FrameName)
				if LootCard then
					Descendant.Activated:Connect(function()
						pcall(UiSfx.PlayClick)
						pcall(PurchaseController.PromptProduct, ExclusiveShopConfig.LootPack.ProductName)
					end)
				end

				-- A CASH PACK: a fixed amount for a fixed product, so there is no intent to latch and
				-- nothing to disambiguate at the receipt - unlike the lucky pack steps and merchant tiers
				-- above, which share products between several outcomes.
				--
				-- The ProductName is stamped onto the card in Start, which is also what RefreshPrices reads
				-- to show the live Robux cost - so both halves come from one place.
				if Card and not PassName then
					local CashProduct = Card:GetAttribute("ProductName")
					local Pack = CashProduct and ExclusiveShopConfig.GetCashPackByProduct(CashProduct)
					if Pack then
						Descendant.Activated:Connect(function()
							pcall(UiSfx.PlayClick)
							pcall(PurchaseController.PromptProduct, CashProduct)
						end)
					end

					-- A GEM PACK (v3.9.515): the cash packs' twin in the GemRow. Until its product is registered
					-- in MarketInfo, PromptProduct would do nothing at all, so the press says so instead.
					local GemPack = CashProduct and ExclusiveShopConfig.GetGemPackByProduct(CashProduct)
					if GemPack then
						Descendant.Activated:Connect(function()
							pcall(UiSfx.PlayClick)
							if type((MarketInfo.Products or {})[CashProduct]) ~= "number" then
								pcall(function()
									ToastsService:SpawnNotification("Coming soon!", 2.5, Color3.fromRGB(255, 75, 78))
								end)
								return
							end
							pcall(PurchaseController.PromptProduct, CashProduct)
						end)
					end
				end

				-- THE PUPPY EGG card (v3.9.423): two holders, Buy1 and Buy3, each naming its own product
				-- (PuppyEgg1 / PuppyEgg3) in a ProductName attribute - the same attribute the price refresh
				-- reads. Each product pays its own count, so there is no intent to latch.
				if Card and Descendant:FindFirstAncestor("Offer_PuppyEgg") then
					local EggProduct = Card:GetAttribute("ProductName")
					if EggProduct then
						Descendant.Activated:Connect(function()
							pcall(UiSfx.PlayClick)
							pcall(PurchaseController.PromptProduct, EggProduct)
						end)
					end
				end

				-- A LUCKY PACK STEP: its button sits inside a Step, and the step knows its own index.
				local Step = Frame.Parent
				if Step and Step.Name:match("^Step%d+$") then
					Descendant.Activated:Connect(function()
						-- Read at press time, not captured: the pack rerolls daily and a step's state
						-- changes as the ladder is claimed, so a value latched at wiring would go stale.
						if Step:GetAttribute("State") ~= "Claimable" then
							return
						end

						pcall(UiSfx.PlayClick)

						if Step:GetAttribute("Free") then
							-- No index is sent. The server works out which step is next itself, so
							-- there is nothing here to forge.
							if ClaimFreeRemote then
								ClaimFreeRemote:FireServer()
							end
							return
						end

						local Product = Step:GetAttribute("ProductName")
							or LuckyPackConfig.GetProductFor(Step:GetAttribute("Rarity"))
						if Product then
							-- The intent is latched BEFORE the prompt: a receipt carries only a product
							-- id, and three products cover eight steps.
							if IntentRemote then
								IntentRemote:FireServer()
							end
							pcall(PurchaseController.PromptProduct, Product)
						end
					end)
				end
			end
		end
	end

	-- The close button is a GuiButton in its own right, so it animates itself rather than a child.
	local Close = Menu:FindFirstChild("Close")
	if Close and Close:IsA("GuiButton") and not Buttonized[Close] then
		Buttonized[Close] = true
		pcall(MenuController.Buttonize, Close, Close, HoverScale, ButtonOptions)

		-- Buttonize only gives it the hover and press FEEL. Without this the X looked alive and did
		-- nothing - the menu could only be closed from the bar button.
		Close.Activated:Connect(function()
			SetMenuOpen(false)
		end)
	end
end

local function Collect()
	table.clear(Sunbursts)
	table.clear(Clouds)
	table.clear(Textures)

	if not Menu then
		return
	end

	for _, Descendant in ipairs(Menu:GetDescendants()) do
		if Descendant:IsA("ImageLabel") then
			if Descendant.Name == "Sunburst" then
				table.insert(Sunbursts, Descendant)
			elseif Descendant.Name == "Clouds" then
				-- The authored offset is the CENTRE of the drift, captured once. Read live it would
				-- creep, because the value being read is the one already being animated.
				local BaseX = Descendant:GetAttribute("DriftBaseX")
				local BaseY = Descendant:GetAttribute("DriftBaseY")

				if not BaseX then
					BaseX = Descendant.ImageRectOffset.X
					Descendant:SetAttribute("DriftBaseX", BaseX)
				end

				if not BaseY then
					-- A window authored at Y=0 is already at the top of the source and has nowhere to
					-- rise to, so the centre is pushed down by the amplitude to make room. That shifts
					-- the clouds by ten source pixels once, which at this scale is invisible - and it
					-- is the difference between a circle and a horizontal-only wobble.
					BaseY = math.max(Descendant.ImageRectOffset.Y, CloudDriftY)
					Descendant:SetAttribute("DriftBaseY", BaseY)
				end

				-- Clamped to what the source can actually give on each axis, so a window authored near
				-- an edge drifts less rather than sliding off it and showing a hard border.
				local RoomX = math.min(BaseX, math.max(1024 - Descendant.ImageRectSize.X - BaseX, 0))
				local RoomY = math.min(BaseY, math.max(640 - Descendant.ImageRectSize.Y - BaseY, 0))

				table.insert(Clouds, {
					Label = Descendant,
					BaseX = BaseX,
					BaseY = BaseY,
					AmplitudeX = math.min(CloudDriftX, RoomX),
					AmplitudeY = math.min(CloudDriftY, RoomY),
				})
			elseif Descendant.Name == "ScrollTexture" then
				-- HOLD THE AUTHORED ASPECT. TileSize is a fraction of the texture, and the texture is far
				-- taller than it is wide - so the same scale on both axes gives a tile whose shape is an
				-- accident of the texture's proportions. The width is re-derived from the rendered height
				-- and the aspect captured from Studio, which holds at any panel size.
				local Aspect = TileAspectFor(Descendant)
				local Width = Descendant.AbsoluteSize.X
				local Height = Descendant.AbsoluteSize.Y
				if Aspect and Width > 0 and Height > 0 then
					local TileHeight = Descendant.TileSize.Y.Scale * Height
					local Target = (TileHeight * Aspect) / Width
					if math.abs(Descendant.TileSize.X.Scale - Target) > 0.001 then
						Descendant.TileSize = UDim2.fromScale(Target, Descendant.TileSize.Y.Scale)
					end
				end

				-- The travel per cycle is ONE TILE, worked out from whatever tile size is authored -
				-- not a fixed one-mask-height. Sliding by anything other than a whole tile lands on a
				-- different frame than it started on and the wrap becomes a visible jump.
				--
				-- Only the VERTICAL scale matters here: the squaring above changes the width, and the
				-- texture only ever moves down.
				local Travel = Descendant.TileSize.Y.Scale * Descendant.Size.Y.Scale

				if Travel > 0 then
					-- The texture has to still cover the mask when it is a full tile above it, so it
					-- needs to be at least the mask plus one tile tall. Height is plumbing rather than a
					-- look choice - the TILE size is what controls the appearance - so it is corrected
					-- here rather than left to show a gap.
					local Needed = 1 + Travel
					if Descendant.Size.Y.Scale < Needed then
						-- Re-derive the tile against the new height so the tile keeps the same PIXEL
						-- size it was authored at.
						local TilePixels = Descendant.TileSize.Y.Scale * Descendant.Size.Y.Scale
						Descendant.Size = UDim2.new(Descendant.Size.X.Scale, Descendant.Size.X.Offset,
							Needed, 0)
						Descendant.TileSize = UDim2.new(Descendant.TileSize.X.Scale,
							Descendant.TileSize.X.Offset, TilePixels / Needed, 0)
					end

					table.insert(Textures, { Label = Descendant, Travel = Travel })
				end
			end
		end
	end
end

-- Paints the ladder from the server's state. The rows are authored, so this only ever WRITES to what
-- Marc built - it never creates or destroys a step.
local Green = { Top = Color3.fromRGB(17, 255, 0), Bottom = Color3.fromRGB(166, 255, 0), Stroke = Color3.fromRGB(3, 63, 0) }
local Grey = { Top = Color3.fromRGB(214, 214, 222), Bottom = Color3.fromRGB(160, 160, 172), Stroke = Color3.fromRGB(78, 78, 90) }

-- Slides the strip so the claimable step sits in the MIDDLE of the window.
--
-- THIS IS WHY THE TRACK IS A ScrollingFrame WITH ScrollingEnabled OFF. The player never drags it; it
-- is driven from their progress, so the step they can act on is always the one in front of them.
local ScrollTweenSeconds = 0.45
local ActiveScrollTween = nil

-- THE TAIL SPACER.
--
-- A ScrollingFrame cannot scroll past its own content, so the last steps could never reach the middle:
-- the canvas was 1556 in an 892 window, giving 664 of travel, while step 8 sits 1419 along. The strip
-- simply ran out and left the live step stuck near the right edge.
--
-- An empty frame at the end of the row buys that travel. Sized to HALF the window, which is what
-- centring the last step needs and no more.
local function EnsureTailSpacer(Track, Steps)
	local Spacer = Steps:FindFirstChild("TailSpacer")
	if not Spacer then
		Spacer = Instance.new("Frame")
		Spacer.Name = "TailSpacer"
		Spacer.BackgroundTransparency = 1
		-- Last, always: the layout is ordered and this has to be the far end of the row.
		Spacer.LayoutOrder = 9999
		Spacer.Parent = Steps
	end

	local Window = Track.AbsoluteSize.X
	local Step = Steps:FindFirstChild("Step1")
	local StepWidth = Step and Step.AbsoluteSize.X or 0

	-- Recomputed rather than authored, so it stays right at any panel size.
	local Needed = math.max(Window / 2 - StepWidth / 2, 0)

	-- WRITTEN IN THE CANVAS'S OWN UNITS, not in rendered pixels. RowSizer puts a UIScale on the shop's
	-- canvas so the authored pixel sizes come down on a small screen, and a UIScale sits BETWEEN the
	-- two: AbsoluteSize is measured after it, Size is written before it. Handing a measured number
	-- straight to Size would leave the spacer short by exactly that scale, and the last step would never
	-- quite reach the middle. The factor is taken from the step itself - rendered width against
	-- authored width - so it holds whatever the scale happens to be, and is 1 where there is none.
	local Authored = Step and Step.Size.X.Offset or 0
	local Factor = (Authored > 0 and StepWidth > 0) and (StepWidth / Authored) or 1

	if math.abs(Spacer.AbsoluteSize.X - Needed) > 1 then
		Spacer.Size = UDim2.new(0, Needed / Factor, 1, 0)
	end

	return Spacer
end

local function ScrollToStep(Track, Step, Immediate)
	if not Track or not Step then
		return
	end

	local Window = Track.AbsoluteSize.X
	if Window < 1 then
		return
	end

	-- Grown BEFORE the target is worked out, or the clamp below is against the old, shorter canvas.
	EnsureTailSpacer(Track, Step.Parent)

	local Canvas = Track.AbsoluteCanvasSize.X
	if Canvas < 1 then
		return
	end

	-- Where the step's MIDDLE sits along the canvas, measured from the strip's own left edge rather
	-- than from the screen - the track has already been scrolled, so screen position would compound.
	local Steps = Step.Parent
	local Offset = (Step.AbsolutePosition.X - Steps.AbsolutePosition.X) + Step.AbsoluteSize.X / 2

	-- Clamped to the ends: without this the first step pulls the strip back past its start, which
	-- would show empty space beside a centred card.
	local Target = math.clamp(Offset - Window / 2, 0, math.max(Canvas - Window, 0))

	if ActiveScrollTween then
		ActiveScrollTween:Cancel()
		ActiveScrollTween = nil
	end

	if Immediate then
		Track.CanvasPosition = Vector2.new(Target, 0)
		return
	end

	-- Tweened rather than snapped: the movement is what tells the player the ladder advanced, and a
	-- jump reads as the panel glitching rather than as progress.
	ActiveScrollTween = TweenService:Create(Track,
		TweenInfo.new(ScrollTweenSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ CanvasPosition = Vector2.new(Target, 0) })
	ActiveScrollTween:Play()
end

local function ApplyState(State)
	if type(State) ~= "table" or not Menu then
		return
	end

	LastState = State

	local Row = Menu.Inner.ScrollingFrame.Hold:FindFirstChild("Offer_LuckyPack")
	local Track = Row and Row:FindFirstChild("Track")
	local Steps = Track and Track:FindFirstChild("Steps")
	if not Steps then
		return
	end

	for _, Entry in ipairs(State.Steps) do
		local Step = Steps:FindFirstChild("Step" .. Entry.Index)
		if Step then
			local Claimable = (Entry.Index == State.Index + 1)
			local StepState = Entry.Claimed and "Claimed" or (Claimable and "Claimable" or "Locked")

			-- Everything the press handler needs, written where it reads it from.
			Step:SetAttribute("State", StepState)
			Step:SetAttribute("Free", Entry.Free == true)
			Step:SetAttribute("Rarity", Entry.Rarity)
			Step:SetAttribute("ProductName", Entry.Product)

			local Catalogue = ItemCatalog.Items[Entry.Item]
			local Image = Catalogue and Catalogue.Image
			-- WARNED, not silently blank. An item with no icon draws an empty card, and on a paid step
			-- that is a blank square with a price on it - the sort of thing that is only ever noticed by
			-- a player rather than by anyone testing.
			if type(Image) ~= "string" or Image == "" then
				warn("[ExclusiveShopController] no icon for " .. tostring(Entry.Item)
					.. " - it will render as an empty card")
				Image = ""
			end
			Step.Card.Icon.Image = Image
			Step.Card.Count.Text = "x" .. tostring(Entry.Amount)

			-- HOVER DATA [Marc, v3.9.156]. Bound to the CARD rather than the whole step, so the panel does
			-- not follow the cursor onto the claim button underneath it.
			InventoryHintController.Bind(Step.Card, Entry.Item)

			local Button = Step.Button
			local Palette = Claimable and Green or Grey
			Button:FindFirstChildOfClass("UIGradient").Color = ColorSequence.new(Palette.Top, Palette.Bottom)
			Button:FindFirstChildOfClass("UIStroke").Color = Palette.Stroke

			local Label, Robux = Button.Label, Button.Robux
			if Entry.Claimed then
				Robux.Visible = false
				Label.Text = "Claimed"
				Label.AnchorPoint = Vector2.new(0.5, 0.5)
				Label.Position = UDim2.fromScale(0.5, 0.5)
				-- The SIZE has to move with the position. Without this a step that was FREE keeps the
				-- full-width label when it becomes a price, and a 0.92 wide label starting at 0.42 runs
				-- straight off the end of the button - which is what pushed the Robux icon out of bounds.
				Label.Size = UDim2.fromScale(0.92, 0.7)
				Label.TextXAlignment = Enum.TextXAlignment.Center
			elseif Entry.Free then
				Robux.Visible = false
				Label.Text = "FREE"
				Label.AnchorPoint = Vector2.new(0.5, 0.5)
				Label.Position = UDim2.fromScale(0.5, 0.5)
				Label.Size = UDim2.fromScale(0.92, 0.7)
				Label.TextXAlignment = Enum.TextXAlignment.Center
			else
				-- ROBLOX'S OWN GLYPH, not ours. FormatProductCost returns the symbol and the number as
				-- one string, so the icon is part of the text - which means it picks up the label's
				-- UIStroke and font for free. Our ImageLabel could never match those, and showing both
				-- drew the icon twice.
				Robux.Visible = false

				-- The price is whatever Roblox reports, so a Premium discount or a regional price is
				-- correct without anyone editing the game.
				local Ok, Text = pcall(PurchaseController.FormatProductCost, Entry.Product)
				Label.Text = (Ok and Text) and tostring(Text) or "..."
				-- Centred, because the glyph now lives inside the text rather than beside it.
				Label.AnchorPoint = Vector2.new(0.5, 0.5)
				Label.Position = UDim2.fromScale(0.5, 0.5)
				Label.Size = UDim2.fromScale(0.92, 0.7)
				Label.TextXAlignment = Enum.TextXAlignment.Center
			end

			local Mask = Step:FindFirstChild("BurstMask")
			local Sun = Mask and Mask:FindFirstChild("Sunburst")
			if Sun then
				Sun.Visible = Claimable
			end
		end
	end

	-- THE ARROWS.
	--
	-- Fully opaque, never dimmed: a faded arrow reads as a disabled control rather than as a joining
	-- line, and these are decoration between the rungs.
	--
	-- All of them stay VISIBLE. Hiding the live step's arrow made sense when the strip pinned that step
	-- to the left edge, where the arrow hung off past it - but centred, the gap just leaves a hole in
	-- the middle of the ladder.
	for Index = 2, #State.Steps do
		local Arrow = Steps:FindFirstChild("Arrow" .. Index)
		if Arrow then
			local Icon = Arrow:FindFirstChild("Icon")
			if Icon then
				Icon.ImageTransparency = 0
			end
			Arrow.Visible = true
		end
	end

	-- FOLLOW THE LADDER. Deferred so the layout has settled: a step's AbsolutePosition is stale on the
	-- frame its contents changed, and centring on a stale position lands the strip in the wrong place.
	--
	-- The FIRST state push jumps rather than tweens - a player opening the shop at step six should find
	-- it already in front of them, not watch the strip slide there.
	local Live = Steps:FindFirstChild("Step" .. (State.Index + 1))
	if Live then
		local Immediate = not HasScrolled
		HasScrolled = true
		task.defer(function()
			ScrollToStep(Track, Live, Immediate)
		end)
	end
end

-- Clones the shine onto every PURCHASABLE button, once each, and takes it off ones that are not.
--
-- Only buttons you can actually press: a greyed-out step is either already claimed or not reachable
-- yet, and shimmering it advertises something the player cannot do. The Lucky Pack's ladder changes
-- state as it is claimed, so this is re-evaluated on every refresh rather than wired once.
-- The Robux glyph (a private-use character the Roblox fonts draw as the Robux symbol) - the shop shows
-- it in place of the Robux icon image everywhere (v3.9.421).
local RobuxGlyph = "\u{E002}"

local function IsPurchasable(Button)
	-- A LUCKY PACK step: the step above it carries the state the server sent.
	local Step = Button.Parent
	if Step and Step.Name:match("^Step%d+$") then
		return Step:GetAttribute("State") == "Claimable"
	end

	-- Every other buy button in the shop is always live.
	return Button.Name == "BuyButton"
end

local function WireShines()
	if not Menu then
		return
	end

	local Template = Menu:FindFirstChild("ShineTemplate")
	if not Template then
		return
	end

	for _, Descendant in ipairs(Menu:GetDescendants()) do
		if Descendant:IsA("Frame")
			and (Descendant.Name == "BuyButton" or Descendant.Name == "Button")
			and Descendant:FindFirstChild("ActualButton") then

			local Existing = Descendant:FindFirstChild("Shine")
			local Wanted = IsPurchasable(Descendant)

			if Wanted then
				local Shine = Existing
				if not Shine then
					Shine = Template:Clone()
					Shine.Name = "Shine"
					Shine.Visible = true
					-- Above the button's fill and gradient, below its label and Robux icon.
					Shine.ZIndex = ShineZIndex

					local Corner = Descendant:FindFirstChildOfClass("UICorner")
					local ShineCorner = Shine:FindFirstChildOfClass("UICorner")
					if Corner and ShineCorner then
						ShineCorner.CornerRadius = Corner.CornerRadius
					end

					Shine.Parent = Descendant
				end

				-- TRACKED WHETHER OR NOT WE JUST MADE IT. A shine saved into StarterGui already exists
				-- when this first runs, and the old code treated "already there" as "nothing to do" - so
				-- it was never added to the animation list and never moved. That is why the effect did
				-- nothing in game while looking correct in the tree.
				local Known = false
				for _, Tracked in ipairs(Shines) do
					if Tracked == Shine then
						Known = true
						break
					end
				end
				if not Known then
					table.insert(Shines, Shine)
				end
			elseif Existing then
				-- Claimed or locked since the last pass.
				for Index = #Shines, 1, -1 do
					if Shines[Index] == Existing then
						table.remove(Shines, Index)
					end
				end
				Existing:Destroy()
			end
		end
	end
end

-- Fills in the price on every card that names a pass or a product.
--
-- ALWAYS from Roblox, never from a number typed into the label. Roblox Premium discounts, regional
-- pricing and any change made on the dashboard are all invisible to a hardcoded string - it would be
-- right for whoever typed it and wrong for a chunk of players.
--
-- A card opts in by carrying a PassName or ProductName attribute. Nothing else is touched, so a card
-- with no id keeps whatever is authored on it until one is set.
-- OWNERSHIP, re-fetched rather than trusted.
--
-- PurchaseController asks the server for the owned list ONCE at startup, and the server is still
-- working through UserOwnsGamePassAsync for each pass at that point - so the answer is whatever had
-- loaded so far. It also fires an update per pass as each resolves, and any of those that land before
-- the client has connected are simply lost: FireClient does not queue for a listener that does not
-- exist yet.
--
-- Between the two, some passes read as owned and some do not, which is why a player who owns
-- everything still sees prices on half the cards.
--
-- So this asks again once the server says it has finished, and uses that answer in preference to the
-- cached one.
local OwnedOverride = nil

local function OwnsPass(PassName)
	if OwnedOverride and OwnedOverride[PassName] ~= nil then
		return OwnedOverride[PassName] == true
	end

	local Owned = false
	pcall(function()
		Owned = PurchaseController.OwnsPass(PassName) == true
	end)
	return Owned
end

-- Paints a card that sells a GAMEPASS: its price, and whether it is already owned.
--
-- Owned passes are not hidden. A player who bought one should still see it in the shop - vanishing it
-- reads as the purchase having gone wrong, and it is the only place the perk is described.
local function PaintPassCard(Card, PassName)
	local Button = Card:FindFirstChild("BuyButton")
	if not Button then
		return
	end

	local Label = Button:FindFirstChild("Price") or Button:FindFirstChild("Label")
	local Robux = Button:FindFirstChild("Robux")

	local Owned = OwnsPass(PassName)

	Card:SetAttribute("Owned", Owned)

	if Owned then
		if Robux then
			Robux.Visible = false
		end
		if Label then
			Label.Text = "OWNED"
			Label.AnchorPoint = Vector2.new(0.5, 0.5)
			Label.Position = UDim2.fromScale(0.5, 0.5)
			Label.Size = UDim2.new(0.92, 0, Label.Size.Y.Scale, Label.Size.Y.Offset)
			Label.TextXAlignment = Enum.TextXAlignment.Center
		end

		local Gradient = Button:FindFirstChildOfClass("UIGradient")
		if Gradient then
			if not OwnedGradientBackup[Button] then
				OwnedGradientBackup[Button] = Gradient.Color
			end
			Gradient.Color = ColorSequence.new(
				Color3.fromRGB(214, 214, 222), Color3.fromRGB(160, 160, 172))
		end
		return
	end

	-- Not owned: restore whatever the button looked like before, then show the live price.
	local Gradient = Button:FindFirstChildOfClass("UIGradient")
	if Gradient and OwnedGradientBackup[Button] then
		Gradient.Color = OwnedGradientBackup[Button]
	end

	local Ok, Text = pcall(PurchaseController.FormatProductCost, PassName)
	if Ok and Text and Text ~= "Error" and Label then
		Label.Text = tostring(Text)
		-- Roblox's string carries its own glyph, so ours comes off.
		if Robux then
			Robux.Visible = false
		end
		Label.AnchorPoint = Vector2.new(0.5, 0.5)
		Label.Position = UDim2.fromScale(0.5, 0.5)
		Label.Size = UDim2.new(0.92, 0, Label.Size.Y.Scale, Label.Size.Y.Offset)
		Label.TextXAlignment = Enum.TextXAlignment.Center
	end
end

-- WHICH PRODUCT A CARD SELLS, from the attribute if it has one and from the config if it does not.
--
-- THE ATTRIBUTE ALONE WAS NOT ENOUGH, and the Loot Pack is why. Its card carried no ProductName, so
-- the fetch below was skipped entirely and the button kept its AUTHORED label - a hardcoded "149",
-- typed back when the card was a placeholder pointing at Merchant_Tier3 (149 R$). The pack has had its
-- own product since, at a different price, so the shop advertised one number and charged another.
--
-- The four cash cards sat on the same fault for the same reason: no attribute, so 49 / 199 / 699 /
-- 1999 were frozen strings that only happened to be right on the day they were typed.
--
-- RESOLVING FROM THE CONFIG CLOSES IT PROPERLY. Both the Loot Pack and the cash packs already name
-- their frame there, so the card does not need decorating and a re-authored frame cannot silently lose
-- its price again. The attribute still wins where one is set, so any card can override this by hand.
local function ResolveProductName(Card)
	local Attribute = Card:GetAttribute("ProductName")
	if Attribute then
		return Attribute
	end

	if Card.Name == ExclusiveShopConfig.LootPack.FrameName then
		return ExclusiveShopConfig.LootPack.ProductName
	end

	local Pack = ExclusiveShopConfig.GetCashPack(Card.Name) or ExclusiveShopConfig.GetGemPack(Card.Name)
	if Pack then
		return Pack.ProductName
	end

	return nil
end

local function RefreshPrices()
	if not Menu then
		return
	end

	for _, Descendant in ipairs(Menu:GetDescendants()) do
		if Descendant:IsA("Frame") and Descendant.Name == "BuyButton" then
			local Card = Descendant.Parent
			local PassName = Card and Card:GetAttribute("PassName")
			local ProductName = Card and ResolveProductName(Card)

			-- A pass card has its own painter: it also has to say OWNED, which a product never does.
			if PassName then
				PaintPassCard(Card, PassName)
			else
			-- The icon's visibility is decided BELOW, once it is known whether a price could be
			-- fetched: Roblox's string brings its own glyph, a bare number does not.
			local Text
			-- FormatProductCost reads ProductCosts, and PurchaseController fills that table from BOTH
			-- Passes and Products - passes at line 123, products at 133 - so one call covers both and
			-- there is no FormatPassCost to reach for.
			local Name = PassName or ProductName
			if Name then
				local Ok, Value = pcall(PurchaseController.FormatProductCost, Name)
				if Ok and Value ~= "Error" then
					Text = Value
				end
			end

			local Label = Descendant:FindFirstChild("Price") or Descendant:FindFirstChild("Label")
			local Robux = Descendant:FindFirstChild("Robux")

			if Label then
				if Text then
					-- Roblox's own glyph is inside the fetched string, so OUR icon comes off - showing
					-- both is what drew it twice on the Lucky Pack.
					Label.Text = tostring(Text)
					if Robux then
						Robux.Visible = false
					end
					Label.AnchorPoint = Vector2.new(0.5, 0.5)
					Label.Position = UDim2.fromScale(0.5, 0.5)
					Label.Size = UDim2.new(0.92, 0, Label.Size.Y.Scale, Label.Size.Y.Offset)
					Label.TextXAlignment = Enum.TextXAlignment.Center
				else
					-- No id on this card yet, so there is no fetched string and no glyph with it. The
					-- Robux GLYPH goes in front of the authored price instead of our icon image (v3.9.421 -
					-- glyphs everywhere in the shop), centred like the fetched prices.
					if Robux then
						Robux.Visible = false
					end
					if Label.Text:sub(1, #RobuxGlyph) ~= RobuxGlyph then
						Label.Text = RobuxGlyph .. " " .. Label.Text
					end
					Label.AnchorPoint = Vector2.new(0.5, 0.5)
					Label.Position = UDim2.fromScale(0.5, 0.5)
					Label.Size = UDim2.new(0.92, 0, Label.Size.Y.Scale, Label.Size.Y.Offset)
					Label.TextXAlignment = Enum.TextXAlignment.Center
				end
			end
			end
		end
	end
end

function ExclusiveShopController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 20)
	Menu = GameUI and GameUI:WaitForChild("ExclusiveShopMenu", 20)
	if not Menu then
		warn("[ExclusiveShopController] no ExclusiveShopMenu")
		return
	end

	Collect()

	-- THE LOOT PACK CARD'S CONTENTS, built from the pack definition.
	--
	-- The card ships with five authored items - 25,000 Cash and four potions - which is not what the pack
	-- actually grants, so it advertised one thing and handed over another. Driving the row from config
	-- means the two cannot disagree.
	local Pack = ExclusiveShopConfig.LootPack
	local LootCard = Menu:FindFirstChild(Pack.FrameName, true)
	local Contents = LootCard and LootCard:FindFirstChild("Contents")
	local ItemTemplate = Contents and Contents:FindFirstChild("ItemTemplate")

	if Contents and ItemTemplate then
		for _, Child in ipairs(Contents:GetChildren()) do
			if Child:IsA("GuiObject") and Child ~= ItemTemplate then
				Child:Destroy()
			end
		end

		-- One cell per item, all of them real. The pack is a fixed list, so the row can show exactly what
		-- lands rather than the "?" placeholders it used while the contents were randomised.
		for Index, Entry in ipairs(ExclusiveShopConfig.GetLootPackContents()) do
			local Cell = ItemTemplate:Clone()
			Cell.Name = "Item" .. Index
			Cell.LayoutOrder = Index
			Cell.Visible = true

			local Icon = Cell:FindFirstChild("Icon")
			if Icon then
				-- Currency has no catalogue entry, so its icon comes from the cash one the rest of the
				-- shop uses.
				local Catalog = ItemCatalog.Items[Entry.Name]
				-- An ENCHANTMENT (the Loot Pack's Lucky Loot) isn't an item: its picture is EnchantmentConfig's.
				local Enchant = nil
				if Entry.Type == "Enchant" then
					local Ok, EnchantmentConfig = pcall(function()
						return require(Shared.CONFIG.Content.EnchantmentConfig)
					end)
					Enchant = Ok and EnchantmentConfig.Get(Entry.Name) or nil
				end
				Icon.Image = (Enchant and Enchant.Image)
					or (Catalog and Catalog.Image)
					or (Entry.Type == "Currency" and "rbxassetid://94302028312083")
					or ""

				if Icon.Image == "" then
					warn(string.format("[ExclusiveShop] Loot Pack item %q has no icon", tostring(Entry.Name)))
				end
			end

			local Count = Cell:FindFirstChild("Count")
			if Count then
				local Ok, Text = pcall(ValueFormatUtils.FormatCompactNumber, Entry.Amount)
				Count.Text = "x" .. ((Ok and Text) and tostring(Text) or tostring(Entry.Amount))
			end

			-- HOVER DATA [Marc, v3.9.156]. BindReward rather than Bind, because this row DOES carry a
			-- Currency entry - the note above about its icon coming from the cash one says so.
			InventoryHintController.BindReward(Cell, Entry)

			Cell.Parent = Contents
		end

		local Subtitle = LootCard:FindFirstChild("Subtitle")
		if Subtitle and Pack.Subtitle then
			Subtitle.Text = Pack.Subtitle
		end
	end

	-- THE PUPPY EGG CARD (v3.9.418): its big egg bobs gently up and down to draw the eye, and the puppies
	-- in its row sit and do their Pet animation now and then - unless potato mode is on (toggled live).
	local PuppyCard = Menu:FindFirstChild("Offer_PuppyEgg", true)
	if PuppyCard then
		local Egg = PuppyCard:FindFirstChild("EggIcon", true)
		if Egg then
			local Home = Egg.Position
			local Up = Home - UDim2.fromScale(0, 0.045)
			Egg.Position = Home
			TweenService:Create(Egg, TweenInfo.new(1.4, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true), { Position = Up }):Play()
		end

		-- The sunburst behind the egg (v3.9.422) turns slowly, wherever it sits on the card.
		local Burst = PuppyCard:FindFirstChild("EggSunburst", true)
		if Burst then
			RunService.RenderStepped:Connect(function(Delta)
				if Menu.Visible then
					Burst.Rotation = (Burst.Rotation + Delta * 20) % 360
				end
			end)
		end

		local Settings = nil
		pcall(function()
			Settings = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("SettingsApplyController"))
		end)
		local function IsPotato()
			local Ok, Result = pcall(function()
				return Settings and Settings.IsPotato()
			end)
			return Ok and Result == true
		end

		-- HOVER INFO (v3.9.445): each puppy in the row shows the same panel as a pet card in the inventory -
		-- its name, "Pet", and its perk (the chance is already on the card, so it is not repeated here).
		-- Cells are Pet1..PetN in the order of EggConfig.Eggs.Puppy.Pets.
		pcall(function()
			local EggConfig = require(Shared.CONFIG.Content.EggConfig)
			local Hints = require(script.Parent.Parent:WaitForChild("Inventory"):WaitForChild("InventoryHintController"))
			local Row = PuppyCard:FindFirstChild("Contents")
			for Index, Entry in ipairs(EggConfig.Eggs.Puppy.Pets) do
				local Cell = Row and Row:FindFirstChild("Pet" .. Index)
				local Info = EggConfig.Pets[Entry.Pet]
				if Cell and Info then
					Hints.BindText(Cell, Info.DisplayName, Info.Perk or "", "Pet")
				end
			end
		end)

		-- Each puppy: unanchor its joints so the rig can move, then a looping Sit and a one-shot Pet.
		local Pets = {}
		for _, View in ipairs(PuppyCard:GetDescendants()) do
			local World = View:IsA("ViewportFrame") and View:FindFirstChildOfClass("WorldModel")
			local Pet = World and World:FindFirstChildOfClass("Model")
			local Folder = Pet and Pet:FindFirstChild("Animations")
			local Controller = Pet and (Pet:FindFirstChildWhichIsA("AnimationController", true) or Pet:FindFirstChildWhichIsA("Humanoid", true))
			if Folder and Controller then
				local Root = Pet:FindFirstChild("HumanoidRootPart") or Pet.PrimaryPart
				for _, Part in ipairs(Pet:GetDescendants()) do
					if Part:IsA("BasePart") then
						Part.Anchored = Part == Root or Root == nil
					end
				end
				local Animator = Controller:FindFirstChildOfClass("Animator") or Instance.new("Animator")
				Animator.Parent = Controller
				local function Load(Name, Looped, Priority)
					local Animation = Folder:FindFirstChild(Name)
					if not (Animation and Animation:IsA("Animation")) then
						return nil
					end
					local Ok, Track = pcall(function()
						return Animator:LoadAnimation(Animation)
					end)
					if Ok and Track then
						Track.Looped = Looped
						Track.Priority = Priority
						return Track
					end
					return nil
				end
				table.insert(Pets, {
					Sit = Load("Sit", true, Enum.AnimationPriority.Idle),
					Pet = Load("Pet", false, Enum.AnimationPriority.Action),
					Next = os.clock() + 3 + math.random() * 10,
				})
			end
		end

		local Animating = false
		local function SetAnimating(On)
			if On == Animating then
				return
			end
			Animating = On
			for _, Entry in ipairs(Pets) do
				if Entry.Sit then
					if On then
						Entry.Sit:Play(0.2)
					else
						Entry.Sit:Stop(0.2)
					end
				end
				if not On and Entry.Pet then
					Entry.Pet:Stop(0.1)
				end
			end
		end
		local function Refresh()
			SetAnimating(Menu.Visible and not IsPotato())
		end
		Menu:GetPropertyChangedSignal("Visible"):Connect(Refresh)
		if Settings and Settings.BindToUpdate then
			pcall(function()
				Settings.BindToUpdate("PotatoMode"):Connect(Refresh)
			end)
		end
		Refresh()
		RunService.Heartbeat:Connect(function()
			if not Animating then
				return
			end
			local Now = os.clock()
			for _, Entry in ipairs(Pets) do
				if Entry.Pet and Now >= Entry.Next then
					Entry.Pet:Play(0.15)
					Entry.Next = Now + 12 + math.random() * 6
				end
			end
		end)
	end

	-- THE CASH CARDS get their ProductName stamped on BEFORE the buttons are wired, because both
	-- WireButtons and RefreshPrices read that attribute - the click and the price come from it.
	--
	-- Keyed by the frame's name rather than its position, so reordering the row in Studio cannot point
	-- a card at the wrong product.
	local CashRow = Menu:FindFirstChild("CashRow", true)
	if CashRow then
		for _, Card in ipairs(CashRow:GetChildren()) do
			if Card:IsA("GuiObject") then
				local Pack = ExclusiveShopConfig.GetCashPack(Card.Name)
				if Pack then
					Card:SetAttribute("ProductName", Pack.ProductName)
				else
					warn(string.format("[ExclusiveShopController] cash card %q has no pack in config", Card.Name))
				end
			end
		end
	else
		warn("[ExclusiveShopController] no CashRow in the shop menu")
	end

	-- THE GEM CARDS (v3.9.515), stamped the same way from ExclusiveShopConfig.GemPacks.
	local GemRow = Menu:FindFirstChild("GemRow", true)
	if GemRow then
		for _, Card in ipairs(GemRow:GetChildren()) do
			if Card:IsA("GuiObject") then
				local Pack = ExclusiveShopConfig.GetGemPack(Card.Name)
				if Pack then
					Card:SetAttribute("ProductName", Pack.ProductName)
				else
					warn(string.format("[ExclusiveShopController] gem card %q has no pack in config", Card.Name))
				end
			end
		end
	end

	WireButtons()
	WireShines()

	-- Prices need the fetch to have finished, so this runs off the main thread rather than holding up
	-- the rest of Start.
	task.spawn(RefreshPrices)

	-- RE-ASK FOR OWNERSHIP once the server has finished checking every pass.
	--
	-- PassesLoaded is a player attribute the server sets after the last UserOwnsGamePassAsync returns,
	-- and attributes replicate - so this is the one moment the answer is complete. Waiting for it and
	-- invoking again is what turns a half-filled cache into the real list.
	task.spawn(function()
		if not LocalPlayer:GetAttribute("PassesLoaded") then
			-- A timeout, not a bare wait: an attribute that never arrives must not leave the shop stuck
			-- showing prices for passes the player owns.
			local Deadline = os.clock() + 30
			while not LocalPlayer:GetAttribute("PassesLoaded") and os.clock() < Deadline do
				task.wait(0.25)
			end
		end

		local Purchases = game:GetService("ReplicatedStorage"):WaitForChild("Communication", 10)
		local GameFolder = Purchases and Purchases:FindFirstChild("GAME")
		local Folder = GameFolder and GameFolder:FindFirstChild("Purchases")
		local GetOwned = Folder and Folder:FindFirstChild("GetOwned")

		if GetOwned and GetOwned:IsA("RemoteFunction") then
			local Ok, Result = pcall(function()
				return GetOwned:InvokeServer()
			end)

			if Ok and type(Result) == "table" then
				OwnedOverride = Result
				RefreshPrices()
			end
		end
	end)

	-- REPAINT WHEN A PURCHASE LANDS. PurchaseController fires Updated once it has re-checked
	-- ownership, so a pass bought right now flips its card to OWNED without a rejoin - and without the
	-- shop having to poll for it.
	pcall(function()
		PurchaseController.Updated:Connect(function(ProductName)
			-- Keep the re-fetched list in step, or a pass bought now would be overwritten by the older
			-- answer on the next repaint.
			if OwnedOverride and type(ProductName) == "string" then
				OwnedOverride[ProductName] = true
			end
			task.spawn(RefreshPrices)
		end)
	end)

	-- THE BAR BUTTON.
	--
	-- Bound through a function that can be RE-RUN, because RivetUI has ResetOnSpawn = true: every
	-- respawn destroys it and copies a fresh one from StarterGui. Captured once, the button becomes a
	-- destroyed instance with no Activated connection - it still hovers, because Buttonize is on the
	-- new copy's own properties, and pressing it does nothing forever.
	--
	-- That is the "shop will not open again" bug, and it is the same one the rewards button had.
	local function BindBarButton()
		local RivetUI = PlayerGui:FindFirstChild("RivetUI")
		local Bars = RivetUI and RivetUI:FindFirstChild("GameBars")
		local Bottom = Bars and Bars:FindFirstChild("BottomBar")
		local Button = Bottom and Bottom:FindFirstChild("Shop")
		if not Button then
			return false
		end

		BarButton = Button

		local Actual = Button:FindFirstChild("ActualButton")
		if Actual then
			MenuController.Buttonize(Actual, Button:FindFirstChildOfClass("UIScale") or Button,
				HoverScale, ButtonOptions)

			-- A fresh instance every time, so this cannot stack up.
			Actual.Activated:Connect(function()
				SetMenuOpen(not Menu.Visible)
			end)
		end

		SetButtonIcon(Menu.Visible)
		return true
	end

	PlayerGui:WaitForChild("RivetUI", 20)
	BindBarButton()

	-- REBOUND whenever RivetUI comes back. Deferred and retried, because the ScreenGui is parented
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

			warn("[ExclusiveShopController] the shop bar button never came back after a respawn")
		end)
	end)

	-- Bound to the MENU, which has ResetOnSpawn = false and survives - so this is a one-time connect.
	Menu:GetPropertyChangedSignal("Visible"):Connect(function()
		SetButtonIcon(Menu.Visible)
	end)

	local Communication = game:GetService("ReplicatedStorage"):WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("LuckyPack")
	ClaimFreeRemote = Folder:WaitForChild("ClaimFree")
	IntentRemote = Folder:WaitForChild("Intent")

	Folder:WaitForChild("State").OnClientEvent:Connect(ApplyState)

	Folder:WaitForChild("Claimed").OnClientEvent:Connect(function()
		pcall(UiSfx.Play, "GiftOpen")
	end)

	local Angle = 0
	local SinceRefresh = 0
	local DriftClock = 0
	local TextureClock = 0
	local ShineClock = 0

	RunService.Heartbeat:Connect(function(Delta)
		-- The BAR button's burst turns whether the menu is open or shut - it lives on the HUD, not in
		-- the panel, so it must not stop when the panel does.
		local BarSun = BarButton and BarButton:FindFirstChild("Sunburst")
		if BarSun then
			BarSun.Rotation = (BarSun.Rotation + Delta * BarSunburstSpeed) % 360
		end

		-- Everything below is inside the panel. Closed is the common case, so it is checked first.
		if not Menu.Visible then
			return
		end

		SinceRefresh += Delta
		if SinceRefresh >= RefreshInterval then
			SinceRefresh = 0
			Collect()
			WireButtons()
			WireShines()
		end

		Angle = (Angle + Delta * SunburstSpeed) % 360
		for Index = #Sunbursts, 1, -1 do
			local Sunburst = Sunbursts[Index]
			if not Sunburst.Parent then
				-- Claimed out from under us between refreshes.
				table.remove(Sunbursts, Index)
			elseif Sunburst.Visible then
				-- One angle for all of them, so every burst in the shop stays in phase.
				Sunburst.Rotation = Angle
			end
		end

		-- Both axes off the same clock, a quarter turn apart: cos on X, sin on Y traces a circle. No
		-- wrap to snap at, because a full turn lands exactly where it started.
		DriftClock = (DriftClock + Delta) % CloudDriftSeconds
		local Turn = (DriftClock / CloudDriftSeconds) * math.pi * 2
		local OffsetX = math.cos(Turn)
		local OffsetY = math.sin(Turn)

		for Index = #Clouds, 1, -1 do
			local Entry = Clouds[Index]
			if not Entry.Label.Parent then
				table.remove(Clouds, Index)
			else
				Entry.Label.ImageRectOffset = Vector2.new(
					Entry.BaseX + OffsetX * Entry.AmplitudeX,
					Entry.BaseY + OffsetY * Entry.AmplitudeY
				)
			end
		end

		-- Downward: the texture starts one tile ABOVE its mask and slides to zero, then wraps. Phase
		-- rather than an accumulating position, so it can never drift out of alignment over a long
		-- session the way repeated additions would.
		TextureClock = (TextureClock + Delta) % TextureScrollSeconds
		local Phase = TextureClock / TextureScrollSeconds

		for Index = #Textures, 1, -1 do
			local Entry = Textures[Index]
			if not Entry.Label.Parent then
				table.remove(Textures, Index)
			else
				local Current = Entry.Label.Position
				Entry.Label.Position = UDim2.new(Current.X.Scale, Current.X.Offset,
					(Phase - 1) * Entry.Travel, 0)
			end
		end

		-- THE SHIMMER. One clock for every card, so they all flash together.
		local Cycle = ShineSweepSeconds + ShineRestSeconds
		ShineClock = (ShineClock + Delta) % Cycle
		local Sweep = math.min(ShineClock / ShineSweepSeconds, 1)

		for Index = #Shines, 1, -1 do
			local Shine = Shines[Index]
			local Card = Shine.Parent
			if not Card then
				table.remove(Shines, Index)
			else
				local Gradient = Shine:FindFirstChildOfClass("UIGradient")
				if Gradient then
					-- Scaled by the card's ASPECT: the offset is in gradient space, so without this the
					-- band would cross a wide row and a narrow cash card at completely different speeds.
					local Height = math.max(Card.AbsoluteSize.Y, 1)
					local Aspect = Card.AbsoluteSize.X / Height
					local From = -2 * Aspect
					local To = 6 * Aspect

					-- Parked off the top during the rest, so the card is clean between passes rather
					-- than holding a band at the bottom edge.
					Gradient.Offset = Vector2.new(0, From + (To - From) * Sweep)
				end
			end
		end
	end)
end

return ExclusiveShopController
