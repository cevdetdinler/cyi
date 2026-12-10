-- PetTutorialController.luau
-- THE FREE FIRST EGG AND THE PET GUIDE (v3.9.425) [Marc: "make it so the first egg you buy is free and it
-- kind of does a little tutorial telling you what they do and stuff ... once you unlock that plot. if you
-- already have it unlocked then dont have it"].
--
-- The server decides who gets it (EggService.OnPlotBought - only a player who BUYS the Animal Farm) and
-- mirrors the state onto the player as EggConfig.FirstEgg.Attribute:
--
--   Pending   the free egg is waiting -> walk them to the Grasslands Egg and press FREE
--   Hatched   hatched, guide unfinished -> pet it, then the farm
--   (none)    never offered, or Done
--
-- STREAMLINED (v3.9.506) [Marc: "how can we make the pet tutorial much better and streamlined seems a lot of
-- friction" -> "implement 1-3 and 5 now, and farm should be instant dig"]. Was ~15 steps; the pet was sent
-- to the farm first and only followed the player after Inventory > Pets > tap. Now:
--   1. the server puts the free pet on the player as it hatches (PetService.FollowNewest) - no equip steps;
--   2. petting comes next, while it is right there;
--   3. its perk is on the hatch's name tag (EggOpenController) - no perk step;
--   the farm last: open it, send the pet (taken off the player quietly first - a following pet cannot
--   go straight to the farm), it digs THE MOMENT it arrives (FirstDigSeconds 0), collect, and the guide
--   puts it back on the player - no wait, no "bring it back";
--   5. "Have fun" holds 2 s (EggConfig.FirstEgg.DoneHoldSeconds), not 5.
-- The old equip steps remain only as a fallback, for a pet the server could not put on the player.
--
-- DRAWN WITH THE TUTORIAL'S OWN OVERLAY (TutorialController.BeginGuide / GuideStep) - the same header,
-- arrow and spotlight a new player already learned in the main tutorial - and never while that runs.
-- Each step reports a funnel step name to the server (FirstEggStep), which logs the progression funnel.
-- A rejoin resumes from the saved state; a guide abandoned for TutorialConfig.MaxRunSeconds on one
-- step ends for the session and comes back next join.
--
-- API:
--   PetTutorialController.Start()

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local EggConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("EggConfig"))
local FarmConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Content"):WaitForChild("FarmConfig"))
local PlotExpansionConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("World"):WaitForChild("PlotExpansionConfig"))
local TutorialConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Progression"):WaitForChild("TutorialConfig"))
local PlatformUiConfig = require(Shared:WaitForChild("CONFIG"):WaitForChild("Core"):WaitForChild("PlatformUiConfig"))

local ClientRoot = script:FindFirstAncestor("Client")
local TutorialController = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Tutorial"):WaitForChild("TutorialController"))
local EggOpenController = require(script.Parent:WaitForChild("EggOpenController"))
local FireworkEffect = require(ClientRoot:WaitForChild("GAME"):WaitForChild("Effects"):WaitForChild("FireworkEffect"))
local InputService = require(ClientRoot:WaitForChild("RIVET"):WaitForChild("Input"):WaitForChild("InputService"))

local PetTutorialController = {}

local LocalPlayer = Players.LocalPlayer
local FirstEgg = EggConfig.FirstEgg or {}
local Attribute = FirstEgg.Attribute or "FirstEggState"

-- Defined further down; declared here so the parts can call each other.
local RunFarmPart, RunPettingPart, RunPetPart

local IsStarted = false
local Running = false
local StepRemote = nil
local Reported = {}

-- The texts, kept together so they are easy to reword. KEEP EACH UNDER ~45 CHARACTERS: the header is one
-- line, and a longer one wraps onto the [TUTORIAL] caption beneath it (measured in Studio).
local Text = {
	GoToEgg = "Your first egg is FREE! Go open it",
	PressFree = "Hatch it - it's FREE!",
	OpenInventory = "Open your Inventory to meet your pet",
	OpenPets = "Open the Pets tab",
	Equip = "Tap your %s to make it follow you!",
	-- The farm (v3.9.426).
	OpenFarm = "Pets dig up rewards on the Farm - open it!",
	OpenFarmAgain = "Open the Farm again",
	SendToFarm = "Tap your %s to send it to the farm",
	FirstDig = "Your %s is digging!",
	-- Only when the instant dig was not available (v3.9.510): the pet stays on the farm and digs on its own.
	DigsLater = "Your %s digs every %d min - collect later!",
	-- ON A CONTROLLER (v3.9.430): there is no pointer until a menu is open, so the bag button the
	-- inventory step lights cannot be clicked - Y (PlatformUiConfig.MenuKeys.Inventory) opens it. This
	-- names the button instead; %s is its name on the pad in hand.
	OpenInventoryPad = "Press %s to open your Inventory",
	Collect = "It dug something up! Collect it",
	-- Petting (v3.9.426).
	PetIt = "Pet it for a Happy boost!",
	Done = "Have fun with your new pet!",
}

-- "Y"/"B" on Xbox, "Triangle"/"Circle" on PlayStation. Roblox names A "ButtonCross" on a PlayStation pad.
local PadNames = {
	[Enum.KeyCode.ButtonY] = { "Y", "Triangle" },
	[Enum.KeyCode.ButtonB] = { "B", "Circle" },
	[Enum.KeyCode.ButtonX] = { "X", "Square" },
	[Enum.KeyCode.ButtonA] = { "A", "Cross" },
}

local function OnPad()
	return InputService.Platform == "Console"
end

local function PadKey(KeyCode)
	local Ok, Name = pcall(function()
		return UserInputService:GetStringForKeyCode(Enum.KeyCode.ButtonA)
	end)
	local PlayStation = Ok and Name == "ButtonCross"
	local Names = PadNames[KeyCode]
	if Names then
		return PlayStation and Names[2] or Names[1]
	end
	return (KeyCode.Name:gsub("^Button", ""))
end

local function Report(StepName)
	if Reported[StepName] or not StepRemote then
		return
	end
	Reported[StepName] = true
	StepRemote:FireServer(StepName)
end

local function State()
	return LocalPlayer:GetAttribute(Attribute)
end

-- SKIP AFTER THE HATCH (v3.9.452) [Marc: "add option to skip after opening egg ... like for the tutorial"].
-- Every guide step goes through here; once the free egg has hatched, each one offers the tutorial's own
-- Skip button (tap twice to confirm). The egg steps never do - everyone gets their free pet.
local SkipAllowed = false

local function GuideStep(Definition)
	Definition.AllowSkip = SkipAllowed
	return TutorialController.GuideStep(Definition)
end

local function MyPlot()
	local World = workspace:FindFirstChild("GAME")
	local Plots = World and World:FindFirstChild(PlotExpansionConfig.PlotsFolderName or "Plots")
	return Plots and Plots:FindFirstChild(LocalPlayer.Name) or nil
end

-- The free egg's display on MY island (every island has one).
local function EggSpot()
	local Plot = MyPlot()
	if not Plot then
		return nil
	end
	for _, Display in ipairs(CollectionService:GetTagged(EggConfig.DisplayTag)) do
		if Display:GetAttribute("EggId") == FirstEgg.Egg and Display:IsDescendantOf(Plot) then
			-- AT THE EGG ITSELF (v3.9.514) [Marc: "the initial arrow guide beam that shows the egg doesnt necessarily
			-- point at the egg it shows beside it and up"]. This used to aim at the invisible EggPrompt part, which
			-- sits ~4 studs to the egg's side. Now the box round the egg's VISIBLE parts: its centre across, its
			-- BOTTOM in height - the beam ends BeamTargetHeight (3) above the point it is given, which lands it
			-- on the egg's middle, and the marker hovers over the egg.
			local Min, Max = nil, nil
			for _, Part in ipairs(Display:GetDescendants()) do
				if Part:IsA("BasePart") and Part.Transparency < 1 then
					local Half = Part.Size / 2
					local Low, High = Part.Position - Half, Part.Position + Half
					Min = Min and Min:Min(Low) or Low
					Max = Max and Max:Max(High) or High
				end
			end
			if Min then
				local Centre = (Min + Max) / 2
				return Vector3.new(Centre.X, Min.Y, Centre.Z)
			end
			local Anchor = Display:FindFirstChild("EggPrompt", true) or Display:FindFirstChildWhichIsA("BasePart", true)
			return Anchor and Anchor.Position or nil
		end
	end
	return nil
end

local function BarnSpot()
	local Plot = MyPlot()
	if not Plot then
		return nil
	end
	for _, Barn in ipairs(CollectionService:GetTagged("FarmBarn")) do
		if Barn:IsDescendantOf(Plot) then
			if Barn:IsA("BasePart") then
				return Barn.Position
			end
			local Part = Barn:FindFirstChildWhichIsA("BasePart", true)
			return Part and Part.Position or nil
		end
	end
	return nil
end

-- "uid:PetId:Place,..." -> the newest pet, and whether any pet follows.
local function Pets()
	local Newest, Following = nil, false
	local Raw = LocalPlayer:GetAttribute(EggConfig.ListAttribute)
	if type(Raw) == "string" then
		for Item in Raw:gmatch("[^,]+") do
			local Uid, PetId, Place = Item:match("^(%d+):([^:]+):?(.*)$")
			Uid = tonumber(Uid)
			if Uid and EggConfig.Pets[PetId] then
				if not Newest or Uid > Newest.Uid then
					Newest = { Uid = Uid, Id = PetId }
				end
				if Place == "Follow" then
					Following = true
				end
			end
		end
	end
	return Newest, Following
end

local function IsFollowing()
	local _, Following = Pets()
	return Following
end

local function PetName(Pet)
	local Info = Pet and EggConfig.Pets[Pet.Id]
	return Info and Info.DisplayName or "pet"
end

local function GuiAt(Path)
	local Node = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	for Segment in Path:gmatch("[^%.]+") do
		Node = Node and Node:FindFirstChild(Segment)
	end
	return Node
end

local EggMenu = "GameUI." .. (EggConfig.MenuName or "EggBuyMenu")
local InventoryMenu = "GameUI.InventoryMenu"
local PetPanel = "GameUI.InventoryMenu.Inner.PetPanel"

-- PART 1: to the egg, and FREE. Loops until the egg is hatched (closing the menu goes back a step).
local function RunEggPart()
	while State() == "Pending" do
		local Ok = GuideStep({
			Text = Text.GoToEgg,
			KeepChrome = true,
			Arrow = { Position = function()
				return EggSpot()
			end },
			Done = function(Context)
				return State() ~= "Pending" or Context.Visible(EggMenu)
			end,
		})
		if not Ok then
			return false
		end
		if State() ~= "Pending" then
			break
		end
		Report("OpenedEggMenu")
		Ok = GuideStep({
			Text = Text.PressFree,
			KeepChrome = true,
			Highlight = EggMenu .. ".Inner.Options.Option1.Button.ActualButton",
			Done = function(Context)
				return State() ~= "Pending" or not Context.Visible(EggMenu)
			end,
		})
		if not Ok then
			return false
		end
		-- The menu closes on press, a moment before the server answers - give it that moment.
		local Deadline = os.clock() + 4
		while State() == "Pending" and os.clock() < Deadline do
			task.wait(0.2)
		end
	end
	return State() == "Hatched"
end

-- ---------------------------------------------------------------------------------------------
-- THE FARM (v3.9.426) [Marc: "it should show the player the farm mechanic and digging as well"]. Open the
-- Farm, send the pet, watch its first dig (FarmService.QuickFirstDig makes that one land in seconds),
-- bring it back and collect. A small state machine rather than a list, because the player can close the
-- menu or press Collect at any point and the guide just picks up from what is true now.
-- ---------------------------------------------------------------------------------------------
local FarmMenu = "GameUI.FarmMenu"
local FarmPanel = FarmMenu .. ".Inner.FarmPanel"

local function PlaceOf(Uid)
	local Raw = LocalPlayer:GetAttribute(EggConfig.ListAttribute)
	for Item in (type(Raw) == "string" and Raw or ""):gmatch("[^,]+") do
		local U, _, Place = Item:match("^(%d+):([^:]+):?(.*)$")
		if tonumber(U) == Uid then
			return Place ~= "" and Place or nil
		end
	end
	return nil
end

local function FarmStorageEmpty()
	local Raw = LocalPlayer:GetAttribute(FarmConfig.StorageAttribute)
	local Ok, Storage = pcall(function()
		return HttpService:JSONDecode(Raw)
	end)
	if not (Ok and type(Storage) == "table") then
		return true
	end
	if (tonumber(Storage.Cash) or 0) > 0 or (tonumber(Storage.Gems) or 0) > 0 then
		return false
	end
	for _, Count in pairs(type(Storage.Items) == "table" and Storage.Items or {}) do
		if (tonumber(Count) or 0) > 0 then
			return false
		end
	end
	return not (type(Storage.Enchants) == "table" and #Storage.Enchants > 0)
end

-- Moves a pet with the same remote the menus use, then waits for the list attribute to say so.
local function MovePet(Uid, Place)
	local Remote = ReplicatedStorage.Communication.GAME.Pets:FindFirstChild("SetPetPlace")
	if not Remote then
		return false
	end
	local Ok, Result = pcall(Remote.InvokeServer, Remote, Uid, Place)
	local Deadline = os.clock() + 2
	while os.clock() < Deadline and PlaceOf(Uid) ~= Place do
		task.wait(0.05)
	end
	return Ok and type(Result) == "table" and Result.Ok == true
end

-- THE FARM, INSTANT (v3.9.506). Open it, send the pet, it digs as it arrives, collect - and the pet goes
-- back on the player by itself. A state machine like before, read from what is true each time round, so a
-- closed menu or an early Collect just picks up where things stand.
function RunFarmPart(Pet)
	local Name = PetName(Pet)
	local Dug = not FarmStorageEmpty() -- resumed after a dig
	local DigRemote = ReplicatedStorage.Communication.GAME.Pets:FindFirstChild("FarmDug")
	local DigConnection = DigRemote and DigRemote.OnClientEvent:Connect(function(Uid)
		if tonumber(Uid) == Pet.Uid then
			Dug = true
		end
	end)
	local Ok = true
	local Visits = 0
	local GaveUp = false
	local function Step(Definition)
		Definition.KeepChrome = true
		Ok = GuideStep(Definition)
		return Ok
	end

	while Ok do
		local Place = PlaceOf(Pet.Uid)
		local MenuOpen = GuiAt(FarmMenu) and GuiAt(FarmMenu).Visible
		if Dug and FarmStorageEmpty() then
			Report("CollectedFarm")
			break
		end
		if GaveUp then
			break
		end
		if not MenuOpen then
			Step({
				Text = Visits == 0 and Text.OpenFarm or Text.OpenFarmAgain,
				Arrow = { Position = BarnSpot },
				Done = function(Context)
					return Context.Visible(FarmMenu)
				end,
			})
			Visits += 1
			Report("OpenedFarm")
		elseif Dug then
			Report("SawDig")
			Step({
				Text = Text.Collect,
				Highlight = FarmPanel .. ".SlotsPanel.CollectBar.CollectButton.ActualButton",
				Done = function(Context)
					return FarmStorageEmpty() or not Context.Visible(FarmMenu)
				end,
			})
		elseif Place ~= "Farm" then
			-- Following (it is, since the hatch): off the player first, quietly - a pet in one place cannot be
			-- put in another without being taken out (the blacked-out cards).
			if Place ~= nil then
				MovePet(Pet.Uid, nil)
			end
			Step({
				Text = string.format(Text.SendToFarm, Name),
				Highlight = function()
					local Hold = GuiAt(FarmPanel .. ".OwnedScroll.Hold")
					local Cell = Hold and Hold:FindFirstChild("Pet_" .. Pet.Uid)
					return Cell and Cell:FindFirstChild("ActualButton") or nil
				end,
				Done = function(Context)
					return PlaceOf(Pet.Uid) == "Farm" or not Context.Visible(FarmMenu)
				end,
			})
			if PlaceOf(Pet.Uid) == "Farm" then
				Report("SentToFarm")
			end
		else
			-- On the farm: the dig lands as the server hears SentToFarm - normally before this is even drawn. A
			-- guide whose one instant dig was already spent waits on a normal dig, so it stops waiting. NOTHING
			-- LIT here (v3.9.510): lighting the pet's slot read as "tap it", and a tap takes a pet off the farm.
			Step({
				Text = string.format(Text.FirstDig, Name),
				Done = function(Context)
					if not Dug and Context.Elapsed() > 10 then
						GaveUp = true
					end
					return Dug or GaveUp or not Context.Visible(FarmMenu)
				end,
			})
		end
	end

	if DigConnection then
		DigConnection:Disconnect()
	end
	-- NO INSTANT DIG TO SHOW (v3.9.510): said plainly, and the pet LEFT on the farm to dig - pulling it back off
	-- (what this did before) looked like the guide undoing what it had just asked for.
	if Ok and GaveUp then
		Step({
			Text = string.format(Text.DigsLater, Name, math.floor(FarmConfig.DigSeconds / 60 + 0.5)),
			Done = function(Context)
				return Context.Elapsed() > 3
			end,
		})
	end
	-- BACK ON THE PLAYER, by itself - no "bring it back" step. Two moves, farm -> resting -> following.
	if Ok and not GaveUp then
		if PlaceOf(Pet.Uid) == "Farm" then
			MovePet(Pet.Uid, nil)
		end
		if PlaceOf(Pet.Uid) == nil then
			MovePet(Pet.Uid, "Follow")
		end
	end
	local Menu = GuiAt(FarmMenu)
	if Ok and Menu and Menu.Visible then
		Menu.Visible = false
	end
	return Ok
end

-- ---------------------------------------------------------------------------------------------
-- PETTING (v3.9.426) [Marc: "and pet mechanics"]. The pet sits once its owner stands still
-- (EggConfig.Follow.SitAfter), its "Pet" prompt appears, and petting it gives the Happy boost. Skipped if
-- petting is on cooldown.
-- ---------------------------------------------------------------------------------------------
local function IsHappy()
	return (tonumber(LocalPlayer:GetAttribute(EggConfig.HappyUntilAttribute)) or 0) > workspace:GetServerTimeNow()
end

function RunPettingPart(Pet)
	if (tonumber(LocalPlayer:GetAttribute(EggConfig.PettingReadyAttribute)) or 0) > workspace:GetServerTimeNow() then
		return true
	end
	-- The inventory would cover the pet.
	local Menu = GuiAt(InventoryMenu)
	if Menu and Menu.Visible then
		Menu.Visible = false
	end
	-- Read off the pet itself rather than PromptShown: the pet often sits during the perk step, before
	-- this one starts, and a prompt already showing never fires PromptShown again (measured in Studio).
	local function PromptUp()
		local Folder = workspace:FindFirstChild("PetFollowers")
		local Model = Folder and Folder:FindFirstChild(LocalPlayer.Name .. "_" .. Pet.Id .. "_" .. Pet.Uid)
		local Prompt = Model and Model:FindFirstChild("PetPrompt", true)
		return Prompt ~= nil and Prompt.Enabled
	end
	-- NO "STAND STILL" STEP (v3.9.509): the Pet prompt is up whenever petting is ready, moving or not
	-- (PetFollowController), so the guide goes straight to it - silently waiting the moment it takes to appear.
	local Ok = GuideStep({
		KeepChrome = true,
		Done = function(Context)
			return PromptUp() or IsHappy() or Context.Elapsed() > 5
		end,
	})
	if not Ok then
		return false
	end
	if PromptUp() and not IsHappy() then
		Ok = GuideStep({
			Text = Text.PetIt,
			KeepChrome = true,
			Done = function(Context)
				return IsHappy() or Context.Elapsed() > 60
			end,
		})
	end
	if IsHappy() then
		Report("PettedPet")
	end
	return Ok
end

-- The main tutorial's finishing burst, centred on the player (TutorialController.PlayCompleteFireworks).
local function PlayCompleteFireworks()
	local Options = TutorialConfig.CompleteFireworks
	if Options == false then
		return
	end
	local Character = LocalPlayer.Character
	local Root = Character and Character:FindFirstChild("HumanoidRootPart")
	if not Root then
		return
	end
	local Origin = Root.Position
	task.spawn(function()
		local Ok, Err = pcall(function()
			FireworkEffect.Play(Origin, {
				Count = math.max(1, math.floor(tonumber(Options and Options.Count) or 10)),
				SpreadStuds = tonumber(Options and Options.SpreadStuds) or 20,
				StaggerSeconds = tonumber(Options and Options.StaggerSeconds) or 0.16,
			})
		end)
		if not Ok then
			warn("[PetTutorial] completion fireworks failed: " .. tostring(Err))
		end
	end)
end

-- THE OLD EQUIP STEPS (Inventory > Pets > tap), now only a FALLBACK (v3.9.506): the server puts the free pet
-- on the player as it hatches, and the guide tries that itself next. Only a pet that still is not following
-- after both - a full follow row, say - is walked through the menu as before.
local function RunEquipPart(Pet)
	while not IsFollowing() do
		local Ok = GuideStep({
			Text = OnPad() and string.format(Text.OpenInventoryPad,
				PadKey((PlatformUiConfig.MenuKeys or {}).Inventory or Enum.KeyCode.ButtonY)) or Text.OpenInventory,
			KeepChrome = true,
			Highlight = "RivetUI.GameBars.BottomBar.Inventory.ActualButton",
			Done = function(Context)
				return IsFollowing() or Context.Visible(InventoryMenu)
			end,
		})
		if not Ok then
			return false
		end
		if IsFollowing() then
			break
		end
		Report("OpenedInventory")
		Ok = GuideStep({
			Text = Text.OpenPets,
			KeepChrome = true,
			Highlight = InventoryMenu .. ".Inner.Sections.Pets",
			Done = function(Context)
				return IsFollowing() or Context.Visible(PetPanel) or not Context.Visible(InventoryMenu)
			end,
		})
		if not Ok then
			return false
		end
		if not IsFollowing() and GuiAt(PetPanel) and GuiAt(PetPanel).Visible then
			Report("OpenedPetsTab")
			Pet = Pets()
			Ok = GuideStep({
				Text = string.format(Text.Equip, PetName(Pet)),
				KeepChrome = true,
				Highlight = function()
					local Hold = GuiAt(PetPanel .. ".OwnedScroll.Hold")
					local Cell = Hold and Pet and Hold:FindFirstChild("Pet_" .. Pet.Uid)
					return Cell and Cell:FindFirstChild("ActualButton") or nil
				end,
				Done = function(Context)
					return IsFollowing() or not Context.Visible(PetPanel)
				end,
			})
			if not Ok then
				return false
			end
		end
	end
	local Menu = GuiAt(InventoryMenu)
	if Menu and Menu.Visible then
		Menu.Visible = false
	end
	return true
end

-- PART 2 (v3.9.506): it is already following - pet it, then the farm, then done.
function RunPetPart()
	-- Not over the hatch: it hides the HUD and owns the screen until the pets drop away. A silent step (no
	-- text, no light) so the last header does not hang over the animation; the 0.6 s covers the moment
	-- between the server's answer and the animation starting.
	if not GuideStep({
		KeepChrome = true,
		Done = function(Context)
			return (Context.Elapsed() > 0.6 and not EggOpenController.IsPlaying()) or Context.Elapsed() > 20
		end,
	}) then
		return false
	end
	-- The egg is open and the pet is theirs: from here on every step offers Skip (v3.9.452).
	SkipAllowed = true

	local Pet = Pets()
	-- No pet at all (deleted before a rejoin resumed the guide): nothing to teach with, so it simply ends.
	if not Pet then
		Report("Finished")
		return true
	end

	-- 1. FOLLOWING ALREADY. The server did it at the hatch; asked again here for a guide resumed from before
	-- that, and only failing both does the menu walk-through run.
	local Deadline = os.clock() + 2
	while not IsFollowing() and os.clock() < Deadline do
		task.wait(0.1)
	end
	if not IsFollowing() and PlaceOf(Pet.Uid) == nil then
		MovePet(Pet.Uid, "Follow")
	end
	if not IsFollowing() and not RunEquipPart(Pet) then
		return false
	end
	Report("EquippedPet")
	-- 3. Its perk was on the hatch's name tag (EggOpenController) - counted as seen there.
	Report("SawPerks")

	-- 2. Petting, while it is right there.
	if not RunPettingPart(Pet) then
		return false
	end

	-- The farm, with the dig instant and the pet handed back afterwards.
	if not RunFarmPart(Pet) then
		return false
	end

	-- COMPLETE (v3.9.454) [Marc: "add fireworks after completing the pets tutorial"]: the same burst around
	-- the player that the main tutorial finishes with (TutorialConfig.CompleteFireworks), under "Have fun
	-- with your new pet!" - for 2 s now (5., v3.9.506). Only on finishing - a skip ends quietly.
	SkipAllowed = false
	PlayCompleteFireworks()
	GuideStep({
		Text = Text.Done,
		KeepChrome = true,
		Done = function(Context)
			return Context.Elapsed() > (tonumber(FirstEgg.DoneHoldSeconds) or 2)
		end,
	})
	Report("Finished")
	return true
end

local function Run()
	if Running then
		return
	end
	local Now = State()
	if Now ~= "Pending" and Now ~= "Hatched" then
		return
	end
	Running = true
	-- Not behind the loading screen on a rejoin (it draws above the overlay) - the same wait the main
	-- tutorial does. IntroRunner destroys its ScreenGui when it finishes.
	local IntroName = TutorialConfig.LoadingScreenName
	local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
	local IntroDeadline = os.clock() + (tonumber(TutorialConfig.LoadingScreenWaitSeconds) or 60)
	while IntroName and os.clock() < IntroDeadline do
		local Intro = PlayerGui:FindFirstChild(IntroName)
		if not Intro or (Intro:IsA("ScreenGui") and not Intro.Enabled) then
			break
		end
		task.wait(0.25)
	end
	-- NEVER OVER THE MAIN TUTORIAL (v3.9.427): BeginGuide says no while it is showing a step (or has not
	-- yet decided whether to run), and yes during its silent bamboo wait - see TutorialController's
	-- GUIDES notes. Asked again every 2 s for as long as there is still something to show.
	local Began = false
	while not Began do
		local Now = State()
		if Now ~= "Pending" and Now ~= "Hatched" then
			break
		end
		Began = TutorialController.BeginGuide()
		if not Began then
			task.wait(2)
		end
	end
	if Began then
		SkipAllowed = false
		local Ok, Err = pcall(function()
			if State() == "Pending" and not RunEggPart() then
				return
			end
			if State() == "Hatched" then
				RunPetPart()
			end
		end)
		if not Ok then
			warn("[PetTutorial] " .. tostring(Err))
		end
		-- SKIPPED (v3.9.452): the server marks the guide Done so it never comes back, and counts it.
		if TutorialController.ConsumeGuideSkipped() then
			Report("Skipped")
			-- Anything the guide left open goes with it.
			for _, Path in ipairs({ FarmMenu, InventoryMenu }) do
				local Menu = GuiAt(Path)
				if Menu and Menu.Visible then
					Menu.Visible = false
				end
			end
		end
		TutorialController.EndGuide()
		SkipAllowed = false
	end
	Running = false
end

function PetTutorialController.Start()
	if IsStarted then
		return
	end
	IsStarted = true
	if FirstEgg.Enabled == false then
		return
	end
	-- Pending arrives the moment the Animal Farm is bought; on join it arrives with the profile.
	LocalPlayer:GetAttributeChangedSignal(Attribute):Connect(function()
		task.spawn(Run)
	end)
	task.spawn(function()
		StepRemote = ReplicatedStorage:WaitForChild("Communication"):WaitForChild("GAME"):WaitForChild("Pets"):WaitForChild("FirstEggStep", 30)
		Run()
	end)
end

return PetTutorialController
