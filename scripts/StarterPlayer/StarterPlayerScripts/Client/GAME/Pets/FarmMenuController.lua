-- FarmMenuController.luau
-- The Animal Farm menu (v3.9.369), opened from a "Farm" prompt on the barn's BarnVisual pad (tagged
-- FarmBarn). Built from the inventory's Pets tab: farm slots on the left, every pet as a card on the right.
--
--   Tap a pet card        put it on the farm (first free slot), or take it off
--   Tap a filled slot     take that pet off the farm
--   Tap the next locked   buy it with Robux (MarketInfo.Products.FarmSlot - one slot per purchase)
--   Collect All           pays out Farm Storage (FarmService)
--   A pet following you is BLACKED OUT here ("FOLLOWING") - the inventory takes it off - and vice versa.
--
-- Each farm slot shows a countdown to that pet's next dig, from the FarmProgress attribute.
--
-- UI: GameUI.FarmMenu (Inner.FarmPanel.SlotsPanel.{SlotHold.Slot1..10, CollectBar.{Storage, CollectButton}},
-- Inner.FarmPanel.OwnedScroll.Hold.PetTemplate).
--
-- API:
--   FarmMenuController.Start()
--   FarmMenuController.Open()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CONFIG = Shared:WaitForChild("CONFIG")
local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local PurchaseController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Commerce"):WaitForChild("PurchaseController"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local EggConfig = require(CONFIG:WaitForChild("Content"):WaitForChild("EggConfig"))
local FarmConfig = require(CONFIG:WaitForChild("Content"):WaitForChild("FarmConfig"))
local RarityConfig = require(CONFIG:WaitForChild("Content"):WaitForChild("RarityConfig"))
local MarketInfo = require(CONFIG:WaitForChild("Commerce"):WaitForChild("MarketInfo"))
local EnchantmentConfig = require(CONFIG:WaitForChild("Content"):WaitForChild("EnchantmentConfig"))

-- The loot banner, required when first needed (it lives in Progression and pulls in a lot).
local RewardsModule = nil
local function RewardsController()
	if RewardsModule == nil then
		local Module = ClientRoot:FindFirstChild("GAME") and ClientRoot.GAME:FindFirstChild("Progression")
		Module = Module and Module:FindFirstChild("RewardsController")
		local Ok, Loaded = pcall(function()
			return Module and require(Module)
		end)
		RewardsModule = Ok and Loaded or false
	end
	return RewardsModule or nil
end

local FarmMenuController = {}

local LocalPlayer = Players.LocalPlayer
local HoverScale = 1.06
local ButtonOptions = { IconRotation = false }
local GREEN = Color3.fromRGB(85, 220, 110)
local CashIcon = "rbxassetid://94302028312083"
local RobuxGlyph = "\u{E002}"
local RED = Color3.fromRGB(255, 75, 78)

local IsStarted = false
local Menu, Panel = nil, nil
local Remotes = nil
local InFlight = false
local Looks = nil
local Cells = {} -- uid -> card
local Views = {} -- ViewportFrame -> { PetTrack, NextPet }
local ProgressAt = 0 -- os.clock() the FarmProgress attribute last changed
local SlotPrice = nil -- Robux, fetched once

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
		ToastsService:SpawnNotification(Text, 3, Colour or RED, LocalPlayer)
	end)
end

local function Request(Name, ...)
	if InFlight or not Remotes then
		return nil
	end
	InFlight = true
	local Args = table.pack(...)
	local Ok, Result = pcall(function()
		return Remotes[Name]:InvokeServer(table.unpack(Args, 1, Args.n))
	end)
	InFlight = false
	return Ok and type(Result) == "table" and Result or { Ok = false, Error = "Failed" }
end

local function DecodeAttribute(Name)
	local Raw = LocalPlayer:GetAttribute(Name)
	if type(Raw) ~= "string" or Raw == "" then
		return {}
	end
	local Ok, Value = pcall(function()
		return HttpService:JSONDecode(Raw)
	end)
	return Ok and type(Value) == "table" and Value or {}
end

-- ---------------------------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------------------------

local function GetState()
	local Pets, OnFarm = {}, {}
	local Raw = LocalPlayer:GetAttribute(EggConfig.ListAttribute)
	if type(Raw) == "string" then
		for Item in Raw:gmatch("[^,]+") do
			local Uid, PetId, Place = Item:match("^(%d+):([^:]+):?(.*)$")
			if Uid and EggConfig.Pets[PetId] then
				local Entry = { Uid = tonumber(Uid), Id = PetId, Place = Place ~= "" and Place or nil }
				table.insert(Pets, Entry)
				if Entry.Place == "Farm" then
					table.insert(OnFarm, Entry)
				end
			end
		end
	end
	table.sort(OnFarm, function(A, B)
		return A.Uid < B.Uid
	end)
	return {
		Pets = Pets,
		OnFarm = OnFarm,
		Slots = math.clamp(tonumber(LocalPlayer:GetAttribute(FarmConfig.SlotsAttribute)) or FarmConfig.FreeSlots, FarmConfig.FreeSlots, FarmConfig.MaxSlots),
	}
end

local function PetName(PetId)
	local Info = EggConfig.Pets[PetId]
	return Info and Info.DisplayName or PetId
end

-- ---------------------------------------------------------------------------------------------
-- Actions
-- ---------------------------------------------------------------------------------------------

local function TogglePet(Entry)
	if Entry.Place == "Follow" then
		PlaySound("MenuCancel")
		Toast("This pet is following you - unequip it in your inventory first")
		return
	end
	local Want = Entry.Place == "Farm" and "" or "Farm"
	local Result = Request("SetPetPlace", Entry.Uid, Want)
	if not Result then
		return
	end
	if Result.Ok then
		PlaySound(Want == "Farm" and "Upgrade_1" or "MenuCancel")
		Toast((Want == "Farm" and "Sent to the farm: " or "Back from the farm: ") .. PetName(Entry.Id), GREEN)
	elseif Result.Error == "Full" then
		PlaySound("MenuCancel")
		Toast("All farm slots are full - take a pet off or unlock another slot")
	elseif Result.Error == "InUse" then
		PlaySound("MenuCancel")
		Toast("This pet is following you - unequip it in your inventory first")
	elseif Result.Error == "FirstDig" then
		-- Held on the farm for the pet guide's first dig (v3.9.433, FarmService.IsDigLocked). Refused with
		-- no message and no sound [Marc: "just refuse without any error message"].
		return
	end
end

-- The next locked slot: Cash ones are bought here, Robux ones through the product prompt.
local function BuySlot(Index)
	local Slot = FarmConfig.Slots[Index] or {}
	if Slot.Unlock == "Cash" then
		local Result = Request("BuyFarmSlot", Index)
		if not Result then
			return
		end
		if Result.Ok then
			PlaySound("Upgrade_X")
			Toast("Farm slot unlocked!", GREEN)
		else
			PlaySound("MenuCancel")
			Toast(Result.Error == "CannotAfford" and "Not enough Cash" or "Could not unlock that slot")
		end
		return
	end
	if not (MarketInfo.Products and MarketInfo.Products[FarmConfig.SlotProduct]) then
		Toast("Coming soon!", GREEN)
		return
	end
	pcall(PurchaseController.PromptProduct, FarmConfig.SlotProduct)
end

local function Collect()
	local Result = Request("FarmCollect")
	if not Result then
		return
	end
	if not Result.Ok then
		PlaySound("MenuCancel")
		Toast(Result.Error == "Empty" and "Nothing to collect yet - your farm pets are still digging" or "Could not collect right now")
		return
	end
	-- CLAIMED (v3.9.374): the menu closes and the rewards show in the game's loot banner - the one chests,
	-- events and packs use (RewardsController.ShowLoot). Enchantments aren't items, so each gets a toast.
	local Paid = Result.Paid or {}
	local Loot = {}
	if (Paid.Cash or 0) > 0 then
		table.insert(Loot, { Type = "Currency", Name = "Cash", Amount = Paid.Cash })
	end
	if (Paid.Gems or 0) > 0 then
		table.insert(Loot, { Type = "Currency", Name = "Gems", Amount = Paid.Gems })
	end
	local Names = {}
	for Name in pairs(Paid.Items or {}) do
		table.insert(Names, Name)
	end
	table.sort(Names)
	for _, Name in ipairs(Names) do
		table.insert(Loot, { Type = "Item", Name = Name, Amount = Paid.Items[Name] })
	end

	if Menu then
		Menu.Visible = false
	end
	PlaySound("Upgrade_X")
	if #Loot > 0 then
		local Rewards = RewardsController()
		if Rewards and Rewards.ShowLoot then
			-- 9 s (was 5, v3.9.396) [Marc: "should be on the screen a bit longer"]: a collect can pay a dozen
			-- kinds of thing, and the banner now also waits while it is being scrolled.
			pcall(Rewards.ShowLoot, Loot, "Farm Rewards!", 9)
		else
			Toast("Farm rewards collected!", GREEN)
		end
	end
	for Index, Id in ipairs(Paid.Enchants or {}) do
		local Info = EnchantmentConfig.Get and EnchantmentConfig.Get(Id)
		task.delay(0.6 * Index, Toast, "Your pets dug up the " .. tostring(Info and (Info.DisplayName or Info.Name) or Id) .. " enchantment!", GREEN)
	end
end

-- ---------------------------------------------------------------------------------------------
-- 3D pets (as in the inventory: sitting, a Pet animation now and then)
-- ---------------------------------------------------------------------------------------------

local function GameAssets()
	return ReplicatedStorage:WaitForChild("Assets"):WaitForChild("GAME")
end

local function ShowPet(View, PetId)
	if View:GetAttribute("PetId") == PetId then
		return
	end
	View:SetAttribute("PetId", PetId)
	View:ClearAllChildren()
	Views[View] = nil
	if not PetId then
		return
	end
	local Template = EggConfig.FindPetModel(GameAssets(), PetId)
	if not Template then
		return
	end
	local World = Instance.new("WorldModel")
	World.Parent = View
	local Pet = Template:Clone()
	for _, Part in ipairs(Pet:GetDescendants()) do
		if Part:IsA("BasePart") then
			Part.Anchored = true
			Part.CanCollide = false
			Part.CastShadow = false
		elseif Part:IsA("LuaSourceContainer") then
			Part:Destroy()
		end
	end
	-- A FLYING pet (the Owl) is stored unlifted but rides 3.5 studs up on its root joint, so it floated out
	-- of the card once the joints solved. Reset to the stored pose (v3.9.392; no-op for every other pet).
	local RootPart = Pet:FindFirstChild("HumanoidRootPart")
	if RootPart then
		for _, Joint in ipairs(Pet:GetDescendants()) do
			if Joint:IsA("Motor6D") and Joint.Part0 == RootPart and Joint.Part1 then
				Joint.C0 = RootPart.CFrame:ToObjectSpace(Joint.Part1.CFrame) * Joint.C1
			end
		end
	end
	Pet:PivotTo(CFrame.Angles(0, math.pi + math.rad(25), 0))
	local Centre, Size = Pet:GetBoundingBox()
	Pet:PivotTo(CFrame.new(-Centre.Position) * Pet:GetPivot())
	Pet.Parent = World
	local PetTrack = nil
	local Folder = Pet:FindFirstChild("Animations")
	local Controller = Pet:FindFirstChildWhichIsA("AnimationController", true) or Pet:FindFirstChildWhichIsA("Humanoid", true)
	if Folder and Controller then
		local Animator = Controller:FindFirstChildOfClass("Animator") or Instance.new("Animator")
		Animator.Parent = Controller
		local Root = Pet:FindFirstChild("HumanoidRootPart") or Pet.PrimaryPart
		for _, Part in ipairs(Pet:GetDescendants()) do
			if Part:IsA("BasePart") and Part ~= Root then
				Part.Anchored = false
			end
		end
		local function Load(Name, Looped, Priority)
			local Animation = Folder:FindFirstChild(Name)
			if not (Animation and Animation:IsA("Animation")) then
				return nil
			end
			local Ok, Track = pcall(function()
				return Animator:LoadAnimation(Animation)
			end)
			if Ok and Track then
				Track.Looped = Looped
				Track.Priority = Priority
				return Track
			end
			return nil
		end
		local Sit = Load("Sit", true, Enum.AnimationPriority.Idle)
		if Sit then
			Sit:Play(0.1)
		end
		PetTrack = Load("Pet", false, Enum.AnimationPriority.Action)
	end
	local Camera = Instance.new("Camera")
	Camera.FieldOfView = 40
	local Reach = math.max(Size.X, Size.Y, Size.Z)
	Camera.CFrame = CFrame.lookAt(Vector3.new(0, Reach * 0.2, Reach * 1.35), Vector3.new(0, Reach * 0.02, 0))
	Camera.Parent = View
	View.CurrentCamera = Camera
	Views[View] = { PetTrack = PetTrack, NextPet = os.clock() + 4 + math.random() * 11 }
end

local function Paint(Frame, PetId)
	local Info = PetId and EggConfig.Pets[PetId]
	local Gradient = Frame:FindFirstChildOfClass("UIGradient")
	local Stroke = Frame:FindFirstChildOfClass("UIStroke")
	if Info then
		local Tier = RarityConfig.Get(Info.Rarity or RarityConfig.Default)
		if Gradient then
			Gradient.Color = Tier.CardGradient
			Gradient.Rotation = Tier.CardGradientRotation or -90
		end
		if Stroke and Tier.CardStroke then
			Stroke.Color = Tier.CardStroke
		end
		local Burst = Frame:FindFirstChild("Sunburst")
		if Burst then
			local Keys = Tier.CardGradient.Keypoints
			local _, Saturation = Keys[#Keys].Value:ToHSV()
			Burst.ImageColor3 = Saturation < 0.25 and Keys[1].Value or Color3.new(1, 1, 1)
			Burst.ImageTransparency = 0
		end
	end
end

local function Pop(Frame, From)
	local Scale = Frame:FindFirstChildOfClass("UIScale")
	if not Scale then
		return
	end
	Scale.Scale = From or 0.6
	TweenService:Create(Scale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
end

-- ---------------------------------------------------------------------------------------------
-- Drawing
-- ---------------------------------------------------------------------------------------------

local function FormatTime(Seconds)
	Seconds = math.max(0, math.ceil(Seconds))
	return string.format("%d:%02d", math.floor(Seconds / 60), Seconds % 60)
end

local function RenderSlot(Frame, Index, State)
	local Unlocked = Index <= State.Slots
	local Entry = Unlocked and State.OnFarm[Index] or nil
	Frame:SetAttribute("Uid", Entry and Entry.Uid or nil)

	if Looks then
		local Gradient = Frame:FindFirstChildOfClass("UIGradient")
		local Stroke = Frame:FindFirstChildOfClass("UIStroke")
		if Gradient then
			Gradient.Color = Unlocked and Looks.UnlockedGradient or Looks.LockedGradient
			Gradient.Rotation = -90
		end
		if Stroke then
			Stroke.Color = Unlocked and Looks.UnlockedStroke or Looks.LockedStroke
		end
	end
	if Entry then
		Paint(Frame, Entry.Id)
	end

	local Locked = Frame:FindFirstChild("Locked")
	if Locked then
		Locked.Visible = not Unlocked
		local Price = Locked:FindFirstChild("Price")
		if Price then
			-- Only the NEXT slot shows its price - they unlock in order. Cash slots show the Cash icon and
			-- amount; Robux slots the product's Robux price.
			local Slot = FarmConfig.Slots[Index] or {}
			Price.Visible = Index == State.Slots + 1
			local IsCash = Slot.Unlock == "Cash"
			if Price:FindFirstChild("Currency") then
				Price.Currency.Visible = IsCash
				if IsCash then
					Price.Currency.Image = CashIcon
				end
			end
			if Price:FindFirstChild("Amount") then
				-- The Robux GLYPH (v3.9.429) [Marc: "what about the extra pet slot text label in the farm"] - it
				-- read "R$ 40" in letters, the one Robux price left without the game's icon.
				Price.Amount.Text = IsCash and ValueFormatUtils.FormatCompactNumber(Slot.Cost or 0)
					or (RobuxGlyph .. " " .. (SlotPrice and ValueFormatUtils.FormatCompactNumber(SlotPrice) or "..."))
			end
		end
	end
	local Empty = Frame:FindFirstChild("Empty")
	if Empty then
		Empty.Visible = Unlocked and Entry == nil
	end
	local Burst = Frame:FindFirstChild("Sunburst")
	if Burst then
		Burst.Visible = Entry ~= nil
	end
	local Timer = Frame:FindFirstChild("Timer")
	if Timer then
		Timer.Visible = Entry ~= nil
	end
	local View = Frame:FindFirstChild("View")
	if View then
		local Before = View:GetAttribute("PetId")
		View.Visible = Entry ~= nil
		ShowPet(View, Entry and Entry.Id or nil)
		if Entry and Before ~= Entry.Id then
			Pop(Frame, 0.8)
		end
	end
end

local function UpdateTimers()
	if not (Panel and Menu and Menu.Visible) then
		return
	end
	local Progress = DecodeAttribute(FarmConfig.ProgressAttribute)
	local Since = os.clock() - ProgressAt
	for _, Frame in ipairs(Panel.SlotsPanel.SlotHold:GetChildren()) do
		local Uid = Frame:IsA("Frame") and Frame:GetAttribute("Uid")
		local Timer = Uid and Frame:FindFirstChild("Timer")
		if Timer then
			local Into = (tonumber(Progress[tostring(Uid)]) or 0) + Since
			-- The countdown to this pet's next dig.
			Timer.Text = "Dig in " .. FormatTime(FarmConfig.DigSeconds - (Into % FarmConfig.DigSeconds))
		end
	end
end

local function UpdateStorage()
	local Bar = Panel and Panel.SlotsPanel:FindFirstChild("CollectBar")
	local Label = Bar and Bar:FindFirstChild("Storage")
	if not Label then
		return
	end
	local Storage = DecodeAttribute(FarmConfig.StorageAttribute)
	local Parts = {}
	if (tonumber(Storage.Cash) or 0) > 0 then
		table.insert(Parts, "$" .. ValueFormatUtils.FormatCompactNumber(Storage.Cash))
	end
	if (tonumber(Storage.Gems) or 0) > 0 then
		table.insert(Parts, Storage.Gems .. " Gems")
	end
	local Items = 0
	for _, Count in pairs(type(Storage.Items) == "table" and Storage.Items or {}) do
		Items += tonumber(Count) or 0
	end
	if Items > 0 then
		table.insert(Parts, Items .. " item" .. (Items == 1 and "" or "s"))
	end
	local Enchants = type(Storage.Enchants) == "table" and #Storage.Enchants or 0
	if Enchants > 0 then
		table.insert(Parts, Enchants .. " enchant" .. (Enchants == 1 and "" or "s") .. "!")
	end
	Label.Text = #Parts > 0 and table.concat(Parts, "  •  ") or "Nothing dug up yet"
end

local function BuildCell(Hold, Template, Entry)
	local Info = EggConfig.Pets[Entry.Id]
	local Cell = Template:Clone()
	Cell.Name = "Pet_" .. Entry.Uid
	Cell.Visible = true
	if Cell:FindFirstChild("Label") then
		Cell.Label.Text = Info.DisplayName
	end
	local Tier = RarityConfig.Get(Info.Rarity or RarityConfig.Default)
	local Rarity = Cell:FindFirstChild("Rarity")
	if Rarity then
		Rarity.Text = Info.Rarity or "Common"
		Rarity.TextColor3 = Color3.new(1, 1, 1)
		local Gradient = Rarity:FindFirstChildOfClass("UIGradient") or Instance.new("UIGradient")
		Gradient.Color = Tier.TextGradient
		Gradient.Rotation = Tier.TextGradientRotation or 90
		Gradient.Parent = Rarity
		local Stroke = Rarity:FindFirstChildOfClass("UIStroke")
		if Stroke and Tier.TextStroke then
			Stroke.Color = Tier.TextStroke
		end
	end
	Paint(Cell, Entry.Id)
	local Count = Cell:FindFirstChild("Count", true)
	if Count then
		Count.Visible = false
	end
	local Actual = Cell:FindFirstChild("ActualButton")
	if Actual then
		MenuController.Buttonize(Actual, Cell:FindFirstChildOfClass("UIScale") or Cell, HoverScale, ButtonOptions)
		Actual.Activated:Connect(function()
			for _, Now in ipairs(GetState().Pets) do
				if Now.Uid == Entry.Uid then
					TogglePet(Now)
					return
				end
			end
		end)
	end
	Cell.Parent = Hold
	if Cell:FindFirstChild("View") then
		ShowPet(Cell.View, Entry.Id)
	end
	Pop(Cell, 0.6)
	return Cell
end

local function Refresh()
	if not Panel then
		return
	end
	local State = GetState()
	for Index = 1, FarmConfig.MaxSlots do
		local Frame = Panel.SlotsPanel.SlotHold:FindFirstChild("Slot" .. Index)
		if Frame then
			RenderSlot(Frame, Index, State)
		end
	end
	local Hold = Panel.OwnedScroll.Hold
	local Template = Hold:FindFirstChild("PetTemplate")
	local Have = {}
	for _, Entry in ipairs(State.Pets) do
		Have[Entry.Uid] = true
	end
	for Uid, Cell in pairs(Cells) do
		if not Have[Uid] or not Cell.Parent then
			Cell:Destroy()
			Cells[Uid] = nil
		end
	end
	for _, Entry in ipairs(State.Pets) do
		if Template and not Cells[Entry.Uid] then
			Cells[Entry.Uid] = BuildCell(Hold, Template, Entry)
		end
		local Cell = Cells[Entry.Uid]
		if Cell then
			local Info = EggConfig.Pets[Entry.Id]
			-- On the farm first, then rarer first, then oldest.
			Cell.LayoutOrder = (Entry.Place == "Farm" and 0 or 1) * 1000000 + (Info.Order or 99) * 10000 + Entry.Uid
			local Marker = Cell:FindFirstChild("SelectedIcon")
			if Marker then
				Marker.Visible = Entry.Place == "Farm"
			end
			local Blackout = Cell:FindFirstChild("Blackout")
			if Blackout then
				Blackout.Visible = Entry.Place == "Follow"
			end
			local Burst = Cell:FindFirstChild("Sunburst")
			if Burst then
				Burst.Visible = Entry.Place ~= "Follow"
			end
		end
	end
	UpdateStorage()
	UpdateTimers()
end

-- Slots and cards stay square at any size. The 9 slots are a 3x3 grid that always fits - no scrolling
-- (v3.9.371): the cells are as big as both the width and the height allow.
local SlotColumns = 3
local function SquareGrids()
	local SlotHold = Panel.SlotsPanel.SlotHold
	local SlotGrid = SlotHold:FindFirstChildOfClass("UIGridLayout")
	local Padding = SlotHold:FindFirstChildOfClass("UIPadding")
	local InsetX = Padding and (Padding.PaddingLeft.Offset + Padding.PaddingRight.Offset) or 0
	local InsetY = Padding and (Padding.PaddingTop.Offset + Padding.PaddingBottom.Offset) or 0
	local W = SlotHold.AbsoluteSize.X - InsetX
	local H = SlotHold.AbsoluteSize.Y - InsetY
	if SlotGrid and W > 0 and H > 0 then
		local Rows = math.ceil(FarmConfig.MaxSlots / SlotColumns)
		local Gap = math.max(4, math.floor(W * 0.04))
		local Size = math.floor(math.min((W - Gap * (SlotColumns - 1)) / SlotColumns, (H - Gap * (Rows - 1)) / Rows))
		SlotGrid.CellSize = UDim2.fromOffset(Size, Size)
		SlotGrid.CellPadding = UDim2.fromOffset(Gap, Gap)
	end
	local CardHold = Panel.OwnedScroll.Hold
	local CardGrid = CardHold:FindFirstChildOfClass("UIGridLayout")
	local CW = CardHold.AbsoluteSize.X
	if CardGrid and CW > 0 then
		local Cell = math.floor(CW * CardGrid.CellSize.X.Scale + 0.5)
		local Gap = math.floor(CW * CardGrid.CellPadding.X.Scale + 0.5)
		CardGrid.CellSize = UDim2.new(CardGrid.CellSize.X.Scale, 0, 0, Cell)
		CardGrid.CellPadding = UDim2.new(CardGrid.CellPadding.X.Scale, 0, 0, Gap)
	end
end

function FarmMenuController.Open()
	if not Menu then
		return
	end
	if MenuController.CurrentUI then
		pcall(MenuController.CloseUI, MenuController.CurrentUI)
	end
	Refresh()
	Menu.Visible = true
	PlaySound("MenuPopUp")
	task.defer(SquareGrids)
end

local function BindBarn(Part)
	if not Part:IsA("BasePart") or Part:FindFirstChild("FarmPrompt") then
		return
	end
	local Prompt = Instance.new("ProximityPrompt")
	Prompt.Name = "FarmPrompt"
	Prompt.Style = Enum.ProximityPromptStyle.Custom
	Prompt:SetAttribute("RivetCustomPrompt", true)
	Prompt.ActionText = "Open Farm"
	Prompt.ObjectText = ""
	Prompt.HoldDuration = 0
	Prompt.MaxActivationDistance = 12
	Prompt.RequiresLineOfSight = false
	Prompt.KeyboardKeyCode = Enum.KeyCode.E
	Prompt.Parent = Part
	Prompt.Triggered:Connect(function(Who)
		if Who == LocalPlayer then
			FarmMenuController.Open()
		end
	end)
end

function FarmMenuController.Start()
	if IsStarted then
		return
	end
	IsStarted = true

	local GameUI = LocalPlayer:WaitForChild("PlayerGui"):WaitForChild("GameUI")
	Menu = GameUI:WaitForChild("FarmMenu", 30)
	Panel = Menu and Menu.Inner:FindFirstChild("FarmPanel")
	if not Panel then
		warn("[FarmMenu] GameUI.FarmMenu.Inner.FarmPanel is missing")
		return
	end
	Menu.Visible = false

	local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Pets")
	Remotes = {
		SetPetPlace = Folder:WaitForChild("SetPetPlace"),
		FarmCollect = Folder:WaitForChild("FarmCollect"),
		BuyFarmSlot = Folder:WaitForChild("BuyFarmSlot"),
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
	local CardTemplate = Panel.OwnedScroll.Hold:FindFirstChild("PetTemplate")
	if CardTemplate then
		CardTemplate.Visible = false
	end

	-- Slots
	for Index = 1, FarmConfig.MaxSlots do
		local Frame = Panel.SlotsPanel.SlotHold:FindFirstChild("Slot" .. Index)
		local Actual = Frame and Frame:FindFirstChild("ActualButton")
		if Actual then
			MenuController.Buttonize(Actual, Frame:FindFirstChildOfClass("UIScale") or Frame, HoverScale, ButtonOptions)
			Actual.Activated:Connect(function()
				local State = GetState()
				if Index > State.Slots then
					if Index == State.Slots + 1 then
						task.spawn(BuySlot, Index)
					else
						PlaySound("MenuCancel")
						Toast("Unlock the slots before this one first")
					end
					return
				end
				local Entry = State.OnFarm[Index]
				if Entry then
					TogglePet(Entry)
				else
					Toast("Tap a pet on the right to send it to the farm", GREEN)
				end
			end)
		end
	end

	-- Collect All, Close
	local Bar = Panel.SlotsPanel:FindFirstChild("CollectBar")
	local CollectButton = Bar and Bar:FindFirstChild("CollectButton")
	local CollectActual = CollectButton and CollectButton:FindFirstChild("ActualButton")
	if CollectActual then
		MenuController.Buttonize(CollectActual, CollectButton:FindFirstChildOfClass("UIScale") or CollectButton, HoverScale, ButtonOptions)
		CollectActual.Activated:Connect(function()
			task.spawn(Collect)
		end)
	end
	local Close = Menu:FindFirstChild("Close")
	if Close then
		MenuController.Buttonize(Close, Close, HoverScale, ButtonOptions)
		Close.Activated:Connect(function()
			if Menu.Visible then
				Menu.Visible = false
				PlaySound("MenuCancel")
			end
		end)
	end

	-- Live updates
	for _, Attribute in ipairs({ EggConfig.ListAttribute, FarmConfig.SlotsAttribute, FarmConfig.StorageAttribute }) do
		LocalPlayer:GetAttributeChangedSignal(Attribute):Connect(function()
			if Menu.Visible then
				Refresh()
			end
		end)
	end
	LocalPlayer:GetAttributeChangedSignal(FarmConfig.ProgressAttribute):Connect(function()
		ProgressAt = os.clock()
	end)
	Panel.SlotsPanel.SlotHold:GetPropertyChangedSignal("AbsoluteSize"):Connect(SquareGrids)
	Panel.OwnedScroll.Hold:GetPropertyChangedSignal("AbsoluteSize"):Connect(SquareGrids)

	local Accumulator = 0
	RunService.RenderStepped:Connect(function(DeltaTime)
		if not Menu.Visible then
			return
		end
		Accumulator += DeltaTime
		if Accumulator >= 0.5 then
			Accumulator = 0
			UpdateTimers()
		end
		local Now = os.clock()
		for View, Info in pairs(Views) do
			if not View.Parent then
				Views[View] = nil
			elseif View.Visible and Info.PetTrack and Now >= Info.NextPet then
				Info.PetTrack:Play(0.15)
				Info.NextPet = Now + 15 + math.random() * 3
			end
		end
	end)

	-- The slot price, once (Robux). From PurchaseController (v3.9.440): it fetches every product with
	-- GetProductInfoAsync on this client, so the number is what THIS player pays - Roblox Plus (10% or 20%)
	-- and regional pricing included. The old GetProductInfo here could show a Plus player the full price.
	task.spawn(function()
		local Ok = pcall(PurchaseController.FormatProductCost, FarmConfig.SlotProduct) -- waits for the prices
		local Cost = Ok and PurchaseController.ProductCosts and tonumber(PurchaseController.ProductCosts[FarmConfig.SlotProduct])
		if Cost and Cost > 0 then
			SlotPrice = Cost
			if Menu and Menu.Visible then
				Refresh()
			end
		end
	end)

	-- The barn prompt, on every island's BarnVisual.
	CollectionService:GetInstanceAddedSignal("FarmBarn"):Connect(BindBarn)
	for _, Part in ipairs(CollectionService:GetTagged("FarmBarn")) do
		BindBarn(Part)
	end
end

return FarmMenuController
