-- ToolUpgradeController.luau
-- Tool upgrade stations: current level, next cost, and what it unlocks.
--
-- Drives EVERY station in ToolUpgradeConfig.Stations from one implementation. Two near-identical
-- controllers would drift, and every fix made to one would need making twice.
--
-- The server owns the level, the price and the cap. This asks and renders.
--
-- UI CONTRACT (StarterGui.GameUI.<MenuName>):
--   Inner.Left.ToolIcon / .Level / .Upgrade.ActualButton
--   Inner.Right.CostTitle / .MaxedTitle / .Cost.Icon / .Cost.Amount / .UnlockRow.Icon / .UnlockRow.Label
--   Lives in GameUI rather than RivetUI.Menus, which resets on spawn.
--
-- API:
--   ToolUpgradeController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")

local ClientRoot = script.Parent.Parent.Parent
local RivetClient = ClientRoot:WaitForChild("RIVET")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local MenuController = require(RivetClient:WaitForChild("UX"):WaitForChild("MenuController"))
local Notify = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("Notify"))
local MenuGate = require(script.Parent.Parent:WaitForChild("UX"):WaitForChild("MenuGate"))
local PlayerDataClient = require(RivetClient:WaitForChild("Data"):WaitForChild("PlayerDataClient"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local ToolUpgradeConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("ToolUpgradeConfig"))
local ResourceNodeCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ResourceNodeCatalog"))
local ItemCatalog = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("ItemCatalog"))
local FireworkEffect = require(script.Parent.Parent:WaitForChild("Effects"):WaitForChild("FireworkEffect"))
local DisabledGradient = require(ClientRoot:WaitForChild("GAME"):WaitForChild("UI"):WaitForChild("DisabledGradient"))

local ToolUpgradeController = {}

local LocalPlayer = Players.LocalPlayer
local IsStarted = false
local Remote = nil
local CheckAccumulator = 0

-- ONE GATE PER STATION, keyed by tool name. The axe and pickaxe stands are separate pads with
-- separate menus, and a shared gate would let one stand's grace period hold the other's menu open.
-- Settles the raw hitbox test so standing on the edge of a stand cannot flip its menu open and shut
-- every poll. See MenuGate.
local Gates = {}

-- Per station, set when the player closes that stand's menu THEMSELVES and cleared by walking away.
--
-- Without it a stand cannot be closed while you are stood on it: the poll finds the menu shut with
-- the player still there and reopens it, so CLOSE did nothing. Same flag and same reasoning as
-- WorkerMenuController and KitchenController.
local Suppressed = {}

-- The affordable colour is whatever the gradient is authored as, read from StarterGui so a render that
-- already greyed the button cannot pollute it. The DENIED look is no longer defined here at all: it was
-- 150 -> 90, a darker grey than the PROCESS button's for the same meaning, and it now comes from
-- Client.GAME.UI.DisabledGradient along with everything else that greys out (v3.8.93).
local AuthoredGradient = {}

-- ToolName -> { Menu, RestPosition, IsOpen }
local Stations = {}

local function GetAuthoredGradient(ToolName, MenuName)
	if AuthoredGradient[ToolName] then
		return AuthoredGradient[ToolName]
	end

	local Ok, Colour = pcall(function()
		local Source = game:GetService("StarterGui"):WaitForChild("GameUI"):WaitForChild(MenuName)
		return Source.Inner.Left.Upgrade:FindFirstChildOfClass("UIGradient").Color
	end)

	AuthoredGradient[ToolName] = (Ok and Colour)
		or ColorSequence.new(Color3.fromRGB(120, 255, 90), Color3.fromRGB(40, 170, 30))
	return AuthoredGradient[ToolName]
end

-- What a tool level unlocks, derived from the NODES that require it rather than a duplicate list, so
-- gating a new material updates this automatically.
local function GetUnlockFor(ToolName, Level)
	for _, Entry in pairs(ResourceNodeCatalog.Nodes) do
		if (Entry.RequiredTool or "Axe") == ToolName and Entry.RequiredToolLevel == Level then
			return Entry.Material
		end
	end
	return nil
end

local function GetLevel(Station)
	return math.max(1, math.floor(tonumber(PlayerDataClient.Get(Station.DataKey)) or 1))
end

local function GetStationPad(Station)
	local GameWorld = workspace:FindFirstChild("GAME")
	local Plots = GameWorld and GameWorld:FindFirstChild("Plots")
	local Plot = Plots and Plots:FindFirstChild(LocalPlayer.Name)
	local LandFolder = Plot and Plot:FindFirstChild("Land")
	local Tile = LandFolder and LandFolder:FindFirstChild(Station.StationCoords)
	local Pad = Tile and Tile:FindFirstChild(Station.PadName)
	return (Pad and Pad:IsA("BasePart")) and Pad or nil
end

local function Render(ToolName)
	local State = Stations[ToolName]
	local Station = ToolUpgradeConfig.Stations[ToolName]
	if not State or not State.Menu or not Station then
		return
	end

	local Level = GetLevel(Station)
	local Max = math.max(1, tonumber(Station.MaxLevel) or 1)
	local Inner = State.Menu.Inner

	local LevelLabel = Inner.Left:FindFirstChild("Level")
	if LevelLabel then
		LevelLabel.Text = "LVL. " .. Level
	end

	local Maxed = Level >= Max
	-- Through the config accessor so this label, and the affordability greying further down, quote the
	-- number ToolUpgradeService will actually charge - /dev included.
	local Cost = ToolUpgradeConfig.GetCost(ToolName, Level, LocalPlayer)

	local CostRow = Inner.Right:FindFirstChild("Cost")
	if CostRow then
		CostRow.Visible = not Maxed
		if not Maxed then
			local Amount = CostRow:FindFirstChild("Amount")
			if Amount then
				Amount.Text = ValueFormatUtils.FormatCompactNumber(Cost or 0)
			end
		end
	end

	-- Two authored labels, one shown at a time, so each keeps its own styling.
	local Title = Inner.Right:FindFirstChild("CostTitle")
	local MaxedTitle = Inner.Right:FindFirstChild("MaxedTitle")
	if Title then
		Title.Visible = not Maxed
	end
	if MaxedTitle then
		MaxedTitle.Visible = Maxed
	end

	local Row = Inner.Right:FindFirstChild("UnlockRow")
	local Material = GetUnlockFor(ToolName, Level + 1)
	if Row then
		Row.Visible = (Material ~= nil) and not Maxed
		if Material then
			local Item = ItemCatalog.Items[Material]
			local RowIcon = Row:FindFirstChild("Icon")
			local RowLabel = Row:FindFirstChild("Label")
			if RowIcon then
				RowIcon.Image = (Item and Item.Image) or ""
				RowIcon.Visible = Item ~= nil
			end
			if RowLabel then
				-- THE CATALOG'S DisplayName, NOT THE MATERIAL ID.
				--
				-- GetUnlockFor returns the node's Material, which is a KEY - "IronOre" - and writing it
				-- straight out put "Unlocks IronOre" on the pickaxe stand. The catalog entry is already
				-- fetched two lines up for the icon; it carries "Iron Ore" as well.
				--
				-- Falls back to the id if an unlocked material has no catalog entry, because a label
				-- reading "Unlocks " and nothing else is worse than one reading a programmer's name for it.
				RowLabel.Text = "Unlocks " .. ((Item and Item.DisplayName) or Material)
			end
		end
	end

	local Upgrade = Inner.Left:FindFirstChild("Upgrade")
	local Button = Upgrade and Upgrade:FindFirstChild("TextLabel")
	if Button then
		Button.Text = Maxed and "MAXED" or "UPGRADE"
	end

	if Upgrade then
		local Wallet = PlayerDataClient.Get("Wallet")
		local Balance = (type(Wallet) == "table" and tonumber(Wallet[ToolUpgradeConfig.Currency or "Cash"])) or 0
		local Affordable = (not Maxed) and Cost ~= nil and Balance >= Cost

		local Gradient = Upgrade:FindFirstChildOfClass("UIGradient")
		if Gradient then
			Gradient.Color = Affordable and GetAuthoredGradient(ToolName, Station.MenuName)
				or DisabledGradient.For(Gradient)
		end
	end
end

local function CelebrateUpgrade(ToolName, Station, Upgrade)
	pcall(function()
		MenuController.Sparkles(Upgrade, Station.UpgradeSparkleCount or 30)
	end)

	local Pad = GetStationPad(Station)
	local Sfx = SoundService:FindFirstChild("SFX")
	local Template = Sfx and Sfx:FindFirstChild(Station.UpgradeSoundName or "Upgrade_X", true)

	if Template and Template:IsA("Sound") then
		local Sound = Template:Clone()
		-- Parented to the pad so it plays AT the station rather than everywhere.
		Sound.Parent = Pad or workspace
		if Pad then
			Sound.RollOffMode = Enum.RollOffMode.InverseTapered
			Sound.RollOffMinDistance = 8
			Sound.RollOffMaxDistance = 60
		end
		Debris:AddItem(Sound, math.max(Sound.TimeLength, 2))
		Sound:Play()
	end

	if Pad then
		FireworkEffect.Play(Pad.Position + Vector3.new(0, 1, 0), {
			Count = Station.FireworkCount,
			SpreadStuds = Station.FireworkSpreadStuds,
			StaggerSeconds = Station.FireworkStaggerSeconds,
			HeightVariance = Station.FireworkHeightVariance,
			StartHeight = Station.FireworkStartHeight,
			LaunchStuds = Station.FireworkLaunchStuds,
			LaunchSeconds = Station.FireworkLaunchSeconds,
			BurstSeconds = Station.FireworkBurstSeconds,
			FlySeconds = Station.FireworkFlySeconds,
		})
	end
end

local function CloseMenu(ToolName)
	local State = Stations[ToolName]
	if not State or not State.IsOpen or not State.Menu then
		return
	end
	Notify.MenuClose()
	State.IsOpen = false

	TweenService:Create(State.Menu, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
		{ Position = State.RestPosition + UDim2.fromScale(0, 0.35) }):Play()

	task.delay(0.18, function()
		if not State.IsOpen and State.Menu and State.Menu.Parent then
			State.Menu.Visible = false
			State.Menu.Position = State.RestPosition
		end
	end)
end

local function OpenMenu(ToolName)
	local State = Stations[ToolName]
	if not State or State.IsOpen or not State.Menu then
		return
	end
	State.IsOpen = true

	Notify.MenuOpen()

	Render(ToolName)
	State.Menu.Position = State.RestPosition + UDim2.fromScale(0, 0.35)
	State.Menu.Visible = true
	TweenService:Create(State.Menu, TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ Position = State.RestPosition }):Play()
end

local function IsAtStation(Station)
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return false
	end

	local Pad = GetStationPad(Station)
	if not Pad then
		return false
	end

	return (Root.Position - Pad.Position).Magnitude <= (ToolUpgradeConfig.OpenRange or 6)
end

local function BindMenus()
	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local GameUI = PlayerGui:WaitForChild("GameUI", 15)
	if not GameUI then
		return
	end

	Stations = {}

	for ToolName, Station in pairs(ToolUpgradeConfig.Stations or {}) do
		local Menu = GameUI:FindFirstChild(Station.MenuName)
		if Menu then
			local State = { Menu = Menu, RestPosition = Menu.Position, IsOpen = false }
			Stations[ToolName] = State

			Menu.Visible = false

			local Close = Menu:FindFirstChild("Close")
			if Close then
				MenuController.Buttonize(Close, Close)
				Close.Activated:Connect(function()
					Suppressed[ToolName] = true
					CloseMenu(ToolName)
				end)
			end

			local Upgrade = Menu.Inner.Left:FindFirstChild("Upgrade")
			local Button = Upgrade and Upgrade:FindFirstChild("ActualButton")
			if Button then
				MenuController.Buttonize(Button, Upgrade)
				Button.Activated:Connect(function()
					if not Remote then
						return
					end

					local Ok, Result = pcall(function()
						return Remote:InvokeServer(ToolName)
					end)

					if Ok and type(Result) == "table" and Result.Ok then
						CelebrateUpgrade(ToolName, Station, Upgrade)
					end

					-- Re-rendered either way: a refusal should show current state, not a stale price.
					Render(ToolName)
				end)
			end

			Render(ToolName)
		end
	end
end

function ToolUpgradeController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	if ToolUpgradeConfig.Enabled == false then
		return
	end

	task.spawn(function()
		local Communication = ReplicatedStorage:WaitForChild("Communication")
		Remote = Communication:WaitForChild("GAME"):WaitForChild("Tools"):WaitForChild("UpgradeTool")

		BindMenus()

		local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
		PlayerGui.ChildAdded:Connect(function(Child)
			if Child.Name == "GameUI" then
				task.defer(BindMenus)
			end
		end)

		-- Levels are replicated, so the panels follow a purchase without being told twice.
		for _, Station in pairs(ToolUpgradeConfig.Stations or {}) do
			PlayerDataClient.BindToUpdate(Station.DataKey):Connect(function()
				for ToolName in pairs(Stations) do
					Render(ToolName)
				end
			end)
		end

		PlayerDataClient.BindToUpdate("Wallet"):Connect(function()
			for ToolName in pairs(Stations) do
				Render(ToolName)
			end
		end)

		RunService.Heartbeat:Connect(function(DeltaTime)
			CheckAccumulator += DeltaTime
			if CheckAccumulator < 0.2 then
				return
			end
			CheckAccumulator = 0

			for ToolName, Station in pairs(ToolUpgradeConfig.Stations or {}) do
				if Stations[ToolName] then
					Gates[ToolName] = Gates[ToolName] or MenuGate.New()
					if Gates[ToolName]:ShouldBeOpen(IsAtStation(Station)) then
						if not Suppressed[ToolName] then
							OpenMenu(ToolName)
						end
					else
						-- Leaving re-arms this stand, so walking back opens it again. "Leaving" means
						-- longer than the gate's grace, not a single poll.
						Suppressed[ToolName] = nil
						CloseMenu(ToolName)
					end
				end
			end
		end)
	end)
end

return ToolUpgradeController
