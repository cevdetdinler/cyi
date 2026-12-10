-- TopBarController.lua
-- Client controller for always-visible top bar widgets.
--
-- API:
--   local TopBarController = require(Client.RIVET.UX.TopBarController)
--   TopBarController.Start()
--
-- NOTES:
--   WalletBar reads the replicated Wallet profile key and updates again whenever
--   the server pushes wallet changes.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local PlayerDataClient = require(script.Parent.Parent:WaitForChild("Data"):WaitForChild("PlayerDataClient"))

local TopBarController = {}

local LocalPlayer = Players.LocalPlayer
local Started = false
local WalletConnection = nil
local ActiveWalletBar = nil
local StatLabelPadding = "        "

local function FormatCash(Amount)
	local NumericAmount = math.floor(math.max(0, tonumber(Amount) or 0))
	return "$" .. ValueFormatUtils.FormatCompactNumber(NumericAmount)
end

local function FormatNumber(Amount)
	local NumericAmount = math.floor(math.max(0, tonumber(Amount) or 0))
	return ValueFormatUtils.FormatCompactNumber(NumericAmount)
end

local function FindWalletBar()
	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local RivetUI = PlayerGui:WaitForChild("RivetUI", 10)
	if not RivetUI then
		return nil
	end

	local GameBars = RivetUI:WaitForChild("GameBars", 10)
	if not GameBars then
		return nil
	end

	local WalletBar = GameBars:WaitForChild("WalletBar", 10)
	if not WalletBar or not WalletBar:IsA("GuiObject") then
		return nil
	end

	return WalletBar
end

local function FindWalletLabel(WalletBar, LabelName)
	local ClampingFrame = WalletBar:FindFirstChild("ClampingFrame")
	if not ClampingFrame then
		return nil
	end

	local Label = ClampingFrame:FindFirstChild(LabelName)
	if Label and Label:IsA("TextLabel") then
		return Label
	end

	return nil
end

local function ApplyWallet(WalletBar, WalletData)
	if type(WalletData) ~= "table" then
		WalletData = {}
	end

	local CashLabel = FindWalletLabel(WalletBar, "Cash")
	if CashLabel then
		CashLabel.Text = FormatCash(WalletData.Cash)
	end

	for _, PlaceholderName in ipairs({ "Strength", "Punch" }) do
		local PlaceholderLabel = FindWalletLabel(WalletBar, PlaceholderName)
		if PlaceholderLabel then
			PlaceholderLabel.Text = StatLabelPadding .. FormatNumber(WalletData[PlaceholderName])
		end
	end

	WalletBar.Visible = true
end

local function ApplyCurrentWallet()
	if not ActiveWalletBar or not ActiveWalletBar.Parent then
		return
	end

	ApplyWallet(ActiveWalletBar, PlayerDataClient.Get("Wallet"))
end

local function StartWalletBar()
	local WalletBar = FindWalletBar()
	if not WalletBar then
		return
	end
	ActiveWalletBar = WalletBar

	if WalletConnection then
		WalletConnection:Disconnect()
		WalletConnection = nil
	end

	WalletConnection = PlayerDataClient.BindToUpdate("Wallet"):Connect(function(WalletData)
		if ActiveWalletBar and ActiveWalletBar.Parent then
			ApplyWallet(ActiveWalletBar, WalletData)
		end
	end)

	ApplyCurrentWallet()
end

function TopBarController.Start()
	if Started then
		return
	end
	Started = true

	task.spawn(StartWalletBar)

	task.spawn(function()
		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		PlayerGui.ChildAdded:Connect(function(Child)
			if Child.Name == "RivetUI" then
				task.defer(StartWalletBar)
			end
		end)
	end)
end

return TopBarController
