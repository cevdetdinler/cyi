-- InventoryController.luau
-- The inventory: a section rail on the left, a grid of what the player owns on the right.
--
-- Reads the SAME replicated inventory every other system uses rather than a separate store, so a pot
-- appears the moment the kiln produces it with no extra plumbing.
--
-- RESPAWN
--   The PANEL lives in GameUI (ResetOnSpawn = false) but the BAR BUTTON that opens it lives in
--   RivetUI (ResetOnSpawn = true), so the button is destroyed and re-cloned on every death while the
--   panel survives. The button is therefore re-bound whenever a fresh RivetUI appears - see
--   BindBarButton. Binding it once, as this did before, left it dead from the first respawn onward.
--
-- UI CONTRACT (StarterGui.GameUI.InventoryMenu):
--   Inner.Sections.<SectionName>        a button per section
--   Inner.SectionTitle                  heading, follows the chosen section
--   Inner.ScrollingFrame.Hold           the grid
--   Inner.ScrollingFrame.Hold.CellTemplate   cloned per item; needs Icon, Count, Label, ActualButton
--   Empty                               optional label shown when a section has nothing in it
--   Inner.FilterBar.<Main|Food|Fish>    optional, Items only - one filter at a time (v3.9.244)
--   Inner.SearchBar.Box                 optional TextBox, every grid section (v3.9.244)
--
-- API:
--   InventoryController.Start()

local Players = game:GetService("Players")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local PotionDrinkController = require(script.Parent:WaitForChild("PotionDrinkController"))

local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local PlaceableConfig = require(game:GetService("ReplicatedStorage"):WaitForChild("Shared"):WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlaceableConfig"))
local PlacementController = require(script.Parent.Parent:WaitForChild("Placeables"):WaitForChild("PlacementController"))
local InventoryClient = require(RivetClient:WaitForChild("Inventory"):WaitForChild("InventoryClient"))
local KeybindIconManager = require(RivetClient:WaitForChild("UX"):WaitForChild("KeybindIconManager"))
local PlatformUiConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("PlatformUiConfig"))

local ContextActionService = game:GetService("ContextActionService")
local INVENTORY_ACTION = "GameInventoryToggleGamepad"
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
-- The game's answer to "is this a potion", already used to decide the drink animation and bottle tint.
-- The Potions section asks the same question rather than keeping a second list.
local PotionDrinkConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("PotionDrinkConfig"))
local InventoryHintController = require(script.Parent:WaitForChild("InventoryHintController"))
local ButtonSparkle = require(script.Parent.Parent:WaitForChild("UI"):WaitForChild("ButtonSparkle"))
-- Enchantments has its own layout (slots + owned grid), so it is a separate panel swapped in over the
-- item grid rather than another set of classes for Refresh to filter.
local EnchantmentPanelController = require(script.Parent:WaitForChild("EnchantmentPanelController"))
-- Golden / Diamond fish share their base fish's image; this tints and glints them (v3.9.240).
local ItemVariantStyle = require(script.Parent:WaitForChild("ItemVariantStyle"))
-- The Fish filter asks FishingConfig what a fish is, like ItemVariantStyle does, rather than a list.
local FishingConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("FishingConfig"))
-- Pets (v3.9.342) is a panel too: follow slots + every pet as a 3D card (PetPanelController).
local PetPanelController = require(script.Parent:WaitForChild("PetPanelController"))
local PanelSections = { Enchantments = true, Pets = true }

local UseItemRemote = ReplicatedStorage:WaitForChild("Communication")
	:WaitForChild("GAME")
	:WaitForChild("Inventory")
	:WaitForChild("UseItem")

local InventoryController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local HoverScale = 1.08

-- Buttonize rotates a button's Icon on hover by default, which reads as a heavy tilt on a large
-- square button. Turned off through its OWN option rather than by resetting the rotation afterwards,
-- which would fight the tween.
local ButtonOptions = { IconRotation = false }

-- The bar icon swaps to an open backpack while the menu is up, so the button itself shows the state
-- rather than the player having to look at the screen to know.
local ClosedIcon = "rbxassetid://107656835240810"
local OpenIcon = "rbxassetid://88483633941575"

-- A small burst of stars on a button.
--
-- Written here rather than using MenuController.Sparkles because that always emits TEN at the
-- template's full size - the count argument only controls how many waves of ten. Three small ones is
-- a different effect, not a smaller version of the same call, and RIVET is not ours to change.
-- Moved to Client.GAME.UI.ButtonSparkle so the achievements and upgrades buttons share the exact same
-- effect rather than each keeping a near-copy that drifts.
local function StarBurst(Target, Count, Scale)
	ButtonSparkle.Burst(Target, Count, Scale)
end

-- Declared BEFORE SetButtonIcon, which closes over it.
--
-- It was declared after, so the function captured a GLOBAL of the same name instead of this local -
-- always nil, so the icon never changed. The later assignment set the local, which the function could
-- not see.
local BarButton = nil

-- Swaps the bar icon between the closed and open backpack.
--
-- Driven from one place and called wherever visibility changes, so the icon cannot end up showing
-- open while the menu is shut - which is what happens when each call site sets it itself.
local function SetButtonIcon(IsOpen)
	local Icon = BarButton and BarButton:FindFirstChild("Icon")
	if Icon then
		Icon.Image = IsOpen and OpenIcon or ClosedIcon
	end
end

-- Shared by every open and close here, so the two can never drift apart.
local function PlayMenuSound(Name)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(Name, true)
	if not Template or not Template:IsA("Sound") then
		return
	end

	local Sound = Template:Clone()
	Sound.Parent = SoundService
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
	Sound:Play()
end

local Menu = nil
local Hold = nil
local Template = nil
local ActiveSection = "Items"

-- Which catalog CLASSES each section shows, as a set.
--
-- Keyed on Class, NOT ItemType. ItemType cannot draw this line: an apple and a log are both
-- ItemType "Material", but an apple is a discrete thing the player collects while a log is bulk stock
-- that belongs in the wallet bar. Class already separates exactly that - "Material" for bulk, "Item"
-- for crafted goods and fruit, "Consumable" for potions and the timed boosts - so the panel asks for
-- the classes it wants
-- and a new catalog entry lands in the right place with no code change here.
--
-- Fruit is why this moved off ItemType: apples, bananas and coconuts already went INTO the inventory
-- data and were already sellable, but the panel filtered on ItemType == "Good" and so never showed
-- them. They are Class "Item" - they are picked and sold, not used. The potions are Consumable and
-- appear on the same rule.
--
-- MATERIALS get their own section rather than joining Items, and the split above is exactly why: bulk
-- stock and discrete goods are different things and the panel should keep saying so. But "not in the
-- Items grid" had quietly become "nowhere in the inventory at all" - the wallet bar shows a running
-- total and nothing else, so everything a processor makes (planks, brick, iron bars) had no page in
-- the book the player opens to see what they own. It has one now.
local SectionClasses = {
	-- Seed sits with Items rather than getting its own section: it is a discrete thing you own and
	-- consume, exactly like a potion, and one seed type does not justify a rail entry.
	--
	-- POTIONS ARE EXCLUDED from here by the matcher below, not by Class - they are Consumable like the
	-- Drill, the Megaphone and the Watering Can, so Class cannot separate them. Without that they would
	-- appear in BOTH grids.
	Items = { Item = true, Consumable = true, Seed = true },
	Materials = { Material = true },
	Potions = { Consumable = true },
}

-- EXTRA RULES a section applies on top of its classes.
--
-- Potions cannot be told apart by Class - every one of them is Consumable, and so is the Drill and the
-- Watering Can. PotionDrinkConfig.IsPotion is already the game's answer to "is this a potion": it is
-- what decides whether drinking plays the animation and tints the bottle, so the inventory asking the
-- same question means a new potion lands in the right grid with no list to keep in step here.
local SectionMatchers = {
	Potions = function(Name)
		return PotionDrinkConfig.IsPotion(Name) == true
	end,

	-- ITEMS NO LONGER EXCLUDES POTIONS (v3.9.255, Marc: "instead of seperate potion tab, also add it as a
	-- filter here"). The Potions tab is hidden and potions live in the Items grid under their own filter,
	-- so the old mirror rule that kept them out is gone. The Potions entry above stays for anything that
	-- still selects that section by name.
}

-- FILTERS AND SEARCH (v3.9.244, Marc: "filter options for foods/seeds, consumables, fish ... and then just
-- have a search bar on the right").
--
-- THREE FILTERS COVER THE WHOLE ITEMS GRID, because Main is the catch-all. Items holds Item, Seed and
-- non-potion Consumable classes; fish and food are recognisable, and everything else - the Consumable
-- tools and boosts, plus the two crafted goods that are neither food nor fish - is Main. So an item added
-- later always shows under SOME filter; at worst it shows under Main when it should have been Food, which
-- is one line in NotFood to fix, never an item that no filter can find.
--
-- ONE AT A TIME, and clicking the lit one clears it - the grid is never filtered to something the
-- player cannot see the reason for.
local function IsFish(Name)
	if FishingConfig.GetFish(Name) then
		return true
	end
	return ItemVariantStyle.GetVariant(Name) ~= nil
end

-- Class "Item" goods that are not food. Everything else of Class Item is something you grow, pick or
-- cook.
local NotFood = {
	Clothing = true,
	Pot = true,
	-- "Planks nailed round a load of bananas" - a crafted crate made to sell, like Pot and Clothing, not
	-- something you eat (v3.9.252).
	BananaCrate = true,
	-- Gears and bolts from the Copper Scrap Processor - a Good made to sell (v3.9.458 LIVE HOTFIX)
	-- [Marc: "the copper scrap is in food section"]. Shows under Items now.
	CopperScrap = true,
	-- The Gold Furnace's bar (v3.9.538), a Good made to sell like Copper Scrap - Items, not Food.
	GoldBar = true,
	-- The Totem Kiln's Gold Totem (v3.9.541), another Good made to sell.
	GoldTotem = true,
	-- A beach find, not something you eat (v3.9.458 LIVE HOTFIX) [Marc: "yes move shell to items too"].
	Shell = true,
}

local ItemFilters = {
	Food = function(Name, Entry)
		return not IsFish(Name) and (Entry.Class == "Seed" or (Entry.Class == "Item" and not NotFood[Name]))
	end,
	Fish = function(Name)
		return IsFish(Name)
	end,
	Main = function(Name, Entry)
		-- Potions are Consumable too, so they are taken out here now that they share the grid (v3.9.255).
		return not IsFish(Name) and PotionDrinkConfig.IsPotion(Name) ~= true
			and (Entry.Class == "Consumable" or NotFood[Name] == true)
	end,
	-- The same question the drink animation asks (PotionDrinkConfig.IsPotion), so a new potion lands here
	-- with no list to keep in step (v3.9.255).
	Potions = function(Name)
		return PotionDrinkConfig.IsPotion(Name) == true
	end,
}

-- Hover text for the filter buttons - JUST THE TITLE (v3.9.246, Marc: "when you hover on the filter it
-- just shows you the title"). Shown through BindMaterial, the wallet bar's small title-only hint, which
-- prints the catalogue DisplayName or, failing that, the string it was given. None of these three is a
-- catalogue item, so the string is what shows.
local FilterHints = {
	Main = "Items", -- was "Main Stuff" (v3.9.252, Marc)
	Food = "Food & Seeds",
	Fish = "Fish",
	Potions = "Potions",
}

local ActiveFilter = nil -- nil = everything
local SearchText = "" -- lower-cased, trimmed; "" = no search

-- Search matches the name the player SEES ("Nibble Fish", not "Nibble_fish"), anywhere in it, ignoring
-- case. Plain find, so a typed "(" or "%" is just a character, never a pattern.
local function PassesFilters(Name, Entry)
	if ActiveSection == "Items" and ActiveFilter and ItemFilters[ActiveFilter]
		and not ItemFilters[ActiveFilter](Name, Entry)
	then
		return false
	end
	if SearchText ~= "" then
		local Shown = string.lower(tostring(Entry.DisplayName or Name))
		if not string.find(Shown, SearchText, 1, true) and not string.find(string.lower(Name), SearchText, 1, true) then
			return false
		end
	end
	return true
end

-- One click, one request.
--
-- The server is the authority on whether the item is spent and the power starts, so the cell is NOT
-- optimistically updated - the inventory update that follows a success writes the new count on its own.
--
-- Guarded per item name rather than per cell: a cell can still be destroyed while a use is in flight,
-- since spending the last of a stack takes the item out of the grid altogether, so a cell-local flag
-- could be thrown away between the click and the response and a second click would spend a second item.
local UseInFlight = {}

local function UseItem(Name, Entry)
	if UseInFlight[Name] then
		return
	end
	UseInFlight[Name] = true

	task.spawn(function()
		-- THE ANIMATION RUNS ALONGSIDE, not before.
		--
		-- The request goes immediately so the potion leaves the bag on the CLICK, and the server holds the
		-- EFFECT back by ApplyDelay so it lands as the bottle empties. Playing the animation first instead
		-- left a potion the player had already used sitting in their inventory for two seconds.
		--
		-- Not waited on: a potion that fails to animate should still be drunk.
		task.spawn(function()
			pcall(function()
				PotionDrinkController.Play(Name)
			end)
		end)

		-- pcall'd because this is a RemoteFunction: a server-side error would otherwise raise on the
		-- client and leave the guard stuck on, making the item permanently unusable for the session.
		local Ok, Response = pcall(function()
			return UseItemRemote:InvokeServer(Name)
		end)

		UseInFlight[Name] = nil

		-- The server answers { Ok = true, Rewards = ... } or { Ok = false, Error = ... }.
		if not Ok or type(Response) ~= "table" or not Response.Ok then
			-- SAYS WHY, rather than returning in silence.
			--
			-- A refused use looked exactly like a dead button: no sound, no message, the item still
			-- sitting there. That is fine for a lost race, which the player never notices, but wrong for a
			-- refusal they could act on - the phone hitting its five-guest cap being the case in point.
			local Reason = type(Response) == "table" and tostring(Response.Error) or nil
			local Messages = {
				TooManyTemporary = "You already have five workers on call",
				HutNotOwned = "You need the Worker Hut first",
				NoSpace = "No room on your island",
				WorkersDisabled = "Workers are unavailable right now",
			}
			local Text = Reason and Messages[Reason]
			if Text then
				PlayMenuSound("MenuCancel")
				pcall(function()
					ToastsService:SpawnNotification(Text, 2.5, Color3.fromRGB(255, 75, 78), LocalPlayer)
				end)
			end
			return
		end

		-- Only on a CONFIRMED use. Playing on the click would lie whenever the server refused - the
		-- last one in a stack racing another click, say.
		--
		-- This is on top of the Click that Buttonize already plays on press, which is the feedback
		-- that the button was hit at all.
		local UseDefinition = Entry and Entry.Use
		local SoundName = type(UseDefinition) == "table" and UseDefinition.SoundName
		if SoundName then
			PlayMenuSound(SoundName)
		end
	end)
end

-- ONE CELL PER ITEM NAME, KEPT - not rebuilt (v3.9.8).
--
-- Cells used to be destroyed and re-cloned on EVERY inventory update, and that was the whole of
-- "hovering an item makes the icon flicker and you cannot click it". This panel follows the live
-- inventory, so with workers delivering it rebuilt the entire grid 0.4 to 2.3 times a SECOND -
-- measured - and every pass threw away the cell under the cursor and put a fresh one in its place.
--
-- None of what that did was visible from here:
--
--   THE FRESH CELL GETS NO MouseEnter. The mouse crossed no boundary, so the hover growth is lost
--   and does not come back until the player moves. Measured: a cell hovered for eight seconds sat
--   at its resting size on 103 of 121 frames. That is the flicker, and it is why it read as being
--   caused by moving the mouse - moving is the only thing that started it again.
--
--   A REBUILD BETWEEN THE PRESS AND THE RELEASE EATS THE CLICK, because the button that took the
--   press no longer exists to take the release. Measured: 12 presses, 11 clicks.
--
--   And every pass re-ran Buttonize and re-bound the hint panel for every cell, forty times a
--   minute, for a grid that had not changed.
--
-- So a cell is built ONCE and kept. A refresh writes only what actually changed - the count - and
-- adds or removes cells when the SET of items changes, which is rare. Nothing under the cursor moves.
local Cells = {}

local function BuildCell(Name, Entry)
	local Cell = Template:Clone()
	Cell.Name = Name
	Cell.Visible = true

	local Icon = Cell:FindFirstChild("Icon", true)
	if Icon then
		Icon.Image = Entry.Image or ""
		ItemVariantStyle.Apply(Icon, Name)
	end

	local Label = Cell:FindFirstChild("Label", true)
	if Label then
		Label.Text = Entry.DisplayName or Name
	end

	-- Bound once, as the cell is built. The cell now outlives every refresh, so the hint's own
	-- AncestryChanged cleanup fires when the item genuinely leaves the bag and not before.
	InventoryHintController.Bind(Cell, Name)

	-- Every cell grows on hover, whether or not it currently does anything.
	--
	-- A grid where some cells react and others do not reads as half-broken; one where they all
	-- react reads as a grid of buttons.
	--
	-- The UIScale, NOT the frame: a cell in a UIGridLayout has its size rewritten every layout
	-- pass, so tweening the frame does nothing at all.
	local Actual = Cell:FindFirstChild("ActualButton")
	if Actual then
		local Scale = Cell:FindFirstChildOfClass("UIScale")
		MenuController.Buttonize(Actual, Scale or Cell, HoverScale, ButtonOptions)

		-- A PLACEABLE starts placement mode; a USABLE one is spent where it stands.
		--
		-- The menu closes for placement, since you cannot choose a spot through a full-screen
		-- panel. A use does NOT close it: the grid is where the count ticks down, and shutting the
		-- panel would hide the only confirmation the player gets.
		if PlaceableConfig.Items[Name] then
			Actual.Activated:Connect(function()
				Menu.Visible = false
				PlacementController.Begin(Name)
			end)
		elseif type(Entry.Use) == "table" then
			Actual.Activated:Connect(function()
				UseItem(Name, Entry)
			end)
		end
	end

	Cell.Parent = Hold
	return Cell
end

local function Refresh()
	if not Hold or not Template then
		return
	end

	-- A panel section draws itself; the item grid underneath is hidden and emptied.
	if PanelSections[ActiveSection] then
		for Name, Cell in pairs(Cells) do
			Cell:Destroy()
			Cells[Name] = nil
		end
		local Empty = Menu.Inner:FindFirstChild("Empty")
		if Empty then
			Empty.Visible = false
		end
		if ActiveSection == "Pets" then
			PetPanelController.Refresh(SearchText)
		else
			EnchantmentPanelController.Refresh()
		end
		return
	end

	local WantedClasses = SectionClasses[ActiveSection]
	local Matches = SectionMatchers[ActiveSection]

	-- Sorted by name so the grid does not reshuffle every time an amount changes; pairs() order is
	-- arbitrary and would move items around under the player's cursor.
	local Names, Wanted = {}, {}
	for Name, Entry in pairs(ItemCatalog.Items) do
		if WantedClasses and Entry.Class and WantedClasses[Entry.Class]
			and (not Matches or Matches(Name))
			and PassesFilters(Name, Entry)
		then
			local Amount = InventoryClient.GetAmount(Name) or 0
			if Amount > 0 then
				Names[#Names + 1] = Name
				Wanted[Name] = true
			end
		end
	end
	table.sort(Names)

	-- WHAT HAS GONE, FIRST. This is also how the panel changes section: nothing the old section was
	-- showing is Wanted by the new one, so those cells are released here and the new ones made in the
	-- loop below. One path, rather than a separate teardown that has to be kept in step with this.
	for Name, Cell in pairs(Cells) do
		if not Wanted[Name] or not Cell.Parent then
			Cell:Destroy()
			Cells[Name] = nil
		end
	end

	for Index, Name in ipairs(Names) do
		local Cell = Cells[Name]
		if not Cell then
			Cell = BuildCell(Name, ItemCatalog.Items[Name])
			Cells[Name] = Cell
		end
		Cell.LayoutOrder = Index

		-- THE ONLY THING A REFRESH NORMALLY WRITES, and compared before it is assigned: this runs on
		-- every inventory update in the game, and writing a string back over itself is not free.
		local Count = Cell:FindFirstChild("Count", true)
		local Text = ValueFormatUtils.FormatCompactNumber(InventoryClient.GetAmount(Name) or 0)
		if Count and Count.Text ~= Text then
			Count.Text = Text
		end
	end

	-- An empty section says so rather than showing a blank panel, which reads as broken.
	local Empty = Menu.Inner:FindFirstChild("Empty")
	if Empty then
		Empty.Visible = #Names == 0
		if #Names == 0 then
			local Narrowed = SearchText ~= "" or (ActiveSection == "Items" and ActiveFilter ~= nil)
			Empty.Text = (WantedClasses == nil) and "Coming soon"
				or (Narrowed and "No matches")
				or "Nothing here yet"
		end
	end
end

-- Assigned below BindFilters - SelectSection and the menu's Visible watcher both call it (v3.9.256).
local UpdateFilterBind

local function SelectSection(Name, Button)
	ActiveSection = Name

	local IsPanel = PanelSections[Name] == true

	-- The filters only mean anything on Items; search works on every grid but not on a panel. The typed
	-- search is cleared on a switch, so a new section never opens already narrowed by old text.
	local FilterBar = Menu.Inner:FindFirstChild("FilterBar")
	if FilterBar then
		FilterBar.Visible = Name == "Items"
	end
	-- The controller hints and the name tag under the pill go with it.
	local FilterFooter = Menu.Inner:FindFirstChild("FilterFooter")
	if FilterFooter then
		FilterFooter.Visible = Name == "Items"
	end
	if UpdateFilterBind then
		UpdateFilterBind()
	end
	local SearchBar = Menu.Inner:FindFirstChild("SearchBar")
	if SearchBar then
		-- The Pets panel searches too (v3.9.364): by pet name, rarity or perk.
		SearchBar.Visible = not IsPanel or Name == "Pets"
		local Box = SearchBar:FindFirstChild("Box")
		if Box and Box.Text ~= "" then
			Box.Text = ""
		end
	end
	SearchText = ""
	-- The trash button (pet delete mode, v3.9.365) belongs to the Pets tab only.
	local PetDeleteButton = Menu.Inner:FindFirstChild("PetDeleteButton")
	if PetDeleteButton then
		PetDeleteButton.Visible = Name == "Pets"
	end
	local Grid = Menu.Inner:FindFirstChild("ScrollingFrame")
	if Grid then
		Grid.Visible = not IsPanel
	end
	local EnchantPanel = Menu.Inner:FindFirstChild("EnchantPanel")
	if EnchantPanel then
		EnchantPanel.Visible = Name == "Enchantments"
	end
	local PetPanel = Menu.Inner:FindFirstChild("PetPanel")
	if PetPanel then
		PetPanel.Visible = Name == "Pets"
	end

	local Title = Menu.Inner:FindFirstChild("SectionTitle")
	if Title then
		local Label = Button and Button:FindFirstChild("Label")
		Title.Text = (Label and Label.Text) or Name
	end

	-- The chosen section reads as chosen. Only transparency changes, so whatever colours are authored
	-- in Studio survive.
	local Rail = Menu.Inner:FindFirstChild("Sections")
	if Rail then
		for _, Other in ipairs(Rail:GetChildren()) do
			if Other:IsA("GuiObject") then
				Other.BackgroundTransparency = (Other.Name == Name) and 0.1 or 0.5
			end
		end
	end

	Refresh()
end

local function BindSections()
	local Rail = Menu.Inner:FindFirstChild("Sections")
	if not Rail then
		return
	end

	for _, Button in ipairs(Rail:GetChildren()) do
		if Button:IsA("GuiButton") then
			MenuController.Buttonize(Button, Button, HoverScale, ButtonOptions)
			Button.Activated:Connect(function()
				SelectSection(Button.Name, Button)
			end)
		end
	end
end

-- The lit filter shows a soft blue disc; with one active the others fade back, so which one is on reads
-- at a glance. Nothing lit = all equal = everything showing.
--
-- AND IT STAYS HOVER-SIZED (v3.9.245, Marc: "when i click on one of the filter button also show what is
-- like when hovered on"). Buttonize's hover tweens the button's UIScale and puts it back on MouseLeave,
-- so holding the UIScale would fight it. The SIZE is held instead: the selected button is
-- SELECTED_GROWTH larger at rest, and the hover still stacks on top of it through the UIScale.
local SELECTED_GROWTH = 1.15
local FilterRestSizes = {} -- Button -> authored Size, captured once

-- THE LIT FILTER TURNS BRIGHT BLUE (v3.9.247, Marc: "when you click on one of the filters it should turn
-- bright blue"). The icons are white glyphs tinted through ImageColor3, so the colour is the tint; the
-- pale disc behind the lit one is gone - bright blue on light blue lost the contrast it was there for.
-- The rest colour is whatever the icon was authored with, captured once, so a restyle in Studio holds.
local SELECTED_TINT = Color3.fromRGB(0, 162, 255)
local FilterRestTints = {} -- Button -> authored ImageColor3

local function PaintFilters()
	local Bar = Menu and Menu.Inner:FindFirstChild("FilterBar")
	if not Bar then
		return
	end
	for _, Button in ipairs(Bar:GetChildren()) do
		if Button:IsA("ImageButton") then
			local On = Button.Name == ActiveFilter
			Button.BackgroundTransparency = 1
			Button.ImageTransparency = (ActiveFilter ~= nil and not On) and 0.45 or 0

			local RestTint = FilterRestTints[Button]
			if not RestTint then
				RestTint = Button.ImageColor3
				FilterRestTints[Button] = RestTint
			end
			Button.ImageColor3 = On and SELECTED_TINT or RestTint

			local Rest = FilterRestSizes[Button]
			if not Rest then
				Rest = Button.Size
				FilterRestSizes[Button] = Rest
			end
			local Wanted = On and UDim2.new(Rest.X.Scale * SELECTED_GROWTH, Rest.X.Offset, Rest.Y.Scale * SELECTED_GROWTH, Rest.Y.Offset) or Rest
			if Button.Size ~= Wanted then
				TweenService:Create(Button, TweenInfo.new(0.12, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Size = Wanted }):Play()
			end
		end
	end
end

local function BindFilters()
	local Bar = Menu.Inner:FindFirstChild("FilterBar")
	if Bar then
		for _, Button in ipairs(Bar:GetChildren()) do
			if Button:IsA("ImageButton") and ItemFilters[Button.Name] then
				MenuController.Buttonize(Button, Button:FindFirstChildOfClass("UIScale") or Button, HoverScale, ButtonOptions)
				local Hint = FilterHints[Button.Name]
				if Hint then
					InventoryHintController.BindMaterial(Button, Hint)
				end
				Button.Activated:Connect(function()
					ActiveFilter = (ActiveFilter ~= Button.Name) and Button.Name or nil
					PaintFilters()
					Refresh()
					-- The same star burst as the bottom-bar buttons, on every click (Marc: "add a sparkle
					-- effect when i click on the button"). Scale 1.2 because stars are sized off the button,
					-- and this one is ~33 px against the bar buttons' ~80 at 0.45 - so they come out about
					-- the same size on screen.
					StarBurst(Button, 4, 1.2)
				end)
			end
		end
		PaintFilters()
	end

	-- THE SHOULDER-BUTTON HINTS (v3.9.256): LB/RB on Xbox, L1/R1 on PlayStation, hidden off a controller -
	-- KeybindIconManager picks the art and the visibility, as it does for the B-to-close glyph.
	local Footer = Menu.Inner:FindFirstChild("FilterFooter")
	local Keys = PlatformUiConfig.InventoryFilterKeys
	if Footer and Keys then
		local Previous, Next = Footer:FindFirstChild("HintPrevious"), Footer:FindFirstChild("HintNext")
		if Previous then
			KeybindIconManager.BindImageToKeybind(Previous, { Keys.Previous }, false)
		end
		if Next then
			KeybindIconManager.BindImageToKeybind(Next, { Keys.Next }, false)
		end
	end

	local SearchBar = Menu.Inner:FindFirstChild("SearchBar")
	local Box = SearchBar and SearchBar:FindFirstChild("Box")
	if Box and Box:IsA("TextBox") then
		Box:GetPropertyChangedSignal("Text"):Connect(function()
			local Wanted = string.lower(Box.Text:match("^%s*(.-)%s*$") or "")
			if Wanted ~= SearchText then
				SearchText = Wanted
				Refresh()
			end
		end)
	end
end

-- STEPPING THE FILTERS WITH THE SHOULDER BUTTONS (v3.9.256, Marc: LB/RB cycling + hints, after "do you
-- think the UX is console friendly?").
--
-- The virtual cursor can already click every filter, but aiming a stick at a 38 px icon is the fiddly
-- part of console UI; a bumper press is how a console player expects to change a tab or a filter.
-- Same result as a click: the icon lights, sparkles, the grid filters. The name tag under the pill says
-- which one for a moment, because there is no hover on a pad to say it.
local FILTER_ACTION = "InventoryFilterCycleGamepad"
local FilterOrder = { "", "Main", "Food", "Fish", "Potions" } -- "" is All
local NameTagToken = 0

local function ShowFilterName(Text)
	local Footer = Menu and Menu.Inner:FindFirstChild("FilterFooter")
	local Label = Footer and Footer:FindFirstChild("FilterName")
	if not Label then
		return
	end
	NameTagToken += 1
	local Token = NameTagToken
	Label.Text = Text
	Label.Visible = true
	task.delay(1.2, function()
		if Token == NameTagToken then
			Label.Visible = false
		end
	end)
end

local function CycleFilter(Step)
	local Index = table.find(FilterOrder, ActiveFilter or "") or 1
	Index = ((Index - 1 + Step) % #FilterOrder) + 1
	local Key = FilterOrder[Index]
	ActiveFilter = (Key ~= "") and Key or nil

	PaintFilters()
	Refresh()

	local Bar = Menu.Inner:FindFirstChild("FilterBar")
	local Button = ActiveFilter and Bar and Bar:FindFirstChild(ActiveFilter)
	if Button then
		StarBurst(Button, 4, 1.2)
	end
	ShowFilterName(ActiveFilter and FilterHints[ActiveFilter] or "All")
end

-- BOUND ONLY WHILE IT MEANS SOMETHING: the inventory open on the Items tab. At High priority and SUNK,
-- so the press cannot also switch a hotbar tool behind the menu; unbound the moment either condition
-- ends, so the bumpers are untouched everywhere else in the game.
UpdateFilterBind = function()
	local Keys = PlatformUiConfig.InventoryFilterKeys
	local Wanted = Keys ~= nil and Menu ~= nil and Menu.Visible and ActiveSection == "Items"
	local Bound = ContextActionService:GetBoundActionInfo(FILTER_ACTION) ~= nil
		and next(ContextActionService:GetBoundActionInfo(FILTER_ACTION)) ~= nil

	if Wanted and not Bound then
		ContextActionService:BindActionAtPriority(FILTER_ACTION, function(_, State, Input)
			if State == Enum.UserInputState.Begin then
				CycleFilter(Input.KeyCode == Keys.Previous and -1 or 1)
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value, Keys.Previous, Keys.Next)
	elseif not Wanted and Bound then
		ContextActionService:UnbindAction(FILTER_ACTION)
	end
end

-- Binding the bar button, RE-RUNNABLY.
--
-- RivetUI has ResetOnSpawn = true, so PlayerGui destroys and re-clones that whole ScreenGui - and the
-- BottomBar button inside it - every time the player respawns. Start runs ONCE behind IsStarted and
-- client scripts do not re-run on respawn, so the Activated connection made at startup died with the
-- first death and the button was inert for the rest of the session: clicking it did nothing at all.
--
-- WHY IT READ AS "CAN'T GET BACK TO THE INVENTORY" rather than as obviously broken UI: GameUI has
-- ResetOnSpawn = false, so InventoryMenu itself SURVIVES the respawn, and its own Close button - bound
-- to that surviving instance - kept working. So the panel could still be shut, and then never reopened.
--
-- Same trap and the same cure as MaterialBarController and MerchantController: rebind whenever a fresh
-- RivetUI appears, the way RIVET's own TopBarController does. RivetUI's ResetOnSpawn is left alone.
local BoundConnection = nil

local function BindBarButton()
	if not Menu then
		return
	end

	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local RivetUI = PlayerGui:WaitForChild("RivetUI", 15)
	local GameBars = RivetUI and RivetUI:WaitForChild("GameBars", 10)
	local Bar = GameBars and GameBars:WaitForChild("BottomBar", 10)
	local Button = Bar and Bar:WaitForChild("Inventory", 10)

	-- WaitForChild rather than FindFirstChild: a frame replicates before its own children do, and the
	-- non-yielding lookup this used to be would silently bind nothing if it lost that race.
	local Actual = Button and Button:WaitForChild("ActualButton", 10)
	if not Actual then
		return
	end

	-- A rebind that yielded long enough for ANOTHER respawn would otherwise bind the button of a
	-- RivetUI that has already been replaced, leaving the live one inert - which is the exact failure
	-- this function exists to prevent.
	if RivetUI.Parent ~= PlayerGui then
		return
	end

	if BoundConnection then
		BoundConnection:Disconnect()
	end

	BarButton = Button

	-- The fresh clone is authored closed, but the MENU is not reset on spawn and may still be open
	-- behind it. The icon follows the panel, never the template.
	SetButtonIcon(Menu.Visible)

	MenuController.Buttonize(Actual, Button, HoverScale, ButtonOptions)

	-- ONE toggle, two ways in: clicking the bar icon, and the gamepad key below. Extracted rather
	-- than duplicated so the sound, the icon swap, the sparkle and the refresh cannot drift apart
	-- between them.
	local function ToggleMenu()
		Menu.Visible = not Menu.Visible
		PlayMenuSound(Menu.Visible and "MenuPopUp" or "MenuCancel")
		SetButtonIcon(Menu.Visible)

		-- Sparkles, NOT ShinyStars: the latter is an endless loop that emits on an interval,
		-- so every click would start another that never stops.
		pcall(function()
			StarBurst(Button, 3, 0.45)
		end)

		if Menu.Visible then
			Refresh()
		end
	end

	BoundConnection = Actual.Activated:Connect(ToggleMenu)

	-- OPENED STRAIGHT FROM THE PAD, without steering the cursor onto the icon first. The cursor only
	-- exists while a menu is already open, so without this the inventory was reachable on console
	-- only by opening some other menu first.
	--
	-- Bound unconditionally rather than gated on platform: the key is a gamepad-only KeyCode, so it
	-- simply never fires on a keyboard, and there is no state to keep in step. Rebinding under the
	-- same name replaces the previous bind, which is what makes this safe to re-run on every respawn.
	local InventoryKey = (PlatformUiConfig.MenuKeys or {}).Inventory
	if InventoryKey then
		ContextActionService:BindAction(INVENTORY_ACTION, function(_, State)
			if State == Enum.UserInputState.Begin then
				ToggleMenu()
			end
		end, false, InventoryKey)

		-- The hint, top left of the icon. KeybindIconManager hides it off-console, so a mouse player
		-- never sees it.
		local Glyph = Button:FindFirstChild("KeybindGlyph")
		if not Glyph then
			Glyph = Instance.new("ImageLabel")
			Glyph.Name = "KeybindGlyph"
			Glyph.BackgroundTransparency = 1
			Glyph.BorderSizePixel = 0
			Glyph.AnchorPoint = Vector2.new(0, 0)
			Glyph.Position = UDim2.fromScale(0.02, 0.02)
			Glyph.Size = UDim2.fromScale(0.42, 0.42)
			Glyph.ScaleType = Enum.ScaleType.Fit
			Glyph.Visible = false
			-- Above ActualButton, which sits at 6 and covers the whole frame - anything below it is
			-- drawn under the click target and would not be seen.
			Glyph.ZIndex = Actual.ZIndex + 1

			local Ratio = Instance.new("UIAspectRatioConstraint")
			Ratio.AspectRatio = 1
			Ratio.AspectType = Enum.AspectType.FitWithinMaxSize
			Ratio.DominantAxis = Enum.DominantAxis.Height
			Ratio.Parent = Glyph

			Glyph.Parent = Button
		end

		KeybindIconManager.BindImageToKeybind(Glyph, { InventoryKey }, false)
	end
end

function InventoryController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 15)
		local RivetUI = PlayerGui:WaitForChild("RivetUI", 15)
		if not GameUI or not RivetUI then
			return
		end

		Menu = GameUI:WaitForChild("InventoryMenu", 10)
		if not Menu then
			return
		end
		Menu.Visible = false

		local Scroll = Menu.Inner:WaitForChild("ScrollingFrame")
		Hold = Scroll:WaitForChild("Hold")
		Template = Hold:WaitForChild("CellTemplate")
		Template.Visible = false

		-- The authored sample cells are placeholders; the grid is rebuilt from real data.
		for _, Child in ipairs(Hold:GetChildren()) do
			if Child:IsA("GuiObject") and Child ~= Template then
				Child:Destroy()
			end
		end

		BindBarButton()

		-- Rebind when RivetUI is re-cloned after a respawn. task.defer so the new ScreenGui's children
		-- have finished replicating before the button is resolved out of it.
		PlayerGui.ChildAdded:Connect(function(Child)
			if Child.Name == "RivetUI" then
				task.defer(BindBarButton)
			end
		end)

		local Close = Menu:FindFirstChild("Close")
		if Close then
			MenuController.Buttonize(Close, Close, HoverScale, ButtonOptions)
			-- CLOSES ON RELEASE, like every other menu's X (v3.9.363): hold it down and it squishes (Buttonize),
			-- let go on it and the menu closes. v3.9.355 also closed on the press, which skipped that feel.
			local function CloseMenu()
				if not Menu.Visible then
					return
				end
				Menu.Visible = false
				PlayMenuSound("MenuCancel")
				SetButtonIcon(false)
			end
			Close.Activated:Connect(CloseMenu)
		end

		-- The icon follows the MENU rather than whoever closed it.
		--
		-- It was only updated when this controller opened or closed the panel, so anything ELSE
		-- hiding the frame - menu exclusivity, a respawn - left the open icon showing over a closed
		-- menu. Watching Visible means the icon cannot disagree with what is on screen, whoever
		-- changed it.
		Menu:GetPropertyChangedSignal("Visible"):Connect(function()
			SetButtonIcon(Menu.Visible)
			UpdateFilterBind()
		end)

		BindSections()
		BindFilters()
		EnchantmentPanelController.Init(Menu)
		PetPanelController.Init(Menu)

		-- Follows the inventory live, so selling or crafting updates the open panel rather than
		-- needing it reopened.
		InventoryClient.BindToInventoryUpdate():Connect(function()
			if Menu and Menu.Visible then
				Refresh()
			end
		end)

		SelectSection("Items", Menu.Inner.Sections:FindFirstChild("Items"))
	end)
end

return InventoryController
