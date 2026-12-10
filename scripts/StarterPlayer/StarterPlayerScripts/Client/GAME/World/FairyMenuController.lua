-- FairyMenuController.luau
-- The Fairy Hut menu: seed cards, the two stock gauges and the status row.
--
-- Cards are matched BY NAME against the seed item, so a hand-styled card is used as authored and only
-- its text is filled in. A seed with no card falls back to cloning the hidden template, which means a
-- new crop appears without any UI work.
--
-- API:
--   FairyMenuController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local ProximityPromptService = game:GetService("ProximityPromptService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local PlayerDataClient = require(RivetClient:WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local FairyConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("FairyConfig"))
local CropConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("CropConfig"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))

local FairyMenuController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local Menu, Hold, Template = nil, nil, nil
local DepositRemote = nil
local Cards = {}
local HoverScale = 1.06
local ButtonOptions = { IconRotation = false }

-- Cached off the replicated save rather than fetched per draw: PlayerDataClient.Get retries for
-- eighteen seconds on a nil value, and this key IS nil until the hut is first used.
local State = {}
local Inventory = {}
-- The garden's own slots, so the status row reports what is really planted rather than a guess. Fed by
-- the same GardenState push the garden menu listens to.
local GardenSlots = {}

local function PlaySound(Name)
	if not Name then
		return
	end
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template2 = Sfx and Sfx:FindFirstChild(Name, true)
	if not Template2 or not Template2:IsA("Sound") then
		return
	end
	local Sound = Template2:Clone()
	Sound.Parent = SoundService
	Sound:Play()
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
end

local function SeedItems()
	local List = {}
	for Name, Entry in pairs(ItemCatalog.Items) do
		if Entry.Class == "Seed" then
			table.insert(List, Name)
		end
	end
	table.sort(List)
	return List
end

local function CropForSeed(SeedItem)
	for Name, Crop in pairs(CropConfig.Crops or {}) do
		if Crop.SeedItem == SeedItem then
			return Name, Crop
		end
	end
	return nil
end

-- Sets a gauge's number and fill. Only these two properties are written, so the styling survives.
local function SetGauge(Slot, Amount, Max)
	if not Slot then
		return
	end
	local Label = Slot:FindFirstChild("Amount", true)
	if Label then
		Label.Text = string.format("%d / %d", Amount, Max)
	end
	local Fill = Slot:FindFirstChild("Fill", true)
	if Fill then
		Fill.Size = UDim2.fromScale(math.clamp(Amount / math.max(1, Max), 0, 1), 1)
	end
end

local function Refresh()
	if not Menu then
		return
	end

	-- Seeds is a pool keyed by item, so the gauge shows the TOTAL across every kind in the hut.
	local Pool = type(State.Seeds) == "table" and State.Seeds or {}
	local Seeds = 0
	for _, Count in pairs(Pool) do
		Seeds += math.max(0, tonumber(Count) or 0)
	end
	local Stew = tonumber(State.Stew) or 0

	local Stock = Menu:FindFirstChild("Stock", true)
	if Stock then
		SetGauge(Stock:FindFirstChild("Seeds"), Seeds, FairyConfig.MaxSeeds)
		SetGauge(Stock:FindFirstChild("Stew"), Stew, FairyConfig.MaxStew)
	end

	-- STATUS. Reports what is actually stopping them, so an idle hut explains itself.
	local Status = Menu:FindFirstChild("Status", true)
	if Status then
		local Text = Status:FindFirstChild("Text")
		local Icon = Status:FindFirstChild("LoadedIcon")

		-- HOW FULL THE GARDEN IS, from the garden's own state rather than a guess.
		--
		-- Both the count and the bar were static before: the text was hardcoded "5/8 planted" and the
		-- fill was never written at all, so the whole row was decoration.
		local Planted, Total = 0, 0
		for _, Slot in ipairs(GardenSlots) do
			Total += 1
			if Slot and not Slot.Empty then
				Planted += 1
			end
		end
		if Total <= 0 then
			Total = tonumber(CropConfig.SlotCount) or 8
		end

		local Slots = Status:FindFirstChild("Slots")
		if Slots then
			Slots.Text = string.format(FairyConfig.SlotsFormat, Planted, Total)
		end

		local Fill = Status:FindFirstChild("Fill", true)
		if Fill then
			Fill.Size = UDim2.fromScale(math.clamp(Planted / math.max(1, Total), 0, 1), 1)
		end

		if Text then
			if Stew <= 0 and (tonumber(State.Actions) or 0) <= 0 then
				Text.Text = FairyConfig.StatusNoStew
			elseif Seeds <= 0 then
				Text.Text = FairyConfig.StatusNoSeeds
			elseif Planted >= Total then
				-- Everything is in the ground; they are waiting on growth, not on you.
				Text.Text = FairyConfig.StatusGrowing
			elseif State.Planting then
				Text.Text = string.format(FairyConfig.StatusPlanting, State.Planting)
			else
				Text.Text = FairyConfig.StatusIdle
			end
		end

		-- Shows whichever seed the hut will reach for next, which with a pool is the alphabetically
		-- first one holding stock - the same order the server plants in.
		if Icon then
			local Names = {}
			for Name, Count in pairs(Pool) do
				if (tonumber(Count) or 0) > 0 then
					table.insert(Names, Name)
				end
			end
			table.sort(Names)
			local Next = Names[1]
			if Next and ItemCatalog.Items[Next] then
				Icon.Image = ItemCatalog.Items[Next].Image or ""
				Icon.Visible = true
			else
				Icon.Visible = false
			end
		end
	end

	-- CARDS
	--
	-- Counts come from Inventory.GENERIC, not the top level. The saved shape is
	-- { Generic = { WheatSeed = 139 }, Metas = {} }, so reading Inventory[SeedItem] found nil for
	-- everything and every card read NONE even with 139 seeds in the bag.
	local Bag = type(Inventory) == "table" and type(Inventory.Generic) == "table" and Inventory.Generic or {}

	for SeedItem, Card in pairs(Cards) do
		local Entry = ItemCatalog.Items[SeedItem]
		local Have = tonumber(Bag[SeedItem]) or 0
		local InHut = tonumber(Pool[SeedItem]) or 0

		local Title = Card:FindFirstChild("Title", true)
		if Title then
			Title.Text = (Entry.DisplayName or SeedItem):gsub(" Seeds?$", "")
		end
		local Icon = Card:FindFirstChild("Icon", true)
		if Icon then
			Icon.Image = Entry.Image or ""
		end

		-- Shows what is in the HUT once there is any, since that is the number being built up; falls
		-- back to the inventory count when the hut holds none of this kind.
		local Counter = Card:FindFirstChild("Counter", true)
		if Counter then
			Counter.Text = InHut > 0 and (InHut .. " in hut") or (Have .. " in inventory")
		end

		local Button = Card:FindFirstChild("Button", true)
		local BLabel = Button and Button:FindFirstChild("TextLabel")
		if BLabel then
			BLabel.Text = Have > 0 and "+1" or "NONE"
		end

		-- The GRADIENT is toggled, not the background colour.
		--
		-- Writing BackgroundColor3 under a gradient does nothing visible - the gradient multiplies over
		-- it - so a grey NONE still rendered green on whichever cards had one. Disabling the gradient
		-- lets the grey through.
		if Button then
			local Gradient = Button:FindFirstChildOfClass("UIGradient")
			if Gradient then
				Gradient.Enabled = Have > 0
			end
			Button.BackgroundColor3 = Have > 0 and Color3.new(1, 1, 1) or FairyConfig.AddButtonDisabled
		end
	end
end

-- Outlines pulse on whichever seed the hut will plant NEXT, and sit black otherwise.
--
-- Driven on a heartbeat rather than a looping tween per card, so a change of seed cannot strand a
-- running tween on a card that is no longer next.
local function StepPulse(Clock)
	local Pool = type(State.Seeds) == "table" and State.Seeds or {}
	local Names = {}
	for Name, Count in pairs(Pool) do
		if (tonumber(Count) or 0) > 0 then
			table.insert(Names, Name)
		end
	end
	table.sort(Names)
	local Next = Names[1]

	local Working = Next ~= nil
		and ((tonumber(State.Stew) or 0) > 0 or (tonumber(State.Actions) or 0) > 0)

	local T = (math.sin(Clock * (math.pi * 2) / (tonumber(FairyConfig.PulseSeconds) or 0.9)) + 1) * 0.5
	local Pulsed = FairyConfig.ActiveOutlineFrom:Lerp(FairyConfig.ActiveOutlineTo, T)

	for SeedItem, Card in pairs(Cards) do
		local Outline = Card:FindFirstChild("Outline") or Card:FindFirstChildOfClass("UIStroke")
		if Outline then
			if SeedItem == Next then
				Outline.Color = Working and Pulsed or FairyConfig.ActiveOutlineFrom
			else
				Outline.Color = FairyConfig.IdleOutline
			end
		end
	end
end

-- Deposits, and SAYS SO when it is refused.
--
-- This was fire-and-forget, so a refusal looked identical to a dead button - the same trap the upgrade
-- menu had. The server now answers on the same remote with a reason.
local function Deposit(Kind, SeedItem)
	if not DepositRemote then
		return
	end
	DepositRemote:FireServer(Kind, SeedItem)
	-- No sound on the PRESS. The server answers a moment later and that is what plays, so a
	-- refusal and a success do not both start with the same click.
end

local FailMessages = {
	Full = "The hut is full",
	None = "You have none of those",
	NotASeed = "That is not a seed",
	Busy = "Hold on a second",
	Default = "Could not add that",
}

local function BuildCards()
	if not Hold then
		return
	end

	for _, SeedItem in ipairs(SeedItems()) do
		-- An authored card wins. Only when there is none does a seed get a cloned template, so hand
		-- styling is never overwritten and a new crop still shows up.
		local Card = Hold:FindFirstChild(SeedItem)
		if not Card and Template then
			Card = Template:Clone()
			Card.Name = SeedItem
			Card.Parent = Hold
		end

		if Card then
			Card.Visible = true
			Cards[SeedItem] = Card

			local Button = Card:FindFirstChild("Button", true)
			local Actual = Button and Button:FindFirstChild("ActualButton")
			if Actual then
				MenuController.Buttonize(Actual, Button:FindFirstChildOfClass("UIScale") or Button,
					HoverScale, ButtonOptions)
				Actual.Activated:Connect(function()
					Deposit("Seeds", SeedItem)
				end)
			end
		end
	end
end

function FairyMenuController.Start()
	if IsStarted or FairyConfig.Enabled == false then
		return
	end
	IsStarted = true

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		DepositRemote = Communication:WaitForChild("GAME"):WaitForChild("Fairy"):WaitForChild("Deposit")

		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		Menu = GameUI and GameUI:WaitForChild(FairyConfig.MenuName, 20)
		if not Menu then
			return
		end
		Menu.Visible = false

		Hold = Menu:FindFirstChild("Hold", true)
		Template = Hold and Hold:FindFirstChild(FairyConfig.SeedCardTemplateName)
		if Template then
			Template.Visible = false
		end

		-- Written from config so the stated rate can never drift from the real one.
		local Subtitle = Menu:FindFirstChild("Subtitle", true)
		if Subtitle then
			Subtitle.Text = string.format(FairyConfig.SubtitleFormat, FairyConfig.CropsPerStew)
		end

		local Close = Menu:FindFirstChild("Close")
		if Close then
			MenuController.Buttonize(Close, Close, HoverScale, ButtonOptions)
			Close.Activated:Connect(function()
				Menu.Visible = false
				PlaySound("MenuCancel")
			end)
		end

		-- The stew ADD button, Buttonized like every other button in the game.
		local Stew = Menu:FindFirstChild("Stew", true)
		local Add = Stew and Stew:FindFirstChild("Add")
		local AddActual = Add and Add:FindFirstChild("ActualButton")
		if AddActual then
			MenuController.Buttonize(AddActual, Add:FindFirstChildOfClass("UIScale") or Add,
				HoverScale, ButtonOptions)
			AddActual.Activated:Connect(function()
				Deposit("Stew")
			end)
		end

		BuildCards()

		-- Warmed off the main path, for the same reason the cache exists.
		task.spawn(function()
			local Ok, Value = pcall(function()
				return PlayerDataClient.Get(FairyConfig.StoreKey)
			end)
			if Ok and type(Value) == "table" then
				State = Value
				Refresh()

		-- The garden pushes its slots on every change, including the ones the fairies make. Listening
		-- here is what lets the status row show real progress instead of a fixed number.
		pcall(function()
			local Garden = Communication:WaitForChild("GAME"):WaitForChild("Garden")
			Garden:WaitForChild("GardenState").OnClientEvent:Connect(function(Slots)
				GardenSlots = type(Slots) == "table" and Slots or {}
				Refresh()
			end)
		end)

		-- The server answers on the same remote. Without this a refusal is indistinguishable from a
		-- broken button, which is exactly how it read.
		DepositRemote.OnClientEvent:Connect(function(Ok, Reason)
			if Ok then
				PlaySound(FairyConfig.AddSoundName)
				return
			end
			PlaySound("MenuCancel")
			local Text = FailMessages[tostring(Reason)] or FailMessages.Default
			pcall(function()
				ToastsService:SpawnNotification(Text, 2.5, Color3.fromRGB(255, 75, 78), LocalPlayer)
			end)
		end)
			end
		end)

		pcall(function()
			PlayerDataClient.BindToUpdate(FairyConfig.StoreKey):Connect(function(Value)
				State = type(Value) == "table" and Value or {}
				Refresh()
			end)
		end)

		-- Inventory drives the counts and whether a card reads +1 or NONE.
		--
		-- The saved shape is { Generic = {...}, Metas = {...} }, unwrapped where it is read.
		pcall(function()
			PlayerDataClient.BindToUpdate("Inventory"):Connect(function(Value)
				Inventory = type(Value) == "table" and Value or {}
				Refresh()
			end)
		end)

		-- Warmed too, or the cards read NONE until the first inventory change of the session.
		task.spawn(function()
			local Ok, Value = pcall(function()
				return PlayerDataClient.Get("Inventory")
			end)
			if Ok and type(Value) == "table" then
				Inventory = Value
				Refresh()
			end
		end)

		Refresh()

		local Clock = 0
		RunService.Heartbeat:Connect(function(DeltaTime)
			if Menu.Visible then
				Clock += DeltaTime
				StepPulse(Clock)
			end
		end)

		-- Opened from the pad on 3,9. Authored as a Custom prompt with RivetCustomPrompt, matching the
		-- Lighthouse, so RIVET draws its own prompt rather than the default Roblox one.
		-- YOUR OWN HUT ONLY, for the same reason the garden prompt is gated (v3.8.52).
		--
		-- PromptTriggered fires for EVERY prompt of that name in the world, so another player's fairy hut
		-- opened your menu and every deposit made from it went into your own hut. Found by checking
		-- whether the garden's bug had siblings; it did, and this was the only other one.
		ProximityPromptService.PromptTriggered:Connect(function(Prompt)
			if Prompt.Name ~= "FairyPrompt" then
				return
			end

			local GameWorld = workspace:FindFirstChild("GAME")
			local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
			local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
			if not Plot or not Prompt:IsDescendantOf(Plot) then
				return
			end

			-- A PRESS WHILE IT IS ALREADY OPEN IS A NO-OP [v3.9.44].
			--
			-- This menu does NOT need the pad debounce the merchant, worker hut, tool stands, cooking
			-- station and mystery shop carry (MenuGate + SuppressReopen). Those five are opened by a
			-- POLL that keeps asking whether the player is stood in a hitbox, so closing one while stood
			-- there reopened it on the next tick. This one opens only on an explicit prompt press, and
			-- nothing reopens it - the prompt is ButtonX on a gamepad while GUI buttons activate on
			-- ButtonA, so pressing Close cannot re-fire it either.
			--
			-- What it DID do is honour a second press while already open, replaying the pop sound and
			-- rebuilding every card. HoldDuration is 0, so that is one extra tap away.
			if Menu.Visible then
				return
			end

			Menu.Visible = true
			Refresh()
			PlaySound("MenuPopUp")
		end)
	end)
end

function FairyMenuController.Open()
	if Menu then
		Menu.Visible = true
		Refresh()
	end
end

return FairyMenuController
