-- InventoryHintController.luau
-- The little panel that follows the cursor while hovering an inventory cell.
--
-- Bound by the inventory controller as it builds each cell, rather than watching the grid itself -
-- cells are destroyed and rebuilt on every refresh, so anything watching from outside would be
-- holding dead references.
--
-- API:
--   InventoryHintController.Start()
--   InventoryHintController.Bind(Cell, ItemName)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))

local InventoryHintController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false

local Hint = nil
local MaterialHint = nil
local MaterialCells = {}
local HoveredMaterial = nil
local Hovered = nil
-- Captured before any class overwrites it, so an unlisted class falls back to the authored look.
local AuthoredClassGradient = nil
local HoveredCell = nil
local Cells = {}

-- Cells whose text is supplied directly rather than read from the item catalogue - the boost strip.
-- Held separately so the sweep below can tell a name from a pair of strings.
local TextCells = {}
-- Declared here, before the functions that capture it.
local HideToken = 0

-- Offset from the cursor, so the hint sits beside the pointer rather than under it.
local OffsetX = 18
local OffsetY = 12

-- Whether the cursor is over a cell AND that part of the cell is actually on screen.
--
-- A plain bounds check is not enough inside a ScrollingFrame: a cell scrolled out of view keeps its
-- AbsolutePosition, so the cursor can "hover" a material that is clipped away entirely - which is why
-- the hint named the row above or below the one being pointed at.
--
-- Walking the clipping ancestors and intersecting their rectangles gives the visible region.
local function IsCursorOver(Cell, Mouse)
	if not Cell.Parent or not Cell.Visible then
		return false
	end

	local Position = Cell.AbsolutePosition
	local Size = Cell.AbsoluteSize
	local Left = Position.X
	local Top = Position.Y
	local Right = Left + Size.X
	local Bottom = Top + Size.Y

	-- THE CELL'S OWN RECTANGLE FIRST (v3.9.472) [Marc: "get the client fps to 90fps+"]. Clipping can
	-- only SHRINK the region, so a cursor outside the cell's own rectangle is a no at once - which is
	-- nearly every cell, every frame. The ancestor walk below used to run for all of them first.
	if Mouse.X < Left or Mouse.X > Right or Mouse.Y < Top or Mouse.Y > Bottom then
		return false
	end

	local Ancestor = Cell.Parent
	while Ancestor and Ancestor:IsA("GuiObject") do
		if Ancestor.ClipsDescendants then
			Left = math.max(Left, Ancestor.AbsolutePosition.X)
			Top = math.max(Top, Ancestor.AbsolutePosition.Y)
			Right = math.min(Right, Ancestor.AbsolutePosition.X + Ancestor.AbsoluteSize.X)
			Bottom = math.min(Bottom, Ancestor.AbsolutePosition.Y + Ancestor.AbsoluteSize.Y)
		end

		-- A hidden ancestor hides the cell, however visible the cell itself claims to be.
		if not Ancestor.Visible then
			return false
		end

		Ancestor = Ancestor.Parent
	end

	if Right <= Left or Bottom <= Top then
		return false
	end

	return Mouse.X >= Left and Mouse.X <= Right and Mouse.Y >= Top and Mouse.Y <= Bottom
end

local function Hide()
	Hovered = nil
	if Hint then
		Hint.Visible = false
	end
end

local function Show(ItemName)
	-- Cancels any hide queued by the cell we just left.
	HideToken += 1

	if not Hint then
		return
	end

	-- A TEXT CELL carries its own words rather than an item name. Handled first, because these keys
	-- are power and effect names and would otherwise miss the catalogue and hide the panel.
	if type(ItemName) == "table" then
		local Title = Hint:FindFirstChild("Title", true)
		if Title then
			Title.Text = ItemName.Title or ""
		end

		local Class = Hint:FindFirstChild("Class", true)
		if Class then
			-- "Boost" WAS HARDCODED HERE until v3.9.156, which was right while the boost strip was the only
			-- caller and wrong the moment anything else used a text cell - a currency labelled "Boost" is
			-- simply untrue. The class now comes from the bind, defaulting to Boost so the strip is unchanged.
			local ClassName = ItemName.Class or "Boost"
			Class.Text = ClassName
			local Gradient = Class:FindFirstChildOfClass("UIGradient")
			if Gradient then
				if not AuthoredClassGradient then
					AuthoredClassGradient = Gradient.Color
				end
				Gradient.Color = (ItemCatalog.ClassGradients or {})[ClassName] or AuthoredClassGradient
			end
		end

		local Description = Hint:FindFirstChild("Description", true)
		if Description then
			Description.Text = ItemName.Description or ""
		end

		Hovered = ItemName
		Hint.Visible = true
		return
	end

	local Entry = ItemCatalog.Items[ItemName]
	if not Entry then
		Hide()
		return
	end

	local Title = Hint:FindFirstChild("Title", true)
	if Title then
		Title.Text = Entry.DisplayName or ItemName
	end

	local Class = Hint:FindFirstChild("Class", true)
	if Class then
		local ClassName = Entry.Class or Entry.ItemType or "Item"
		Class.Text = ClassName

		-- The class line is coloured BY class, since that is what the colour is telling you. The
		-- title's gradient is authored on the label and never touched.
		--
		-- A class with no entry keeps whatever is authored, so a new class shows something readable
		-- rather than nothing - the authored gradient is captured once, before anything overwrites it.
		local Gradient = Class:FindFirstChildOfClass("UIGradient")
		if Gradient then
			if not AuthoredClassGradient then
				AuthoredClassGradient = Gradient.Color
			end
			Gradient.Color = (ItemCatalog.ClassGradients or {})[ClassName] or AuthoredClassGradient
		end
	end

	local Description = Hint:FindFirstChild("Description", true)
	if Description then
		Description.Text = Entry.Description or ""
	end

	Hovered = ItemName
	Hint.Visible = true
end

-- Records a cell so the hover check can find it.
--
-- NOT connected to MouseEnter/MouseLeave: the grid rebuilds on every inventory update, so the hovered
-- cell is destroyed and a fresh one appears under a stationary cursor. MouseEnter never fires for it,
-- because the mouse crossed no boundary - the hint would vanish and stay gone until the player moved.
--
-- Asking what is under the cursor each frame has no such gap.
-- Records a wallet bar cell, so hovering a material shows its name.
--
-- Separate list from the inventory cells: these are never rebuilt, but they ARE hidden and shown as
-- materials unlock, so the visibility check below matters more than it does for the grid.
function InventoryHintController.BindMaterial(Cell, ItemName)
	if typeof(Cell) ~= "Instance" then
		return
	end
	MaterialCells[Cell] = ItemName
end

-- Records a cell so the hover check can find it.
--
-- NOT connected to MouseEnter/MouseLeave: the grid rebuilds on every inventory update, so the hovered
-- cell is destroyed and a fresh one appears under a stationary cursor. MouseEnter never fires for it,
-- because the mouse crossed no boundary - the hint would vanish and stay gone until the player moved.
--
-- Asking what is under the cursor each frame has no such gap.
--
-- Not inventory-only: the merchant binds its cards through here too, so anything with a catalog entry
-- can have the same hover panel by calling Bind.
function InventoryHintController.Bind(Cell, ItemName)
	if typeof(Cell) ~= "Instance" then
		return
	end

	Cells[Cell] = ItemName

	Cell.AncestryChanged:Connect(function(_, Parent)
		if not Parent then
			Cells[Cell] = nil
		end
	end)
end


-- Records a cell whose text is given directly rather than looked up in the catalogue.
--
-- The BOOST STRIP uses this: a boost cell is a power, an effect or a family, none of which is an
-- inventory item, so there is no catalogue entry to read a name and description out of.
--
-- Same hover machinery as everything else - the panel, the per-frame cursor check, the hide delay -
-- so a boost hint looks and behaves exactly like an item's.
--
-- ClassText is optional and defaults to "Boost", which is what every caller meant while the boost strip
-- was the only one.
function InventoryHintController.BindText(Cell, TitleText, DescriptionText, ClassText)
	if typeof(Cell) ~= "Instance" then
		return
	end

	TextCells[Cell] = { Title = TitleText, Description = DescriptionText, Class = ClassText }

	Cell.AncestryChanged:Connect(function(_, Parent)
		if not Parent then
			TextCells[Cell] = nil
		end
	end)
end

-- WHAT A CURRENCY CELL SAYS, since currencies are not items and have no ItemCatalog entry - Bind would
-- miss the catalogue and hide the panel. Keyed by the Name a reward entry carries.
InventoryHintController.CurrencyText = {
	Cash = {
		Title = "Cash",
		Class = "Currency",
		Description = "Spent on plots, tool upgrades, workers and the central upgrades.",
	},
	-- v3.9.400: the daily and timed tracks pay Gems now, and an unlisted currency gets no panel at all.
	Gems = {
		Title = "Gems",
		Class = "Currency",
		Description = "Spent on pet eggs and enchantments.",
	},
}

-- Binds a { Type, Name, Amount } REWARD ENTRY - the shape the starter pack, the exclusive shop's loot
-- pack, the reward tracks and the chests all use - so no caller has to know that Currency is the one
-- kind with no catalogue entry.
--
-- Anything that is not a Currency goes through Bind, which means an item with no catalogue entry still
-- correctly shows nothing rather than an empty panel.
function InventoryHintController.BindReward(Cell, Reward)
	if typeof(Cell) ~= "Instance" or type(Reward) ~= "table" then
		return
	end

	if Reward.Type == "Currency" then
		local Text = InventoryHintController.CurrencyText[Reward.Name]
		if not Text then
			-- An unlisted currency is left unbound rather than shown with a blank description, which reads
			-- as a broken panel. Add it to CurrencyText above.
			return
		end

		InventoryHintController.BindText(Cell, Text.Title, Text.Description, Text.Class)
		return
	end

	-- AN ENCHANTMENT (v3.9.400 - day 2 pays Midas Touch). Not an item, so its words come from
	-- EnchantmentConfig. Required here rather than at the top, matching how rarely this path runs.
	if Reward.Type == "Enchant" then
		local Ok, EnchantmentConfig = pcall(function()
			return require(ReplicatedStorage.Shared.CONFIG.Content.EnchantmentConfig)
		end)
		local Entry = Ok and EnchantmentConfig.Get(Reward.Name)
		if Entry then
			InventoryHintController.BindText(Cell, Entry.DisplayName or Reward.Name, Entry.Description or "", "Enchantment")
		end
		return
	end

	InventoryHintController.Bind(Cell, Reward.Name)
end

function InventoryHintController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		local GameUI = PlayerGui:WaitForChild("GameUI", 15)
		if not GameUI then
			return
		end

		MaterialHint = GameUI:WaitForChild("MaterialHint", 10)
		if MaterialHint then
			MaterialHint.Visible = false
		end

		Hint = GameUI:WaitForChild("InventoryHint", 10)
		if not Hint then
			return
		end
		Hint.Visible = false

		-- A STILL CURSOR is re-checked ten times a second rather than every frame (v3.9.472): a list can
		-- scroll or a menu open under it, so it is not skipped outright, but nothing needs frame rate.
		local LastMouse = nil
		local SinceCheck = 0
		RunService.RenderStepped:Connect(function(DeltaTime)
			if not Hint then
				return
			end

			-- GetMouseLocation includes the top bar; AbsolutePosition on a ScreenGui with
			-- IgnoreGuiInset = false is measured from BELOW it. Measured live at 58 px, against cells
			-- 81 px tall - so the cursor read 71 percent of a cell out of place and the hint named the
			-- row above or below the one being pointed at.
			--
			-- Read fresh each frame rather than cached: the inset changes with the top bar.
			local Inset = GuiService:GetGuiInset()
			local Raw = UserInputService:GetMouseLocation()
			local Mouse = Vector2.new(Raw.X - Inset.X, Raw.Y - Inset.Y)

			SinceCheck += DeltaTime
			if Mouse == LastMouse and SinceCheck < 0.1 then
				return
			end
			LastMouse = Mouse
			SinceCheck = 0

			-- What the cursor is actually over, asked fresh every frame.
			local Under = nil
			for Cell, ItemName in pairs(Cells) do
				if not Cell.Parent then
					Cells[Cell] = nil
				elseif IsCursorOver(Cell, Mouse) then
					Under = ItemName
					break
				end
			end

			-- The boost strip, checked the same way and into the same slot: Show takes either an item
			-- name or a table of text, so a boost cell needs no second panel or second code path.
			--
			-- Only if nothing else was found, so an inventory cell overlapping the strip still wins.
			if not Under then
				for Cell, Text in pairs(TextCells) do
					if not Cell.Parent then
						TextCells[Cell] = nil
					elseif IsCursorOver(Cell, Mouse) then
						Under = Text
						break
					end
				end
			end

			-- No menu-specific check here.
			--
			-- This used to blank the hint whenever InventoryMenu was hidden, which was fine while the
			-- inventory was the only thing binding cells - and wrong the moment the merchant started,
			-- since its cards would be suppressed by a menu they have nothing to do with.
			--
			-- IsCursorOver already walks every ancestor and returns false if any of them is hidden, so a
			-- closed menu takes its own cells out on its own.

			-- The wallet bar, checked the same way.
			local UnderMaterial = nil
			for Cell, ItemName in pairs(MaterialCells) do
				if not Cell.Parent then
					MaterialCells[Cell] = nil
				elseif IsCursorOver(Cell, Mouse) then
					UnderMaterial = ItemName
					break
				end
			end

			if MaterialHint and UnderMaterial ~= HoveredMaterial then
				HoveredMaterial = UnderMaterial
				if UnderMaterial then
					local Entry = ItemCatalog.Items[UnderMaterial]
					local Label = MaterialHint:FindFirstChild("Title", true)
					if Label then
						Label.Text = (Entry and Entry.DisplayName) or UnderMaterial
					end
					MaterialHint.Visible = true
				else
					MaterialHint.Visible = false
				end
			end

			if MaterialHint and MaterialHint.Visible then
				local Viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize
					or Vector2.new(1920, 1080)
				local MX = Mouse.X + OffsetX
				local MY = Mouse.Y + OffsetY
				if MX + MaterialHint.AbsoluteSize.X > Viewport.X then
					MX = Mouse.X - MaterialHint.AbsoluteSize.X - OffsetX
				end
				if MY + MaterialHint.AbsoluteSize.Y > Viewport.Y then
					MY = Mouse.Y - MaterialHint.AbsoluteSize.Y - OffsetY
				end
				MaterialHint.Position = UDim2.fromOffset(MX, MY)
			end

			if Under ~= Hovered then
				if Under then
					Show(Under)
				else
					Hide()
				end
			end

			if not Hint.Visible then
				return
			end

			-- Flipped to the other side of the cursor near an edge, so the hint is never clipped off
			-- screen. Measured against the viewport rather than assumed.
			local Viewport = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize
				or Vector2.new(1920, 1080)

			local X = Mouse.X + OffsetX
			local Y = Mouse.Y + OffsetY

			if X + Hint.AbsoluteSize.X > Viewport.X then
				X = Mouse.X - Hint.AbsoluteSize.X - OffsetX
			end
			if Y + Hint.AbsoluteSize.Y > Viewport.Y then
				Y = Mouse.Y - Hint.AbsoluteSize.Y - OffsetY
			end

			Hint.Position = UDim2.fromOffset(X, Y)
		end)
	end)
end

return InventoryHintController
