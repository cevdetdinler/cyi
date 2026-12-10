-- GardenController.luau
-- The garden menu, the seed picker, the prompt, and the plants in the ground.
--
-- The server sends raw state - which crop and when it was planted - and everything visible is
-- computed from that here. So the countdown ticks locally at whatever framerate the player has,
-- while the server sends nothing until the state actually changes.
--
-- The server decides everything that matters. Planting and harvesting are requests; this shows the
-- answer.
--
-- API:
--   GardenController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")
local ProximityPromptService = game:GetService("ProximityPromptService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CropConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("CropConfig"))
-- THE SERVER'S CLOCK, not this machine's. PlantedAt is a server stamp, so measuring it against the
-- player's own os.time() drifts by however far their clock sits from the server's. See ServerClock.
local ServerClock = require(Shared:WaitForChild("GAME"):WaitForChild("Time"):WaitForChild("ServerClock"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local RarityConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("RarityConfig"))

-- Required at the TOP, with the other modules.
--
-- These were declared just above Start(), below the functions that use them - so inside
-- BuildPicker the name resolved to a nil GLOBAL and every open threw. Valid Lua, compiles
-- clean, fails only at runtime: the same trap as SetButtonIcon in 3.0.9.
local InventoryClient = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("Inventory"):WaitForChild("InventoryClient"))
local MaterialPopEffect = require(script.Parent.Parent:WaitForChild("Resources"):WaitForChild("MaterialPopEffect"))
local MenuController = require(script.Parent.Parent.Parent:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))
local FireworkEffect = require(script.Parent.Parent:WaitForChild("Effects"):WaitForChild("FireworkEffect"))

local GardenController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Menu, Picker = nil, nil
local PlantRemote, HarvestRemote, StateRemote = nil, nil, nil

-- Matching the inventory and shop, so a garden slot behaves the same on hover as a cell there.
--
-- IconRotation is off because Buttonize tilts a button's Icon by default, which reads as a heavy lean
-- on a large square tile rather than a lift.
local HoverScale = 1.08
local ButtonOptions = { IconRotation = false }

local Slots = {}
-- The player's growth-boost windows, sent alongside the slots. The client has to apply the SAME
-- credit the server does, or the bar, the plant stage and the countdown would all disagree with when
-- the crop actually becomes harvestable.
local Boosts = nil
local PendingSlot = nil
local Plants = {}

-- Whether a slot is grown, computed HERE rather than trusted from the pushed state.
--
-- The server sends state only when it changes, so Slot.Ready is frozen at planting - false, forever.
-- Every place that asks "is this ready" has to work it out from the timestamp, exactly as the bar and
-- the timer already did.
local function IsReady(Slot)
	if not Slot or Slot.Empty then
		return false
	end
	local Crop = CropConfig.Crops[Slot.Crop]
	if not Crop then
		return false
	end
	return CropConfig.GetProgress(Slot.PlantedAt, Crop.GrowSeconds, ServerClock.Now(), Boosts) >= 1
end

local function FormatTime(Seconds)
	Seconds = math.max(0, math.floor(Seconds))
	if Seconds >= 3600 then
		return string.format("%dh %dm", math.floor(Seconds / 3600), math.floor((Seconds % 3600) / 60))
	elseif Seconds >= 60 then
		return string.format("%dm %ds", math.floor(Seconds / 60), Seconds % 60)
	end
	return Seconds .. "s"
end

-- The garden model on the player's own plot.
--
-- Resolved fresh each time rather than cached: the plot is built after the client starts, and tiles
-- unlock during play.
local function GetGarden()
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local Land = Plot and Plot:FindFirstChild("Land")
	local Tile = Land and Land:FindFirstChild(CropConfig.PlotCoords)
	return Tile and Tile:FindFirstChild(CropConfig.GardenModelName), Tile
end

-- Puts the right growth stage in the ground, or clears it.
local function UpdatePlant(Index, Slot)
	local Garden = GetGarden()
	if not Garden then
		return
	end

	local Bed = Garden:FindFirstChild(CropConfig.SlotPartPrefix .. Index)
	if not Bed then
		return
	end

	local Existing = Plants[Index]

	if not Slot or Slot.Empty then
		if Existing then
			Existing.Model:Destroy()
			Plants[Index] = nil
		end
		return
	end

	-- The stage is RECOMPUTED here rather than read from Slot.Stage.
	--
	-- The server pushes state only when something changes - planting or harvesting - so Slot.Stage is
	-- frozen at whatever it was when the crop went in. The bar and timer looked right because they
	-- recompute from the timestamp; the plant did not, so it never grew.
	local Crop2 = CropConfig.Crops[Slot.Crop]
	local Stage = Slot.Stage
	if Crop2 then
		local Progress = CropConfig.GetProgress(Slot.PlantedAt, Crop2.GrowSeconds, ServerClock.Now(), Boosts)
		Stage = CropConfig.GetStage(Progress, Crop2.StageCount)
	end

	-- Rebuilt only when the stage actually changes, or the plant would be destroyed and recreated
	-- every second.
	-- Readiness is part of the comparison as well as the stage: the last stage appears BEFORE the
	-- crop is ready, so without this the model would never be rebuilt to add its sparkles.
	local Ready = IsReady(Slot)
	if Existing and Existing.Crop == Slot.Crop and Existing.Stage == Stage and Existing.Ready == Ready then
		return
	end

	-- Animated only when there WAS a plant here, i.e. a genuine stage change. A fresh placement
	-- is the menu opening or a rejoin, and popping every crop then would be a fireworks display.
	local Animate = Existing ~= nil

	if Existing then
		Existing.Model:Destroy()
		Plants[Index] = nil
	end

	local Crop = CropConfig.Crops[Slot.Crop]
	if not Crop then
		return
	end

	local Assets = ReplicatedStorage:FindFirstChild("Assets")
	local Crops = Assets and Assets:FindFirstChild("GAME") and Assets.GAME:FindFirstChild("Crops")
	local CropFolder = Crops and Crops:FindFirstChild(Crop.ModelFolder)
	local Template = CropFolder and CropFolder:FindFirstChild(Crop.ModelFolder .. "_" .. Stage)
	if not Template then
		return
	end

	local Model = Template:Clone()

	-- Scaled to fit the bed.
	--
	-- Measured from the FINAL stage rather than this one, so a crop keeps its relative growth: if
	-- each stage were fitted to the bed individually, every plant would be the same size at every
	-- stage and would not appear to grow at all.
	local FitScale = 1
	do
		local Final = CropFolder and CropFolder:FindFirstChild(Crop.ModelFolder .. "_" .. Crop.StageCount)
		if Final then
			local _, FinalSize = Final:GetBoundingBox()
			local Widest = math.max(FinalSize.X, FinalSize.Z)
			local Allowed = math.min(Bed.Size.X, Bed.Size.Z) * (tonumber(CropConfig.PlantFitFraction) or 0.8)
			if Widest > 0 then
				-- Only ever shrinks: a crop authored smaller than its bed is left alone rather than
				-- being blown up to fill it.
				FitScale = math.min(1, Allowed / Widest)

				-- A per-crop nudge on top, for models whose proportions make the shared fit read
				-- wrong - wheat is tall and narrow, so fitting on width leaves it towering.
				FitScale = FitScale * (tonumber(Crop.FitScaleMultiplier) or 1)
			end
		end
	end

	-- Sunk so only a sliver of the holder shows above the soil, and the holder itself hidden.
	--
	-- The holder is a mount point rather than something to look at: leaving it visible put a grey
	-- box under every plant. Burying it also stops the plant appearing to hover.
	local Top = Bed.Position + Vector3.new(0, Bed.Size.Y / 2 - CropConfig.PlantHolderSink, 0)
	Model:PivotTo(CFrame.new(Top))

	for _, D in ipairs(Model:GetDescendants()) do
		if D:IsA("BasePart") then
			D.Anchored = true
			D.CanCollide = false
			if D.Name == "PlantHolder" then
				D.Transparency = 1
			end
		end
	end

	-- Sparkles once the crop is READY, not merely at its last visual stage.
	--
	-- Those are different: the final model appears at two thirds grown, so tying the effect to the
	-- stage would promise a harvest that is not there yet.
	if IsReady(Slot) then
		local Assets2 = ReplicatedStorage:FindFirstChild("Assets")
		local GameAssets = Assets2 and Assets2:FindFirstChild("GAME")
		local Folder = GameAssets and GameAssets:FindFirstChild(CropConfig.ReadyVfxFolder or "FX_Assets")
		local Source = Folder and Folder:FindFirstChild(CropConfig.ReadyVfxName or "Sparkles")

		if Source then
			local Host = Model.PrimaryPart or Model:FindFirstChildWhichIsA("BasePart")
			if Host then
				for _, Descendant in ipairs(Source:GetDescendants()) do
					if Descendant:IsA("ParticleEmitter") then
						local Copy = Descendant:Clone()
						Copy.Name = "_ReadySparkles"
						Copy.Enabled = true
						Copy.Parent = Host
					end
				end
			end
		end
	end

	Model.Parent = Garden
	if not Animate then
		-- No pop, so the fit is applied directly.
		Model:ScaleTo(FitScale)
	end

	Plants[Index] = { Model = Model, Crop = Slot.Crop, Stage = Stage, Ready = IsReady(Slot) }

	-- Springs in from small rather than appearing.
	--
	-- Model:ScaleTo works about the model's own pivot, so the plant grows from where it is rooted
	-- rather than from the world origin, and every part moves together.
	if Animate then
		local From = tonumber(CropConfig.StagePopFrom) or 0.6
		local Seconds = tonumber(CropConfig.StagePopSeconds) or 0.28

		Model:ScaleTo(From * FitScale)

		local Started = os.clock()
		task.spawn(function()
			while Model.Parent do
				local Alpha = (os.clock() - Started) / Seconds
				if Alpha >= 1 then
					break
				end

				-- Quad, NOT Back. Back overshoots past 1, which on a model means the plant briefly
				-- grows LARGER than it should be - fine on a button, wrong on something with a
				-- known real size. Quad eases in and stops at exactly full size.
				local Eased = TweenService:GetValue(Alpha, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
				Model:ScaleTo((From + ((1 - From) * Eased)) * FitScale)
				RunService.Heartbeat:Wait()
			end

			if Model.Parent then
				Model:ScaleTo(FitScale)
			end
		end)
	end
end


-- Fills one menu slot from its state.
local function PaintSlot(Cell, Index)
	local Slot = Slots[Index]
	local Planted = Slot and not Slot.Empty

	Cell.Empty.Visible = not Planted
	Cell.Planted.Visible = Planted
	Cell.Ready.Visible = IsReady(Slot)

	if not Planted then
		return
	end

	local Crop = CropConfig.Crops[Slot.Crop]
	local Item = Crop and ItemCatalog.Items[Crop.HarvestItem]

	local Icon = Cell.Planted:FindFirstChild("Icon")
	if Icon and Item and Item.Image then
		Icon.Image = Item.Image
	end

	local Name = Cell.Planted:FindFirstChild("CropName")
	if Name then
		Name.Text = (Crop and Crop.DisplayName) or Slot.Crop
	end

	-- Recomputed from the timestamp rather than counted down, so it stays correct through lag, a
	-- rejoin, or the tab being backgrounded.
	local Progress = CropConfig.GetProgress(Slot.PlantedAt, Slot.GrowSeconds, ServerClock.Now(), Boosts)
	local Time = Cell.Planted:FindFirstChild("Time")
	if Time then
		-- Remaining is asked for rather than worked out inline, so a boosted crop counts down at the
		-- speed it is actually growing instead of showing plain wall-clock seconds that no longer match
		-- the bar beside it.
		Time.Text = Progress >= 1 and "Ready!"
			or FormatTime(CropConfig.GetRemainingSeconds(Slot.PlantedAt, Slot.GrowSeconds, ServerClock.Now(), Boosts))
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
	for Index = 1, CropConfig.SlotCount do
		local Cell = Hold:FindFirstChild("Slot" .. Index)
		if Cell then
			PaintSlot(Cell, Index)
		end
		UpdatePlant(Index, Slots[Index])
	end
end

-- The seeds you own, as tiles.
local function BuildPicker()
	if not Picker then
		return
	end

	local Hold = Picker.Inner.ScrollingFrame.Hold
	local Template = Hold:FindFirstChild("TileTemplate")
	if not Template then
		return
	end

	for _, C in ipairs(Hold:GetChildren()) do
		if C:IsA("Frame") and C ~= Template then
			C:Destroy()
		end
	end

	local Order = 0

	-- Owning no seeds at all needs saying, or the picker opens on an empty grid and reads as
	-- broken rather than as "go and buy some".
	local Total = 0
	for _, Crop in pairs(CropConfig.Crops) do
		Total += InventoryClient.GetAmount(Crop.SeedItem) or 0
	end

	local EmptyLabel = Picker.Inner:FindFirstChild("EmptyLabel")
	if not EmptyLabel then
		EmptyLabel = Instance.new("TextLabel")
		EmptyLabel.Name = "EmptyLabel"
		EmptyLabel.BackgroundTransparency = 1
		EmptyLabel.AnchorPoint = Vector2.new(0.5, 0.5)
		EmptyLabel.Position = UDim2.fromScale(0.5, 0.45)
		EmptyLabel.Size = UDim2.fromScale(0.8, 0.16)
		EmptyLabel.TextScaled = true
		EmptyLabel.TextColor3 = Color3.new(1, 1, 1)
		EmptyLabel.Text = "No seeds - buy some from the merchant"
		EmptyLabel.ZIndex = 8

		-- Matched to the rest of the menu rather than left on the default: the font is taken from a
		-- label that is already styled, so this follows any future restyle instead of drifting.
		local Reference = Picker.Inner:FindFirstChild("TileTemplate", true)
		local Source = Reference and Reference:FindFirstChild("Label", true)
		if Source then
			EmptyLabel.FontFace = Source.FontFace
		end

		-- Bold, with a black outline - the same treatment every other label in the game has.
		EmptyLabel.FontFace = Font.new(EmptyLabel.FontFace.Family, Enum.FontWeight.Bold)

		local Stroke = Instance.new("UIStroke")
		Stroke.Thickness = 3
		Stroke.Color = Color3.fromRGB(0, 0, 0)
		Stroke.Transparency = 0
		Stroke.Parent = EmptyLabel

		EmptyLabel.Parent = Picker.Inner
	end
	EmptyLabel.Visible = Total <= 0

	for CropName, Crop in pairs(CropConfig.Crops) do
		local Amount = 0
		Amount = InventoryClient.GetAmount(Crop.SeedItem) or 0

		-- Seeds you own none of are skipped rather than shown greyed: an empty picker is a clearer
		-- signal to go and buy some than a list of things you cannot use.
		if Amount > 0 then
			Order += 1
			local Tile = Template:Clone()
			Tile.Name = "Seed_" .. CropName
			Tile.Visible = true
			Tile.LayoutOrder = Order

			local Seed = ItemCatalog.Items[Crop.SeedItem]
			local Icon = Tile:FindFirstChild("Icon", true)
			if Icon and Seed and Seed.Image then
				Icon.Image = Seed.Image
			end

			local Count = Tile:FindFirstChild("Count", true)
			if Count then
				Count.Text = tostring(Amount)
			end

			local Label = Tile:FindFirstChild("Label", true)
			if Label then
				Label.Text = FormatTime(Crop.GrowSeconds)
			end

			-- Rarity rides the STROKE's gradient, not the body: an outline shows the colour at full
			-- strength, while a body gradient multiplies with the dark fill and comes out muddy.
			local Tier = RarityConfig.Get(Crop.Rarity)
			local Stroke = Tile:FindFirstChildOfClass("UIStroke")
			local Gradient = Stroke and Stroke:FindFirstChildOfClass("UIGradient")
			if Gradient then
				Gradient.Color = Tier.CardGradient
				Gradient.Rotation = Tier.CardGradientRotation
			end

			local Button = Tile:FindFirstChild("ActualButton", true)
			if Button then
				local TileScale = Tile:FindFirstChildOfClass("UIScale")
				MenuController.Buttonize(Button, TileScale or Tile, HoverScale, ButtonOptions)

				Button.Activated:Connect(function()
					local Index = PendingSlot
					if not Index then
						return
					end

					local Ok = PlantRemote:InvokeServer(Index, CropName)
					if Ok then
						Picker.Visible = false
						Menu.Visible = true
						PendingSlot = nil
					end
				end)
			end

			Tile.Parent = Hold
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

-- The dig, on top of whatever else a harvest plays.
local function PlayHarvestSound()
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(CropConfig.HarvestSoundName or "Dig", true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Sound = Template:Clone()
	Sound.Parent = SoundService
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
	Sound:Play()
end

-- ONE firework, not the merchant's three.
--
-- A harvest happens eight times a garden, where a sale is a deliberate trip - so the same burst would
-- go from a flourish to noise very quickly.
local function PlayHarvestFirework(Index)
	local Garden = GetGarden()
	local Bed = Garden and Garden:FindFirstChild(CropConfig.SlotPartPrefix .. Index)
	if not Bed then
		return
	end

	FireworkEffect.Play(Bed.Position, {
		AssetFolder = "FX_Assets",
		AssetName = "Firework",
		Count = 1,
		StartHeight = 1,
		LaunchStuds = 5,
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
	for Index = 1, CropConfig.SlotCount do
		local Cell = Hold:FindFirstChild("Slot" .. Index)
		local Button = Cell and Cell:FindFirstChild("ActualButton")
		if Button then
			-- Buttonized against the CELL, not the button: the button is invisible and full-size, so
			-- growing it would do nothing visible. Growing the cell is what reads as a hover.
			-- The UIScale, NOT the frame.
			--
			-- Passing a Frame makes Buttonize tween its SIZE, which a UIGridLayout overwrites on the
			-- next layout pass - so the hover did nothing at all. Passing the UIScale takes the other
			-- branch, which a layout cannot fight.
			local CellScale = Cell:FindFirstChildOfClass("UIScale")
			MenuController.Buttonize(Button, CellScale or Cell, HoverScale, ButtonOptions)

			Button.Activated:Connect(function()
				local Slot = Slots[Index]

				if IsReady(Slot) then
					-- Fired on SUCCESS rather than optimistically, so a rejected harvest cannot show a
					-- reward that never arrived.
					local Ok, Item, Amount = HarvestRemote:InvokeServer(Index)
					if Ok then
						pcall(function()
							MenuController.Sparkles(Cell, 10)
						end)

						PlayHarvestSound()
						PlayHarvestFirework(Index)
						local Garden = GetGarden()
						local Bed = Garden and Garden:FindFirstChild(CropConfig.SlotPartPrefix .. Index)
												local Entry = ItemCatalog.Items[Item]
						if Bed and Entry and Entry.Image then
							MaterialPopEffect.PlayImage(Bed.Position, Entry.Image, Amount)
						end
					end
				elseif Slot and Slot.Empty then
					OpenPicker(Index)
				end
			end)
		end
	end
end


function GardenController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if CropConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 20)
		if not GameUI then
			return
		end

		Menu = GameUI:WaitForChild("GardenMenu", 10)
		Picker = GameUI:WaitForChild("SeedPickerMenu", 10)

		local Communication = ReplicatedStorage:WaitForChild("Communication")
		local Garden = Communication:WaitForChild("GAME"):WaitForChild("Garden")
		PlantRemote = Garden:WaitForChild("Plant")
		HarvestRemote = Garden:WaitForChild("Harvest")
		StateRemote = Garden:WaitForChild("GardenState")

		-- Samples cleared, but the TEMPLATE kept: it is what the styling lives on.
		local Hold = Menu.Inner.ScrollingFrame.Hold
		for _, C in ipairs(Hold:GetChildren()) do
			if C:IsA("Frame") and C.Name ~= "SlotTemplate" then
				C:Destroy()
			end
		end

		local Template = Hold:FindFirstChild("SlotTemplate")
		if Template then
			for Index = 1, CropConfig.SlotCount do
				local Cell = Template:Clone()
				Cell.Name = "Slot" .. Index
				Cell.Visible = true
				Cell.LayoutOrder = Index
				Cell.Parent = Hold
			end
		end

		Menu.Visible = false
		Picker.Visible = false

		BindSlots()

		-- The close button, which I never bound at all - so the menu opened and could not be shut.
		local Close = Menu:FindFirstChild("Close")
		if Close then
			MenuController.Buttonize(Close, Close, HoverScale, ButtonOptions)
			Close.Activated:Connect(function()
				Menu.Visible = false
				Picker.Visible = false
				PendingSlot = nil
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

		StateRemote.OnClientEvent:Connect(function(NewSlots, NewBoosts)
			Slots = NewSlots or {}
			-- Its OWN argument, not a key on the slots table: a table with both numeric and string keys
			-- does not survive a remote, and the boosts were silently arriving nil.
			Boosts = NewBoosts
			Refresh()
		end)

		-- Once a second, not every frame: the only thing changing is a countdown in whole seconds.
		task.spawn(function()
			while true do
				task.wait(1)
				Refresh()
			end
		end)

		-- YOUR OWN GARDEN ONLY.
		--
		-- PromptTriggered is a SERVICE-WIDE signal: it fires for every prompt of that name anywhere in the
		-- world, including the one on another player's garden tile. So walking onto somebody else's island
		-- and pressing their garden opened YOUR menu standing over THEIR beds, and everything planted from
		-- it went into your own garden on the other side of the map. Nothing was ever stolen - the server
		-- writes to the caller's own profile and only ever did - but it reads exactly like planting in
		-- their garden, which is how Marc found it.
		ProximityPromptService.PromptTriggered:Connect(function(Prompt)
			if Prompt.Name ~= "GardenPrompt" then
				return
			end

			-- Tested against the PLOT rather than the garden model, so it stays right if the prompt is
			-- ever re-parented within the tile.
			local GameWorld = workspace:FindFirstChild("GAME")
			local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
			local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
			if not Plot or not Prompt:IsDescendantOf(Plot) then
				return
			end

			Menu.Visible = true
			Picker.Visible = false
			Notify.MenuOpen()
		end)
	end)
end

return GardenController