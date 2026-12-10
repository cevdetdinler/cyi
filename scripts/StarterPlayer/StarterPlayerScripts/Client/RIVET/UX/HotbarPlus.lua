-- HotbarPlus.lua
-- Token-based client controller for RIVET's custom Tool hotbar and backpack UI.
--
-- API:
--   local HotbarPlus = require(Client.RIVET.UX.HotbarPlus)
--   HotbarPlus.Start(Config?)
--   HotbarPlus.Refresh()
--   HotbarPlus.TryActivate(SlotIndex)
--   HotbarPlus.SetBackpackOpen(IsOpen)
--   HotbarPlus.ToggleBackpack()
--
-- Config:
--   GuiName = "HotbarPlus"
--   MaxSlots = 9
--   LockedHotbarSlots = 2
--   BackpackIcon = "rbxassetid://107554459942116"
--   DeleteToolItemName = ""
--   SelectedTabScale = 1.08
--   ToggleBackpackKeyCode = Enum.KeyCode.Backquote
--   ToggleBackpackKeyCodes = { Enum.KeyCode.Backquote }
--   HotbarKeyCodes = { Enum.KeyCode.One, ... }
--
-- Notes:
--   This is the RIVET version of the old TJimBar token hotbar.
--   Generic inventory tools use G:<ItemName> tokens, meta tools use M:<MetaId>
--   tokens, and those tokens let duplicate Tool.Name values stay distinct.
--   Hotbar tab feedback uses MenuController.Buttonize so it matches RIVET menu UI.
--   Expects PlayerGui.HotbarPlus with Bottom.Example and
--   Backpack.ScrollingFrame.Hold.Example templates.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Communication = ReplicatedStorage:WaitForChild("Communication")

local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local InputService = require(script.Parent.Parent:WaitForChild("Input"):WaitForChild("InputService"))
local InventoryClient = require(script.Parent.Parent:WaitForChild("Inventory"):WaitForChild("InventoryClient"))
local MenuController = require(script.Parent:WaitForChild("MenuController"))

local HotbarPlus = {}

local DefaultConfig = {
	GuiName = "HotbarPlus",
	MaxSlots = 9,
	LockedHotbarSlots = 2,
	BackpackIcon = "rbxassetid://107554459942116",
	DeleteToolItemName = "",
	SelectedTabScale = 1.08,
	HotbarKeyCodes = {
		Enum.KeyCode.One,
		Enum.KeyCode.Two,
		Enum.KeyCode.Three,
		Enum.KeyCode.Four,
		Enum.KeyCode.Five,
		Enum.KeyCode.Six,
		Enum.KeyCode.Seven,
		Enum.KeyCode.Eight,
		Enum.KeyCode.Nine,
	},
	ToggleBackpackKeyCode = Enum.KeyCode.Backquote,
	ToggleBackpackKeyCodes = {
		Enum.KeyCode.Backquote,
	},
}

local UiBackpackToken = "Backpack"
local TokenGenericPrefix = "G:"
local TokenMetaPrefix = "M:"

local Started = false
local ActiveConfig = nil
local UiRoot = nil
local Bottom = nil
local BackpackUi = nil
local BackpackHold = nil
local Backpack = nil
local Dragging = nil
local HotbarSlots = { UiBackpackToken }
local ExcludedFromHotbar = {}
local ToolConnections = {}
local TabConnections = {}
local Connections = {}
local CharacterConnections = {}
-- WEAK KEYS (1.13.41). Keyed by the Backpack, which Roblox destroys and recreates on every respawn, so
-- held strongly this pinned one dead Backpack - and its tools - per death for the whole session. See
-- the longer note in MenuController, which had the same fault on a larger scale.
local WiredBackpacks = setmetatable({}, { __mode = "k" })
local LastBackpackToggleClock = 0
local LastUiActivationIndex = nil
local LastUiActivationClock = 0

local SyncMain = nil
local TryActivate = nil

local function CopyArray(Values)
	local Copy = {}
	for Index, Value in ipairs(Values or {}) do
		Copy[Index] = Value
	end
	return Copy
end

local function MergeConfig(Config)
	local MergedConfig = {}

	for Key, Value in pairs(DefaultConfig) do
		if type(Value) == "table" then
			MergedConfig[Key] = CopyArray(Value)
		else
			MergedConfig[Key] = Value
		end
	end

	if type(Config) == "table" then
		for Key, Value in pairs(Config) do
			if type(Value) == "table" then
				MergedConfig[Key] = CopyArray(Value)
			else
				MergedConfig[Key] = Value
			end
		end
	end

	MergedConfig.MaxSlots = math.max(1, math.floor(tonumber(MergedConfig.MaxSlots) or DefaultConfig.MaxSlots))
	MergedConfig.LockedHotbarSlots = math.max(0, math.floor(tonumber(MergedConfig.LockedHotbarSlots) or DefaultConfig.LockedHotbarSlots))
	MergedConfig.SelectedTabScale = math.max(1, tonumber(MergedConfig.SelectedTabScale) or DefaultConfig.SelectedTabScale)
	return MergedConfig
end

local function TrackConnection(Connection)
	table.insert(Connections, Connection)
	return Connection
end

local function TrackCharacterConnection(Connection)
	table.insert(CharacterConnections, Connection)
	return Connection
end

local function DisconnectList(ConnectionList)
	if not ConnectionList then
		return
	end

	for _, Connection in ipairs(ConnectionList) do
		pcall(function()
			Connection:Disconnect()
		end)
	end
	table.clear(ConnectionList)
end

local function DisconnectCharacterConnections()
	DisconnectList(CharacterConnections)
end

local function ToggleBackpack()
	if not BackpackUi then
		return
	end

	BackpackUi.Visible = not BackpackUi.Visible
end

local function ToggleBackpackOnce()
	local Now = os.clock()
	if Now - LastBackpackToggleClock < 0.08 then
		return
	end

	LastBackpackToggleClock = Now
	ToggleBackpack()
end

local function AddUniqueKeyCode(KeyCodes, SeenKeyCodes, KeyCode)
	if typeof(KeyCode) ~= "EnumItem" then
		return
	end

	local KeyCodeName = tostring(KeyCode)
	if SeenKeyCodes[KeyCodeName] then
		return
	end

	SeenKeyCodes[KeyCodeName] = true
	table.insert(KeyCodes, KeyCode)
end

local function GetToggleBackpackKeyCodes()
	local KeyCodes = {}
	local SeenKeyCodes = {}

	if type(ActiveConfig.ToggleBackpackKeyCodes) == "table" then
		for _, KeyCode in ipairs(ActiveConfig.ToggleBackpackKeyCodes) do
			AddUniqueKeyCode(KeyCodes, SeenKeyCodes, KeyCode)
		end
	end

	AddUniqueKeyCode(KeyCodes, SeenKeyCodes, ActiveConfig.ToggleBackpackKeyCode)
	AddUniqueKeyCode(KeyCodes, SeenKeyCodes, Enum.KeyCode.Backquote)
	return KeyCodes
end

local function IsToggleBackpackKeyCode(KeyCode)
	for _, ToggleKeyCode in ipairs(GetToggleBackpackKeyCodes()) do
		if KeyCode == ToggleKeyCode then
			return true
		end
	end

	return false
end

local function ActivateSlotFromUi(Index)
	local Now = os.clock()
	if LastUiActivationIndex == Index and Now - LastUiActivationClock < 0.08 then
		return
	end

	LastUiActivationIndex = Index
	LastUiActivationClock = Now
	TryActivate(Index)
end

local function GetHotbarSlotIndexForKeyCode(KeyCode)
	if not ActiveConfig or type(ActiveConfig.HotbarKeyCodes) ~= "table" then
		return nil
	end

	for Index, HotbarKeyCode in ipairs(ActiveConfig.HotbarKeyCodes) do
		if KeyCode == HotbarKeyCode then
			return Index
		end
	end

	return nil
end

local function SetDebugState(Action, Detail)
	LocalPlayer:SetAttribute("HotbarPlusLastAction", tostring(Action or ""))
	LocalPlayer:SetAttribute("HotbarPlusLastDetail", tostring(Detail or ""))
	LocalPlayer:SetAttribute("HotbarPlusLastActionAt", os.clock())
end

local function GetParentDebugName(InstanceObject)
	local Parent = InstanceObject and InstanceObject.Parent
	if not Parent then
		return "nil"
	end

	local Ok, FullName = pcall(function()
		return Parent:GetFullName()
	end)
	if Ok and type(FullName) == "string" then
		return FullName
	end

	return Parent.Name
end

local function TokenGeneric(ItemName)
	return TokenGenericPrefix .. tostring(ItemName)
end

local function TokenMeta(MetaId)
	return TokenMetaPrefix .. tostring(MetaId)
end

local function GetDeleteToolToken()
	local DeleteToolItemName = ActiveConfig and ActiveConfig.DeleteToolItemName
	if type(DeleteToolItemName) ~= "string" or DeleteToolItemName == "" then
		return nil
	end

	return TokenGeneric(DeleteToolItemName)
end

local function IsUiLabel(Token)
	return Token == UiBackpackToken
end

local function ParseToken(Token)
	if IsUiLabel(Token) then
		return "UI", Token
	end
	if type(Token) ~= "string" then
		return nil, nil
	end

	local Prefix = string.sub(Token, 1, 2)
	if Prefix == TokenGenericPrefix then
		return "Generic", string.sub(Token, 3)
	end
	if Prefix == TokenMetaPrefix then
		return "Meta", string.sub(Token, 3)
	end

	return nil, nil
end

local function IsPermanentTool(Tool)
	return Tool and Tool:GetAttribute("IsPlotTreeDeleteTool") == true
end

local function GetInventory()
	local Inventory = InventoryClient.GetInventory()
	Inventory.Generic = type(Inventory.Generic) == "table" and Inventory.Generic or {}
	Inventory.Metas = type(Inventory.Metas) == "table" and Inventory.Metas or {}
	return Inventory
end

local function GetBackpack()
	local CurrentBackpack = LocalPlayer:FindFirstChildOfClass("Backpack") or LocalPlayer:FindFirstChild("Backpack")
	if CurrentBackpack then
		Backpack = CurrentBackpack
	end

	return Backpack
end

local function ToolMatchesGenericKey(Tool, Key)
	if not Tool then
		return false
	end

	return Tool:GetAttribute("InvKey") == TokenGeneric(Key)
		or Tool:GetAttribute("ItemName") == Key
		or Tool.Name == Key
end

local function ToolCanActivateToken(Tool, Kind, Key, Inventory)
	if not Tool then
		return false
	end
	if IsPermanentTool(Tool) then
		return true
	end

	if Kind == "Generic" then
		if Inventory.Generic[Key] and Inventory.Generic[Key] > 0 then
			return true
		end

		-- The inventory cache can lag behind server-created Tools for a frame.
		-- If a real Tool exists and maps to a catalog item, let Roblox equip it.
		return ToolMatchesGenericKey(Tool, Key) and ItemCatalog.Items[Key] ~= nil
	end

	if Kind == "Meta" then
		if Inventory.Metas[Key] then
			return true
		end

		return tostring(Tool:GetAttribute("MetaId")) == tostring(Key)
	end

	return false
end

local function DesiredInventoryTokenMap()
	local TokenMap = {}
	local DeleteToolToken = GetDeleteToolToken()
	if DeleteToolToken then
		TokenMap[DeleteToolToken] = true
	end

	local Inventory = GetInventory()
	for ItemName, Count in pairs(Inventory.Generic) do
		if type(ItemName) == "string" and type(Count) == "number" and Count > 0 then
			TokenMap[TokenGeneric(ItemName)] = true
		end
	end

	for MetaId, Payload in pairs(Inventory.Metas) do
		if Payload then
			TokenMap[TokenMeta(MetaId)] = true
		end
	end

	return TokenMap
end

local function TokenForTool(Tool)
	local InventoryKey = Tool:GetAttribute("InvKey")
	if type(InventoryKey) == "string" and InventoryKey ~= "" then
		return InventoryKey
	end

	local MetaId = Tool:GetAttribute("MetaId")
	if MetaId ~= nil then
		return TokenMeta(MetaId)
	end

	return TokenGeneric(Tool.Name)
end

local function FindFirstTokenByName(Name)
	local function Scan(Container)
		if not Container then
			return nil
		end

		for _, Child in ipairs(Container:GetChildren()) do
			if Child:IsA("Tool") and Child.Name == Name then
				return TokenForTool(Child)
			end
		end

		return nil
	end

	return Scan(GetBackpack()) or (LocalPlayer.Character and Scan(LocalPlayer.Character)) or nil
end

local function ResolveLockedToken(Label)
	return FindFirstTokenByName(Label) or Label
end

local function FindToolInstance(Token, Kind, Key)
	local function FindIn(Container)
		if not Container then
			return nil
		end

		for _, Child in ipairs(Container:GetChildren()) do
			if not Child:IsA("Tool") then
				continue
			end

			local InventoryKey = Child:GetAttribute("InvKey")
			if type(InventoryKey) == "string" and InventoryKey == Token then
				return Child
			end
			if Kind == "Meta" then
				if tostring(Child:GetAttribute("MetaId")) == tostring(Key) then
					return Child
				end
			elseif ToolMatchesGenericKey(Child, Key) and not Child:GetAttribute("MetaId") then
				return Child
			end
		end

		return nil
	end

	return FindIn(GetBackpack()) or (LocalPlayer.Character and FindIn(LocalPlayer.Character)) or nil
end

local function ToolFromToken(Token)
	local Kind, Key = ParseToken(Token)
	if not Kind or Kind == "UI" then
		return nil
	end

	local Tool = FindToolInstance(Token, Kind, Key)
	if not Tool then
		return nil
	end

	local Inventory = GetInventory()
	if not ToolCanActivateToken(Tool, Kind, Key, Inventory) then
		return nil
	end

	return Tool
end

local function AllToolTokenMap()
	local TokenMap = {}
	local Inventory = GetInventory()

	local function Add(Container)
		if not Container then
			return
		end

		for _, Child in ipairs(Container:GetChildren()) do
			if not Child:IsA("Tool") then
				continue
			end

			local Token = TokenForTool(Child)
			local Kind, Key = ParseToken(Token)
			if not Kind or Kind == "UI" then
				continue
			end

			if not ToolCanActivateToken(Child, Kind, Key, Inventory) then
				continue
			end

			TokenMap[Token] = Child
		end
	end

	Add(GetBackpack())
	Add(LocalPlayer.Character)
	return TokenMap
end

local function GetCharacter()
	local Character = LocalPlayer.Character
	if Character and Character.Parent then
		return Character
	end

	return nil
end

local function GetHumanoid()
	local Character = GetCharacter()
	local Humanoid = Character and Character:FindFirstChildOfClass("Humanoid")
	if Humanoid and Humanoid.Health > 0 then
		return Humanoid
	end

	return nil
end

local function IsToolEquipped(Tool)
	local Character = GetCharacter()
	return Tool ~= nil and Character ~= nil and Tool.Parent == Character
end

local function DisplayInfoForToken(Token)
	if IsUiLabel(Token) then
		return {
			Title = Token,
			Icon = ActiveConfig.BackpackIcon,
			Count = nil,
			Equipped = false,
		}
	end

	local Tool = ToolFromToken(Token)
	local Kind, Key = ParseToken(Token)
	local Inventory = GetInventory()
	local ItemName = Key
	local Info = ItemName and ItemCatalog.Items[ItemName]

	if not Tool then
		if Kind == "Generic" and (Token == GetDeleteToolToken() or (Inventory.Generic[Key] and Inventory.Generic[Key] > 0)) then
			return {
				Title = ItemName,
				Icon = Info and Info.Icon or nil,
				Count = Token == GetDeleteToolToken() and nil or Inventory.Generic[Key],
				Equipped = false,
				Info = Info,
			}
		end
		if Kind == "Meta" and Inventory.Metas[Key] then
			ItemName = Inventory.Metas[Key][1]
			Info = ItemName and ItemCatalog.Items[ItemName]
			return {
				Title = ItemName,
				Icon = Info and Info.Icon or nil,
				Count = 1,
				Equipped = false,
				Info = Info,
				MetaData = Inventory.Metas[Key][2],
			}
		end

		return {
			Title = "Missing",
			Icon = nil,
			Count = nil,
			Equipped = false,
		}
	end

	local DisplayName = Tool.Name
	local Icon = Tool.TextureId ~= "" and Tool.TextureId or nil
	Info = ItemCatalog.Items[Tool.Name] or Info
	if not Icon and Info and Info.Icon then
		Icon = Info.Icon
	end

	local Count = nil
	if Kind == "Generic" then
		Count = Inventory.Generic[Key] or tonumber(Tool:GetAttribute("Count")) or 1
	else
		Count = 1
	end
	if IsPermanentTool(Tool) or (Info and Info.ShowCount == false) then
		Count = nil
	end

	local MetaData = nil
	if Kind == "Meta" then
		MetaData = InventoryClient.ReadMeta(Tool:GetAttribute("MetaId"))
		local MetaJson = Tool:GetAttribute("MetaJSON")
		if type(MetaJson) == "string" and #MetaJson > 0 then
			local Mutations = string.match(MetaJson, '"Mutations"%s*:%s*%[(.-)%]')
			if Mutations and #Mutations > 0 then
				DisplayName = DisplayName .. " [Meta]"
			end
		else
			DisplayName = DisplayName .. " [Meta]"
		end
	end

	return {
		Title = DisplayName,
		Icon = Icon,
		Count = Count,
		Equipped = IsToolEquipped(Tool),
		Info = Info,
		MetaData = MetaData,
	}
end

local function DisableCoreBackpack()
	task.spawn(function()
		for _ = 1, 50 do
			local Ok = pcall(function()
				StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
			end)
			if Ok then
				break
			end
			task.wait(0.1)
		end
	end)
end

local function ResolveUi()
	PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	UiRoot = PlayerGui:WaitForChild(ActiveConfig.GuiName, 10)
	if not UiRoot then
		return false
	end

	if UiRoot:IsA("ScreenGui") then
		UiRoot.ResetOnSpawn = false
	end

	Bottom = UiRoot:WaitForChild("Bottom", 10)
	BackpackUi = UiRoot:WaitForChild("Backpack", 10)
	local ScrollingFrame = BackpackUi and BackpackUi:WaitForChild("ScrollingFrame", 10)
	BackpackHold = ScrollingFrame and ScrollingFrame:WaitForChild("Hold", 10)

	local BottomTemplate = Bottom and Bottom:FindFirstChild("Example")
	local BackpackTemplate = BackpackHold and BackpackHold:FindFirstChild("Example")
	if BottomTemplate then
		BottomTemplate.Visible = false
	end
	if BackpackTemplate then
		BackpackTemplate.Visible = false
	end

	return Bottom ~= nil and BackpackUi ~= nil and BackpackHold ~= nil
end

local function DisconnectTool(Tool)
	DisconnectList(ToolConnections[Tool])
	ToolConnections[Tool] = nil
end

local function TrackTool(Tool)
	if ToolConnections[Tool] then
		return
	end

	ToolConnections[Tool] = {}
	table.insert(ToolConnections[Tool], Tool:GetAttributeChangedSignal("Count"):Connect(function()
		task.defer(SyncMain)
	end))
	table.insert(ToolConnections[Tool], Tool:GetPropertyChangedSignal("Parent"):Connect(function()
		task.defer(SyncMain)
	end))
	if Tool.Destroying then
		table.insert(ToolConnections[Tool], Tool.Destroying:Connect(function()
			task.defer(SyncMain)
		end))
	end
	table.insert(ToolConnections[Tool], Tool.AncestryChanged:Connect(function()
		if not Tool:IsDescendantOf(game) then
			DisconnectTool(Tool)
			task.defer(SyncMain)
		end
	end))
end

local function UntrackMissingTools()
	for Tool in pairs(ToolConnections) do
		if not Tool:IsDescendantOf(game) then
			DisconnectTool(Tool)
		end
	end
end

local function GetChildrenAabb(Container)
	local MinX = nil
	local MinY = nil
	local MaxX = nil
	local MaxY = nil

	for _, Child in ipairs(Container:GetChildren()) do
		if Child:IsA("GuiObject") and Child.Visible and Child.Name ~= "Example" then
			local Position = Child.AbsolutePosition
			local Size = Child.AbsoluteSize
			local X1 = Position.X
			local Y1 = Position.Y
			local X2 = Position.X + Size.X
			local Y2 = Position.Y + Size.Y
			MinX = MinX and math.min(MinX, X1) or X1
			MinY = MinY and math.min(MinY, Y1) or Y1
			MaxX = MaxX and math.max(MaxX, X2) or X2
			MaxY = MaxY and math.max(MaxY, Y2) or Y2
		end
	end

	if not MinX then
		return nil, nil
	end
	return Vector2.new(MinX, MinY), Vector2.new(MaxX - MinX, MaxY - MinY)
end

local function GetContentAabb(GuiObject)
	local Position, Size = GetChildrenAabb(GuiObject)
	if Position then
		return Position, Size
	end

	return GuiObject.AbsolutePosition, GuiObject.AbsoluteSize
end

local function CheckOverlap(FirstGui, SecondGui)
	local Position1, Size1 = GetContentAabb(FirstGui)
	local Position2, Size2 = GetContentAabb(SecondGui)
	local A1 = Position1.X
	local B1 = Position1.Y
	local C1 = Position1.X + Size1.X
	local D1 = Position1.Y + Size1.Y
	local A2 = Position2.X
	local B2 = Position2.Y
	local C2 = Position2.X + Size2.X
	local D2 = Position2.Y + Size2.Y
	return A1 < C2 and C1 > A2 and B1 < D2 and D1 > B2
end

local function GetDragCenter()
	local Position = InputService.Position or UserInputService:GetMouseLocation()
	return Vector2.new(Position.X, Position.Y)
end

local function CleanTab(Tab)
	if not Tab then
		return
	end

	if TabConnections[Tab] then
		DisconnectList(TabConnections[Tab])
		TabConnections[Tab] = nil
	end
end

local function OnTabDestroyed(Tab)
	CleanTab(Tab)
end

local function GetOrCreateTabScale(Tab)
	local ScaleObject = Tab:FindFirstChild("HotbarPlusButtonScale")
	if ScaleObject and ScaleObject:IsA("UIScale") then
		return ScaleObject
	end

	ScaleObject = Tab:FindFirstChildOfClass("UIScale")
	if ScaleObject then
		return ScaleObject
	end

	ScaleObject = Instance.new("UIScale")
	ScaleObject.Name = "HotbarPlusButtonScale"
	ScaleObject.Parent = Tab
	return ScaleObject
end

local function ScaleSize(Size, Factor)
	return UDim2.new(
		Size.X.Scale * Factor,
		math.round(Size.X.Offset * Factor),
		Size.Y.Scale * Factor,
		math.round(Size.Y.Offset * Factor)
	)
end

local function GetTabBaseSize(Tab)
	local XScale = Tab:GetAttribute("HotbarPlusBaseSizeXScale")
	local XOffset = Tab:GetAttribute("HotbarPlusBaseSizeXOffset")
	local YScale = Tab:GetAttribute("HotbarPlusBaseSizeYScale")
	local YOffset = Tab:GetAttribute("HotbarPlusBaseSizeYOffset")
	if type(XScale) == "number"
		and type(XOffset) == "number"
		and type(YScale) == "number"
		and type(YOffset) == "number"
	then
		return UDim2.new(XScale, XOffset, YScale, YOffset)
	end

	local BaseSize = Tab.Size
	Tab:SetAttribute("HotbarPlusBaseSizeXScale", BaseSize.X.Scale)
	Tab:SetAttribute("HotbarPlusBaseSizeXOffset", BaseSize.X.Offset)
	Tab:SetAttribute("HotbarPlusBaseSizeYScale", BaseSize.Y.Scale)
	Tab:SetAttribute("HotbarPlusBaseSizeYOffset", BaseSize.Y.Offset)
	return BaseSize
end

local function SetTabSelected(Tab, IsSelected)
	local BaseSize = GetTabBaseSize(Tab)
	local Scale = IsSelected and ActiveConfig.SelectedTabScale or 1
	local BaseZIndex = Tab:GetAttribute("HotbarPlusBaseZIndex")
	if type(BaseZIndex) ~= "number" then
		BaseZIndex = Tab.ZIndex
		Tab:SetAttribute("HotbarPlusBaseZIndex", BaseZIndex)
	end

	Tab.Size = ScaleSize(BaseSize, Scale)
	Tab.ZIndex = IsSelected and BaseZIndex + 1 or BaseZIndex
end

local function ButtonizeTab(Tab, ClickButton)
	if Tab:GetAttribute("HotbarPlusButtonized") == true then
		return
	end

	Tab:SetAttribute("HotbarPlusButtonized", true)
	MenuController.Buttonize(ClickButton, GetOrCreateTabScale(Tab), 1.08)
end

local function EnsureConnections(Tab, Token)
	if TabConnections[Tab] then
		return
	end

	TabConnections[Tab] = {}
	local ClickButton = Tab:FindFirstChild("ActualButton")
	local HasClickButton = ClickButton and ClickButton:IsA("GuiButton")
	if HasClickButton then
		ButtonizeTab(Tab, ClickButton)

		local function ActivateFromTabButton()
			if Tab.Parent ~= Bottom then
				return
			end

			local Index = Tab.LayoutOrder
			if Index and Index >= 1 and Index <= ActiveConfig.MaxSlots then
				ActivateSlotFromUi(Index)
			end
		end

		table.insert(TabConnections[Tab], ClickButton.MouseButton1Click:Connect(ActivateFromTabButton))
		table.insert(TabConnections[Tab], ClickButton.Activated:Connect(ActivateFromTabButton))

		table.insert(TabConnections[Tab], ClickButton.MouseButton1Down:Connect(function()
			if not BackpackUi.Visible then
				return
			end

			if Tab.Parent == Bottom then
				local Index = Tab.LayoutOrder
				if Index and Index <= ActiveConfig.LockedHotbarSlots then
					return
				end
			end
			if IsUiLabel(Token) then
				return
			end

			local NewTab = Tab:Clone()
			NewTab.Parent = UiRoot
			NewTab.Size = UDim2.fromOffset(Tab.AbsoluteSize.X, Tab.AbsoluteSize.Y)
			local HoverStatus = UiRoot:FindFirstChild("Hoverstatus")
			if HoverStatus then
				local HoverClone = HoverStatus:Clone()
				HoverClone.Visible = true
				HoverClone.Parent = NewTab
			end
			Dragging = NewTab
		end))
	end

	Tab.Active = true
	if not HasClickButton then
		table.insert(TabConnections[Tab], Tab.InputBegan:Connect(function(InputObject)
			if InputObject.UserInputType ~= Enum.UserInputType.MouseButton1
				and InputObject.UserInputType ~= Enum.UserInputType.Touch
			then
				return
			end
			if Tab.Parent ~= Bottom then
				return
			end

			local Index = Tab.LayoutOrder
			if Index and Index >= 1 and Index <= ActiveConfig.MaxSlots then
				ActivateSlotFromUi(Index)
			end
		end))
	end

	table.insert(TabConnections[Tab], Tab.AncestryChanged:Connect(function()
		if not Tab:IsDescendantOf(UiRoot) then
			OnTabDestroyed(Tab)
		end
	end))
end

local function EnsureTab(Token, Parent)
	local ExistingTab = Parent:FindFirstChild(Token)
	if ExistingTab and ExistingTab:IsA("Frame") then
		EnsureConnections(ExistingTab, Token)
		return ExistingTab
	end

	local Template = Parent:FindFirstChild("Example")
		or (Parent == Bottom and Bottom:FindFirstChild("Example"))
		or (Parent == BackpackHold and BackpackHold:FindFirstChild("Example"))
	if not Template then
		return nil
	end

	local Tab = Template:Clone()
	Tab.Name = Token
	Tab.Visible = true
	Tab.Parent = Parent
	EnsureConnections(Tab, Token)
	return Tab
end

local function UpdateTabVisual(Tab, Token)
	if not Tab or not Tab:IsA("Frame") then
		return
	end

	Tab.Name = Token
	local Title = Tab:FindFirstChild("Title")
	local Icon = Tab:FindFirstChild("Icon")
	local Count = Tab:FindFirstChild("Count")
	local Info = DisplayInfoForToken(Token)
	if Info.Title == "Missing" then
		SetTabSelected(Tab, false)
		Tab.Visible = false
		return
	end

	Tab.Visible = true
	SetTabSelected(Tab, Info.Equipped == true and Tab.Parent == Bottom)

	if Icon and Icon:IsA("ImageLabel") then
		if Info.Icon then
			Icon.Image = Info.Icon
			Icon.Visible = true
			Icon.Size = Info.Equipped and UDim2.fromScale(1.1, 1.1) or UDim2.fromScale(0.95, 0.95)
			if Title and Title:IsA("TextLabel") then
				Title.Visible = false
			end
		else
			Icon.Visible = false
			if Title and Title:IsA("TextLabel") then
				Title.Visible = true
				Title.Text = Info.Title
			end
		end
	elseif Title and Title:IsA("TextLabel") then
		Title.Text = Info.Title
		Title.Visible = true
	end

	if IsUiLabel(Token) then
		if Count and Count:IsA("TextLabel") then
			Count.Visible = false
		end
		return
	end

	if Count and Count:IsA("TextLabel") then
		if Info.Count ~= nil then
			Count.Text = "x" .. tostring(Info.Count)
			Count.Visible = true
		else
			Count.Visible = false
		end
	end
end

local function UnequipCurrent()
	local Character = GetCharacter()
	if not Character then
		SetDebugState("UnequipSkipped", "Missing character")
		return
	end
	local CurrentBackpack = GetBackpack()
	if not CurrentBackpack then
		SetDebugState("UnequipSkipped", "Missing Backpack")
		return
	end

	local Humanoid = GetHumanoid()
	if Humanoid then
		pcall(function()
			Humanoid:UnequipTools()
		end)
	end

	for _, Child in ipairs(Character:GetChildren()) do
		if Child:IsA("Tool") then
			Child.Parent = CurrentBackpack
		end
	end

	SetDebugState("UnequipCurrent", "Moved equipped tools to Backpack")
	task.defer(SyncMain)
end

local function UnequipTool(Tool)
	if not IsToolEquipped(Tool) then
		SetDebugState("UnequipSkipped", Tool and Tool.Name or "Missing tool")
		return
	end

	UnequipCurrent()
	if Tool.Parent == GetCharacter() then
		local CurrentBackpack = GetBackpack()
		if CurrentBackpack then
			Tool.Parent = CurrentBackpack
		end
	end
	SetDebugState("UnequipTool", Tool.Name)
	task.defer(SyncMain)
end

local function EquipTool(Tool)
	local Character = GetCharacter()
	local Humanoid = GetHumanoid()
	local CurrentBackpack = GetBackpack()
	if not Character or not Humanoid then
		SetDebugState("EquipFailed", "Missing character or humanoid")
		return false
	end
	if not CurrentBackpack then
		SetDebugState("EquipFailed", "Missing Backpack")
		return false
	end
	if Tool.Parent ~= CurrentBackpack and Tool.Parent ~= Character then
		SetDebugState("EquipFailed", Tool.Name .. " parent=" .. GetParentDebugName(Tool))
		return false
	end
	if Tool.Parent == Character then
		SetDebugState("EquipAlreadyHeld", Tool.Name)
		task.defer(SyncMain)
		return true
	end

	SetDebugState("EquipStarted", Tool.Name)
	UnequipCurrent()
	local DidEquip = pcall(function()
		Humanoid:EquipTool(Tool)
	end)
	if (not DidEquip or Tool.Parent ~= Character) and Tool.Parent == CurrentBackpack then
		Tool.Parent = Character
	end

	if Tool.Parent == Character then
		SetDebugState("EquipSucceeded", Tool.Name)
	else
		SetDebugState("EquipFailed", Tool.Name .. " parent=" .. GetParentDebugName(Tool))
	end
	task.defer(SyncMain)
	return Tool.Parent == Character
end

TryActivate = function(Index)
	SetDebugState("ActivateSlot", "Index=" .. tostring(Index))
	local Character = GetCharacter()
	if not Character then
		SetDebugState("ActivateBlocked", "Missing character")
		return
	end
	if Character:FindFirstChild("Stolen") then
		SetDebugState("ActivateBlocked", "Character has Stolen")
		return
	end
	if Character:FindFirstChild("Harvester") then
		SetDebugState("ActivateBlocked", "Character has Harvester")
		return
	end

	local Token = HotbarSlots[Index]
	if not Token then
		SetDebugState("ActivateBlocked", "No token in slot " .. tostring(Index))
		return
	end

	if Token == UiBackpackToken then
		SetDebugState("ToggleBackpack", "Slot=" .. tostring(Index))
		ToggleBackpack()
		return
	end

	local Tool = ToolFromToken(Token)
	if not Tool then
		local Kind, Key = ParseToken(Token)
		Tool = FindToolInstance(Token, Kind, Key)
		if Tool then
			SetDebugState("ActivateRecovered", tostring(Token) .. " from " .. GetParentDebugName(Tool))
		else
			SetDebugState("ActivateBlocked", "No live Backpack/Character tool for token " .. tostring(Token))
			return
		end
	end

	if IsToolEquipped(Tool) then
		SetDebugState("ActivateUnequip", Tool.Name)
		UnequipTool(Tool)
	else
		SetDebugState("ActivateEquip", Tool.Name)
		EquipTool(Tool)
	end
end

local function NormalizeHotbar()
	local ToolMap = AllToolTokenMap()
	local DesiredTokens = DesiredInventoryTokenMap()
	local SeenTokens = {}
	local NewHotbar = {}

	local function AddLockedToken(Token)
		if Token and not SeenTokens[Token] then
			table.insert(NewHotbar, Token)
			SeenTokens[Token] = true
		end
	end

	local DeleteToolToken = GetDeleteToolToken()
	if DeleteToolToken and (ToolMap[DeleteToolToken] or DesiredTokens[DeleteToolToken]) then
		AddLockedToken(DeleteToolToken)
	end
	AddLockedToken(ResolveLockedToken(UiBackpackToken))

	for _, Token in ipairs(HotbarSlots) do
		if Token and (ToolMap[Token] or DesiredTokens[Token]) and not ExcludedFromHotbar[Token] and not SeenTokens[Token] then
			table.insert(NewHotbar, Token)
			SeenTokens[Token] = true
			if #NewHotbar >= ActiveConfig.MaxSlots then
				break
			end
		end
	end

	if #NewHotbar < ActiveConfig.MaxSlots then
		for Token in pairs(ToolMap) do
			if not SeenTokens[Token] and not ExcludedFromHotbar[Token] then
				table.insert(NewHotbar, Token)
				SeenTokens[Token] = true
				if #NewHotbar >= ActiveConfig.MaxSlots then
					break
				end
			end
		end
	end

	if #NewHotbar < ActiveConfig.MaxSlots then
		for Token in pairs(DesiredTokens) do
			if not SeenTokens[Token] and not ExcludedFromHotbar[Token] then
				table.insert(NewHotbar, Token)
				SeenTokens[Token] = true
				if #NewHotbar >= ActiveConfig.MaxSlots then
					break
				end
			end
		end
	end

	for Token in pairs(ExcludedFromHotbar) do
		if not ToolMap[Token] and not DesiredTokens[Token] then
			ExcludedFromHotbar[Token] = nil
		end
	end

	HotbarSlots = NewHotbar
end

local function RebuildUi()
	local ToolMap = AllToolTokenMap()

	for _, Tool in pairs(ToolMap) do
		if Tool then
			TrackTool(Tool)
		end
	end

	local InHotbar = {}
	for Index, Token in ipairs(HotbarSlots) do
		InHotbar[Token] = Index
		local Tab = EnsureTab(Token, Bottom)
		if Tab then
			Tab.LayoutOrder = Index
			UpdateTabVisual(Tab, Token)
		end
	end

	for _, Child in ipairs(Bottom:GetChildren()) do
		if Child:IsA("Frame") and Child.Name ~= "Example" and not InHotbar[Child.Name] then
			CleanTab(Child)
			Child:Destroy()
		end
	end

	for Token in pairs(ToolMap) do
		if not InHotbar[Token] then
			local Tab = EnsureTab(Token, BackpackHold)
			if Tab then
				UpdateTabVisual(Tab, Token)
			end
		end
	end

	for _, Child in ipairs(BackpackHold:GetChildren()) do
		if Child:IsA("Frame") and Child.Name ~= "Example" then
			if InHotbar[Child.Name] or not ToolMap[Child.Name] then
				CleanTab(Child)
				Child:Destroy()
			end
		end
	end
end

SyncMain = function()
	if not Started or not UiRoot or not UiRoot.Parent then
		return
	end

	UntrackMissingTools()
	NormalizeHotbar()
	RebuildUi()
end

local function FindNearestInsertIndex()
	local Center = GetDragCenter()
	local Candidates = {}

	for _, Child in ipairs(Bottom:GetChildren()) do
		if Child:IsA("Frame") and Child.Visible and Child.Name ~= "Example" then
			table.insert(Candidates, Child)
		end
	end

	table.sort(Candidates, function(Left, Right)
		return Left.LayoutOrder < Right.LayoutOrder
	end)

	if #Candidates == 0 then
		return ActiveConfig.LockedHotbarSlots + 1
	end

	local BestIndex = ActiveConfig.LockedHotbarSlots + 1
	local BestDistance = math.huge
	for _, Tab in ipairs(Candidates) do
		local Index = Tab.LayoutOrder
		if Index >= ActiveConfig.LockedHotbarSlots + 1 and Index <= ActiveConfig.MaxSlots then
			local Position = Tab.AbsolutePosition
			local Size = Tab.AbsoluteSize
			local CenterX = Position.X + Size.X * 0.5
			local Distance = math.abs(Center.X - CenterX)
			if Distance < BestDistance then
				BestDistance = Distance
				BestIndex = Index
			end
		end
	end

	return math.clamp(BestIndex, ActiveConfig.LockedHotbarSlots + 1, ActiveConfig.MaxSlots)
end

local function RemoveFromHotbar(Token)
	ExcludedFromHotbar[Token] = true
	for Index = ActiveConfig.LockedHotbarSlots + 1, #HotbarSlots do
		if HotbarSlots[Index] == Token then
			table.remove(HotbarSlots, Index)
			break
		end
	end
end

local function InsertIntoHotbarAt(Token, Index)
	ExcludedFromHotbar[Token] = nil
	Index = math.clamp(Index, ActiveConfig.LockedHotbarSlots + 1, ActiveConfig.MaxSlots)

	for ExistingIndex = ActiveConfig.LockedHotbarSlots + 1, #HotbarSlots do
		if HotbarSlots[ExistingIndex] == Token then
			table.remove(HotbarSlots, ExistingIndex)
			break
		end
	end

	if #HotbarSlots >= ActiveConfig.MaxSlots then
		HotbarSlots[Index] = Token
	else
		table.insert(HotbarSlots, Index, Token)
	end
end

local function HandleDrop()
	if not Dragging then
		return
	end

	local Token = Dragging.Name
	if CheckOverlap(Dragging, Bottom) then
		if not IsUiLabel(Token) then
			InsertIntoHotbarAt(Token, FindNearestInsertIndex())
			SyncMain()
		end
	elseif CheckOverlap(Dragging, BackpackUi) and not IsUiLabel(Token) then
		RemoveFromHotbar(Token)
		SyncMain()
	end

	Dragging:Destroy()
	Dragging = nil
end

local function UpdateDrag()
	if not Dragging then
		return
	end

	local Position = InputService.Position
	Dragging.Position = UDim2.fromOffset(Position.X, Position.Y)
	local State = ""
	if CheckOverlap(Dragging, Bottom) then
		State = "EQUIP"
	elseif CheckOverlap(Dragging, BackpackUi) then
		State = "PUT AWAY"
	end

	local HoverStatus = Dragging:FindFirstChild("Hoverstatus")
	if HoverStatus and HoverStatus:IsA("TextLabel") then
		HoverStatus.Text = State
	end
end

local function CheckHarvesterBar()
	if not UiRoot then
		return
	end

	local HasHarvester = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("Harvester") ~= nil
	UiRoot.Enabled = not HasHarvester
end

local function HookCharacter(Character)
	DisconnectCharacterConnections()
	if not Character then
		return
	end

	task.defer(SyncMain)
	task.delay(0.25, SyncMain)
	task.delay(1, SyncMain)

	TrackCharacterConnection(Character.ChildAdded:Connect(function(Child)
		if Child:IsA("Tool") then
			TrackTool(Child)
			task.defer(SyncMain)
		end
		if Character:FindFirstChild("Stolen") then
			UnequipCurrent()
		end
		if Child.Name == "Harvester" then
			UnequipCurrent()
			CheckHarvesterBar()
		end
	end))

	TrackCharacterConnection(Character.ChildRemoved:Connect(function(Child)
		if Child:IsA("Tool") then
			task.defer(SyncMain)
		end
		if Child.Name == "Harvester" then
			CheckHarvesterBar()
		end
	end))
end

local function FindToolByMetaId(MetaId)
	local function Scan(Container)
		if not Container then
			return nil
		end

		for _, Child in ipairs(Container:GetChildren()) do
			if Child:IsA("Tool") then
				local ToolMetaId = Child:GetAttribute("MetaId")
				if ToolMetaId ~= nil and tostring(ToolMetaId) == tostring(MetaId) then
					return Child
				end
			end
		end

		return nil
	end

	return Scan(GetBackpack()) or (LocalPlayer.Character and Scan(LocalPlayer.Character)) or nil
end

local function ForceEquipTool(Tool)
	if not Tool then
		return
	end
	local Character = GetCharacter()
	local CurrentBackpack = GetBackpack()
	if Tool.Parent ~= CurrentBackpack and not (Character and Tool.Parent == Character) then
		return
	end

	EquipTool(Tool)
end

local function ResolveForceEquipTool(Name, IsMeta)
	if IsMeta then
		return FindToolByMetaId(Name)
	end

	local Token = FindFirstTokenByName(Name)
	if Token then
		local Tool = ToolFromToken(Token)
		if Tool then
			return Tool
		end
	end

	local function Scan(Container)
		if not Container then
			return nil
		end
		for _, Child in ipairs(Container:GetChildren()) do
			if Child:IsA("Tool") and Child.Name == Name then
				return Child
			end
		end

		return nil
	end

	return Scan(GetBackpack()) or (LocalPlayer.Character and Scan(LocalPlayer.Character)) or nil
end

local function TryForceEquip(Name, IsMeta, Attempt)
	local Tool = ResolveForceEquipTool(Name, IsMeta)
	if Tool then
		ForceEquipTool(Tool)
		return
	end

	local NextAttempt = math.floor(tonumber(Attempt) or 1) + 1
	if NextAttempt > 8 then
		return
	end

	task.delay(0.15, function()
		TryForceEquip(Name, IsMeta, NextAttempt)
	end)
end

local function ConnectOptionalForceEquip(Remote)
	if not Remote then
		return
	end

	if Remote:IsA("BindableEvent") then
		TrackConnection(Remote.Event:Connect(TryForceEquip))
	elseif Remote:IsA("RemoteEvent") then
		TrackConnection(Remote.OnClientEvent:Connect(TryForceEquip))
	end
end

local function WireForceEquipSignals()
	ConnectOptionalForceEquip(Communication:FindFirstChild("ForceEquipClient"))
	ConnectOptionalForceEquip(Communication:FindFirstChild("ForceEquip"))

	local GameCommunication = Communication:FindFirstChild("GAME")
	local InventoryFolder = GameCommunication and GameCommunication:FindFirstChild("Inventory")
	if InventoryFolder then
		ConnectOptionalForceEquip(InventoryFolder:FindFirstChild("ForceEquip"))
	end
end

local function BindHotkeys()
	local ToggleKeyCodes = GetToggleBackpackKeyCodes()
	if #ToggleKeyCodes > 0 then
		ContextActionService:BindActionAtPriority(
			"HotbarPlus_ToggleBackpack",
			function(_, State)
				if State ~= Enum.UserInputState.Begin then
					return Enum.ContextActionResult.Pass
				end
				if UserInputService:GetFocusedTextBox() then
					return Enum.ContextActionResult.Pass
				end

				ToggleBackpackOnce()
				return Enum.ContextActionResult.Sink
			end,
			false,
			Enum.ContextActionPriority.High.Value,
			table.unpack(ToggleKeyCodes)
		)
	end

	for Index = 1, ActiveConfig.MaxSlots do
		local KeyCode = ActiveConfig.HotbarKeyCodes[Index]
		if not KeyCode then
			continue
		end

		ContextActionService:BindActionAtPriority(
			"HotbarPlus_" .. tostring(Index),
			function(_, State)
				if State == Enum.UserInputState.Begin then
					ActivateSlotFromUi(Index)
					return Enum.ContextActionResult.Sink
				end

				return Enum.ContextActionResult.Pass
			end,
			false,
			Enum.ContextActionPriority.High.Value,
			KeyCode
		)
	end
end

local function WireInput()
	TrackConnection(RunService.RenderStepped:Connect(UpdateDrag))
	TrackConnection(InputService.Released:Connect(HandleDrop))

	TrackConnection(UserInputService.InputEnded:Connect(function(InputObject)
		if not Dragging then
			return
		end
		if InputObject.UserInputType == Enum.UserInputType.MouseButton1
			or InputObject.UserInputType == Enum.UserInputType.Touch
		then
			HandleDrop()
		end
	end))

	TrackConnection(UserInputService.InputBegan:Connect(function(InputObject, WasGameProcessed)
		if WasGameProcessed then
			return
		end
		if UserInputService:GetFocusedTextBox() then
			return
		end

		local HotbarIndex = GetHotbarSlotIndexForKeyCode(InputObject.KeyCode)
		if HotbarIndex then
			ActivateSlotFromUi(HotbarIndex)
			return
		end

		if not IsToggleBackpackKeyCode(InputObject.KeyCode) then
			return
		end

		ToggleBackpackOnce()
	end))
end

local function WireBackpackInstance(CurrentBackpack)
	if not CurrentBackpack or WiredBackpacks[CurrentBackpack] then
		return
	end

	WiredBackpacks[CurrentBackpack] = true
	Backpack = CurrentBackpack

	TrackConnection(CurrentBackpack.ChildAdded:Connect(function(Child)
		if Child:IsA("Tool") then
			TrackTool(Child)
			task.defer(SyncMain)
		end
	end))
	TrackConnection(CurrentBackpack.ChildRemoved:Connect(function(Child)
		if Child:IsA("Tool") then
			task.defer(SyncMain)
		end
	end))
end

local function WireBackpack()
	WireBackpackInstance(GetBackpack())
	TrackConnection(LocalPlayer.ChildAdded:Connect(function(Child)
		if Child:IsA("Backpack") then
			WireBackpackInstance(Child)
			task.defer(SyncMain)
		end
	end))
end

function HotbarPlus.Refresh()
	SyncMain()
end

function HotbarPlus.TryActivate(SlotIndex)
	TryActivate(SlotIndex)
end

function HotbarPlus.SetBackpackOpen(IsOpen)
	if BackpackUi then
		BackpackUi.Visible = IsOpen == true
	end
end

function HotbarPlus.ToggleBackpack()
	ToggleBackpack()
end

function HotbarPlus.Start(Config)
	if Started then
		return
	end
	if LocalPlayer:GetAttribute("HotbarPlusStarted") == true then
		return
	end

	Started = true
	LocalPlayer:SetAttribute("HotbarPlusStarted", true)

	ActiveConfig = MergeConfig(Config)
	Backpack = LocalPlayer:WaitForChild("Backpack")

	InputService.Start()
	DisableCoreBackpack()
	if not ResolveUi() then
		LocalPlayer:SetAttribute("HotbarPlusStarted", false)
		Started = false
		return
	end

	WireInput()
	BindHotkeys()
	InventoryClient.Start()
	WireBackpack()
	WireForceEquipSignals()

	TrackConnection(LocalPlayer.CharacterAdded:Connect(HookCharacter))
	if LocalPlayer.Character then
		HookCharacter(LocalPlayer.Character)
	end

	TrackConnection(InventoryClient.BindToInventoryUpdate():Connect(function()
		task.defer(SyncMain)
	end))

	task.delay(0.25, SyncMain)
	CheckHarvesterBar()
end

return HotbarPlus
