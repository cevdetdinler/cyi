-- RollController.luau
-- Client API and lightweight UI for RIVET rolling.
--
-- API:
--   RollController.Start({ MountUI = true })
--   RollController.Roll() -> boolean
--   RollController.SetAutoRollEnabled(IsEnabled)
--   RollController.SetSpecialRollPaused(Kind, Paused) -> boolean

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local RivetShared = Shared:WaitForChild("RIVET")
local ClientRoot = script.Parent.Parent

local RollItemCatalogReader = require(RivetShared:WaitForChild("Progression"):WaitForChild("Rolling"):WaitForChild("RollItemCatalogReader"))
local RollUiState = require(RivetShared:WaitForChild("Progression"):WaitForChild("Rolling"):WaitForChild("RollUiState"))
local UpgradeTree = require(RivetShared:WaitForChild("Progression"):WaitForChild("Upgrades"):WaitForChild("UpgradeTree"))
local PlayerDataClient = require(ClientRoot:WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local MenuController = require(ClientRoot:WaitForChild("UX"):WaitForChild("MenuController"))

local RollController = {}

local IsStarted = false
local IsRolling = false
local AutoRollEnabled = false
local Gui = nil
local RollButton = nil
local AutoRollButton = nil
local ResultsFrame = nil
local StatusLabel = nil
local StatsLabel = nil

local function GetRollingFolder()
	return ReplicatedStorage:WaitForChild("Communication"):WaitForChild("RIVET"):WaitForChild("Rolling")
end

local function GetRequestRollRemote()
	return GetRollingFolder():WaitForChild("RequestRoll")
end

local function GetSetPausedRemote()
	return GetRollingFolder():WaitForChild("SetSpecialRollPaused")
end

local function CreateCorner(Parent, Radius)
	local Corner = Instance.new("UICorner")
	Corner.CornerRadius = UDim.new(0, Radius)
	Corner.Parent = Parent
	return Corner
end

local function CreateStroke(Parent, Color, Thickness)
	local Stroke = Instance.new("UIStroke")
	Stroke.Color = Color
	Stroke.Thickness = Thickness
	Stroke.Parent = Parent
	return Stroke
end

local function CreateLabel(Parent, Name, Text, Size, Position)
	local Label = Instance.new("TextLabel")
	Label.Name = Name
	Label.BackgroundTransparency = 1
	Label.Size = Size
	Label.Position = Position
	Label.Font = Enum.Font.GothamBold
	Label.Text = Text
	Label.TextColor3 = Color3.fromRGB(247, 250, 255)
	Label.TextScaled = true
	Label.TextWrapped = true
	Label.Parent = Parent
	return Label
end

local function CreateButton(Parent, Name, Text, Size, Position, State)
	local Button = Instance.new("TextButton")
	Button.Name = Name
	Button.Size = Size
	Button.Position = Position
	Button.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	Button.Font = Enum.Font.GothamBold
	Button.Text = Text
	Button.TextColor3 = Color3.fromRGB(255, 255, 255)
	Button.TextScaled = true
	Button.TextWrapped = true
	Button.AutoButtonColor = false
	Button.Parent = Parent

	local Gradient = Instance.new("UIGradient")
	Gradient.Parent = Button
	CreateCorner(Button, 8)
	CreateStroke(Button, Color3.fromRGB(35, 73, 130), 2)
	MenuController.ButtonColor(Button, State or 6)
	MenuController.Buttonize(Button, Button, 1.04)

	return Button
end

local function FormatResult(Result)
	if type(Result) ~= "table" then
		return ""
	end

	if Result.Type == "Luck" then
		return "Luck x" .. tostring(Result.Multiplier or 2)
	end
	if Result.Type == "Bonus" then
		return "Bonus Roll"
	end
	if Result.Type == "Item" then
		local Tier = RollItemCatalogReader.GetRarityTier(Result.ItemId)
		return RollItemCatalogReader.GetDisplayName(Result.ItemId) .. " [" .. (Tier.Name or "Item") .. "]"
	end

	return "Unknown"
end

local function ClearResults()
	if not ResultsFrame then
		return
	end

	for _, Child in ipairs(ResultsFrame:GetChildren()) do
		if Child:IsA("GuiObject") and Child.Name ~= "Template" then
			Child:Destroy()
		end
	end
end

local function RenderResults(Results)
	if not ResultsFrame then
		return
	end

	ClearResults()

	local Row = 0
	for ColumnIndex, Column in ipairs(type(Results) == "table" and Results or {}) do
		for ResultIndex, Result in ipairs(type(Column) == "table" and Column or {}) do
			Row += 1
			local Entry = Instance.new("Frame")
			Entry.Name = "Result" .. Row
			Entry.BackgroundColor3 = Color3.fromRGB(25, 34, 48)
			Entry.BackgroundTransparency = 0.08
			Entry.Size = UDim2.new(1, -8, 0, 34)
			Entry.LayoutOrder = Row
			Entry.Parent = ResultsFrame
			CreateCorner(Entry, 6)
			CreateStroke(Entry, Color3.fromRGB(66, 89, 124), 1)

			local Text = CreateLabel(
				Entry,
				"Text",
				"Column " .. ColumnIndex .. "." .. ResultIndex .. "  " .. FormatResult(Result),
				UDim2.new(1, -12, 1, 0),
				UDim2.fromOffset(6, 0)
			)
			Text.TextXAlignment = Enum.TextXAlignment.Left
			Text.TextSize = 16
			Text.TextScaled = false
		end
	end
end

local function SyncStats()
	if not StatsLabel then
		return
	end

	local RollData = PlayerDataClient.Get("RollData") or {}
	local Wallet = PlayerDataClient.Get("Wallet") or {}
	local RollTable = RollUiState.RollTable()
	local Luck = RollTable and RollTable.Luck or 1
	local RollCurrency = Wallet.RollCurrency or 0
	local TotalRolls = RollData.TotalRolls or 0

	StatsLabel.Text = "Luck " .. string.format("%.2f", Luck) .. "  Rolls " .. tostring(TotalRolls) .. "  RollCurrency " .. tostring(math.floor(RollCurrency))
end

local function SetStatus(Text)
	RollUiState.Actions.SetStatus(Text)
	if StatusLabel then
		StatusLabel.Text = Text
	end
end

local function SyncAutoRollButton()
	if not AutoRollButton then
		return
	end

	AutoRollButton.Text = AutoRollEnabled and "AUTO ON" or "AUTO OFF"
	MenuController.ButtonColor(AutoRollButton, AutoRollEnabled and 1 or 2)
end

local function MountUi()
	if Gui then
		return
	end

	Gui = Instance.new("ScreenGui")
	Gui.Name = "RivetRollAndUpgradeUI"
	Gui.ResetOnSpawn = false
	Gui.IgnoreGuiInset = true
	Gui.DisplayOrder = 30
	Gui.Parent = PlayerGui

	local Panel = Instance.new("Frame")
	Panel.Name = "RollPanel"
	Panel.AnchorPoint = Vector2.new(0.5, 1)
	Panel.Position = UDim2.new(0.5, 0, 1, -24)
	Panel.Size = UDim2.fromOffset(430, 260)
	Panel.BackgroundColor3 = Color3.fromRGB(18, 24, 34)
	Panel.Parent = Gui
	CreateCorner(Panel, 8)
	CreateStroke(Panel, Color3.fromRGB(75, 112, 156), 2)

	CreateLabel(Panel, "Title", "RIVET Roll", UDim2.new(1, -24, 0, 30), UDim2.fromOffset(12, 10))

	StatsLabel = CreateLabel(Panel, "Stats", "", UDim2.new(1, -24, 0, 24), UDim2.fromOffset(12, 42))
	StatsLabel.Font = Enum.Font.Gotham
	StatsLabel.TextSize = 14
	StatsLabel.TextScaled = false

	RollButton = CreateButton(Panel, "RollButton", "ROLL", UDim2.fromOffset(170, 48), UDim2.fromOffset(16, 78), 6)
	AutoRollButton = CreateButton(Panel, "AutoRollButton", "AUTO OFF", UDim2.fromOffset(170, 48), UDim2.fromOffset(202, 78), 2)

	StatusLabel = CreateLabel(Panel, "Status", "", UDim2.new(1, -24, 0, 24), UDim2.fromOffset(12, 132))
	StatusLabel.Font = Enum.Font.Gotham
	StatusLabel.TextSize = 14
	StatusLabel.TextScaled = false

	ResultsFrame = Instance.new("ScrollingFrame")
	ResultsFrame.Name = "Results"
	ResultsFrame.Position = UDim2.fromOffset(12, 162)
	ResultsFrame.Size = UDim2.new(1, -24, 1, -174)
	ResultsFrame.BackgroundTransparency = 1
	ResultsFrame.BorderSizePixel = 0
	ResultsFrame.CanvasSize = UDim2.fromOffset(0, 0)
	ResultsFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
	ResultsFrame.ScrollBarThickness = 4
	ResultsFrame.Parent = Panel

	local Layout = Instance.new("UIListLayout")
	Layout.Padding = UDim.new(0, 6)
	Layout.SortOrder = Enum.SortOrder.LayoutOrder
	Layout.Parent = ResultsFrame

	RollButton.MouseButton1Click:Connect(function()
		RollController.Roll()
	end)

	AutoRollButton.MouseButton1Click:Connect(function()
		RollController.SetAutoRollEnabled(not AutoRollEnabled)
	end)

	SyncAutoRollButton()
	task.defer(SyncStats)
end

local function ScheduleAutoRoll()
	if not AutoRollEnabled then
		return
	end

	local RollTable = RollUiState.RollTable()
	local Delay = RollTable and RollTable.RollTime or 1

	task.delay(math.max(Delay, 0.25), function()
		if AutoRollEnabled and not IsRolling then
			RollController.Roll()
		end
	end)
end

function RollController.Roll()
	if IsRolling then
		return false
	end

	IsRolling = true
	RollUiState.Actions.SetRolling(true)
	SetStatus("Rolling...")

	local Ok, Response = pcall(function()
		return GetRequestRollRemote():InvokeServer()
	end)

	IsRolling = false
	RollUiState.Actions.SetRolling(false)

	if not Ok or type(Response) ~= "table" or Response.Ok ~= true then
		SetStatus(type(Response) == "table" and Response.Error or "Roll failed.")
		return false
	end

	RollUiState.Actions.SetRollResponse(Response)
	RenderResults(Response.Results)
	SetStatus("Awarded " .. tostring(Response.AwardedRollCurrency or 0) .. " RollCurrency")
	SyncStats()
	ScheduleAutoRoll()

	return true
end

function RollController.SetAutoRollEnabled(IsEnabled)
	local RollData = PlayerDataClient.Get("RollData") or {}
	local OwnedUpgrades = type(RollData.Upgrades) == "table" and RollData.Upgrades or {}

	if IsEnabled == true and not UpgradeTree.OwnsUpgrade("autoRoll", OwnedUpgrades) then
		SetStatus("Auto Roll upgrade is locked.")
		return false
	end

	AutoRollEnabled = IsEnabled == true
	SyncAutoRollButton()
	if AutoRollEnabled then
		ScheduleAutoRoll()
	end

	return true
end

function RollController.SetSpecialRollPaused(Kind, Paused)
	local Ok, Response = pcall(function()
		return GetSetPausedRemote():InvokeServer(Kind, Paused == true)
	end)

	return Ok and type(Response) == "table" and Response.Ok == true
end

function RollController.Start(Config)
	if IsStarted then
		return
	end
	IsStarted = true

	PlayerDataClient.Start()

	if type(Config) == "table" and Config.MountUI == true then
		MountUi()
	end

	PlayerDataClient.BindToUpdate("RollData"):Connect(function()
		SyncStats()
	end)
	PlayerDataClient.BindToUpdate("Wallet"):Connect(function()
		SyncStats()
	end)
end

return RollController
