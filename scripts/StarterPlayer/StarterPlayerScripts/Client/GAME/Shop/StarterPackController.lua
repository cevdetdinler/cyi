-- StarterPackController.luau
--
-- Client side of the starter pack offer. Right now it turns the sunburst behind the value flash; the
-- countdown, the contents and the purchase come once StarterpackConfig has packs in it.
--
-- The menu is AUTHORED in StarterGui - Marc builds it by hand - so this reads the tree rather than
-- owning it. Anything named Sunburst under the menu gets turned, which means a burst added to another
-- part of the panel later needs no change here.
--
-- API:
--   StarterPackController.Start()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local PurchaseController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Commerce"):WaitForChild("PurchaseController"))

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StarterpackConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Commerce"):WaitForChild("StarterpackConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local AchievementCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("AchievementCatalog"))
-- The hover panel the inventory and the merchant already use, so a pack item explains itself the same
-- way the same item does everywhere else.
local InventoryHintController = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Inventory"):WaitForChild("InventoryHintController"))
local UiSfx = require(Shared:WaitForChild("UiSfx"))
-- The loot banner every other payout uses. A starter pack is the biggest single grant in the game and
-- was landing with nothing but a sound.
local RewardsController = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Progression"):WaitForChild("RewardsController"))

local StarterPackController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Menu = nil

-- Slower than the shop's 18. This burst sits under a line of text rather than behind a button that
-- wants pressing, so it should read as a shine rather than as something demanding attention.
local SunburstSpeed = 10

-- Rebuilt on a timer rather than every frame: sweeping the menu sixty times a second to find one
-- ImageLabel is work for nothing.
local RefreshInterval = 1

local Sunbursts = {}
local Shines = {}

-- SHIMMER, matching the shop's exactly: a white band sweeps diagonally across the button, then rests.
--
-- Same numbers as ExclusiveShopController on purpose. If a player has both open in a session, two
-- different cadences would read as one of them being broken.
local ShineSweepSeconds = 2
local ShineRestSeconds = 2

-- THE VALUE PULSE.
--
-- The label breathes between its normal size and slightly larger, so the headline figure catches the
-- eye without ever being the loudest thing on the panel.
--
-- 6% and a two second round trip is deliberately restrained: anything bigger reads as a wobble rather
-- than emphasis, and a fast pulse on a static panel becomes irritating within seconds.
local ValuePulseAmount = 0.06
local ValuePulseSeconds = 2

-- THE BANNER'S CHEST ROCK.
--
-- A small rotation back and forth rather than a spin: the chest has a right way up, and turning it
-- past a few degrees stops reading as "look at me" and starts reading as broken.
local ChestRockDegrees = 7
local ChestRockSeconds = 1.6

-- Slower than the menu's burst. This one sits on the HUD for up to two hours of playtime, and anything
-- at menu speed there becomes a distraction rather than a shine.
local BannerSunburstSpeed = 5

local ValueScales = {}
local Banner = nil

-- Server state. Nil until the first push, which is why nothing is drawn before then.
local State = nil
local HoverScale = 1.06
local ButtonOptions = { IconRotation = false }

-- SPARKLES off the chest.
--
-- Opaque, not faded: a translucent sparkle on a bright HUD disappears against the sky. They fade out
-- only at the very end of their life so they do not pop.
local SparkleCount = 3
local SparkleLifeSeconds = 0.9
local SparkleInterval = 0.35

local function SparkleTemplate()
	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Rivet = Assets and Assets:FindFirstChild("RIVET")
	local Fx = Rivet and Rivet:FindFirstChild("FX")
	local Ui = Fx and Fx:FindFirstChild("UI")
	return Ui and Ui:FindFirstChild("Sparkle")
end

local function SpawnSparkle(Chest)
	local Template = SparkleTemplate()
	if not Template or not Chest then
		return
	end

	local Sparkle = Template:Clone()
	Sparkle.Name = "ChestSparkle"
	Sparkle.AnchorPoint = Vector2.new(0.5, 0.5)
	-- Anywhere across the chest, biased to its upper half where the lid is.
	Sparkle.Position = UDim2.fromScale(0.2 + math.random() * 0.6, 0.15 + math.random() * 0.5)
	local Size = 0.18 + math.random() * 0.14
	Sparkle.Size = UDim2.fromScale(Size, Size)
	Sparkle.SizeConstraint = Enum.SizeConstraint.RelativeYY
	Sparkle.ImageTransparency = 0
	Sparkle.Rotation = math.random(0, 360)
	Sparkle.ZIndex = 9
	Sparkle.Parent = Chest

	-- Driven by hand rather than tweened, so one loop owns every moving thing on this banner and they
	-- cannot drift apart.
	task.spawn(function()
		local Elapsed = 0
		while Elapsed < SparkleLifeSeconds and Sparkle.Parent do
			Elapsed += RunService.Heartbeat:Wait()
			local Phase = math.min(Elapsed / SparkleLifeSeconds, 1)

			-- Grows in, holds, shrinks out - a twinkle rather than a fade.
			local Scale = math.sin(Phase * math.pi)
			Sparkle.Size = UDim2.fromScale(Size * Scale, Size * Scale)
			Sparkle.Rotation += 1.5
			-- Opaque for most of its life; only the last fifth fades.
			Sparkle.ImageTransparency = Phase < 0.8 and 0 or ((Phase - 0.8) / 0.2)
		end

		if Sparkle.Parent then
			Sparkle:Destroy()
		end
	end)
end

-- Opens and closes the panel, with the shop's own sound so the two feel like one storefront.
local function SetMenuOpen(IsOpen)
	if not Menu then
		return
	end

	local WasOpen = Menu.Visible
	Menu.Visible = IsOpen

	-- Cancels any pending restore from the thank-you popup. Without this, closing the panel because the
	-- offer is finished is undone the moment that popup goes away - the menu was hidden BEFORE the
	-- purchase completed, so its restore knows nothing about what happened since.
	if not IsOpen then
		Menu:SetAttribute("ThankYouSuppressed", nil)
	end

	if IsOpen == WasOpen then
		return
	end

	if IsOpen then
		pcall(UiSfx.Play, "MenuPopUp")
		pcall(UiSfx.Play, "OpenShop")
	else
		pcall(UiSfx.Play, "MenuCancel")
	end
end

local function FormatRemaining(Seconds)
	Seconds = math.max(math.floor(tonumber(Seconds) or 0), 0)
	local Hours = math.floor(Seconds / 3600)
	local Minutes = math.floor((Seconds % 3600) / 60)
	local Rest = Seconds % 60
	return string.format("%02d:%02d:%02d", Hours, Minutes, Rest)
end

-- Fills the panel from the server's state. The menu is AUTHORED, so this only ever writes to what is
-- already there - it never builds or destroys a row.
local function ApplyState(NewState)
	if type(NewState) ~= "table" or not Menu then
		return
	end

	State = NewState

	local Inner = Menu:FindFirstChild("Inner")
	if not Inner then
		return
	end

	local Value = Inner:FindFirstChild("Value")
	if Value and NewState.ValueText then
		Value.Text = NewState.ValueText
	end

	-- The contents strip.
	local Contents = Inner:FindFirstChild("Contents")
	local Template = Contents and Contents:FindFirstChild("ItemTemplate")
	if Contents and Template and type(NewState.Contents) == "table" then
		for _, Child in ipairs(Contents:GetChildren()) do
			if Child:IsA("GuiObject") and Child ~= Template then
				Child:Destroy()
			end
		end

		for Index, Entry in ipairs(NewState.Contents) do
			local Item = Template:Clone()
			Item.Name = "Item" .. Index
			Item.Visible = true
			Item.LayoutOrder = Index

			local Catalogue = ItemCatalog.Items[Entry.Name]
			Item.Card.Icon.Image = (Entry.Type == "Currency")
				and (AchievementCatalog.CurrencyIcon or "")
				or ((Catalogue and Catalogue.Image) or "")

			local Amount = tostring(math.floor(Entry.Amount or 0))
			while true do
				local Count
				Amount, Count = Amount:gsub("^(%-?%d+)(%d%d%d)", "%1,%2")
				if Count == 0 then
					break
				end
			end
			Item.Card.Count.Text = "x" .. Amount

			-- HOVER DATA [Marc, v3.9.156]. The strip showed an icon and a count and nothing else, so a new
			-- player was being asked to pay for five things they could not identify - ResourcePotion3 and
			-- PhoneAWorker mean nothing to somebody fifteen minutes old.
			--
			-- BOUND TO THE CARD, not the whole cell: the cell is the layout slot and the card is the thing
			-- that looks hoverable. BindReward handles the Cash entry, which has no catalogue entry.
			InventoryHintController.BindReward(Item.Card, Entry)

			Item.Parent = Contents
		end
	end

	-- The price on the Claim button, from Roblox rather than a typed number.
	local Claim = Inner:FindFirstChild("ClaimButton")
	local Label = Claim and Claim:FindFirstChild("Label")
	if Label and NewState.Product then
		local Ok, Text = pcall(PurchaseController.FormatProductCost, NewState.Product)
		if Ok and Text and Text ~= "Error" then
			Label.Text = tostring(Text)
		end
	end

	-- The offer being gone closes the panel and takes the banner with it.
	if not NewState.Available then
		SetMenuOpen(false)
	end

	if Banner then
		Banner.Visible = NewState.Available == true
	end

	-- THE ONE AUTOMATIC SHOWING. The server decides when and only ever says so once, so this just does
	-- as it is told - no timer or flag of its own to fall out of step with the profile.
	--
	-- Deferred so the panel opens against contents that have already been filled in above; opening
	-- first would show an empty strip for a frame.
	if NewState.AutoOpen and NewState.Available then
		task.defer(function()
			SetMenuOpen(true)
		end)
	end
end

local function Collect()
	table.clear(Sunbursts)
	table.clear(Shines)
	table.clear(ValueScales)

	if not Menu then
		return
	end

	for _, Descendant in ipairs(Menu:GetDescendants()) do
		if Descendant:IsA("ImageLabel") and Descendant.Name == "Sunburst" then
			table.insert(Sunbursts, Descendant)
		elseif Descendant:IsA("Frame") and Descendant.Name == "Shine" then
			-- Collected whether or not this pass created it. An authored shine already exists when the
			-- controller first runs, and treating "already there" as "nothing to do" is exactly what
			-- left the shop's shimmer sitting still.
			table.insert(Shines, Descendant)
		elseif Descendant:IsA("TextLabel") and Descendant.Name == "Value" then
			local Scale = Descendant:FindFirstChildOfClass("UIScale")
			if Scale then
				table.insert(ValueScales, Scale)
			end
		end
	end
end

function StarterPackController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 20)
	Menu = GameUI and GameUI:WaitForChild("StarterPackMenu", 20)
	if not Menu then
		warn("[StarterPackController] no StarterPackMenu")
		return
	end

	Collect()

	-- The banner lives on the HUD, not in the menu, so it is found separately.
	--
	-- Bound through a re-runnable function, because RivetUI has ResetOnSpawn = true: every respawn
	-- destroys the bar and copies a fresh one, and a captured button becomes a corpse that still hovers
	-- and does nothing. That is the bug the shop's own bar button had.
	local function BindBanner()
		local RivetUI = PlayerGui:FindFirstChild("RivetUI")
		local Bars = RivetUI and RivetUI:FindFirstChild("GameBars")
		local Found = Bars and Bars:FindFirstChild(StarterpackConfig.BannerName or "StarterPackBanner")
		if not Found then
			return false
		end

		Banner = Found
		-- Hidden until the server says the offer is live. Authored visible would flash it at every
		-- player on join, including ones who bought it months ago.
		Banner.Visible = State ~= nil and State.Available == true

		local Actual = Banner:FindFirstChild("ActualButton")
		if Actual then
			-- The hit target is the WHOLE banner, not just the chest: a 76px pill on a phone is a hard
			-- thing to hit, and the timer beside it is part of the same offer.
			MenuController.Buttonize(Actual, Banner:FindFirstChildOfClass("UIScale") or Banner,
				HoverScale, ButtonOptions)

			Actual.Activated:Connect(function()
				pcall(UiSfx.PlayClick)
				SetMenuOpen(not Menu.Visible)
			end)
		end

		return true
	end

	PlayerGui:WaitForChild("RivetUI", 20)
	BindBanner()

	PlayerGui.ChildAdded:Connect(function(Child)
		if Child.Name ~= "RivetUI" then
			return
		end

		task.defer(function()
			for _ = 1, 50 do
				if BindBanner() then
					return
				end
				task.wait(0.1)
			end
			warn("[StarterPackController] the banner never came back after a respawn")
		end)
	end)

	-- THE CLOSE BUTTON. Buttonize gives it the feel; without this connection it looks alive and does
	-- nothing, which is exactly what the shop's X did.
	local Close = Menu:FindFirstChild("Close")
	if Close and Close:IsA("GuiButton") then
		pcall(MenuController.Buttonize, Close, Close, HoverScale, ButtonOptions)
		Close.Activated:Connect(function()
			SetMenuOpen(false)
		end)
	end

	-- THE CLAIM BUTTON.
	local Claim = Menu.Inner:FindFirstChild("ClaimButton")
	local ClaimActual = Claim and Claim:FindFirstChild("ActualButton")
	if ClaimActual then
		pcall(MenuController.Buttonize, ClaimActual,
			Claim:FindFirstChildOfClass("UIScale") or Claim, HoverScale, ButtonOptions)

		ClaimActual.Activated:Connect(function()
			pcall(UiSfx.PlayClick)
			-- Read at press time: the offer can expire while the panel is open.
			if not State or not State.Available then
				return
			end
			pcall(PurchaseController.PromptProduct, State.Product or StarterpackConfig.ProductName)
		end)
	end

	local Communication = ReplicatedStorage:WaitForChild("Communication")
	local Folder = Communication:WaitForChild("GAME"):WaitForChild("Starterpack")
	Folder:WaitForChild("State").OnClientEvent:Connect(ApplyState)
	Folder:WaitForChild("Purchased").OnClientEvent:Connect(function(Contents)
		pcall(UiSfx.Play, "GiftOpen")
		SetMenuOpen(false)

		-- THE LOOT BANNER, and fireworks with it.
		--
		-- The server sends the contents with this event and nothing was being done with them - the pack
		-- arrived as a sound, a closing menu, and items appearing in the inventory unannounced. This is
		-- the largest single grant in the game and it should land like one.
		--
		-- Falls back to the config's contents if the server ever fires without them, so an older server
		-- still shows something rather than an empty banner.
		local Rewards = (type(Contents) == "table" and #Contents > 0) and Contents
			or StarterpackConfig.Contents

		-- DELAYED past the menu closing. MenuController animates it out, and a banner thrown up over a
		-- panel that is still sliding away reads as two things fighting - the same reason the reward
		-- track holds its celebration until its own menu has gone.
		task.delay(0.35, function()
			pcall(function()
				RewardsController.ShowLoot(Rewards, "Starter Pack!", 6)
			end)
			pcall(RewardsController.PlayFireworks)
			pcall(UiSfx.Play, "Fireworks")
		end)
	end)

	local Angle = 0
	local SinceRefresh = 0
	local ShineClock = 0
	local PulseClock = 0
	local RockClock = 0
	local BannerAngle = 0
	local SparkleClock = 0
	local CountdownClock = 0

	RunService.Heartbeat:Connect(function(Delta)
		-- THE BANNER first, and outside the menu check: it sits on the HUD and has to keep moving while
		-- the pack itself is closed, which is nearly always.
		if Banner and Banner.Visible then
			local Chest = Banner:FindFirstChild("Chest")
			local Icon = Chest and Chest:FindFirstChild("Icon")
			if Icon then
				-- A sine, so it eases at each end and turns around rather than snapping back.
				RockClock = (RockClock + Delta) % ChestRockSeconds
				Icon.Rotation = math.sin((RockClock / ChestRockSeconds) * math.pi * 2) * ChestRockDegrees
			end

			local Mask = Chest and Chest:FindFirstChild("BurstMask")
			local Sun = Mask and Mask:FindFirstChild("Sunburst")
			if Sun then
				BannerAngle = (BannerAngle + Delta * BannerSunburstSpeed) % 360
				Sun.Rotation = BannerAngle
			end

			-- Sparkles, spawned on a timer rather than every frame: three on screen at a time reads as a
			-- twinkle, thirty reads as a fault.
			SparkleClock += Delta
			if SparkleClock >= SparkleInterval and Chest then
				SparkleClock = 0
				local Live = 0
				for _, Child in ipairs(Chest:GetChildren()) do
					if Child.Name == "ChestSparkle" then
						Live += 1
					end
				end
				if Live < SparkleCount then
					SpawnSparkle(Chest)
				end
			end

			-- THE COUNTDOWN. Worked out client side from the last push and the time since, so the server
			-- does not have to send a message every second for a clock that only ever goes down.
			CountdownClock += Delta
			if CountdownClock >= (StarterpackConfig.TickSeconds or 1) and State then
				State.Remaining = math.max((State.Remaining or 0) - CountdownClock, 0)
				CountdownClock = 0

				local Pill = Banner:FindFirstChild("Pill")
				local Text = Pill and Pill:FindFirstChild("Remaining")
				if Text then
					Text.Text = FormatRemaining(State.Remaining)
				end

				local MenuTimer = Menu.Inner:FindFirstChild("Timer")
				local MenuText = MenuTimer and MenuTimer:FindFirstChild("Remaining")
				if MenuText then
					MenuText.Text = FormatRemaining(State.Remaining)
				end

				-- Run out while they were looking at it. The server is the authority and will push, but
				-- the banner should not sit at 00:00:00 waiting for it.
				--
				-- Skipped while forced, or the client would expire an offer the server is holding open.
				if State.Remaining <= 0 and not StarterpackConfig.ForceAvailable then
					State.Available = false
					Banner.Visible = false
					SetMenuOpen(false)
				end
			end
		end

		-- Nothing below here turns while the pack is shut.
		if not Menu.Visible then
			return
		end

		SinceRefresh += Delta
		if SinceRefresh >= RefreshInterval then
			SinceRefresh = 0
			Collect()
		end

		Angle = (Angle + Delta * SunburstSpeed) % 360

		for Index = #Sunbursts, 1, -1 do
			local Sunburst = Sunbursts[Index]
			if not Sunburst.Parent then
				table.remove(Sunbursts, Index)
			elseif Sunburst.Visible then
				Sunburst.Rotation = Angle
			end
		end

		-- THE SHIMMER, off its own clock so the sweep and the rest are independent of the spin.
		local Cycle = ShineSweepSeconds + ShineRestSeconds
		ShineClock = (ShineClock + Delta) % Cycle
		local Sweep = math.min(ShineClock / ShineSweepSeconds, 1)

		for Index = #Shines, 1, -1 do
			local Shine = Shines[Index]
			local Button = Shine.Parent
			if not Button then
				table.remove(Shines, Index)
			else
				local Gradient = Shine:FindFirstChildOfClass("UIGradient")
				if Gradient then
					-- Scaled by the button's aspect, or the band crosses a wide button and a narrow one
					-- at completely different apparent speeds.
					local Height = math.max(Button.AbsoluteSize.Y, 1)
					local Aspect = Button.AbsoluteSize.X / Height
					local From = -2 * Aspect
					local To = 6 * Aspect
					Gradient.Offset = Vector2.new(0, From + (To - From) * Sweep)
				end
			end
		end
		-- THE VALUE PULSE. A sine rather than a tween pair: it eases at both ends on its own and there
		-- is no moment where it snaps back, which a grow-then-shrink tween would have at the turnaround.
		PulseClock = (PulseClock + Delta) % ValuePulseSeconds
		local Breath = (math.sin((PulseClock / ValuePulseSeconds) * math.pi * 2) + 1) / 2

		for Index = #ValueScales, 1, -1 do
			local Scale = ValueScales[Index]
			if not Scale.Parent then
				table.remove(ValueScales, Index)
			else
				Scale.Scale = 1 + Breath * ValuePulseAmount
			end
		end
	end)
end

return StarterPackController
