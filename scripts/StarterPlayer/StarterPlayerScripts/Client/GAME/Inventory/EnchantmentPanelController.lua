-- EnchantmentPanelController.luau
-- The inventory's Enchantments section: equipped slots on the left, owned enchantments on the right.
-- Its own layout rather than the shared item grid, so InventoryController swaps this panel in when the
-- Enchantments rail button is chosen and hands it the menu.
--
-- STATE comes from player attributes the server mirrors (EnchantmentConfig.*Attribute): what is owned,
-- what is equipped in slot order, and how many slots are unlocked. Every change goes to the server
-- (EnchantmentService) and the panel redraws when the attributes move - nothing here is trusted.
--
--   Click an owned enchantment   equip it into the first free slot, or unequip it if equipped
--   Click a filled slot          unequip it
--   Click the next locked slot   buy it with Cash (Robux slot waits on its product)
--
-- UI CONTRACT (InventoryMenu.Inner.EnchantPanel):
--   SlotsPanel.SlotHold.Slot<N>        Empty, Icon, Locked.Price.{Currency,Amount}, ActualButton, UIScale
--   SlotsPanel.Hint                    fixed text ("Unlock slots to equip more enchantments"); hover
--                                      details use InventoryHintController's panel instead
--   OwnedScroll.Hold.EnchantTemplate   cloned per owned enchantment (same shape as the item cell)
--   Empty                              shown while nothing is owned
--
-- API:
--   EnchantmentPanelController.Init(Menu)
--   EnchantmentPanelController.Refresh()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local EnchantmentConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("EnchantmentConfig"))
-- For the Robux slot: prompting its product and reading its real price.
local PurchaseController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Commerce"):WaitForChild("PurchaseController"))
-- The same hover panel the inventory, merchant and boost strip use. Enchantments are not catalogue
-- items, so they go through BindText with their own name and description.
local InventoryHintController = require(script.Parent:WaitForChild("InventoryHintController"))

local EnchantmentPanelController = {}

local LocalPlayer = Players.LocalPlayer
local HoverScale = 1.06
local ButtonOptions = { IconRotation = false }

local CashIcon = "rbxassetid://94302028312083"
-- Robux is the text glyph (same one PurchaseController.FormatProductCost uses), not an image.
local RobuxGlyph = "\u{E002}"
local PURPLE = Color3.fromRGB(196, 92, 255)
local RED = Color3.fromRGB(255, 75, 78)

local Panel = nil
local Bound = false
local Remotes = nil
local InFlight = false

-- The slot's own gradient + stroke differ between locked and unlocked (authored on Slot2 in Studio).
-- Both looks are stored as attributes on SlotHold.SlotTemplate so a slot that unlocks changes to the
-- open look instead of keeping the dark one. Restyle by editing those attributes.
local Looks = nil

local function PlaySound(Name)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Found = Sfx and Sfx:FindFirstChild(Name, true)
	if not Found or not Found:IsA("Sound") then
		return
	end
	local Sound = Found:Clone()
	Sound.Parent = SoundService
	Sound:Play()
	Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
end

local function Toast(Text, Colour)
	pcall(function()
		ToastsService:SpawnNotification(Text, 2.5, Colour or RED, LocalPlayer)
	end)
end

-- ---------------------------------------------------------------------------------------------
-- State, read from the attributes the server mirrors
-- ---------------------------------------------------------------------------------------------

local function ReadList(Attribute)
	local List = {}
	local Raw = LocalPlayer:GetAttribute(Attribute)
	if type(Raw) == "string" then
		for Pair in Raw:gmatch("[^,]+") do
			-- The owned list is "Id:Count" pairs (stack-ready); the equipped list is bare ids.
			local Id = Pair:match("^([^:]+)")
			if Id and EnchantmentConfig.Get(Id) then
				table.insert(List, Id)
			end
		end
	end
	return List
end

local function GetState()
	-- Copies owned per enchantment, from the "Id:Count" owned attribute.
	local Counts = {}
	local Raw = LocalPlayer:GetAttribute(EnchantmentConfig.OwnedAttribute)
	if type(Raw) == "string" then
		for Pair in Raw:gmatch("[^,]+") do
			local Id, Count = Pair:match("^([^:]+):?(%d*)$")
			if Id then
				Counts[Id] = tonumber(Count) or 1
			end
		end
	end
	return {
		Owned = ReadList(EnchantmentConfig.OwnedAttribute),
		Counts = Counts,
		Equipped = ReadList(EnchantmentConfig.EquippedAttribute),
		Slots = math.max(1, tonumber(LocalPlayer:GetAttribute(EnchantmentConfig.SlotsAttribute)) or 1),
	}
end

-- One request at a time; the redraw comes from the attribute change, not from the reply.
local function Request(Name, Argument)
	if InFlight or not Remotes then
		return nil
	end
	InFlight = true
	local Ok, Result = pcall(function()
		return Remotes[Name]:InvokeServer(Argument)
	end)
	InFlight = false
	return Ok and type(Result) == "table" and Result or { Ok = false, Error = "Failed" }
end

local function ToggleEquip(Id)
	local Entry = EnchantmentConfig.Get(Id)
	local Result = Request("Equip", Id)
	if not Result then
		return
	end
	if Result.Ok then
		PlaySound(Result.Equipped and "Upgrade_1" or "MenuCancel")
		Toast((Result.Equipped and "Equipped " or "Unequipped ") .. (Entry and Entry.DisplayName or Id), PURPLE)
	elseif Result.Error == "NoSlot" then
		PlaySound("MenuCancel")
		Toast("All your slots are full - unequip one or unlock another slot")
	end
end

local function BuySlot(Index)
	local Result = Request("BuySlot", Index)
	if not Result then
		return
	end
	if Result.Ok then
		PlaySound("Upgrade_X")
		Toast("Slot unlocked!", PURPLE)
		return
	end
	PlaySound("MenuCancel")
	local Messages = {
		CannotAfford = "Not enough Cash",
		OutOfOrder = "Unlock the slot before this one first",
		NotForCash = "This slot is coming soon",
	}
	Toast(Messages[tostring(Result.Error)] or "Could not unlock that slot")
end

-- ---------------------------------------------------------------------------------------------
-- Drawing
-- ---------------------------------------------------------------------------------------------

local function ApplyLook(Frame, Unlocked)
	if not Looks then
		return
	end
	local Gradient = Frame:FindFirstChildOfClass("UIGradient")
	local Stroke = Frame:FindFirstChildOfClass("UIStroke")
	local G = Unlocked and Looks.UnlockedGradient or Looks.LockedGradient
	local S = Unlocked and Looks.UnlockedStroke or Looks.LockedStroke
	if Gradient and G then
		Gradient.Color = G
	end
	if Stroke and S then
		Stroke.Color = S
	end
end

local function RobuxPrice(Slot)
	local Costs = PurchaseController.ProductCosts
	return (Slot.ProductName and Costs and Costs[Slot.ProductName]) or Slot.Price or "??"
end

local function PriceText(Slot)
	if Slot.Unlock == "Robux" then
		return RobuxGlyph .. " " .. tostring(RobuxPrice(Slot))
	end
	return ValueFormatUtils.FormatCompactNumber(Slot.Cost or 0)
end

-- Binds the hover panel to a cell, only when its text actually changes - every BindText call adds a
-- listener, and slots are redrawn on every change.
local function BindHover(Cell, Title, Description)
	local Key = tostring(Title) .. "|" .. tostring(Description)
	if Cell:GetAttribute("HoverKey") == Key then
		return
	end
	Cell:SetAttribute("HoverKey", Key)
	InventoryHintController.BindText(Cell, Title, Description, "Enchantment")
end

local function RenderSlot(Frame, Index, State)
	local Slot = EnchantmentConfig.Slots[Index]
	if not Slot then
		Frame.Visible = false
		return
	end
	Frame.Visible = true

	local Unlocked = Index <= State.Slots
	local EquippedId = Unlocked and State.Equipped[Index] or nil
	local Entry = EquippedId and EnchantmentConfig.Get(EquippedId)
	ApplyLook(Frame, Unlocked)

	local Locked = Frame:FindFirstChild("Locked")
	local Empty = Frame:FindFirstChild("Empty")
	local Icon = Frame:FindFirstChild("Icon")

	if Locked then
		Locked.Visible = not Unlocked
		local Price = Locked:FindFirstChild("Price")
		if Price then
			-- Cash: icon on the left, amount beside it. Robux: no icon, glyph + amount centred.
			local IsRobux = Slot.Unlock == "Robux"
			local Amount = Price.Amount
			Price.Currency.Visible = not IsRobux
			Price.Currency.Image = CashIcon
			if IsRobux then
				Amount.AnchorPoint = Vector2.new(0.5, 0.5)
				Amount.Position = UDim2.fromScale(0.5, 0.5)
				Amount.Size = UDim2.fromScale(0.86, 0.72)
				Amount.TextXAlignment = Enum.TextXAlignment.Center
			else
				Amount.AnchorPoint = Vector2.new(0, 0.5)
				Amount.Position = UDim2.fromScale(0.36, 0.5)
				Amount.Size = UDim2.fromScale(0.58, 0.72)
				Amount.TextXAlignment = Enum.TextXAlignment.Left
			end
			Amount.Text = PriceText(Slot)
		end
	end
	if Empty then
		Empty.Visible = Unlocked and Entry == nil
	end
	if Icon then
		Icon.Visible = Entry ~= nil
		Icon.Image = Entry and Entry.Image or ""
	end
	Frame:SetAttribute("EquippedId", EquippedId)

	-- Hover: the enchantment in it, or what the slot needs.
	if Entry then
		BindHover(Frame, Entry.DisplayName, Entry.Description)
	elseif Unlocked then
		BindHover(Frame, "Empty Slot", "Click an enchantment on the right to put it here.")
	elseif Slot.Unlock == "Robux" then
		BindHover(Frame, "Locked Slot", "Click to unlock for " .. RobuxGlyph .. " " .. tostring(RobuxPrice(Slot)) .. ".")
	else
		BindHover(Frame, "Locked Slot", "Click to unlock for $" .. ValueFormatUtils.FormatCompactNumber(Slot.Cost or 0) .. ".")
	end
end

-- One cell per owned enchantment, kept between redraws so the hover under the cursor survives.
local Cells = {}

local function BuildCell(Hold, Template, Entry)
	local Cell = Template:Clone()
	Cell.Name = Entry.Id
	Cell.Visible = true
	Cell.LayoutOrder = Entry.Order

	local Icon = Cell:FindFirstChild("Icon", true)
	if Icon then
		Icon.Image = Entry.Image or ""
	end
	local Label = Cell:FindFirstChild("Label", true)
	if Label then
		Label.Text = Entry.DisplayName
	end

	local Actual = Cell:FindFirstChild("ActualButton")
	if Actual then
		MenuController.Buttonize(Actual, Cell:FindFirstChildOfClass("UIScale") or Cell, HoverScale, ButtonOptions)
		Actual.Activated:Connect(function()
			ToggleEquip(Entry.Id)
		end)
	end
	BindHover(Cell, Entry.DisplayName, Entry.Description)

	Cell.Parent = Hold
	return Cell
end

function EnchantmentPanelController.Refresh()
	if not Panel then
		return
	end
	local State = GetState()

	local SlotHold = Panel.SlotsPanel.SlotHold
	for _, Child in ipairs(SlotHold:GetChildren()) do
		local Index = tonumber(Child.Name:match("^Slot(%d+)$"))
		if Index then
			RenderSlot(Child, Index, State)
		end
	end

	local Hold = Panel.OwnedScroll.Hold
	local Template = Hold:FindFirstChild("EnchantTemplate")
	local OwnedSet = {}
	for _, Id in ipairs(State.Owned) do
		OwnedSet[Id] = true
	end

	for Id, Cell in pairs(Cells) do
		if not OwnedSet[Id] or not Cell.Parent then
			Cell:Destroy()
			Cells[Id] = nil
		end
	end

	for _, Id in ipairs(State.Owned) do
		local Entry = EnchantmentConfig.Get(Id)
		if Entry and Template and not Cells[Id] then
			Cells[Id] = BuildCell(Hold, Template, Entry)
		end
		-- EQUIPPED ones get the selection brackets (EnchantTemplate.SelectedIcon) around the cell. The
		-- corner count label is not used here.
		local Cell = Cells[Id]
		if Cell then
			local IsOn = table.find(State.Equipped, Id) ~= nil
			local Selected = Cell:FindFirstChild("SelectedIcon")
			if Selected then
				Selected.Visible = IsOn
			end
			local Count = Cell:FindFirstChild("Count", true)
			if Count then
				-- How many copies you own, shown only when it is more than one.
				local Copies = State.Counts[Id] or 1
				Count.Visible = Copies > 1
				Count.Text = "x" .. tostring(Copies)
			end
		end
	end

	local Empty = Panel:FindFirstChild("Empty")
	if Empty then
		Empty.Visible = #State.Owned == 0
		Empty.Text = "No enchantments yet - buy them at the Enchantments shop"
	end
end

local function BindSlots()
	local Hold = Panel.SlotsPanel.SlotHold
	for Index = 1, #EnchantmentConfig.Slots do
		local Frame = Hold:FindFirstChild("Slot" .. Index)
		local Actual = Frame and Frame:FindFirstChild("ActualButton")
		if Actual then
			MenuController.Buttonize(Actual, Frame:FindFirstChildOfClass("UIScale") or Frame, HoverScale, ButtonOptions)
			Actual.Activated:Connect(function()
				local State = GetState()
				if Index > State.Slots then
					local Slot = EnchantmentConfig.Slots[Index]
					if Slot and Slot.Unlock == "Robux" then
						-- In order, like the Cash slots: the slots before it come first.
						if Index ~= State.Slots + 1 then
							PlaySound("MenuCancel")
							Toast("Unlock the slot before this one first")
						elseif Slot.ProductName then
							PurchaseController.PromptProduct(Slot.ProductName)
						end
						return
					end
					BuySlot(Index)
					return
				end
				local EquippedId = State.Equipped[Index]
				if EquippedId then
					ToggleEquip(EquippedId)
				else
					Toast("Click an enchantment on the right to equip it", PURPLE)
				end
			end)
		end
	end
end

-- The magic circle behind the slots (SlotsPanel.SpinClip.SpinBackground) turns slowly.
-- Only Rotation is written, so its authored size, position and tint are untouched.
-- Speed in degrees per second comes from a SpinSpeed attribute on the image (default 10); negative spins
-- the other way. Only runs while the panel is on screen.
local DefaultSpinSpeed = 10

local function StartSpin()
	local Clip = Panel.SlotsPanel:FindFirstChild("SpinClip")
	local Image = Clip and Clip:FindFirstChild("SpinBackground")
	if not Image then
		return
	end
	if Image:GetAttribute("SpinSpeed") == nil then
		Image:SetAttribute("SpinSpeed", DefaultSpinSpeed)
	end

	local Menu = Panel.Parent and Panel.Parent.Parent
	RunService.RenderStepped:Connect(function(DeltaTime)
		-- The panel stays Visible while the whole menu is shut, so both are checked.
		if not Panel.Visible or not (Menu and Menu.Visible) or not Image.Parent then
			return
		end
		local Speed = Image:GetAttribute("SpinSpeed") or DefaultSpinSpeed
		Image.Rotation = (Image.Rotation + Speed * DeltaTime) % 360
	end)
end

function EnchantmentPanelController.Init(Menu)
	Panel = Menu and Menu.Inner:FindFirstChild("EnchantPanel")
	if not Panel or Bound then
		return
	end
	Bound = true

	local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Enchantments")
	Remotes = {
		Equip = Folder:WaitForChild("Equip"),
		BuySlot = Folder:WaitForChild("BuySlot"),
	}

	local Template = Panel.SlotsPanel.SlotHold:FindFirstChild("SlotTemplate")
	if Template then
		Template.Visible = false
		Looks = {
			LockedGradient = Template:GetAttribute("LockedGradient"),
			LockedStroke = Template:GetAttribute("LockedStroke"),
			UnlockedGradient = Template:GetAttribute("UnlockedGradient"),
			UnlockedStroke = Template:GetAttribute("UnlockedStroke"),
		}
	end
	local Cell = Panel.OwnedScroll.Hold:FindFirstChild("EnchantTemplate")
	if Cell then
		Cell.Visible = false
	end

	BindSlots()
	StartSpin()

	-- The Robux slot's real price loads in the background; redraw once it has.
	task.spawn(function()
		for _, Slot in ipairs(EnchantmentConfig.Slots) do
			if Slot.ProductName then
				pcall(function()
					return PurchaseController.FormatProductCost(Slot.ProductName)
				end)
			end
		end
		EnchantmentPanelController.Refresh()
	end)

	-- Redraw whenever the server changes what is owned, equipped or unlocked.
	for _, Attribute in ipairs({
		EnchantmentConfig.OwnedAttribute,
		EnchantmentConfig.EquippedAttribute,
		EnchantmentConfig.SlotsAttribute,
	}) do
		LocalPlayer:GetAttributeChangedSignal(Attribute):Connect(EnchantmentPanelController.Refresh)
	end

	EnchantmentPanelController.Refresh()
end

return EnchantmentPanelController
