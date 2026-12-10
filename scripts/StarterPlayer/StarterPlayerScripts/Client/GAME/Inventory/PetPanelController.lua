-- PetPanelController.luau
-- The inventory's Pets section (v3.9.342): follow slots on the left, every pet you own on the right, each as
-- a card with the pet itself moving in 3D. Built like EnchantmentPanelController, and InventoryController
-- swaps it in the same way.
--
-- STATE comes from attributes PetService mirrors (EggConfig.ListAttribute "uid:PetId:Place,...", and
-- EggConfig.FollowSlotsAttribute). Every change goes to the server and the panel redraws when they move.
--
--   Click a pet           follow it in the first free slot, or stop it following
--   Click a filled slot   stop that pet following
--   Click the next locked slot   buy it with Cash
--   A pet roaming the Animal Farm is BLACKED OUT here (the farm menu takes it off there), and vice versa.
--
-- UI CONTRACT (InventoryMenu.Inner.PetPanel - a copy of EnchantPanel):
--   SlotsPanel.SlotHold.Slot<N>     Empty, View (ViewportFrame), Locked.Price.{Currency,Amount}, ActualButton
--   OwnedScroll.Hold.PetTemplate    View, Label, Rarity, Count, SelectedIcon, Blackout.Text, ActualButton
--
-- API:
--   PetPanelController.Init(Menu)
--   PetPanelController.Refresh()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ClientRoot = script.Parent.Parent.Parent
local MenuController = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("MenuController"))
local ToastsService = require(Shared:WaitForChild("RIVET"):WaitForChild("UX"):WaitForChild("ToastsService"))
local ValueFormatUtils = require(Shared:WaitForChild("RIVET"):WaitForChild("Formatting"):WaitForChild("ValueFormatUtils"))
local EggConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("EggConfig"))
local RarityConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("RarityConfig"))
local InventoryHintController = require(script.Parent:WaitForChild("InventoryHintController"))

local PetPanelController = {}

local LocalPlayer = Players.LocalPlayer
local HoverScale = 1.06
local ButtonOptions = { IconRotation = false }
local CashIcon = "rbxassetid://94302028312083"
local GREEN = Color3.fromRGB(85, 220, 110)
local RED = Color3.fromRGB(255, 75, 78)

local Panel = nil
local Menu = nil
local Bound = false
local Remotes = nil
local InFlight = false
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
-- State
-- ---------------------------------------------------------------------------------------------

local function GetState()
	local Pets = {}
	local Following = {}
	local Raw = LocalPlayer:GetAttribute(EggConfig.ListAttribute)
	if type(Raw) == "string" then
		for Item in Raw:gmatch("[^,]+") do
			local Uid, PetId, Place = Item:match("^(%d+):([^:]+):?(.*)$")
			if Uid and EggConfig.Pets[PetId] then
				local Entry = { Uid = tonumber(Uid), Id = PetId, Place = Place ~= "" and Place or nil }
				table.insert(Pets, Entry)
				if Entry.Place == "Follow" then
					table.insert(Following, Entry)
				end
			end
		end
	end
	table.sort(Following, function(A, B)
		return A.Uid < B.Uid
	end)
	return {
		Pets = Pets,
		Following = Following,
		Slots = math.max(1, tonumber(LocalPlayer:GetAttribute(EggConfig.FollowSlotsAttribute)) or 1),
	}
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

local function PetName(PetId)
	local Info = EggConfig.Pets[PetId]
	return Info and Info.DisplayName or PetId
end

local function ToggleFollow(Entry)
	if Entry.Place == "Farm" then
		PlaySound("MenuCancel")
		Toast("This pet is roaming the Animal Farm - take it off there first")
		return
	end
	local Want = Entry.Place ~= "Follow" and "Follow" or ""
	local Result = Request("SetPetPlace", Entry.Uid, Want)
	if not Result then
		return
	end
	if Result.Ok then
		PlaySound(Want == "Follow" and "Upgrade_1" or "MenuCancel")
		Toast((Want == "Follow" and "Now following you: " or "Stopped following: ") .. PetName(Entry.Id), GREEN)
	elseif Result.Error == "Full" then
		PlaySound("MenuCancel")
		Toast("All follow slots are full - unequip one or unlock another slot")
	elseif Result.Error == "InUse" then
		PlaySound("MenuCancel")
		Toast("This pet is roaming the Animal Farm - take it off there first")
	end
end

local function BuySlot(Index)
	local Result = Request("BuyFollowSlot", Index)
	if not Result then
		return
	end
	if Result.Ok then
		PlaySound("Upgrade_X")
		Toast("Follow slot unlocked!", GREEN)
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
-- 3D pets in the cards
-- ---------------------------------------------------------------------------------------------

local Views = {} -- ViewportFrame -> { Model, Base, Phase }
local Sunbursts = {} -- every Sunburst image in the panel (cards and slots), turned by StartSway

-- SUNBURST COLOUR: white rays on a coloured card; on a pale card (Common) the rays take the rarity's strong
-- colour instead, since white on white disappears. Slots wear the pet's rarity now, so they follow the same
-- rule as the cards.
local function TintSunburst(Frame, PetId)
	local Burst = Frame:FindFirstChild("Sunburst")
	local Info = PetId and EggConfig.Pets[PetId]
	if not Burst or not Info then
		return
	end
	local Tier = RarityConfig.Get(Info.Rarity or RarityConfig.Default)
	local Keys = Tier.CardGradient.Keypoints
	local _, Saturation = Keys[#Keys].Value:ToHSV()
	if Saturation < 0.25 then
		Burst.ImageColor3 = Keys[1].Value
	else
		Burst.ImageColor3 = Color3.new(1, 1, 1)
	end
	Burst.ImageTransparency = 0
end

local function TrackSunburst(Frame)
	local Burst = Frame:FindFirstChild("Sunburst")
	if Burst then
		table.insert(Sunbursts, Burst)
		Burst.Destroying:Connect(function()
			local Index = table.find(Sunbursts, Burst)
			if Index then
				table.remove(Sunbursts, Index)
			end
		end)
	end
end

local function GameAssets()
	return ReplicatedStorage:WaitForChild("Assets"):WaitForChild("GAME")
end

-- SITTING, WITH A PET NOW AND THEN (v3.9.354): each pet sits on a loop, and every ~15 seconds plays its
-- Pet animation once over the top (StartSway times it). Returns the Pet track for that.
local function PlayPetAnimation(Pet, PetId)
	local Folder = Pet:FindFirstChild("Animations")
	local Controller = Pet:FindFirstChildWhichIsA("AnimationController", true) or Pet:FindFirstChildWhichIsA("Humanoid", true)
	if not (Folder and Controller) then
		return nil
	end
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
	return Load("Pet", false, Enum.AnimationPriority.Action)
end

-- Puts PetId into the ViewportFrame (or clears it with nil). Kept when the same pet is asked for again.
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
	if not Pet.PrimaryPart then
		Pet.PrimaryPart = Pet:FindFirstChild("HumanoidRootPart") or Pet:FindFirstChildWhichIsA("BasePart", true)
	end
	-- Facing the camera, turned a fixed 25 degrees so the walking legs read (v3.9.353: no more swaying).
	Pet:PivotTo(CFrame.Angles(0, math.pi + math.rad(25), 0))
	-- A FLYING pet (the Owl, v3.9.392) rides its body 3.5 studs above the root on the Root>Main C0 lift. Its
	-- parts are STORED unlifted, so the bounding box below centres the unlifted pose - then the joints solve
	-- in the WorldModel and the body floats out of the top of the camera, leaving an empty card. The root
	-- joint is reset to the stored pose here; a no-op for every pet without a lift.
	local RootPart = Pet:FindFirstChild("HumanoidRootPart")
	if RootPart then
		for _, Joint in ipairs(Pet:GetDescendants()) do
			if Joint:IsA("Motor6D") and Joint.Part0 == RootPart and Joint.Part1 then
				Joint.C0 = RootPart.CFrame:ToObjectSpace(Joint.Part1.CFrame) * Joint.C1
			end
		end
	end
	local Centre, Size = Pet:GetBoundingBox()
	Pet:PivotTo(CFrame.new(-Centre.Position) * Pet:GetPivot())
	Pet.Parent = World
	local PetTrack = PlayPetAnimation(Pet, PetId)

	local Camera = Instance.new("Camera")
	Camera.FieldOfView = 40
	local Reach = math.max(Size.X, Size.Y, Size.Z)
	Camera.CFrame = CFrame.lookAt(Vector3.new(0, Reach * 0.2, Reach * 1.35), Vector3.new(0, Reach * 0.02, 0))
	Camera.Parent = View
	View.CurrentCamera = Camera
	-- The first Pet animation comes 4-15s in, so a grid of cards never does it all at once.
	Views[View] = { Model = Pet, Base = Pet:GetPivot(), PetTrack = PetTrack, NextPet = os.clock() + 4 + math.random() * 11 }
end

-- The pets sway gently side to side (their own animation plays on top); only while the menu is open.
local function StartSway()
	RunService.RenderStepped:Connect(function()
		if not (Panel and Panel.Visible and Menu and Menu.Visible) then
			return
		end
		local T = os.clock()
		-- Every sunburst in the panel turns slowly (one turn every 12 seconds).
		local Spin = (T * 30) % 360
		for _, Burst in ipairs(Sunbursts) do
			if Burst.Visible then
				Burst.Rotation = Spin
			end
		end
		-- The pets hold their angle and sit; each plays its Pet animation every ~15 seconds (v3.9.354).
		for View, Info in pairs(Views) do
			if not View.Parent or not Info.Model.Parent then
				Views[View] = nil
			elseif View.Visible and Info.PetTrack and T >= Info.NextPet then
				Info.PetTrack:Play(0.15)
				Info.NextPet = T + 15 + math.random() * 3
			end
		end
	end)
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

local function BindHover(Cell, Title, Description)
	local Key = tostring(Title) .. "|" .. tostring(Description)
	if Cell:GetAttribute("HoverKey") == Key then
		return
	end
	Cell:SetAttribute("HoverKey", Key)
	InventoryHintController.BindText(Cell, Title, Description, "Pet")
end

local function Pop(Frame, From)
	local Scale = Frame:FindFirstChildOfClass("UIScale")
	if not Scale then
		return
	end
	Scale.Scale = From or 0.6
	TweenService:Create(Scale, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 }):Play()
end

local function RenderSlot(Frame, Index, State)
	local Slot = EggConfig.FollowSlots[Index]
	if not Slot then
		Frame.Visible = false
		return
	end
	Frame.Visible = true
	local Unlocked = Index <= State.Slots
	local Entry = Unlocked and State.Following[Index] or nil
	ApplyLook(Frame, Unlocked)
	-- A FILLED SLOT WEARS ITS PET'S RARITY (v3.9.348), the same card look as the pet's card in the grid;
	-- empty and locked slots keep the slot's own look (ApplyLook above).
	if Entry then
		local Tier = RarityConfig.Get(EggConfig.Pets[Entry.Id].Rarity or RarityConfig.Default)
		local Gradient = Frame:FindFirstChildOfClass("UIGradient")
		if Gradient then
			Gradient.Color = Tier.CardGradient
			Gradient.Rotation = Tier.CardGradientRotation or -90
		end
		local Stroke = Frame:FindFirstChildOfClass("UIStroke")
		if Stroke and Tier.CardStroke then
			Stroke.Color = Tier.CardStroke
		end
	end

	local Locked = Frame:FindFirstChild("Locked")
	if Locked then
		Locked.Visible = not Unlocked
		local Price = Locked:FindFirstChild("Price")
		if Price then
			Price.Currency.Image = CashIcon
			Price.Amount.Text = ValueFormatUtils.FormatCompactNumber(Slot.Cost or 0)
		end
	end
	local Empty = Frame:FindFirstChild("Empty")
	if Empty then
		Empty.Visible = Unlocked and Entry == nil
	end
	local Sunburst = Frame:FindFirstChild("Sunburst")
	if Sunburst then
		Sunburst.Visible = Entry ~= nil
		TintSunburst(Frame, Entry and Entry.Id)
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
	Frame:SetAttribute("Uid", Entry and Entry.Uid or nil)

	if Entry then
		BindHover(Frame, PetName(Entry.Id), (EggConfig.Pets[Entry.Id].Perk or "") .. "\nClick to stop following.")
	elseif Unlocked then
		BindHover(Frame, "Empty Slot", "Click a pet on the right to have it follow you.")
	else
		BindHover(Frame, "Locked Slot", "Click to unlock for $" .. ValueFormatUtils.FormatCompactNumber(Slot.Cost or 0) .. ".")
	end
end

local Cells = {} -- uid -> cell

-- ---------------------------------------------------------------------------------------------
-- DELETE MODE (v3.9.365): the trash button beside the search bar. Tap pets to select them (a red X over a
-- greyed card), then "Delete Pets (N)" - pressed once it asks "Are you sure?" for a few seconds, pressed
-- again it deletes. Pets following you or roaming the farm cannot be selected. Cancel, switching tab or
-- closing the menu leaves delete mode. The server (PetService.DeletePets) checks everything again.
-- ---------------------------------------------------------------------------------------------

local DeleteMode = false
local Selected = {} -- uid -> true
local ConfirmUntil = 0
local ConfirmSeconds = 3
local GridBaseSize = nil -- OwnedScroll's size outside delete mode (it shrinks to make room for the bar)
local DeleteBarHeight = 0.14

local function SelectedList()
	local List = {}
	for Uid in pairs(Selected) do
		table.insert(List, Uid)
	end
	table.sort(List)
	return List
end

local function UpdateDeleteBar()
	local Bar = Panel and Panel:FindFirstChild("DeleteBar")
	local Button = Bar and Bar:FindFirstChild("DeleteSelected")
	if not Button then
		return
	end
	local Count = #SelectedList()
	Button.TextLabel.Text = (os.clock() < ConfirmUntil and Count > 0) and "Are you sure?" or ("Delete Pets (" .. Count .. ")")
end

local function SetDeleteMode(On)
	if not Panel then
		return
	end
	DeleteMode = On == true
	table.clear(Selected)
	ConfirmUntil = 0
	local Bar = Panel:FindFirstChild("DeleteBar")
	if Bar then
		Bar.Visible = DeleteMode
	end
	local Scroll = Panel:FindFirstChild("OwnedScroll")
	if Scroll and GridBaseSize then
		Scroll.Size = DeleteMode
			and UDim2.new(GridBaseSize.X.Scale, GridBaseSize.X.Offset, GridBaseSize.Y.Scale - DeleteBarHeight, GridBaseSize.Y.Offset)
			or GridBaseSize
	end
	UpdateDeleteBar()
	PetPanelController.Refresh()
end

local function ToggleSelect(Entry)
	if Entry.Place ~= nil then
		PlaySound("MenuCancel")
		Toast("Unequip this pet first")
		return
	end
	Selected[Entry.Uid] = not Selected[Entry.Uid] or nil
	ConfirmUntil = 0
	PlaySound(Selected[Entry.Uid] and "MenuClick" or "MenuCancel")
	PetPanelController.Refresh()
end

local function DeleteSelected()
	local List = SelectedList()
	if #List == 0 then
		PlaySound("MenuCancel")
		Toast("Tap pets to select them first")
		return
	end
	-- First press: ask. Second press within ConfirmSeconds: delete.
	if os.clock() >= ConfirmUntil then
		ConfirmUntil = os.clock() + ConfirmSeconds
		UpdateDeleteBar()
		task.delay(ConfirmSeconds + 0.05, UpdateDeleteBar)
		return
	end
	ConfirmUntil = 0
	local Result = Request("DeletePets", List)
	if not Result then
		return
	end
	if Result.Ok then
		local Count = tonumber(Result.Deleted) or #List
		PlaySound("MenuCancel")
		Toast("Deleted " .. Count .. " pet" .. (Count == 1 and "" or "s"), GREEN)
		SetDeleteMode(false)
	else
		PlaySound("MenuCancel")
		Toast(Result.Error == "InUse" and "Unequip those pets first" or "Could not delete those pets")
		table.clear(Selected)
		PetPanelController.Refresh()
	end
end

local function BuildCell(Hold, Template, Entry)
	local Info = EggConfig.Pets[Entry.Id]
	local Cell = Template:Clone()
	Cell.Name = "Pet_" .. Entry.Uid
	Cell.Visible = true

	local Label = Cell:FindFirstChild("Label")
	if Label then
		Label.Text = Info.DisplayName
	end
	-- RARITY LOOK (v3.9.346): the game's own RarityConfig tiers - the same card gradient, outline and rarity
	-- word colours the Mystery Shop, Merchant and Rewards cards use. The ROOT gradient and stroke are painted,
	-- not the BackgroundGradient overlay (a dotted texture at 0.65 transparency that would wash it out).
	local Tier = RarityConfig.Get(Info.Rarity or RarityConfig.Default)
	local Rarity = Cell:FindFirstChild("Rarity")
	if Rarity then
		Rarity.Text = Info.Rarity or "Common"
		Rarity.TextColor3 = Color3.new(1, 1, 1)
		local Gradient = Rarity:FindFirstChildOfClass("UIGradient") or Instance.new("UIGradient")
		Gradient.Color = Tier.TextGradient
		Gradient.Rotation = Tier.TextGradientRotation or 90
		Gradient.Parent = Rarity
		local TextStroke = Rarity:FindFirstChildOfClass("UIStroke")
		if TextStroke and Tier.TextStroke then
			TextStroke.Color = Tier.TextStroke
		end
	end
	local CardGradient = Cell:FindFirstChildOfClass("UIGradient")
	if CardGradient then
		CardGradient.Color = Tier.CardGradient
		CardGradient.Rotation = Tier.CardGradientRotation or -90
	end
	local CardStroke = Cell:FindFirstChildOfClass("UIStroke")
	if CardStroke and Tier.CardStroke then
		CardStroke.Color = Tier.CardStroke
	end
	local Count = Cell:FindFirstChild("Count", true)
	if Count then
		Count.Visible = false
	end

	local Actual = Cell:FindFirstChild("ActualButton")
	if Actual then
		MenuController.Buttonize(Actual, Cell:FindFirstChildOfClass("UIScale") or Cell, HoverScale, ButtonOptions)
		Actual.Activated:Connect(function()
			-- The latest state, not the one this cell was built with. In delete mode a tap selects instead.
			for _, Now in ipairs(GetState().Pets) do
				if Now.Uid == Entry.Uid then
					if DeleteMode then
						ToggleSelect(Now)
					else
						ToggleFollow(Now)
					end
					return
				end
			end
		end)
	end
	BindHover(Cell, Info.DisplayName, Info.Perk or "")

	Cell.Parent = Hold
	TrackSunburst(Cell)
	TintSunburst(Cell, Entry.Id)
	local View = Cell:FindFirstChild("View")
	if View then
		ShowPet(View, Entry.Id)
	end
	Pop(Cell, 0.6)
	return Cell
end

-- SEARCH (v3.9.364): the inventory's search bar, passed in lower-cased and trimmed. Kept between calls so a
-- redraw from equipping a pet keeps the filter. Matches the pet's name, rarity or perk text.
local Search = ""

local function Matches(Entry)
	if Search == "" then
		return true
	end
	local Info = EggConfig.Pets[Entry.Id]
	local Text = string.lower((Info.DisplayName or Entry.Id) .. " " .. (Info.Rarity or "") .. " " .. (Info.Perk or ""))
	return string.find(Text, Search, 1, true) ~= nil
end

function PetPanelController.Refresh(SearchText)
	if not Panel then
		return
	end
	if type(SearchText) == "string" then
		Search = SearchText
	end
	local State = GetState()

	for _, Child in ipairs(Panel.SlotsPanel.SlotHold:GetChildren()) do
		local Index = tonumber(Child.Name:match("^Slot(%d+)$"))
		if Index then
			RenderSlot(Child, Index, State)
		end
	end

	local Hold = Panel.OwnedScroll.Hold
	local Template = Hold:FindFirstChild("PetTemplate")
	local Have = {}
	for _, Entry in ipairs(State.Pets) do
		Have[Entry.Uid] = Entry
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
			-- Following first, then rarer first, then oldest first.
			Cell.LayoutOrder = (Entry.Place == "Follow" and 0 or 1) * 1000000 + (Info.Order or 99) * 10000 + Entry.Uid
			-- (FollowIcon, not "Selected": that name is the delete selection - v3.9.367 fix for the clash that
			-- broke this loop after the first card.)
			local FollowIcon = Cell:FindFirstChild("SelectedIcon")
			if FollowIcon then
				FollowIcon.Visible = Entry.Place == "Follow"
			end
			local Blackout = Cell:FindFirstChild("Blackout")
			if Blackout then
				Blackout.Visible = Entry.Place == "Farm"
			end
			-- SUNBURST behind the pet (v3.9.347), except on pets roaming the farm.
			local Sunburst = Cell:FindFirstChild("Sunburst")
			if Sunburst then
				Sunburst.Visible = Entry.Place ~= "Farm"
			end
			-- Selected for deleting: a red X over the greyed card. A pet that got equipped meanwhile drops out.
			if Selected[Entry.Uid] and (Entry.Place ~= nil or not DeleteMode) then
				Selected[Entry.Uid] = nil
			end
			local Marked = DeleteMode and Selected[Entry.Uid] == true
			local Mark = Cell:FindFirstChild("DeleteMark")
			if Mark then
				Mark.Visible = Marked
			end
			local Dim = Cell:FindFirstChild("SelectDim")
			if Dim then
				Dim.Visible = Marked
			end
		end
	end

	-- Cards that don't match the search are hidden (the grid closes up around them).
	local Shown = 0
	for _, Entry in ipairs(State.Pets) do
		local Cell = Cells[Entry.Uid]
		if Cell then
			local Show = Matches(Entry)
			Cell.Visible = Show
			if Show then
				Shown += 1
			end
		end
	end

	local Empty = Panel:FindFirstChild("Empty")
	if Empty then
		if #State.Pets == 0 then
			Empty.Text = "No pets yet - hatch an egg at the Animal Farm"
		elseif Shown == 0 then
			Empty.Text = "No pets match your search"
		end
		Empty.Visible = Shown == 0
	end
	if DeleteMode then
		UpdateDeleteBar() -- the live count on "Delete Pets (N)"
	end
end

local function BindSlots()
	local Hold = Panel.SlotsPanel.SlotHold
	for Index = 1, #EggConfig.FollowSlots do
		local Frame = Hold:FindFirstChild("Slot" .. Index)
		if Frame then
			TrackSunburst(Frame)
		end
		local Actual = Frame and Frame:FindFirstChild("ActualButton")
		if Actual then
			MenuController.Buttonize(Actual, Frame:FindFirstChildOfClass("UIScale") or Frame, HoverScale, ButtonOptions)
			Actual.Activated:Connect(function()
				local State = GetState()
				if Index > State.Slots then
					BuySlot(Index)
					return
				end
				local Entry = State.Following[Index]
				if Entry then
					ToggleFollow(Entry)
				else
					Toast("Click a pet on the right to have it follow you", GREEN)
				end
			end)
		end
	end
end

local function StartSpin()
	local Clip = Panel.SlotsPanel:FindFirstChild("SpinClip")
	local Image = Clip and Clip:FindFirstChild("SpinBackground")
	if not Image then
		return
	end
	RunService.RenderStepped:Connect(function(DeltaTime)
		if not Panel.Visible or not (Menu and Menu.Visible) then
			return
		end
		local Speed = Image:GetAttribute("SpinSpeed") or 10
		Image.Rotation = (Image.Rotation + Speed * DeltaTime) % 360
	end)
end

function PetPanelController.Init(InventoryMenu)
	Menu = InventoryMenu
	Panel = Menu and Menu.Inner:FindFirstChild("PetPanel")
	if not Panel or Bound then
		return
	end
	Bound = true

	local Folder = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Pets")
	Remotes = {
		SetPetPlace = Folder:WaitForChild("SetPetPlace"),
		BuyFollowSlot = Folder:WaitForChild("BuyFollowSlot"),
		DeletePets = Folder:WaitForChild("DeletePets"),
	}

	-- DELETE MODE wiring (v3.9.365).
	local Scroll = Panel:FindFirstChild("OwnedScroll")
	GridBaseSize = Scroll and Scroll.Size or nil
	local Trash = Menu.Inner:FindFirstChild("PetDeleteButton")
	local TrashButton = Trash and Trash:FindFirstChild("ActualButton")
	if TrashButton then
		MenuController.Buttonize(TrashButton, Trash:FindFirstChildOfClass("UIScale") or Trash, HoverScale, ButtonOptions)
		TrashButton.Activated:Connect(function()
			PlaySound(DeleteMode and "MenuCancel" or "MenuClick")
			SetDeleteMode(not DeleteMode)
		end)
		InventoryHintController.BindText(Trash, "Delete Pets", "Select pets to delete them.", "Pet")
	end
	local Bar = Panel:FindFirstChild("DeleteBar")
	if Bar then
		Bar.Visible = false
		for Name, Handler in pairs({
			DeleteSelected = function()
				task.spawn(DeleteSelected)
			end,
			Cancel = function()
				PlaySound("MenuCancel")
				SetDeleteMode(false)
			end,
		}) do
			local Button = Bar:FindFirstChild(Name)
			local Actual = Button and Button:FindFirstChild("ActualButton")
			if Actual then
				MenuController.Buttonize(Actual, Button:FindFirstChildOfClass("UIScale") or Button, HoverScale, ButtonOptions)
				Actual.Activated:Connect(Handler)
			end
		end
	end
	-- Leaving the tab or closing the menu leaves delete mode.
	local function LeaveIfHidden()
		if DeleteMode and not (Panel.Visible and Menu.Visible) then
			SetDeleteMode(false)
		end
	end
	Panel:GetPropertyChangedSignal("Visible"):Connect(LeaveIfHidden)
	Menu:GetPropertyChangedSignal("Visible"):Connect(LeaveIfHidden)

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
	local Cell = Panel.OwnedScroll.Hold:FindFirstChild("PetTemplate")
	if Cell then
		Cell.Visible = false
	end

	BindSlots()
	-- v3.9.344: the Following background is a static image (SpinClip.SpinBackground), so no StartSpin here.
	StartSway()

	-- SQUARE CARDS, 3 PER ROW (v3.9.343). A grid cannot pair a scale width with a matching height (scale Y
	-- is measured against the growing canvas), so the height is set in pixels from the measured width and
	-- redone when the panel resizes - the same fix as the item grid's GridSquarer.
	local Grid = Panel.OwnedScroll.Hold:FindFirstChildOfClass("UIGridLayout")
	local GridHold = Panel.OwnedScroll.Hold
	local function Square()
		local Width = GridHold.AbsoluteSize.X
		if not Grid or Width <= 0 then
			return
		end
		local Cell = math.floor(Width * Grid.CellSize.X.Scale + 0.5)
		local Gap = math.floor(Width * Grid.CellPadding.X.Scale + 0.5)
		if Grid.CellSize.Y.Offset ~= Cell then
			Grid.CellSize = UDim2.new(Grid.CellSize.X.Scale, 0, 0, Cell)
		end
		if Grid.CellPadding.Y.Offset ~= Gap then
			Grid.CellPadding = UDim2.new(Grid.CellPadding.X.Scale, 0, 0, Gap)
		end
	end
	GridHold:GetPropertyChangedSignal("AbsoluteSize"):Connect(Square)
	Square()

	for _, Attribute in ipairs({ EggConfig.ListAttribute, EggConfig.FollowSlotsAttribute }) do
		LocalPlayer:GetAttributeChangedSignal(Attribute):Connect(function()
			if Panel.Visible then
				PetPanelController.Refresh()
			end
		end)
	end
end

return PetPanelController
