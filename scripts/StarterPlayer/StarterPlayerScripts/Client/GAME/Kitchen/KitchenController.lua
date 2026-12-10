-- KitchenController.luau
-- The cooking menu, the recipe picker, the pad, and the station's fire.
--
-- The server sends raw state - which recipe and when it started - and everything visible is computed
-- from that here, so the countdown ticks locally while the server sends nothing until something
-- actually changes.
--
-- API:
--   KitchenController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RecipeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("RecipeConfig"))
-- THE SERVER'S CLOCK, not this machine's. StartedAt is a server stamp, so measuring it against the
-- player's own os.time() drifts by however far their clock sits from the server's. See ServerClock.
local ServerClock = require(Shared:WaitForChild("GAME"):WaitForChild("Time"):WaitForChild("ServerClock"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local RarityConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("RarityConfig"))

local InventoryClient = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("Inventory"):WaitForChild("InventoryClient"))
local MenuController = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local MaterialPopEffect = require(script.Parent.Parent:WaitForChild("Resources"):WaitForChild("MaterialPopEffect"))
local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))
local MenuGate = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("MenuGate"))
local FireworkEffect = require(script.Parent.Parent:WaitForChild("Effects"):WaitForChild("FireworkEffect"))

local KitchenController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Menu, Picker = nil, nil
local CookRemote, CollectRemote, StateRemote = nil, nil, nil

local Slots = {}
local Known = {}
local PendingSlot = nil
local IsOpen = false

-- Set when the menu is closed by anything OTHER than walking away, and cleared by leaving the pad.
--
-- Without it the station could not be closed at all. The pad check runs every frame and reopens the
-- moment it finds the menu shut while the player is still standing there, so pressing CLOSE hid the
-- menu for exactly one frame and it came straight back with the open sound. Same flag, and the same
-- reason, as WorkerMenuController's SuppressReopen.
local SuppressReopen = false

-- Settles the raw pad test, so standing on the edge of the pad cannot flip the menu open and shut.
-- Matters more here than at the other stations: this check runs on EVERY Heartbeat rather than on a
-- 0.2s poll, so a boundary wobble is a flicker at frame rate. See MenuGate.
local Gate = MenuGate.New()

local HoverScale = 1.08
local ButtonOptions = { IconRotation = false }

local function FormatTime(Seconds)
	Seconds = math.max(0, math.floor(Seconds))
	if Seconds >= 60 then
		return string.format("%dm %ds", math.floor(Seconds / 60), Seconds % 60)
	end
	return Seconds .. "s"
end

local function IsReady(Slot)
	if not Slot or Slot.Empty then
		return false
	end
	local Recipe = RecipeConfig.Recipes[Slot.Recipe]
	if not Recipe then
		return false
	end
	return (ServerClock.Now() - (tonumber(Slot.StartedAt) or 0)) >= Recipe.CookSeconds
end

-- The station on the player's own plot.
local function GetStation()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	local Tile = Land and Land:FindFirstChild(RecipeConfig.PlotCoords)
	if not Tile then
		return nil, nil
	end
	return Tile:FindFirstChild(RecipeConfig.StationModelName), Tile
end

-- One fire for the STATION, not one per pot: three separate flames on a single stove would read as
-- broken rather than busy.
local function UpdateParticles()
	local Station = GetStation()
	if not Station then
		return
	end

	local AnyCooking = false
	for _, Slot in pairs(Slots) do
		if Slot and not Slot.Empty then
			AnyCooking = true
			break
		end
	end

	local Wanted = {}
	for _, Name in ipairs(RecipeConfig.CookingParticleNames) do
		Wanted[Name] = true
	end

	for _, Descendant in ipairs(Station:GetDescendants()) do
		if Descendant:IsA("ParticleEmitter") and Wanted[Descendant.Name] then
			Descendant.Enabled = AnyCooking
		end
	end
end


-- Fills one cooking slot from its state.
local function PaintSlot(Cell, Index)
	local Slot = Slots[Index]
	local Cooking = Slot and not Slot.Empty

	Cell.Empty.Visible = not Cooking
	Cell.Planted.Visible = Cooking
	Cell.Ready.Visible = IsReady(Slot)

	if not Cooking then
		return
	end

	local Recipe = RecipeConfig.Recipes[Slot.Recipe]
	local Item = Recipe and ItemCatalog.Items[Recipe.Output]

	local Icon = Cell.Planted:FindFirstChild("Icon")
	if Icon and Item and Item.Image then
		Icon.Image = Item.Image
	end

	local Name = Cell.Planted:FindFirstChild("CropName")
	if Name then
		Name.Text = (Recipe and Recipe.DisplayName) or Slot.Recipe
	end

	-- Recomputed from the timestamp, so it stays right through lag, a rejoin, or the tab being
	-- backgrounded.
	local Elapsed = ServerClock.Now() - (tonumber(Slot.StartedAt) or 0)
	local Progress = math.clamp(Elapsed / math.max(1, Slot.CookSeconds), 0, 1)

	local Time = Cell.Planted:FindFirstChild("Time")
	if Time then
		Time.Text = Progress >= 1 and "Ready!" or FormatTime(Slot.CookSeconds - Elapsed)
	end

	local Bar = Cell.Planted:FindFirstChild("ProgressBack")
	local Fill = Bar and Bar:FindFirstChild("Fill", true)
	if Fill then
		Fill.Size = UDim2.fromScale(Progress, 1)
	end
end

local function Refresh()
	if not Menu then
		return
	end

	local Hold = Menu.Inner.ScrollingFrame.Hold
	for Index = 1, RecipeConfig.SlotCount do
		local Cell = Hold:FindFirstChild("Slot" .. Index)
		if Cell then
			PaintSlot(Cell, Index)
		end
	end

	UpdateParticles()
end

-- Shows the status line under the picker, then fades it.
local Status = nil
local StatusToken = 0

local function ShowStatus(Text)
	if not Status then
		return
	end

	Status.Text = Text
	Status.Visible = true

	-- A token rather than a plain delay: a second click while the first is still fading would
	-- otherwise have its own timer cut short by the earlier one.
	StatusToken += 1
	local Mine = StatusToken
	task.delay(2, function()
		if StatusToken == Mine and Status then
			Status.Visible = false
		end
	end)
end

-- The recipe cards.
local function BuildPicker()
	if not Picker then
		return
	end

	local Hold = Picker.Inner.ScrollingFrame.Hold
	local Template = Hold:FindFirstChild("CardTemplate")
	if not Template then
		return
	end

	for _, C in ipairs(Hold:GetChildren()) do
		if C:IsA("Frame") and C ~= Template then
			C:Destroy()
		end
	end

	local function Get(Item)
		return InventoryClient.GetAmount(Item) or 0
	end

	for Order, RecipeName in ipairs(RecipeConfig.Order) do
		local Recipe = RecipeConfig.Recipes[RecipeName]
		if Recipe then
			local Card = Template:Clone()
			Card.Name = "Recipe_" .. RecipeName
			Card.Visible = true
			Card.LayoutOrder = Order

			local Unlocked = RecipeConfig.IsUnlocked(RecipeName, Known)

			-- EVERY card is built the same; only the cover differs. An undiscovered recipe still has
			-- its real contents underneath, hidden by an opaque overlay - so unlocking is a matter of
			-- hiding the cover rather than rebuilding the card.
			local Locked = Card:FindFirstChild("Locked")
			if Locked then
				Locked.Visible = not Unlocked
			end

			local Item = ItemCatalog.Items[Recipe.Output]
			local Icon = Card:FindFirstChild("Icon")
			if Icon and Item and Item.Image then
				Icon.Image = Item.Image
			end

			local Name = Card:FindFirstChild("DishName")
			if Name then
				Name.Text = Recipe.DisplayName
			end

			local Label = Card:FindFirstChild("Label")
			if Label then
				Label.Text = FormatTime(Recipe.CookSeconds)
			end

			-- the ingredients
			local Strip = Card:FindFirstChild("Ingredients")
			if Strip then
				local Slot = Strip:FindFirstChild("IngredientTemplate")
				for _, S in ipairs(Strip:GetChildren()) do
					if S:IsA("Frame") and S ~= Slot then
						S:Destroy()
					end
				end

				if Slot then
					-- FITS ANY COUNT (v3.9.302). The row was authored for three - three slots and two gaps fill it
					-- exactly - so a fourth (the Berry Cupcake) ran off the card. Past three, each slot shrinks to
					-- share the row; three or fewer keep their authored size.
					local Count = #Recipe.Ingredients
					local Layout = Strip:FindFirstChildOfClass("UIListLayout")
					local Gap = Layout and Layout.Padding.Scale or 0.04
					local Width = Slot.Size.X.Scale
					if Count > 3 then
						Width = math.min(Width, (1 - Gap * (Count - 1)) / Count)
					end

					for J, Entry in ipairs(Recipe.Ingredients) do
						local Copy = Slot:Clone()
						Copy.Name = "Ingredient" .. J
						Copy.Visible = true
						Copy.LayoutOrder = J
						Copy.Size = UDim2.new(Width, Slot.Size.X.Offset, Slot.Size.Y.Scale, Slot.Size.Y.Offset)

						local Ingredient = ItemCatalog.Items[Entry.Item]
						if Ingredient and Ingredient.Image then
							Copy.Icon.Image = Ingredient.Image
						end
						Copy.Count.Text = tostring(Entry.Amount)

						-- Red when you are short of it, so the card says WHICH ingredient is missing
						-- rather than only that something is.
						if Get(Entry.Item) < Entry.Amount then
							Copy.Count.TextColor3 = Color3.fromRGB(255, 110, 110)
						end

						Copy.Parent = Strip
					end
				end
			end

			local Tier = RarityConfig.Get(Recipe.Rarity)
			local Stroke = Card:FindFirstChildOfClass("UIStroke")
			local Gradient = Stroke and Stroke:FindFirstChildOfClass("UIGradient")
			if Gradient then
				Gradient.Color = Tier.CardGradient
				Gradient.Rotation = Tier.CardGradientRotation
			end

			local Button = Card:FindFirstChild("ActualButton")
			if Button then
				-- The UIScale, not the frame: a frame in a UIGridLayout has its size rewritten every
				-- layout pass, so tweening the frame does nothing at all.
				local Scale = Card:FindFirstChildOfClass("UIScale")
				MenuController.Buttonize(Button, Scale or Card, HoverScale, ButtonOptions)

				Button.Activated:Connect(function()
					if not RecipeConfig.IsUnlocked(RecipeName, Known) then
						ShowStatus("Recipe Locked")
						return
					end

					if not RecipeConfig.CanAfford(RecipeName, Get) then
						ShowStatus("Missing ingredients")
						return
					end

					local Index = PendingSlot
					if not Index then
						return
					end

					local Ok, Reason = CookRemote:InvokeServer(Index, RecipeName)
					if Ok then
						local Sfx = SoundService:FindFirstChild("SFX")
						local Sound = Sfx and Sfx:FindFirstChild(RecipeConfig.CookSoundName, true)
						if Sound and Sound:IsA("Sound") then
							local Copy = Sound:Clone()
							Copy.Parent = SoundService
							Debris:AddItem(Copy, math.max(Copy.TimeLength, 2))
							Copy:Play()
						end

						Picker.Visible = false
						Menu.Visible = true
						PendingSlot = nil
					else
						ShowStatus(tostring(Reason))
					end
				end)
			end

			Card.Parent = Hold
		end
	end
end

local function OpenPicker(Index)
	PendingSlot = Index
	BuildPicker()
	if Menu then
		Menu.Visible = false
	end
	if Picker then
		Picker.Visible = true
	end
end


-- The same Dig the garden plays on a harvest, so finishing a dish reads as the same kind of
-- moment as picking a crop.
local function PlayCollectSound()
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(RecipeConfig.CollectSoundName or "Dig", true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Sound = Template:Clone()
	Sound.Parent = SoundService
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
	Sound:Play()
end

-- ONE firework at the station, matching the garden rather than the merchant's three.
local function PlayCollectFirework()
	local Station = GetStation()
	if not Station then
		return
	end

	FireworkEffect.Play(Station:GetPivot().Position, {
		AssetFolder = "FX_Assets",
		AssetName = "Firework",
		Count = 1,
		StartHeight = 3,
		LaunchStuds = 6,
		LaunchSeconds = 0.3,
		BurstSeconds = 0.2,
		FlySeconds = 0.3,
		SpreadStuds = 0,
		StaggerSeconds = 0,
		HeightVariance = 0,
	})
end

local function BindSlots()
	if not Menu then
		return
	end

	local Hold = Menu.Inner.ScrollingFrame.Hold
	for Index = 1, RecipeConfig.SlotCount do
		local Cell = Hold:FindFirstChild("Slot" .. Index)
		local Button = Cell and Cell:FindFirstChild("ActualButton")
		if Button then
			local Scale = Cell:FindFirstChildOfClass("UIScale")
			MenuController.Buttonize(Button, Scale or Cell, HoverScale, ButtonOptions)

			Button.Activated:Connect(function()
				local Slot = Slots[Index]

				if IsReady(Slot) then
					local Ok, Item, Amount = CollectRemote:InvokeServer(Index)
					if Ok then
						pcall(function()
							MenuController.Sparkles(Cell, 10)
						end)

						PlayCollectSound()
						PlayCollectFirework()

						local Station = GetStation()
						local Entry = ItemCatalog.Items[Item]
						if Station and Entry and Entry.Image then
							local Pivot = Station:GetPivot()
							MaterialPopEffect.PlayImage(Pivot.Position + Vector3.new(0, 3, 0), Entry.Image, Amount)
						end
					end
				elseif Slot and Slot.Empty then
					OpenPicker(Index)
				end
			end)
		end
	end
end

-- Whether the player is standing on the station's pad.
--
-- A BOX test, matching the worker hut: the pad is a flat plate a few thousandths of a stud thick, so
-- its own height cannot be the vertical test - a standing character's root sits about three up.
local function IsAtPad()
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return false
	end

	local _, Tile = GetStation()
	local Pad = Tile and Tile:FindFirstChild(RecipeConfig.PadName or "Visual")
	if not Pad or not Pad:IsA("BasePart") then
		return false
	end

	local Margin = tonumber(RecipeConfig.OpenPadMargin) or 1.5
	local Local = Pad.CFrame:PointToObjectSpace(Root.Position)
	return math.abs(Local.X) <= (Pad.Size.X / 2) + Margin
		and math.abs(Local.Z) <= (Pad.Size.Z / 2) + Margin
end

function KitchenController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if RecipeConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		if not GameUI then
			return
		end

		Menu = GameUI:WaitForChild("KitchenMenu", 10)
		Picker = GameUI:WaitForChild("RecipePickerMenu", 10)
		Status = Picker:FindFirstChild("StatusLine")

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Kitchen = Communication:WaitForChild("GAME"):WaitForChild("Kitchen")
		CookRemote = Kitchen:WaitForChild("Cook")
		CollectRemote = Kitchen:WaitForChild("Collect")
		StateRemote = Kitchen:WaitForChild("KitchenState")

		-- The samples go, but the TEMPLATE stays: it is what the styling lives on.
		local Hold = Menu.Inner.ScrollingFrame.Hold
		for _, C in ipairs(Hold:GetChildren()) do
			if C:IsA("Frame") and C.Name ~= "SlotTemplate" then
				C:Destroy()
			end
		end

		local Template = Hold:FindFirstChild("SlotTemplate")
		if Template then
			for Index = 1, RecipeConfig.SlotCount do
				local Cell = Template:Clone()
				Cell.Name = "Slot" .. Index
				Cell.Visible = true
				Cell.LayoutOrder = Index
				Cell.Parent = Hold
			end
		end

		Menu.Visible = false
		Picker.Visible = false
		if Status then
			Status.Visible = false
		end

		BindSlots()

		local Close = Menu:FindFirstChild("Close")
		if Close then
			MenuController.Buttonize(Close, Close, HoverScale, ButtonOptions)
			Close.Activated:Connect(function()
				Menu.Visible = false
				Picker.Visible = false
				PendingSlot = nil
				IsOpen = false
				-- Held shut until the player actually leaves the pad. Closing is otherwise impossible
				-- while stood on it - see SuppressReopen.
				SuppressReopen = true
				Notify.MenuClose()
			end)
		end

		local Back = Picker.Inner:FindFirstChild("Back")
		local BackButton = Back and Back:FindFirstChild("ActualButton")
		if BackButton then
			MenuController.Buttonize(BackButton, Back, HoverScale, ButtonOptions)
			BackButton.Activated:Connect(function()
				Picker.Visible = false
				Menu.Visible = true
				PendingSlot = nil
			end)
		end

		StateRemote.OnClientEvent:Connect(function(State, Discovered)
			State = State or {}
			Slots = State.Slots or {}
			Known = State.Known or {}
			Refresh()

			-- Announced one at a time rather than as a list: each recipe is its own reveal, and the
			-- toast holder stacks them anyway.
			for _, Name in ipairs(Discovered or {}) do
				local Recipe = RecipeConfig.Recipes[Name]
				if Recipe then
					Notify.Info("NEW RECIPE UNLOCKED: " .. Recipe.DisplayName .. "!", Color3.fromRGB(255, 225, 120))
				end
			end

			-- Rebuilt only while the picker is OPEN, so a discovery landing mid-browse updates the
			-- card rather than waiting for the next open.
			if Picker.Visible then
				BuildPicker()
			end
		end)

		-- Once a second: the only thing changing is a countdown in whole seconds.
		task.spawn(function()
			while true do
				task.wait(1)
				Refresh()
			end
		end)

		-- The pad. Opens on arrival and closes when you walk away, like the worker hut.
		RunService.Heartbeat:Connect(function()
			-- Something outside this controller hid the menu while the pad still thinks it is open -
			-- MenuExclusivity making room for another menu is the way that happens. Recorded as a close
			-- rather than ignored: otherwise IsOpen stays true, neither branch below ever runs, and the
			-- station sits invisible until the player steps off the pad and back on.
			--
			-- POLLED rather than hung off a Visible signal on purpose. Under deferred signal behaviour a
			-- changed-signal handler runs after the writing function has returned, which makes a
			-- "was that write mine?" guard unreliable. A poll cannot get that wrong.
			-- THE PICKER IS NOT A CLOSE. OpenPicker deliberately hides the menu and shows the picker in
			-- its place, with the station still open behind it - they are one flow, and MenuExclusivity
			-- lists them as one family for the same reason. Without this half of the test, browsing
			-- recipes would read as the menu having been closed and shut the picker on the next frame.
			if IsOpen and not Menu.Visible and not Picker.Visible then
				IsOpen = false
				SuppressReopen = true
				PendingSlot = nil
			end

			local At = Gate:ShouldBeOpen(IsAtPad())

			if At and not IsOpen then
				if not SuppressReopen then
					IsOpen = true
					Menu.Visible = true
					Notify.MenuOpen()
				end
			elseif not At then
				-- Leaving re-arms the station, so walking back opens it again as it always did.
				-- "Leaving" means leaving for longer than the gate's grace, not for a single frame.
				SuppressReopen = false

				if IsOpen then
					IsOpen = false
					Menu.Visible = false
					Picker.Visible = false
					PendingSlot = nil
					Notify.MenuClose()
				end
			end
		end)
	end)
end

return KitchenController