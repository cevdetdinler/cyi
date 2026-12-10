-- UpgradeController.luau
-- Client API and lightweight UI for RIVET upgrade unlocks.
--
-- API:
--   UpgradeController.Start({ MountUI = true })
--   UpgradeController.UnlockUpgrade(UpgradeId) -> boolean
--   UpgradeController.OwnsUpgrade(UpgradeId) -> boolean
--   UpgradeController.GetUpgradeLevel(Prefix) -> number

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local RivetShared = Shared:WaitForChild("RIVET")
local ClientRoot = script.Parent.Parent

local UpgradeTree = require(RivetShared:WaitForChild("Progression"):WaitForChild("Upgrades"):WaitForChild("UpgradeTree"))
local UpgradeValidator = require(RivetShared:WaitForChild("Progression"):WaitForChild("Upgrades"):WaitForChild("UpgradeValidator"))
local PlayerDataClient = require(ClientRoot:WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local MenuController = require(ClientRoot:WaitForChild("UX"):WaitForChild("MenuController"))

local UpgradeController = {}

local IsStarted = false
local Gui = nil
local StatusLabel = nil
local ListFrame = nil

local function GetRequestUnlockRemote()
	return ReplicatedStorage:WaitForChild("Communication"):WaitForChild("RIVET"):WaitForChild("Upgrades"):WaitForChild("RequestUnlock")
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

local function CreateText(Parent, Name, Text, Size, Position)
	local Label = Instance.new("TextLabel")
	Label.Name = Name
	Label.BackgroundTransparency = 1
	Label.Size = Size
	Label.Position = Position
	Label.Font = Enum.Font.Gotham
	Label.Text = Text
	Label.TextColor3 = Color3.fromRGB(246, 248, 255)
	Label.TextSize = 14
	Label.TextWrapped = true
	Label.TextXAlignment = Enum.TextXAlignment.Left
	Label.Parent = Parent
	return Label
end

local function GetOwnedUpgrades()
	local RollData = PlayerDataClient.Get("RollData") or {}
	return type(RollData.Upgrades) == "table" and RollData.Upgrades or {}
end

local function GetWallet()
	return PlayerDataClient.Get("Wallet") or {}
end

local function SetStatus(Text)
	if StatusLabel then
		StatusLabel.Text = type(Text) == "string" and Text or ""
	end
end

local function ClearUpgradeList()
	if not ListFrame then
		return
	end

	for _, Child in ipairs(ListFrame:GetChildren()) do
		if Child:IsA("GuiObject") then
			Child:Destroy()
		end
	end
end

local function FormatCost(Upgrade)
	local Cost = type(Upgrade.Cost) == "table" and Upgrade.Cost or {}
	local Currency = UpgradeValidator.NormalizeCurrencyName(Cost.Currency or "RollCurrency")
	local Amount = math.max(tonumber(Cost.Amount) or 0, 0)

	return tostring(math.floor(Amount)) .. " " .. Currency
end

local function RenderUpgradeList()
	if not ListFrame then
		return
	end

	ClearUpgradeList()

	local Owned = GetOwnedUpgrades()
	local Wallet = GetWallet()

	for Index, Upgrade in ipairs(UpgradeTree.GetAllUpgrades()) do
		local Button = Instance.new("TextButton")
		Button.Name = Upgrade.Id
		Button.Size = UDim2.new(1, -8, 0, 82)
		Button.BackgroundColor3 = Color3.fromRGB(31, 41, 57)
		Button.AutoButtonColor = false
		Button.Text = ""
		Button.LayoutOrder = Index
		Button.Parent = ListFrame
		CreateCorner(Button, 8)
		CreateStroke(Button, Color3.fromRGB(68, 91, 128), 1)
		MenuController.Buttonize(Button, Button, 1.02)

		local IsOwned = Owned[Upgrade.Id] == true
		local CanUnlock, ErrorMessage = UpgradeValidator.CanUnlock(Upgrade.Id, Owned, Wallet)

		if IsOwned then
			Button.BackgroundColor3 = Color3.fromRGB(36, 71, 48)
		elseif CanUnlock then
			Button.BackgroundColor3 = Color3.fromRGB(40, 59, 84)
		else
			Button.BackgroundColor3 = Color3.fromRGB(35, 37, 43)
		end

		local Name = CreateText(Button, "Name", Upgrade.Name or Upgrade.Id, UDim2.new(1, -20, 0, 22), UDim2.fromOffset(10, 8))
		Name.Font = Enum.Font.GothamBold
		Name.TextSize = 15

		CreateText(Button, "Description", Upgrade.Description or "", UDim2.new(1, -20, 0, 26), UDim2.fromOffset(10, 31))

		local StateText = IsOwned and "Owned" or (CanUnlock and "Unlock: " .. FormatCost(Upgrade) or ErrorMessage or "Locked")
		local State = CreateText(Button, "State", StateText, UDim2.new(1, -20, 0, 18), UDim2.fromOffset(10, 58))
		State.TextColor3 = IsOwned and Color3.fromRGB(136, 255, 163) or (CanUnlock and Color3.fromRGB(116, 209, 255) or Color3.fromRGB(255, 166, 166))

		Button.MouseButton1Click:Connect(function()
			if IsOwned then
				SetStatus("Upgrade already owned.")
				return
			end
			UpgradeController.UnlockUpgrade(Upgrade.Id)
		end)
	end
end

local function MountUi()
	if Gui then
		return
	end

	Gui = PlayerGui:FindFirstChild("RivetRollAndUpgradeUI")
	if not Gui then
		Gui = Instance.new("ScreenGui")
		Gui.Name = "RivetRollAndUpgradeUI"
		Gui.ResetOnSpawn = false
		Gui.IgnoreGuiInset = true
		Gui.DisplayOrder = 30
		Gui.Parent = PlayerGui
	end

	local Panel = Instance.new("Frame")
	Panel.Name = "UpgradePanel"
	Panel.AnchorPoint = Vector2.new(1, 0.5)
	Panel.Position = UDim2.new(1, -24, 0.5, 0)
	Panel.Size = UDim2.fromOffset(390, 560)
	Panel.BackgroundColor3 = Color3.fromRGB(19, 23, 31)
	Panel.Parent = Gui
	CreateCorner(Panel, 8)
	CreateStroke(Panel, Color3.fromRGB(92, 84, 134), 2)

	local Title = CreateText(Panel, "Title", "RIVET Upgrades", UDim2.new(1, -24, 0, 30), UDim2.fromOffset(12, 10))
	Title.Font = Enum.Font.GothamBold
	Title.TextSize = 20

	StatusLabel = CreateText(Panel, "Status", "", UDim2.new(1, -24, 0, 24), UDim2.fromOffset(12, 44))

	ListFrame = Instance.new("ScrollingFrame")
	ListFrame.Name = "UpgradeList"
	ListFrame.Position = UDim2.fromOffset(12, 74)
	ListFrame.Size = UDim2.new(1, -24, 1, -86)
	ListFrame.BackgroundTransparency = 1
	ListFrame.BorderSizePixel = 0
	ListFrame.CanvasSize = UDim2.fromOffset(0, 0)
	ListFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
	ListFrame.ScrollBarThickness = 5
	ListFrame.Parent = Panel

	local Layout = Instance.new("UIListLayout")
	Layout.Padding = UDim.new(0, 8)
	Layout.SortOrder = Enum.SortOrder.LayoutOrder
	Layout.Parent = ListFrame

	task.defer(RenderUpgradeList)
end

function UpgradeController.UnlockUpgrade(UpgradeId)
	local Ok, Response = pcall(function()
		return GetRequestUnlockRemote():InvokeServer(UpgradeId)
	end)

	if not Ok or type(Response) ~= "table" or Response.Ok ~= true then
		SetStatus(type(Response) == "table" and Response.Error or "Upgrade failed.")
		RenderUpgradeList()
		return false
	end

	SetStatus("Unlocked " .. tostring(Response.UpgradeId) .. ".")
	RenderUpgradeList()
	return true
end

function UpgradeController.OwnsUpgrade(UpgradeId)
	return UpgradeTree.OwnsUpgrade(UpgradeId, GetOwnedUpgrades())
end

function UpgradeController.GetUpgradeLevel(Prefix)
	return UpgradeTree.GetUpgradeLevel(Prefix, GetOwnedUpgrades())
end

function UpgradeController.Start(Config)
	if IsStarted then
		return
	end
	IsStarted = true

	PlayerDataClient.Start()

	if type(Config) == "table" and Config.MountUI == true then
		MountUi()
	end

	PlayerDataClient.BindToUpdate("RollData"):Connect(function()
		RenderUpgradeList()
	end)
	PlayerDataClient.BindToUpdate("Wallet"):Connect(function()
		RenderUpgradeList()
	end)
end

return UpgradeController
